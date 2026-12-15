// Copyright 2026 Google LLC. Adapted from RomajiToHiraganaPron.
// SPDX-License-Identifier: Apache-2.0
//! Default Mecari romanization rules. The model uses a different alphabet
//! internally for its grapheme-to-phoneme decoder.
const std = @import("std");
const Bytes = []const u8;
fn contains(set: Bytes, c: u8) bool {
    return std.mem.findScalar(u8, set, c) != null;
}
fn row(c: u8) ?Bytes {
    return switch (c) {
        'a' => "あいうえお",
        'k', 'c', 'q' => "かきくけこ",
        'g' => "がぎぐげご",
        's' => "さしすせそ",
        'z', 'j' => "ざじずぜぞ",
        't' => "たちつてと",
        'd' => "だぢづでど",
        'n' => "なにぬねの",
        'h', 'f' => "はひふへほ",
        'b' => "ばびぶべぼ",
        'p' => "ぱぴぷぺぽ",
        'm' => "まみむめも",
        'r', 'l' => "らりるれろ",
        else => null,
    };
}
const Vowel = struct { index: usize, end: usize, long: bool };
fn vowel(s: Bytes, at: usize) ?Vowel {
    if (at >= s.len) return null;
    const c = s[at];
    if (std.mem.findScalar(u8, "aiueo", c)) |idx| {
        var long = false;
        if (at + 1 < s.len) {
            long = (s[at + 1] == c and (at == 0 or at + 2 == s.len)) or
                (c == 'o' and s[at + 1] == 'h' and (at + 2 == s.len or contains("bcdfghjklmnpqrstvwz", s[at + 2])));
        }
        return .{ .index = idx, .end = at + 1 + @as(usize, @intFromBool(long)), .long = long };
    }
    const idx: usize = switch (@import("text.zig").first(s[at..])) {
        'ā', 'â', 'Ā', 'Â' => 0,
        'ī', 'î', 'Ī', 'Î' => 1,
        'ū', 'û', 'Ū', 'Û' => 2,
        'ē', 'ê', 'Ē', 'Ê' => 3,
        'ō', 'ô', 'Ō', 'Ô' => 4,
        else => return null,
    };
    return .{ .index = idx, .end = at + 2, .long = true };
}
fn atIndex(group: Bytes, index: usize) Bytes {
    return group[index * 3 ..][0..3];
}
fn small(i: usize, contracted: bool) Bytes {
    return atIndex(if (contracted) "ゃぃゅぇょ" else "ぁぃぅぇぉ", i);
}
pub fn convert(a: std.mem.Allocator, word: Bytes) !?Bytes {
    const s = try std.ascii.allocLowerString(a, word);
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        const next = if (i + 1 < s.len) s[i + 1] else 0;
        if (c == next and i + 2 < s.len and s[i + 2] == c) return null;
        if (vowel(s, i)) |v| {
            try out.appendSlice(a, atIndex(row('a').?, v.index));
            if (v.long) try out.appendSlice(a, "ー");
            i = v.end;
            continue;
        }
        if (c == next and contains("bcdfghjkmpstvwz", c)) {
            if (c == 'w') return null;
            try out.appendSlice(a, "っ");
            i += 1;
            continue;
        }
        const modifier: u8 = if (next == 'y' and contains("bcdfghjklmnpqrstvz", c)) 'y' else if (next == 'h' and contains("cdst", c)) 'h' else if (next == 'w' and contains("dgkqst", c)) 'w' else if (c == 't' and next == 's') 's' else 0;
        const v = vowel(s, i + 1 + @as(usize, @intFromBool(modifier != 0))) orelse {
            if (c != 'n') return null;
            try out.appendSlice(a, "ん");
            i += 1;
            continue;
        };
        const idx = v.index;
        if (c == 'w' or c == 'y') {
            if (c == 'y' and idx == 1) return null;
            const sound = if (c == 'w') ([_]Bytes{ "わ", "うぃ", "う", "うぇ", "を" })[idx] else ([_]Bytes{ "や", "", "ゆ", "いぇ", "よ" })[idx];
            try out.appendSlice(a, sound);
        } else if (c == 'v') {
            try out.appendSlice(a, "ゔ");
            if (modifier == 'y' or idx != 2) try out.appendSlice(a, small(idx, modifier == 'y'));
        } else {
            const group = row(if (c == 'c' and modifier != 0) 't' else c) orelse return null;
            const main: usize = switch (modifier) {
                'y' => if (c == 'f' or c == 'q') 2 else 1,
                'h' => if (c == 'd' or c == 't') 3 else 1,
                'w' => if (c == 'd' or c == 't') 4 else 2,
                's' => 2,
                else => switch (c) {
                    'f', 'q' => 2,
                    'j' => 1,
                    else => idx,
                },
            };
            try out.appendSlice(a, atIndex(group, main));
            if (main != idx or modifier == 'y' or modifier == 'w')
                try out.appendSlice(a, small(idx, modifier == 'y' or modifier == 'h' or c == 'j'));
        }
        if (v.long) try out.appendSlice(a, "ー");
        i = v.end;
    }
    return if (out.items.len == 0) null else out.items;
}
test "direct romanization, gemination and elongation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    for ([_]Bytes{ "Tōkyō", "matcha", "gakkou", "Paulo", "shinjuku", "munchen", "athena", "ohno" }, [_]?Bytes{ "とーきょー", null, "がっこう", "ぱうろ", "しんじゅく", "むんちぇん", "あてな", "おーの" }) |word, expected| {
        const got = try convert(arena.allocator(), word);
        if (expected) |s| try std.testing.expectEqualStrings(s, got.?) else try std.testing.expect(got == null);
    }
}

test "Mecari default romanization examples" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var lines = std.mem.tokenizeScalar(u8, @embedFile("romaji_cases.tsv"), '\n');
    var ok = true;
    while (lines.next()) |line| {
        const end = std.mem.findScalar(u8, line, '\t').?;
        const got = try convert(arena.allocator(), line[0..end]) orelse "*";
        if (!std.mem.eql(u8, line[end + 1 ..], got)) {
            std.debug.print("{s} expected {s}, got {s}\n", .{ line[0..end], line[end + 1 ..], got });
            ok = false;
        }
    }
    try std.testing.expect(ok);
}
