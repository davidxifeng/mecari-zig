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

test "dates, currencies and time zones retain their spans, type and pitch parts" {
    const a = testing.allocator;
    var model = try mecari.Model.load(a, testing.io, "models/mecari_readings_pitch.bin");
    defer model.deinit();
    var analyzer = mecari.Analyzer.init(a, &model);
    defer analyzer.deinit();
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "2024-02-29", "DATE_YMD", "にせんにじゅうよねんにがつにじゅうくにち" },
        .{ "2.5兆円", "MONEY_AS_DECIMAL", "にーてんごちょうえん" },
        .{ "£1.01", "MONEY", "いちぽんどいちぺにー" },
        .{ "12:30 JST", "TIME_OF_DAY_24", "にほんひょーじゅんじじゅうにじさんじゅっぷん" },
        .{ "0xFF", "BASE_PREFIXED_DIGITS", "じゅうろくしんすうえふえふ" },
    }) |item| {
        const input, const kind, const pron = item;
        const result = try analyzer.analyze(input);
        try testing.expectEqual(1, result.tokens.len);
        const token = result.tokens[0];
        try testing.expectEqualStrings(input, result.normalized[token.start..token.end]);
        try testing.expectEqualStrings(kind, token.kind.?);
        try testing.expectEqualStrings(pron, token.pronunciation);
        var offset: usize = 0;
        for (token.parts) |part| {
            try testing.expect(part.accent != null);
            try testing.expect(std.mem.startsWith(u8, pron[offset..], part.pronunciation));
            offset += part.pronunciation.len;
        }
        try testing.expectEqual(pron.len, offset);
    }
}

test "foreign decoding can recover a valid path and reuse the ICU transliterator" {
    const a = testing.allocator;
    var model = try mecari.Model.load(a, testing.io, "models/mecari_readings.bin");
    defer model.deinit();
    var analyzer = mecari.Analyzer.init(a, &model);
    defer analyzer.deinit();
    for ([_][]const u8{ "Москва", "cwwrtxcuot", "L'Innocent", "Café", "Αθήνα", "Москва" }, [_][]const u8{ "もすくわ", "しーっわーとっくすきゅおと", "りいのせんと", "かふぇ", "あてな", "もすくわ" }) |input, expected| {
        const r = try analyzer.analyze(input);
        try testing.expectEqual(1, r.tokens.len);
        try testing.expectEqualStrings(expected, r.tokens[0].pronunciation);
    }
}

test "the plain text entry point uses the same normalization for tenji" {
    var model = try mecari.Model.load(testing.allocator, testing.io, "models/mecari_tenji.bin");
    defer model.deinit();
    var analyzer = mecari.Analyzer.init(testing.allocator, &model);
    defer analyzer.deinit();
    const r = try analyzer.analyze("　①  ½　");
    try testing.expectEqualStrings("1 ½", r.normalized);
    try testing.expectEqual(2, r.tokens.len);
    try testing.expectEqualStrings("*", r.tokens[1].pronunciation);
}
