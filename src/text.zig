// Copyright 2026 Google LLC. Adapted from Mecari input normalization and Japanese utilities.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const categories = @embedFile("data/categories.bin");
const mappings = @embedFile("data/norm.bin");
const pool = @embedFile("data/pool.bin");
const pairs = @embedFile("data/pairs.bin");

pub fn category(cp: u21) u8 {
    if (cp > 0x10ffff) return 'd';
    const page = std.mem.readInt(u16, categories[(cp >> 8) * 2 ..][0..2], .little);
    return categories[0x2200 + @as(usize, page) * 256 + (cp & 255)];
}
pub fn letter(c: u8) bool {
    return switch (c) {
        'A', 'C', 'E'...'I', 'M' => true,
        else => false,
    };
}
pub fn small(c: u21) bool {
    return switch (c) {
        'ぁ', 'ぃ', 'ぅ', 'ぇ', 'ぉ', 'ゃ', 'ゅ', 'ょ', 'ゎ', 'ァ', 'ィ', 'ゥ', 'ェ', 'ォ', 'ャ', 'ュ', 'ョ', 'ヮ' => true,
        else => false,
    };
}
pub fn kana(c: u21) bool {
    return switch (c) {
        'ぁ'...'ゖ', 'ァ'...'ヺ', 'ー' => true,
        else => false,
    };
}
pub fn hira(c: u21) u21 {
    return switch (c) {
        'ァ'...'ヶ', 'ヽ', 'ヾ' => c - 0x60,
        else => c,
    };
}
pub fn first(s: Bytes) u21 {
    if (s.len == 0) return 0;
    const len = std.unicode.utf8ByteSequenceLength(s[0]) catch return 0;
    if (len > s.len) return 0;
    return std.unicode.utf8Decode(s[0..len]) catch 0;
}

fn mapping(cp: u21, braille: bool) ?Bytes {
    if (cp < 0xad or (cp >= 0x4e00 and cp <= 0x9fff) or (cp >= 0x3041 and cp <= 0x3096) or (cp >= 0x30a1 and cp <= 0x30ff)) return null;
    var l: usize = 0;
    var r: usize = mappings.len / 8;
    while (l < r) {
        const i = (l + r) / 2;
        const item = mappings[8 * i ..][0..8];
        const key = std.mem.readInt(u32, item[0..4], .little);
        if (key < cp) l = i + 1 else if (key > cp) r = i else {
            const p: usize = std.mem.readInt(u16, item[4..6], .little);
            return if (braille) pool[p + item[6] ..][0..item[7]] else pool[p..][0..item[6]];
        }
    }
    return null;
}
fn compose(prev: u21, c: u21) ?u21 {
    var l: usize = 0;
    var r: usize = pairs.len / 12;
    while (l < r) {
        const m = (l + r) / 2;
        const row = pairs[m * 12 ..][0..12];
        const left = std.mem.readInt(u32, row[0..4], .little);
        const right = std.mem.readInt(u32, row[4..8], .little);
        if (prev == left and c == right) return @intCast(std.mem.readInt(u32, row[8..12], .little));
        if (prev > left or (prev == left and c > right)) l = m + 1 else r = m;
    }
    return null;
}

pub const Text = struct {
    bytes: Bytes,
    cp: []const u21,
    cats: Bytes,
    offsets: []const usize,
    pub fn init(a: Allocator, raw: Bytes, braille: bool) !Text {
        var chars: std.ArrayList(u21) = .empty;
        try chars.ensureTotalCapacity(a, raw.len);
        var it = (try std.unicode.Utf8View.init(raw)).iterator();
        var space = false;
        var newlines: usize = 0;
        while (it.nextCodepointSlice()) |s| {
            const c = first(s);
            const replacement = mapping(c, braille) orelse s;
            var rit = std.unicode.Utf8View.initUnchecked(replacement).iterator();
            while (rit.nextCodepoint()) |v| {
                const cat = category(v);
                if (!braille and cat == 'c') {
                    space = true;
                    if (v == '\n') newlines += 1;
                    continue;
                }
                if (space and chars.items.len > 0) {
                    try chars.append(a, if (newlines != 0) '\n' else ' ');
                    if (newlines >= 2) try chars.append(a, '\n');
                }
                space = false;
                newlines = 0;
                if (cat == 'R' or cat == 'P') {
                    if (chars.getLastOrNull()) |last| {
                        if (compose(last, v)) |composed| {
                            chars.items[chars.items.len - 1] = composed;
                            continue;
                        }
                    }
                }
                try chars.append(a, v);
            }
        }
        const cp = chars.items;
        const offsets = try a.alloc(usize, cp.len + 1);
        const cats = try a.alloc(u8, cp.len);
        const out = try a.alloc(u8, cp.len * 4);
        var len: usize = 0;
        for (cp, 0..) |*c, i| {
            if (i != 0 and i + 1 < cp.len) {
                const prev = cp[i - 1];
                const next = cp[i + 1];
                if (c.* == 'ー' and digit(prev) and digit(next)) c.* = '-';
                if (c.* == '=' and (category(prev) == 'G' or prev == 'ー') and category(next) == 'G') c.* = '・';
            }
            offsets[i] = len;
            cats[i] = category(c.*);
            len += try std.unicode.utf8Encode(c.*, out[len..]);
        }
        offsets[cp.len] = len;
        return .{ .bytes = out[0..len], .cp = cp, .cats = cats, .offsets = offsets };
    }
    pub fn slice(t: Text, l: usize, r: usize) Bytes {
        return t.bytes[t.offsets[l]..t.offsets[r]];
    }
    pub fn valid(t: Text, i: usize) bool {
        if (i == 0 or i == t.cp.len) return true;
        const p = t.cp[i - 1];
        const c = t.cp[i];
        const cat = t.cats[i];
        if (cat == t.cats[i - 1]) switch (cat) {
            'S' => return false,
            'A', 'E', 'H', 'I' => return p >= 'a' and p <= 'z' and c >= 'A' and c <= 'Z',
            else => {},
        };
        if (c == 0x200d or p == 0x200d or (cat >= 'P' and cat <= 'R') or (c >= 0x1f3fb and c <= 0x1f3ff) or (c >= 0xe0020 and c <= 0xe007f)) return false;
        if ((small(c) or c == 'ー') and kana(p) and (c == 'ー' or p == 'ー' or (p < 'ァ') == (c < 'ァ'))) return false;
        return true;
    }
};
pub fn digit(c: u21) bool {
    return c >= '0' and c <= '9';
}
pub const Moras = struct {
    rest: Bytes,
    pub fn next(self: *Moras) ?Bytes {
        while (self.rest.len != 0) {
            const s = self.rest;
            const c = first(s);
            const len = std.unicode.utf8ByteSequenceLength(s[0]) catch return null;
            if (len > s.len) return null;
            self.rest = s[len..];
            if (!kana(c)) continue;
            if (!small(c) and c != 'ー' and hira(c) != 'っ' and hira(c) != 'ん' and small(first(self.rest))) {
                self.rest = self.rest[3..];
                return s[0..6];
            }
            return s[0..len];
        }
        return null;
    }
};
