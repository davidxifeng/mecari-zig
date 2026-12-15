const std = @import("std");
const testing = std.testing;
const mecari = @import("root.zig");
const bin = @import("binary.zig");
const jp = @import("text.zig");
const Bitmap = @import("bitmap.zig");

test "borrowed model rejects an invalid identifier, offset or truncated table" {
    for ([_][]const u8{ "", "12345678", "\xff\xff\xff\xffMJL0", "\x08\x00\x00\x00MJLL\x08\x00\x00\x00" }) |data|
        try testing.expectError(error.InvalidModel, mecari.Model.init(testing.allocator, data));
}

test "little-endian variable and fixed width integers" {
    var encoded: []const u8 = "\xac\x02\x00\xff\xff\xff\xff\x0f";
    try testing.expectEqual(300, try bin.varint(&encoded));
    try testing.expectEqual(0, try bin.varint(&encoded));
    try testing.expectEqual(std.math.maxInt(u32), try bin.varint(&encoded));
    try testing.expectError(error.InvalidModel, bin.varint(&encoded));
    encoded = "\x80\x80\x80\x80\x10";
    try testing.expectError(error.InvalidModel, bin.varint(&encoded));
    const bits = "\x21\x43\x65\x87\xa9\xcb\xed\x0f";
    for (0..15) |i| try testing.expectEqual(i + 1, bin.packedInt(bits, i, 4));
    try testing.expectEqual(0b01010, bin.packedInt(bits, 3, 5));
}

test "rank, select and run lengths across sparse and dense word boundaries" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var data: [521]u8 = undefined;
    var random = std.Random.DefaultPrng.init(42);
    for (0..5) |pattern| {
        random.random().bytes(&data);
        switch (pattern) {
            0 => @memset(&data, 0),
            1 => @memset(&data, 255),
            2 => @memset(data[7..500], 255),
            3 => @memset(data[7..500], 0),
            else => {},
        }
        const len = data.len * 8 - 3;
        var ones: usize = 0;
        for (0..len) |i| ones += @intFromBool(bin.bit(&data, i));
        const bm = try Bitmap.init(arena.allocator(), &data, len, ones, true, true);
        var count: usize = 0;
        var run: usize = 0;
        for (0..len) |i| {
            try testing.expectEqual(count, bm.rank(i));
            if (bin.bit(&data, i)) {
                try testing.expectEqual(i, bm.select(true, count));
                count += 1;
            } else try testing.expectEqual(i, bm.select(false, i - count));
            const j = len - 1 - i;
            run = if (bin.bit(&data, j)) run + 1 else 0;
            try testing.expectEqual(run, bm.runOfOnes(j));
        }
    }
    try testing.expectError(error.InvalidModel, Bitmap.init(arena.allocator(), "\x00", 8, 3, true, true));
}

test "Elias-Fano offsets and malformed streams" {
    // [0, 1, 5, 6] with one low bit each. Positions of the set bits are 0,1,4,6.
    var ef = try bin.EliasFano.init("\x03\x01\x04\x06\x01\x53\x06");
    for ([_]u32{ 0, 1, 5, 6 }) |v| try testing.expectEqual(v, try ef.next());
    try testing.expectError(error.InvalidModel, ef.next());
    try testing.expectError(error.UnsupportedEncoding, bin.EliasFano.init("\x00"));
    try testing.expectError(error.InvalidModel, bin.EliasFano.init("\x03\x01\x04\x06\x01\x53"));
}

test "normalization, kana composition, whitespace and rewritten separators" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var icu: ?@import("icu.zig") = null;
    defer if (icu) |*lib| lib.deinit();
    const t = try jp.Text.init(a, "  ＡＢＣ\tﾊﾟﾝ　 １ー２\n\n\nカ=ナ  ", &icu);
    try testing.expectEqualStrings("ABC パン 1-2\n\nカ・ナ", t.bytes);
    try testing.expectEqualStrings("パン", t.slice(4, 6));
    const composed = try jp.Text.init(a, "a\u{301}\u{323} é\u{327} 한 ℳ Ⅳ", &icu);
    try testing.expectEqualStrings("ạ\u{301} ȩ\u{301} 한 ℳ Ⅳ", composed.bytes);
    try testing.expectError(error.InvalidUtf8, jp.Text.init(a, "\xff", &icu));
    try testing.expectEqualStrings("", (try jp.Text.init(a, " \n\t", &icu)).bytes);
}

test "mora iterator groups contracted sounds and skips punctuation" {
    var it = mecari.Moras{ .rest = "きょう、チャットーん" };
    for ([_][]const u8{ "きょ", "う", "チャ", "ッ", "ト", "ー", "ん" }) |s| try testing.expectEqualStrings(s, it.next().?);
    try testing.expect(it.next() == null);
}
