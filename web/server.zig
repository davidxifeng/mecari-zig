//! Loopback HTTP server for the Mecari workbench. All assets are embedded.
const std = @import("std");
const mecari = @import("mecari");
const Io = std.Io;
const http = std.http;
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const Request = http.Server.Request;
const json_type = "application/json";
const ids = [_]Bytes{ "readings_pitch", "prons_pitch", "readings", "prons", "tenji" };
const max_chars = 500;
const max_body = 16 * 1024;

const Catalog = struct {
    models: [ids.len]mecari.Model,
    const Info = struct { id: Bytes, output: mecari.Output, has_pitch: bool };

    fn load(a: Allocator, io: Io, path: Bytes) !Catalog {
        var dir = try Io.Dir.cwd().openDir(io, path, .{});
        defer dir.close(io);
        var self: Catalog = undefined;
        var loaded: usize = 0;
        errdefer for (self.models[0..loaded]) |*model| model.deinit();
        inline for (ids, &self.models) |id, *model| {
            model.* = try mecari.Model.loadFromDir(a, io, dir, "mecari_" ++ id ++ ".bin");
            loaded += 1;
        }
        return self;
    }

    fn deinit(self: *Catalog) void {
        for (&self.models) |*model| model.deinit();
    }

    fn list(self: *const Catalog) [ids.len]Info {
        var result: [ids.len]Info = undefined;
        for (&result, ids, &self.models) |*info, id, *model| {
            info.* = .{ .id = id, .output = model.output, .has_pitch = model.hasPitch() };
        }
        return result;
    }
};

const Part = struct {
    pronunciation: Bytes,
    spelling: Bytes,
    accent: ?mecari.Accent,
    moras: []const Bytes,
};
const Token = struct {
    start: usize,
    end: usize,
    surface: Bytes,
    pronunciation: Bytes,
    kind: ?Bytes,
    parts: []const Part,
};

fn analyze(a: Allocator, model: *const mecari.Model, id: Bytes, text: Bytes) !Bytes {
    // Each request owns its scratch space. Serialize while the view is valid.
    var analyzer = mecari.Analyzer.init(std.heap.page_allocator, model);
    defer analyzer.deinit();
    const result = try analyzer.analyze(text);
    const tokens = try a.alloc(Token, result.tokens.len);
    for (tokens, result.tokens) |*token, t| {
        const parts = try a.alloc(Part, t.parts.len);
        for (parts, t.parts) |*part, p| {
            var moras: std.ArrayList(Bytes) = .empty;
            var it = mecari.Moras.init(p.pronunciation);
            while (it.next()) |mora| try moras.append(a, mora);
            part.* = .{
                .pronunciation = p.pronunciation,
                .spelling = p.spelling,
                .accent = p.accent,
                .moras = moras.items,
            };
        }
        token.* = .{
            .start = t.start,
            .end = t.end,
            .surface = t.surface,
            .pronunciation = t.pronunciation,
            .kind = t.kind,
            .parts = parts,
        };
    }
    return std.json.Stringify.valueAlloc(a, .{
        .model = id,
        .output = model.output,
        .has_pitch = model.hasPitch(),
        .normalized = result.normalized,
        .tokens = tokens,
    }, .{});
}

fn send(req: *Request, status: http.Status, mime: Bytes, body: Bytes) !void {
    try req.respond(body, .{
        .status = status,
        .keep_alive = false,
        .extra_headers = &.{
            .{ .name = "Content-Type", .value = mime },
            .{ .name = "Cache-Control", .value = "no-store" },
            .{ .name = "X-Content-Type-Options", .value = "nosniff" },
            .{ .name = "Content-Security-Policy", .value = "default-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'" },
        },
    });
}

fn reject(req: *Request, status: http.Status, comptime code: Bytes) !void {
    return send(req, status, json_type, "{\"error\":\"" ++ code ++ "\"}");
}

// Zig's JSON decoder also accepts byte arrays for []const u8. Require strings
// so that the wire format agrees with the documented HTTP API.
const Input = struct {
    text: std.json.Value,
    model: std.json.Value = .{ .string = ids[0] },
};

fn post(req: *Request, a: Allocator, catalog: *const Catalog) !void {
    const content_type = req.head.content_type orelse "";
    const mime = std.mem.trim(u8, std.mem.sliceTo(content_type, ';'), " \t");
    if (!std.ascii.eqlIgnoreCase(mime, json_type)) return reject(req, .unsupported_media_type, "ExpectedJSON");
    if (req.head.content_length orelse 0 > max_body) return reject(req, .payload_too_large, "BodyTooLarge");
    var buf: [4096]u8 = undefined;
    const reader = try req.readerExpectContinue(&buf);
    const body = reader.allocRemaining(a, .limited(max_body)) catch |err| switch (err) {
        error.StreamTooLong => return reject(req, .payload_too_large, "BodyTooLarge"),
        else => return err,
    };
    const input = std.json.parseFromSliceLeaky(Input, a, body, .{}) catch return reject(req, .bad_request, "InvalidRequest");
    if (input.text != .string or input.model != .string) return reject(req, .bad_request, "InvalidRequest");
    const len = std.unicode.utf8CountCodepoints(input.text.string) catch return reject(req, .bad_request, "InvalidUtf8");
    if (len > max_chars) return reject(req, .payload_too_large, "TextTooLong");
    for (ids, &catalog.models) |id, *model| {
        if (!std.mem.eql(u8, id, input.model.string)) continue;
        const json = analyze(a, model, id, input.text.string) catch |err| {
            const status: http.Status = switch (err) {
                error.IcuUnavailable => .service_unavailable,
                error.OutOfMemory => .internal_server_error,
                else => .unprocessable_entity,
            };
            return send(req, status, json_type, try std.json.Stringify.valueAlloc(a, .{ .@"error" = @errorName(err) }, .{}));
        };
        return send(req, .ok, json_type, json);
    }
    return reject(req, .bad_request, "UnknownModel");
}

fn route(req: *Request, a: Allocator, catalog: *const Catalog) !void {
    const path = std.mem.sliceTo(req.head.target, '?');
    if (std.mem.eql(u8, path, "/api/analyze")) {
        if (req.head.method != .POST) return reject(req, .method_not_allowed, "PostRequired");
        return post(req, a, catalog);
    }
    if (req.head.method != .GET and req.head.method != .HEAD) return reject(req, .method_not_allowed, "GetRequired");
    if (std.mem.eql(u8, path, "/api/models")) {
        const json = try std.json.Stringify.valueAlloc(a, .{ .models = catalog.list(), .max_chars = max_chars }, .{});
        return send(req, .ok, json_type, json);
    }
    const assets = .{
        .{ "/", "index.html", "text/html; charset=utf-8" },
        .{ "/style.css", "style.css", "text/css; charset=utf-8" },
        .{ "/app.js", "app.js", "text/javascript; charset=utf-8" },
        .{ "/logo.svg", "logo.svg", "image/svg+xml" },
        .{ "/fuji.svg", "fuji.svg", "image/svg+xml" },
    };
    inline for (assets) |asset| {
        if (std.mem.eql(u8, path, asset[0])) return send(req, .ok, asset[2], @embedFile(asset[1]));
    }
    return reject(req, .not_found, "NotFound");
}

fn serve(io: Io, stream: Io.net.Stream, catalog: *const Catalog, slots: *Io.Semaphore) void {
    defer slots.post(io);
    defer stream.close(io);
    var read_buf: [16384]u8 = undefined;
    var write_buf: [8192]u8 = undefined;
    var reader = stream.reader(io, &read_buf);
    var writer = stream.writer(io, &write_buf);
    var server = http.Server.init(&reader.interface, &writer.interface);
    var req = server.receiveHead() catch return;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    route(&req, arena.allocator(), catalog) catch |err| switch (err) {
        error.WriteFailed, error.ReadFailed => {},
        else => std.log.warn("HTTP request failed: {s}", .{@errorName(err)}),
    };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 3 or (args.len > 1 and std.mem.eql(u8, args[1], "--help"))) {
        std.debug.print("usage: mecari-web [PORT] [MODEL_DIR]\n", .{});
        return;
    }
    const port = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8080;
    const path = if (args.len > 2) args[2] else "models";
    var catalog = Catalog.load(std.heap.page_allocator, io, path) catch |err| {
        std.log.err("Cannot load all five models from {s}. Run bash tools/models.sh first.", .{path});
        return err;
    };
    defer catalog.deinit();

    const addr = try Io.net.IpAddress.parseIp4("127.0.0.1", port);
    var listener = try addr.listen(io, .{});
    defer listener.deinit(io);
    std.debug.print("Mecari Web   http://127.0.0.1:{d}/\n", .{listener.socket.address.getPort()});
    var slots: Io.Semaphore = .{ .permits = 12 };
    var clients: Io.Group = .init;
    defer clients.cancel(io);
    while (true) {
        const stream = listener.accept(io) catch |err| switch (err) {
            error.ConnectionAborted => continue,
            else => return err,
        };
        errdefer stream.close(io);
        try slots.wait(io);
        clients.async(io, serve, .{ io, stream, &catalog, &slots });
    }
}

fn testRequest(a: Allocator, catalog: *const Catalog, raw: Bytes, status: http.Status) !Bytes {
    var reader = Io.Reader.fixed(raw);
    var writer = Io.Writer.Allocating.init(a);
    var server = http.Server.init(&reader, &writer.writer);
    var req = try server.receiveHead();
    try route(&req, a, catalog);
    const response = writer.written();
    try std.testing.expectEqual(@backingInt(status), try std.fmt.parseInt(u16, response[9..12], 10));
    const head_end = std.mem.find(u8, response, "\r\n\r\n").?;
    return response[head_end + 4 ..];
}

test "HTTP analysis preserves normalized offsets, part accents and mora boundaries" {
    var catalog = try Catalog.load(std.testing.allocator, std.testing.io, "models");
    defer catalog.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const models = try testRequest(a, &catalog, "GET /api/models HTTP/1.1\r\n\r\n", .ok);
    const list = try std.json.parseFromSliceLeaky(std.json.Value, a, models, .{});
    try std.testing.expectEqual(ids.len, list.object.get("models").?.array.items.len);

    const header = "POST /api/analyze HTTP/1.1\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: ";
    const data = "{\"text\":\"　東京都に行きます。\"}";
    const raw = try std.fmt.allocPrint(a, "{s}{d}\r\n\r\n{s}", .{ header, data.len, data });
    const json = try testRequest(a, &catalog, raw, .ok);
    const response = try std.json.parseFromSliceLeaky(struct {
        model: Bytes,
        normalized: Bytes,
        tokens: []Token,
    }, a, json, .{ .ignore_unknown_fields = true });
    try std.testing.expectEqualStrings("readings_pitch", response.model);
    const tok = response.tokens[0];
    try std.testing.expectEqualStrings("東京", response.normalized[tok.start..tok.end]);
    try std.testing.expectEqualStrings("きょ", tok.parts[0].moras[2]);
    try std.testing.expectEqual(3, tok.parts[0].accent.?.downstep);
    try std.testing.expect(tok.parts[0].accent.?.phrase_start);

    _ = try testRequest(a, &catalog, "GET /api/analyze HTTP/1.1\r\n\r\n", .method_not_allowed);
    _ = try testRequest(a, &catalog, header ++ "99999\r\n\r\n", .payload_too_large);
    for ([_]Bytes{ "{}", "{\"text\":[65]}", "{\"text\":\"abc\",\"model\":false}", "{\"text\":\"abc\",\"model\":\"missing\"}" }) |bad| {
        const invalid = try std.fmt.allocPrint(a, "{s}{d}\r\n\r\n{s}", .{ header, bad.len, bad });
        _ = try testRequest(a, &catalog, invalid, .bad_request);
    }
    _ = try testRequest(a, &catalog, "GET /../models/ HTTP/1.1\r\n\r\n", .not_found);
}
