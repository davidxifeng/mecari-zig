const std = @import("std");
const mecari = @import("mecari");
const Io = std.Io;
pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 2) {
        std.debug.print("usage: mecari MODEL.bin < lines.txt\n", .{});
        return error.InvalidArguments;
    }
    var model = try mecari.Model.load(std.heap.page_allocator, init.io, args[1]);
    defer model.deinit();
    var analyzer = mecari.Analyzer.init(std.heap.page_allocator, &model);
    defer analyzer.deinit();
    var in_buf: [65536]u8 = undefined;
    var input = Io.File.Reader.init(.stdin(), init.io, &in_buf);
    var out_buf: [16384]u8 = undefined;
    var output = Io.File.Writer.init(.stdout(), init.io, &out_buf);
    const out = &output.interface;

    while (try input.interface.takeDelimiter('\n')) |raw| {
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
}
