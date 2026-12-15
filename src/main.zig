const std = @import("std");
const mecari = @import("mecari");
const Io = std.Io;
pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 2 or args.len > 3) {
        std.debug.print("usage: mecari MODEL.bin [REPEAT] < lines.txt\n", .{});
        return error.InvalidArguments;
    }
    const repeat = if (args.len == 3) try std.fmt.parseInt(usize, args[2], 10) else 0;
    const bytes = try Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(512 * 1024 * 1024));
    const start_load = Io.Timestamp.now(init.io, .awake);
    var model = try mecari.Model.init(std.heap.page_allocator, bytes);
    defer model.deinit();
    if (repeat != 0) std.debug.print("{d} us model init\n", .{start_load.durationTo(Io.Timestamp.now(init.io, .awake)).toMicroseconds()});
    var analyzer = mecari.Analyzer.init(std.heap.page_allocator, &model);
    defer analyzer.deinit();
    var in_buf: [65536]u8 = undefined;
    var input = Io.File.Reader.init(.stdin(), init.io, &in_buf);
    var out_buf: [16384]u8 = undefined;
    var output = Io.File.Writer.init(.stdout(), init.io, &out_buf);
    const out = &output.interface;

    var lines: std.ArrayList([]const u8) = .empty;
    while (try input.interface.takeDelimiter('\n')) |raw| {
        if (repeat > 0) {
            try lines.append(a, try a.dupe(u8, raw));
            continue;
        }
        const result = try analyzer.analyze(raw);
        for (result.tokens) |node| {
            try out.print("{s}\t{s}", .{ node.surface, node.pronunciation });
            if (model.hasPitch()) for (node.parts) |part| {
                try out.print("\t{s}", .{part.pronunciation});
                if (part.accent) |accent| try out.print("{c}{d}", .{ @as(u8, if (accent.phrase_start) '^' else '>'), accent.downstep });
            };
            try out.writeByte('\n');
        }
        try out.writeAll("EOS\n");
        try out.flush();
    }
    if (repeat > 0 and lines.items.len > 0) {
        var start: Io.Timestamp = undefined;
        var count: usize = 0;
        for (0..repeat + 1) |r| {
            if (r == 1) start = Io.Timestamp.now(init.io, .awake);
            for (lines.items) |raw| {
                count += (try analyzer.analyze(raw)).tokens.len;
            }
        }
        const us = @as(f64, @floatFromInt(start.durationTo(Io.Timestamp.now(init.io, .awake)).toNanoseconds())) / 1000;
        std.debug.print("{d} tokens incl warmup, {d:.3} us/sentence\n", .{ count, us / @as(f64, @floatFromInt(repeat * lines.items.len)) });
    }
}
