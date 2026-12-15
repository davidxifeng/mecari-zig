const std = @import("std");
const testing = std.testing;
const mecari = @import("mecari");

test "model owns file and can serve independent analyzers" {
    const a = testing.allocator;
    var model = try mecari.Model.load(a, testing.io, "models/mecari_readings_pitch.bin");
    defer model.deinit();
    try testing.expect(model.output == .readings);
    try testing.expect(model.hasPitch());
    var first = mecari.Analyzer.init(a, &model);
    defer first.deinit();
    var second = mecari.Analyzer.init(a, &model);
    defer second.deinit();
    const r = try first.analyze("  東京都に行きます。　");
    try testing.expectEqual(6, r.tokens.len);
    try testing.expectEqualStrings("とうきょう", r.tokens[0].pronunciation);
    try testing.expect(r.tokens[0].parts[0].accent.?.phrase_start);
    try testing.expectEqual(3, r.tokens[0].parts[0].accent.?.downstep);
    try testing.expectEqualStrings("めかり", (try second.analyze("Mecari")).tokens[0].pronunciation);
    try testing.expectEqualStrings("東京都に行きます。", r.normalized);
    for (r.tokens) |t| try testing.expectEqualStrings(r.normalized[t.start..t.end], t.surface);
    try testing.expectEqual(0, (try first.analyze(" \t")).tokens.len);
    try testing.expectError(error.InvalidUtf8, first.analyze("\xff"));
    try testing.expectEqualStrings("きょう", (try first.analyze("今日")).tokens[0].pronunciation);
}

test "unaligned borrowed model, no pitch, normalized byte offsets" {
    const a = testing.allocator;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(testing.io, "models/mecari_prons.bin", a, .limited(64 * 1024 * 1024));
    defer a.free(bytes);
    const data = try a.alloc(u8, bytes.len + 1);
    defer a.free(data);
    @memcpy(data[1..], bytes);
    try testing.expectError(error.InvalidModel, mecari.Model.init(a, data[1 .. bytes.len / 2]));
    var model = try mecari.Model.init(a, data[1..]);
    defer model.deinit();
    try testing.expect(model.output == .prons);
    try testing.expect(!model.hasPitch());
    var analyzer = mecari.Analyzer.init(a, &model);
    defer analyzer.deinit();
    const r = try analyzer.analyze("　東京　　大阪");
    try testing.expectEqualStrings("東京 大阪", r.normalized);
    try testing.expectEqualStrings("とーきょー", r.tokens[0].pronunciation);
    try testing.expectEqual(7, r.tokens[1].start);
    try testing.expect(r.tokens[0].parts[0].accent == null);
}
