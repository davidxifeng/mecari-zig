// Copyright 2026 Google LLC. Adapted from RomajiToHiraganaPron.
// SPDX-License-Identifier: Apache-2.0
//! Default Mecari romanization rules. The model uses a different alphabet
//! internally for its grapheme-to-phoneme decoder.
const std = @import("std");
const Bytes = []const u8;
// LetterProps for the default RomajiToHiraganaPronOptions.
const Mora = struct { group: u8, vowel: usize = 1 };
const Props = struct {
    geminate: bool = false,
    oh: bool = false,
    v: ?Mora = null,
    small: bool = false,
    yoon: bool = false,
    y: ?Mora = null,
    h: ?Mora = null,
    w: ?Mora = null,
};

fn props(c: u8) Props {
    return switch (c) {
        'b', 'h', 'm', 'p', 'z' => .{ .geminate = true, .oh = true, .v = .{ .group = c }, .y = .{ .group = c } },
        'c' => .{ .geminate = true, .oh = true, .v = .{ .group = 'k' }, .y = .{ .group = 't' }, .h = .{ .group = 't' } },
        'd', 't' => .{ .geminate = true, .oh = true, .v = .{ .group = c }, .y = .{ .group = c }, .h = .{ .group = c, .vowel = 3 }, .w = .{ .group = c, .vowel = 4 } },
        'f' => .{ .geminate = true, .oh = true, .v = .{ .group = 'h', .vowel = 2 }, .small = true, .y = .{ .group = 'h', .vowel = 2 } },
        'g', 'k' => .{ .geminate = true, .oh = true, .v = .{ .group = c }, .y = .{ .group = c }, .w = .{ .group = c, .vowel = 2 } },
        'j' => .{ .geminate = true, .oh = true, .v = .{ .group = 'z' }, .small = true, .yoon = true, .y = .{ .group = 'z' } },
        'l', 'r' => .{ .oh = true, .v = .{ .group = 'r' }, .y = .{ .group = 'r' } },
        'n' => .{ .oh = true, .v = .{ .group = 'n' }, .y = .{ .group = 'n' } },
        'q' => .{ .oh = true, .v = .{ .group = 'k', .vowel = 2 }, .small = true, .y = .{ .group = 'k', .vowel = 2 }, .w = .{ .group = 'k', .vowel = 2 } },
        's' => .{ .geminate = true, .oh = true, .v = .{ .group = c }, .y = .{ .group = c }, .h = .{ .group = c }, .w = .{ .group = c, .vowel = 2 } },
        'v', 'w' => .{ .geminate = true, .oh = true },
        else => .{},
    };
}
fn row(c: u8) Bytes {
    return switch (c) {
        'a' => "あいうえお",
        'k' => "かきくけこ",
        'g' => "がぎぐげご",
        's' => "さしすせそ",
        'z' => "ざじずぜぞ",
        't' => "たちつてと",
        'd' => "だぢづでど",
        'n' => "なにぬねの",
        'h' => "はひふへほ",
        'b' => "ばびぶべぼ",
        'p' => "ぱぴぷぺぽ",
        'm' => "まみむめも",
        'r' => "らりるれろ",
        else => unreachable,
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
                (c == 'o' and s[at + 1] == 'h' and (at + 2 == s.len or props(s[at + 2]).oh));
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
const Converter = struct {
    a: std.mem.Allocator,
    input: Bytes,
    out: std.ArrayList(u8) = .empty,
    pos: usize = 0,
    geminate_next: bool = false,

    fn emit(self: *Converter, sound: Bytes, v: Vowel, extra: Bytes, geminatable: bool) !bool {
        if (geminatable and self.geminate_next) {
            try self.out.appendSlice(self.a, "っ");
            self.geminate_next = false;
        }
        try self.out.appendSlice(self.a, sound);
        try self.out.appendSlice(self.a, extra);
        if (v.long) try self.out.appendSlice(self.a, "ー");
        self.pos = v.end;
        return true;
    }

    fn mora(self: *Converter, m: Mora, v: Vowel, extra: Bytes) !bool {
        return self.emit(atIndex(row(m.group), m.vowel), v, extra, true);
    }

    fn step(self: *Converter) !bool {
        const i = self.pos;
        const s = self.input;
        const c = s[i];
        const next = if (i + 1 < s.len) s[i + 1] else 0;
        if (c == next and i + 2 < s.len and s[i + 2] == c) return false;
        if (vowel(s, i)) |v| return self.emit(atIndex(row('a'), v.index), v, "", false);
        const letter = props(c);
        if (letter.geminate and next == c) {
            self.geminate_next = true;
            self.pos += 1;
            return true;
        }
        if (letter.v) |m| if (vowel(s, i + 1)) |v| {
            if (!letter.small or m.vowel == v.index)
                return self.mora(.{ .group = m.group, .vowel = v.index }, v, "");
            return self.mora(m, v, small(v.index, letter.yoon));
        };
        if (next == 'y') if (letter.y) |m| if (vowel(s, i + 2)) |v| {
            return self.mora(m, v, small(v.index, true));
        };
        if (next == 'h') if (letter.h) |m| if (vowel(s, i + 2)) |v| {
            return self.mora(m, v, if (m.vowel == v.index) "" else small(v.index, true));
        };
        if (next == 'w') if (letter.w) |m| if (vowel(s, i + 2)) |v| {
            return self.mora(m, v, small(v.index, false));
        };
        switch (c) {
            'n' => {
                try self.out.appendSlice(self.a, "ん");
                self.pos += 1;
                return true;
            },
            't' => {
                if (next != 's') return false;
                const v = vowel(s, i + 2) orelse return false;
                return self.mora(.{ .group = 't', .vowel = 2 }, v, if (v.index == 2) "" else small(v.index, false));
            },
            'y' => {
                const v = vowel(s, i + 1) orelse return false;
                if (v.index == 1) return false;
                return self.emit(([_]Bytes{ "や", "", "ゆ", "いぇ", "よ" })[v.index], v, "", false);
            },
            'v' => {
                if (vowel(s, i + 1)) |v| return self.emit("ゔ", v, if (v.index == 2) "" else small(v.index, false), true);
                if (next != 'y') return false;
                const v = vowel(s, i + 2) orelse return false;
                return self.emit("ゔ", v, small(v.index, true), true);
            },
            'w' => {
                const v = vowel(s, i + 1) orelse return false;
                return self.emit(([_]Bytes{ "わ", "うぃ", "う", "うぇ", "を" })[v.index], v, "", false);
            },
            else => return false,
        }
    }
};

pub fn convert(a: std.mem.Allocator, word: Bytes) !?Bytes {
    var converter = Converter{ .a = a, .input = try std.ascii.allocLowerString(a, word) };
    while (converter.pos < word.len) if (!try converter.step()) return null;
    return if (converter.geminate_next) null else converter.out.items;
}
test "direct romanization, gemination and elongation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    for ([_]Bytes{ "Tōkyō", "matcha", "gakkou", "Paulo", "shinjuku", "munchen", "athena", "ohno" }, [_]?Bytes{ "とーきょー", null, "がっこう", "ぱうろ", "しんじゅく", "むんちぇん", "あてな", "おーの" }) |word, expected| {
        const got = try convert(arena.allocator(), word);
        if (expected) |s| try std.testing.expectEqualStrings(s, got.?) else try std.testing.expect(got == null);
    }
}
