// Copyright 2026 Google LLC. Adapted from Mecari foreign_to_kana.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const bin = @import("binary.zig");
const lat = @import("lattice.zig");
const jp = @import("text.zig");
const Trie = @import("trie.zig").Trie;
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const geminatable = "bcdfghjkmprstvwz";
fn contains(s: Bytes, c: u8) bool {
    return std.mem.findScalar(u8, s, c) != null;
}
fn vowel(c: u8) bool {
    return contains("aeiou", c);
}
fn code(key: Bytes) usize {
    var n: usize = 0;
    for (key) |c| n = n * 27 + (c - 'a' + 1);
    return n;
}
const Keys = struct {
    kana: [27 * 27 * 27]u16 = @splat(0),
    valid: [26][26]bool = @splat(@splat(false)),
};
const data = @embedFile("data/hiragana_to_romaji.tsv");
const keys = blk: {
    @setEvalBranchQuota(100000);
    var table: Keys = .{};
    var starts: [26]bool = @splat(false);
    var ends: [26]bool = @splat(false);
    var rows = std.mem.tokenizeScalar(u8, data, '\n');
    while (rows.next()) |row| {
        const split = std.mem.findScalar(u8, row, '\t').?;
        const r = row[split + 1 ..];
        if (r[0] == '-' or r[0] == '\'') continue;
        table.kana[code(r)] = @intCast(rows.index - row.len + 1);
        starts[r[0] - 'a'] = true;
        ends[r[r.len - 1] - 'a'] = true;
        for (r[1..], 0..) |c, i| table.valid[r[i] - 'a'][c - 'a'] = true;
    }
    for (ends, 0..) |end, i| for (starts, 0..) |start, j| {
        if (start and end) table.valid[i][j] = true;
    };
    for (geminatable) |c| table.valid[c - 'a'][c - 'a'] = true;
    break :blk table;
};
fn kana(a: Allocator, word: Bytes) !?Bytes {
    var result: std.ArrayList(u8) = .empty;
    const stop = std.mem.endsWith(u8, word, "'");
    var s = word[0 .. word.len - @as(usize, @intFromBool(stop))];
    while (s.len != 0) {
        if (s[0] == '.' or s[0] == '-') {
            if (s[0] == '-') try result.appendSlice(a, "ー");
            s = s[1..];
            continue;
        }
        if (s.len >= 2 and s[0] == s[1] and contains(geminatable, s[0])) {
            try result.appendSlice(a, "っ");
            s = s[1..];
        }
        var len: usize = 0;
        while (len < @min(3, s.len) and std.ascii.isLower(s[len])) len += 1;
        while (len != 0) : (len -= 1) {
            const pos = keys.kana[code(s[0..len])];
            if (pos == 0) continue;
            const k = data[pos - 1 ..];
            try result.appendSlice(a, k[0..std.mem.findScalar(u8, k, '\t').?]);
            s = s[len..];
            break;
        } else return null;
    }
    if (stop) try result.appendSlice(a, "っ");
    return result.items;
}
fn valid(left: Bytes, right: Bytes) bool {
    const l = left[left.len - 1];
    const r = right[0];
    if (r == '-') return vowel(l);
    return !std.ascii.isLower(l) or !std.ascii.isLower(r) or keys.valid[l - 'a'][r - 'a'];
}
fn syllables(word: Bytes) Bytes {
    var count: usize = 0;
    var prev = false;
    for (word) |c| {
        const v = vowel(c) or c == 'y';
        if (v and !prev) count += 1;
        prev = v;
    }
    if (word[word.len - 1] == 'e') count -|= 1;
    if (word.len >= 3 and std.mem.endsWith(u8, word, "le") and !vowel(word[word.len - 3]) and word[word.len - 3] != 'y') count += 1;
    return ([_]Bytes{ "0", "1", "2", "3", "4", "5", "6+" })[@min(count, 6)];
}
fn firstVowel(s: Bytes, reverse: bool) Bytes {
    for (0..s.len) |j| {
        const i = if (reverse) s.len - j - 1 else j;
        if (vowel(s[i])) return s[i .. i + 1];
    }
    return "";
}
const Context = struct {
    index: *const bin.Index,
    word: Bytes,
    classes: Bytes,
    syllable_count: Bytes,

    fn edge(ctx: Context, left: u32, right: u32, n: u32) f32 {
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], right + n, .little);
        std.mem.writeInt(u32, bytes[4..8], left + n, .little);
        return ctx.index.weight(&bytes);
    }
    fn add(ctx: Context, parts: []const Bytes) f32 {
        var buf: [128]u8 = undefined;
        var n: usize = 0;
        for (parts) |p| {
            @memcpy(buf[n..][0..p.len], p);
            n += p.len;
        }
        return ctx.index.weight(buf[0..n]);
    }
    fn score(ctx: Context, begin: usize, end: usize, rom: Bytes) f32 {
        const s = ctx.word;
        const c = ctx.classes;
        const g = s[begin..end];
        var gr_buf: [64]u8 = undefined;
        const gr = std.fmt.bufPrint(&gr_buf, "{s}|{s}", .{ g, rom }) catch unreachable;
        var sum = ctx.add(&.{ "GR+SYL_LEN[", ctx.syllable_count, "]=", gr });
        const left = @min(begin, 4);
        const right = @min(s.len - end, 5);
        inline for (.{ false, true }) |phon| {
            const context = if (phon) c else s;
            const max_i = if (phon) @min(left, 2) else left;
            const max_j = if (phon) @min(right, 4) else right;
            for (0..max_i + 1) |i| {
                for (0..max_j + 1) |j| {
                    if (i + j > (if (phon) 5 else 6) or ((i == left or j == right) and i + j > 4)) break;
                    if (if (phon) i + j == 0 else i == 2 and j == 2) continue;
                    const name = [_]u8{ if (phon) 'C' else 'G', '(', if (i == 0) '0' else '-', @intCast('0' + i), ',', @intCast('0' + j), ')' };
                    var key: [96]u8 = undefined;
                    var len: usize = 0;
                    key[0] = '^';
                    len += 1;
                    for ([_]Bytes{ name[0..2], name[if (i == 0) @as(usize, 3) else 2..], "=", context[begin - i .. begin], "[", gr, "]", context[end .. end + j] }) |p| {
                        @memcpy(key[len..][0..p.len], p);
                        len += p.len;
                    }
                    sum += ctx.index.weight(key[1..len]);
                    if (i == left) sum += ctx.index.weight(key[0..len]);
                    if (j == right) {
                        const k: usize = if (i == 0) 7 else 8;
                        // Reuse the spare prefix byte to insert the end marker before '='.
                        std.mem.copyForwards(u8, key[0 .. k - 1], key[1..k]);
                        key[k - 1] = '$';
                        sum += ctx.index.weight(key[0..len]);
                    }
                }
            }
            if (!phon and right >= 2) sum += ctx.add(&.{ "G(2)=", s[end + 1 .. end + 2], "/", gr });
            if (phon and left >= 2) sum += ctx.add(&.{ "C(-2)=", c[begin - 2 .. begin - 1], "/", gr });
        }
        if (vowel(g[0]) and right >= 2 and s[end] == s[end + 1] and c[end] == 'C') sum += ctx.add(&.{ "GR+V_DBL_C=", gr });
        const current = firstVowel(g, false);
        if (current.len > 0) {
            const prev = firstVowel(s[begin -| 5..begin], true);
            const next = firstVowel(s[end .. end + right], false);
            sum += ctx.add(&.{ "V_L=", prev, "/", current });
            sum += ctx.add(&.{ "V_R=", current, "/", next });
            sum += ctx.add(&.{ "V_LR=", prev, "/", current, "/", next });
        }
        var sh: [7]u8 = undefined;
        for (rom, 0..) |ch, i| sh[i] = if (contains("-'.", ch)) ch else if (vowel(ch)) 'V' else 'C';
        const shape = sh[0..rom.len];
        sum += ctx.add(&.{ "R_SHAPE=", shape });
        sum += ctx.add(&.{ "R_SHAPE+ENV=", shape, "/", c[begin -| 1..begin], "[", c[begin .. begin + 1], "]", c[end .. end + @min(2, right)] });
        return sum;
    }
};

pub const Converter = struct {
    trie: Trie,
    index: bin.Index,
    choices: []const []const Bytes,

    pub fn init(a: Allocator, root: bin.Table) !Converter {
        if (try root.number(u32, 0) != 1) return error.UnsupportedFeatures;
        const vocab = try root.nested(2);
        const trie = try Trie.init(a, try vocab.bytes(0));
        const ids = try vocab.bytes(1);
        var offsets = try bin.EliasFano.init(try vocab.bytes(2));
        if (offsets.count != trie.count + 1 or offsets.max != ids.len or try offsets.next() != 0) return error.InvalidModel;
        const choices = try a.alloc([]const Bytes, trie.count);
        const pool = try a.alloc(Bytes, ids.len);
        var count: usize = 0;
        var pos: usize = 0;
        for (choices) |*choice| {
            const end = try offsets.next();
            if (end < pos or end > ids.len) return error.InvalidModel;
            var encoded = ids[pos..end];
            const start = count;
            while (encoded.len > 0) {
                const r = try vocab.stringAt(3, try bin.varint(&encoded));
                if (r.len == 0 or r.len > 7) return error.InvalidModel;
                pool[count] = r;
                count += 1;
            }
            choice.* = pool[start..count];
            pos = end;
        }
        return .{ .trie = trie, .choices = choices, .index = try bin.Index.init(a, try root.nested(1)) };
    }
    const Node = struct {
        id: u32,
        rom: Bytes,
        best: f32,
        prev: ?*const Node,
    };
    fn convert(self: *const Converter, a: Allocator, s: Bytes) !?Bytes {
        const classes = try a.alloc(u8, s.len);
        for (classes, s) |*out, ch| out.* = if (vowel(ch)) 'V' else 'C';
        const ctx = Context{ .index = &self.index, .word = s, .classes = classes, .syllable_count = syllables(s) };
        const n: u32 = @intCast(self.choices.len);
        // Each position is complete before we take pointers into its incoming list.
        const incoming = try a.alloc(std.ArrayList(Node), s.len + 1);
        @memset(incoming, .empty);
        for (0..s.len) |begin| {
            var it = self.trie.prefixes(s[begin..]);
            while (it.next()) |match| {
                if (match.len > 48) return error.InvalidModel;
                const end = begin + match.len;
                for (self.choices[match.id]) |r| {
                    if (begin == 0 and r[0] == '-') continue;
                    const last = r[r.len - 1];
                    if (contains(r, '\'')) {
                        if (end != s.len or last != '\'') continue;
                    } else if (end == s.len and !vowel(last) and last != '-' and last != '.') continue;
                    var prev: ?*const Node = null;
                    var best: f32 = if (begin == 0) ctx.edge(n, match.id, n) else -std.math.inf(f32);
                    for (incoming[begin].items) |*p| {
                        if (!valid(p.rom, r)) continue;
                        const v = p.best + ctx.edge(p.id, match.id, n);
                        if (v > best) {
                            prev = p;
                            best = v;
                        }
                    }
                    if (!std.math.isFinite(best)) continue;
                    try incoming[end].append(a, .{ .prev = prev, .best = best + ctx.score(begin, end, r), .rom = r, .id = match.id });
                }
            }
        }
        var tail: ?*const Node = null;
        var best: f32 = -std.math.inf(f32);
        for (incoming[s.len].items) |*p| {
            const v = p.best + ctx.edge(p.id, n, n);
            if (v > best) {
                best = v;
                tail = p;
            }
        }
        if (tail == null) return null;
        const buf = try a.alloc(u8, s.len * 7);
        var i = buf.len;
        while (tail) |node| {
            i -= node.rom.len;
            @memcpy(buf[i..][0..node.rom.len], node.rom);
            tail = node.prev;
        }
        return kana(a, buf[i..]);
    }
};
fn accent(a: Allocator, s: Bytes) !u8 {
    var it = jp.Moras{ .rest = s };
    var weak: std.ArrayList(bool) = .empty;
    while (it.next()) |m| try weak.append(a, switch (jp.first(m)) {
        'ん', 'っ', 'ー' => true,
        else => false,
    });
    const n = weak.items.len;
    if (n <= 3) return 1;
    if (n > 4 and std.mem.endsWith(u8, s, "んぐ")) switch (jp.first(s[s.len - 9 ..])) {
        'い', 'き', 'し', 'ち', 'に', 'ひ', 'み', 'り', 'ゐ', 'ぎ', 'じ', 'ぢ', 'び', 'ぴ', 'ぃ' => return 0,
        else => {},
    };
    var i = n - 3;
    if (!std.mem.endsWith(u8, s, "ーん") and weak.items[n - 1]) i -= 1;
    while (i > 0 and weak.items[i]) i -= 1;
    return @intCast(@min(i + 1, 255));
}

fn romaji(a: Allocator, s: Bytes) !?Bytes {
    const word = try a.dupe(u8, s);
    for (word, 0..) |*c, i| {
        if (c.* == 'c' and i + 1 < word.len and contains("aou", word[i + 1])) c.* = 'k';
    }
    return kana(a, word);
}
const letters = [_]Bytes{ "えー", "びー", "しー", "でぃー", "いー", "えふ", "じー", "えいち", "あい", "じぇー", "けー", "える", "えむ", "えぬ", "おー", "ぴー", "きゅー", "あーる", "えす", "てぃー", "ゆー", "ぶい", "だぶりゅー", "えっくす", "わい", "ぜっと" };
fn beforeDomainSuffix(text: Bytes) bool {
    if (text.len < 3 or text[0] != '.') return false;
    var end: usize = 1;
    while (end < text.len and std.ascii.isAlphabetic(text[end])) end += 1;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("data/tlds.txt"), '\n');
    while (lines.next()) |line| if (std.ascii.eqlIgnoreCase(line, text[1..end])) return true;
    return false;
}
pub fn populate(l: *lat.Lattice, i: usize, start: usize, end: usize) !bool {
    const s = l.text.slice(start, end);
    if (std.ascii.isAlphabetic(s[0])) {
        for (s) |c| if (!std.ascii.isAlphabetic(c)) return false;
        var vowels: usize = 0;
        var lower: usize = 0;
        for (s) |c| {
            if (std.mem.findScalar(u8, "AEIOUY", std.ascii.toUpper(c)) != null) vowels += 1;
            if (std.ascii.isLower(c)) lower += 1;
        }

        if (s.len > 4 and vowels != 0 and vowels != s.len and lower > 1 and !beforeDomainSuffix(l.text.slice(end, l.last))) {
            const word = try std.ascii.allocLowerString(l.a, s);
            const pron = try romaji(l.a, word) orelse blk: {
                const model = if (l.model.foreign) |*converter| converter else return false;
                break :blk try model.convert(l.a, word) orelse return false;
            };
            const node = try l.single(i, end, pron, "");
            node.parts[0].accents = try l.a.dupe(u8, &.{try accent(l.a, pron)});
            return true;
        }
        const parts = try l.a.alloc(lat.Part, s.len);
        for (parts, s, 0..) |*p, c, j| p.* = .{ .pron = letters[std.ascii.toUpper(c) - 'A'], .accents = "\x01", .spelling = s[j..][0..1] };
        _ = try l.add(i, end, parts, "");
        return true;
    }
    return false;
}

test "romaji to kana, gemination and foreign accent" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("がっこう", (try kana(a, "gakkou")).?);
    try std.testing.expectEqualStrings("しんいち", (try kana(a, "shin.ichi")).?);
    try std.testing.expectEqualStrings("きゃっと", (try kana(a, "kyatto")).?);
    try std.testing.expect((try kana(a, "qz")) == null);
    try std.testing.expectEqual(2, try accent(a, "きしろふぉん"));
}
