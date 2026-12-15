// Copyright 2026 Google LLC. Adapted from Mecari foreign_to_kana.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const bin = @import("binary.zig");
const lat = @import("lattice.zig");
const jp = @import("text.zig");
const Icu = @import("icu.zig");
const romaji = @import("romaji.zig").convert;
const Trie = @import("trie.zig").Trie;
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
extern fn set_graphemebreaks_utf8(s: [*]const u8, len: usize, lang: ?[*:0]const u8, breaks: [*]u8) void;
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
    prefix: [27 * 27 * 27]bool = @splat(false),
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
        for (1..r.len + 1) |len| table.prefix[code(r[0..len])] = true;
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

// With a null allocator, validate the same path without producing kana.
fn kana(allocator: ?Allocator, word: Bytes) !?Bytes {
    var result: std.ArrayList(u8) = .empty;
    const stop = std.mem.endsWith(u8, word, "'");
    var s = word[0 .. word.len - @as(usize, @intFromBool(stop))];
    while (s.len != 0) {
        if (s[0] == '.' or s[0] == '-') {
            if (allocator) |a| {
                if (s[0] == '-') try result.appendSlice(a, "ー");
            }
            s = s[1..];
            continue;
        }
        if (s.len >= 2 and s[0] == s[1] and contains(geminatable, s[0])) {
            if (allocator) |a| try result.appendSlice(a, "っ");
            s = s[1..];
        }
        var len: usize = 0;
        while (len < @min(3, s.len) and std.ascii.isLower(s[len])) len += 1;
        while (len != 0) : (len -= 1) {
            const pos = keys.kana[code(s[0..len])];
            if (pos == 0) continue;
            const k = data[pos - 1 ..];
            if (allocator) |a| try result.appendSlice(a, k[0..std.mem.findScalar(u8, k, '\t').?]);
            s = s[len..];
            break;
        } else return null;
    }
    if (allocator) |a| {
        if (stop) try result.appendSlice(a, "っ");
    }
    return result.items;
}
fn canConvert(s: Bytes) bool {
    return (kana(null, s) catch unreachable) != null;
}

// Validate a right-to-left path in the same seven-byte window as upstream.
// Only discard a suffix after the cut cannot split a kana key or a double
// consonant. Any letters still in the window can combine with the next node.
const Prefix = struct {
    buf: [7]u8 = @splat(0),
    len: usize = 0,

    fn view(self: *const Prefix) Bytes {
        return self.buf[0..self.len];
    }
    fn prepend(self: *Prefix, s: *Bytes) void {
        const n = @min(s.len, self.buf.len - self.len);
        std.mem.copyBackwards(u8, self.buf[n .. n + self.len], self.view());
        @memcpy(self.buf[0..n], s.*[s.len - n ..]);
        s.* = s.*[0 .. s.len - n];
        self.len += n;
    }
    fn cut(s: Bytes) ?usize {
        var k = s.len - 1;
        while (k > 0) : (k -= 1) {
            if (s[k - 1] == s[k] and contains(geminatable, s[k])) continue;
            if (std.ascii.isLower(s[k - 1]) and std.ascii.isLower(s[k])) {
                if (keys.prefix[code(s[k - 1 .. k + 1])]) continue;
                if (k >= 2 and std.ascii.isLower(s[k - 2]) and keys.prefix[code(s[k - 2 .. k + 1])]) continue;
            }
            return k;
        }
        return null;
    }
    fn extend(self: Prefix, rom: Bytes, start: bool) ?Prefix {
        var rest = rom;
        var buf = self;
        buf.prepend(&rest);
        const threshold: usize = if (contains(geminatable, buf.buf[0])) 5 else 4;
        while (buf.len >= threshold) {
            const k = cut(buf.view()) orelse {
                if (start and rest.len == 0) break;
                return null;
            };
            if (!canConvert(buf.view()[k..])) return null;
            @memset(buf.buf[k..], 0);
            buf.len = k;
            buf.prepend(&rest);
        }
        if (rest.len != 0) return null;
        if (!start) return buf;
        return if (canConvert(buf.view())) .{} else null;
    }
};

fn valid(left: Bytes, right: Bytes) bool {
    const l = if (left.len == 0) 0 else left[left.len - 1];
    const r = if (right.len == 0) 0 else right[0];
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
    offsets: []const usize,
    classes: Bytes,
    syllable_count: Bytes,
    key: []u8,
    gr: []u8,

    fn slice(ctx: Context, begin: usize, end: usize) Bytes {
        return ctx.word[ctx.offsets[begin]..ctx.offsets[end]];
    }
    fn edge(ctx: Context, left: u32, right: u32, n: u32) f32 {
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], right + n, .little);
        std.mem.writeInt(u32, bytes[4..8], left + n, .little);
        return ctx.index.weight(&bytes);
    }
    fn add(ctx: Context, parts: []const Bytes) f32 {
        const buf = ctx.key;
        var n: usize = 0;
        for (parts) |p| {
            @memcpy(buf[n..][0..p.len], p);
            n += p.len;
        }
        return ctx.index.weight(buf[0..n]);
    }
    fn score(ctx: Context, begin: usize, end: usize, rom: Bytes) f32 {
        const c = ctx.classes;
        const g = ctx.slice(begin, end);
        const gr = std.fmt.bufPrint(ctx.gr, "{s}|{s}", .{ g, rom }) catch unreachable;
        var sum = ctx.add(&.{ "GR+SYL_LEN[", ctx.syllable_count, "]=", gr });
        const left = @min(begin, 4);
        const right = @min(c.len - end, 5);
        inline for (.{ false, true }) |phon| {
            const max_i = if (phon) @min(left, 2) else left;
            const max_j = if (phon) @min(right, 4) else right;
            for (0..max_i + 1) |i| {
                for (0..max_j + 1) |j| {
                    if (i + j > (if (phon) 5 else 6) or ((i == left or j == right) and i + j > 4)) break;
                    if (if (phon) i + j == 0 else i == 2 and j == 2) continue;
                    const name = [_]u8{ if (phon) 'C' else 'G', '(', if (i == 0) '0' else '-', @intCast('0' + i), ',', @intCast('0' + j), ')' };
                    const key = ctx.key;
                    var len: usize = 0;
                    key[0] = '^';
                    len += 1;
                    for ([_]Bytes{ name[0..2], name[if (i == 0) @as(usize, 3) else 2..], "=", if (phon) c[begin - i .. begin] else ctx.slice(begin - i, begin), "[", gr, "]", if (phon) c[end .. end + j] else ctx.slice(end, end + j) }) |p| {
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
            if (!phon and right >= 2) sum += ctx.add(&.{ "G(2)=", ctx.slice(end + 1, end + 2), "/", gr });
            if (phon and left >= 2) sum += ctx.add(&.{ "C(-2)=", c[begin - 2 .. begin - 1], "/", gr });
        }
        if (vowel(g[0]) and right >= 2 and c[end] == 'C' and std.mem.eql(u8, ctx.slice(end, end + 1), ctx.slice(end + 1, end + 2))) sum += ctx.add(&.{ "GR+V_DBL_C=", gr });
        const current = firstVowel(g, false);
        if (current.len > 0) {
            const prev = firstVowel(ctx.slice(begin -| 5, begin), true);
            const next = firstVowel(ctx.slice(end, end + right), false);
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
    supported: Bytes,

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
        // Preserve the accented letters covered by this model when reducing to Latin.
        var supported: std.ArrayList(u8) = .empty;
        var it = std.unicode.Utf8View.initUnchecked("āąàâäēêęèéëěùûüîīūůïöôōýçčćřšťñňńśłźżžĀĄÀÂÄĒÊĘÈÉËĚÙÛÜÎĪŪŮÏÖÔŌÝÇČĆŘŠŤÑŇŃŚŁŹŻŽ").iterator();
        while (it.nextCodepointSlice()) |ch| {
            var matches = trie.prefixes(ch);
            while (matches.next()) |m| {
                if (m.len == ch.len and choices[m.id].len != 0) try supported.appendSlice(a, ch);
            }
        }
        return .{ .trie = trie, .supported = supported.items, .choices = choices, .index = try bin.Index.init(a, try root.nested(1)) };
    }
    const Node = struct {
        id: u32,
        rom: Bytes = "",
        begin: usize,
        score: f32 = 0,
        best: f32 = 0,
        prev: ?*const Node = null,

        fn findBestPredecessor(node: *Node, ctx: Context, n: u32, incoming: []const std.ArrayList(Node)) void {
            for (incoming[node.begin].items) |*left| {
                if (left.id != n and left.prev == null) continue;
                if (!valid(left.rom, node.rom)) continue;
                const score = left.best + (node.score + ctx.edge(left.id, node.id, n));
                if (node.prev == null or score > node.best) {
                    node.best = score;
                    node.prev = left;
                }
            }
        }
    };

    const Hypothesis = struct {
        node: *const Node,
        prefix: Prefix = .{},
        fx: f32,
        gx: f32,
        next: ?*const Hypothesis = null,

        fn compare(_: void, x: *const Hypothesis, y: *const Hypothesis) std.math.Order {
            return std.math.order(y.fx, x.fx);
        }
    };

    // TextLatticeViterbiDecoder::DecodeWithConstrainedSearch. Search from
    // EOS toward BOS, with Viterbi backtrace scores as the A* heuristic.
    fn constrained(a: Allocator, ctx: Context, eos: *const Node, incoming: []const std.ArrayList(Node), buf: []u8) !?Bytes {
        const Agenda = std.PriorityQueue(*const Hypothesis, void, Hypothesis.compare);
        const Key = struct { node: *const Node, prefix: Prefix };
        var agenda: Agenda = .empty;
        var closed: std.AutoHashMapUnmanaged(Key, void) = .empty;
        const initial = Hypothesis{ .node = eos, .fx = eos.best, .gx = eos.best };
        try agenda.push(a, &initial);
        var allocated: usize = 1;
        while (agenda.pop()) |top| {
            const node = top.node;
            if ((try closed.getOrPut(a, .{ .node = node, .prefix = top.prefix })).found_existing) continue;
            if (node == &incoming[0].items[0]) {
                var len: usize = 0;
                var link = top.next.?;
                while (link.next) |next| : (link = next) {
                    @memcpy(buf[len..][0..link.node.rom.len], link.node.rom);
                    len += link.node.rom.len;
                }
                return kana(a, buf[0..len]);
            }
            for (incoming[node.begin].items) |*left| {
                if (left.id != eos.id and left.prev == null) continue;
                if (!valid(left.rom, node.rom)) continue;
                if (allocated >= 1_000_000) return null;
                const prefix = top.prefix.extend(left.rom, left.begin == 0) orelse continue;
                if (closed.contains(.{ .node = left, .prefix = prefix })) continue;
                const hyp = try a.create(Hypothesis);
                allocated += 1;
                const gx = (node.score + ctx.edge(left.id, node.id, eos.id)) + top.gx;
                hyp.* = .{ .node = left, .gx = gx, .fx = left.best + gx, .next = top, .prefix = prefix };
                try agenda.push(a, hyp);
            }
            if (agenda.items.len >= 100_000) {
                var best: Agenda = .empty;
                for (0..512) |_| try best.push(a, agenda.pop().?);
                agenda = best;
            }
        }
        return null;
    }

    fn convert(self: *const Converter, a: Allocator, icu: *Icu, input: Bytes) !?Bytes {
        const s = try icu.normalize(a, try icu.foldCase(a, input), false);
        if (s.len == 0) return null;
        const breaks = try a.alloc(u8, s.len);
        set_graphemebreaks_utf8(s.ptr, s.len, null, breaks.ptr);
        const offsets = try a.alloc(usize, s.len + 1);
        const classes = try a.alloc(u8, s.len);
        var size: usize = 0;
        offsets[0] = 0;
        for (breaks, 0..) |brk, i| {
            if (brk != 0) continue;
            const c = s[offsets[size]];
            classes[size] = if (!std.ascii.isAlphabetic(c)) 'X' else if (vowel(c)) 'V' else 'C';
            size += 1;
            offsets[size] = i + 1;
        }
        if (size == 0) return null;
        const ctx = Context{ .index = &self.index, .word = s, .classes = classes[0..size], .offsets = offsets[0 .. size + 1], .syllable_count = syllables(s), .key = try a.alloc(u8, s.len + 64), .gr = try a.alloc(u8, s.len + 8) };
        const n: u32 = @intCast(self.choices.len);
        const incoming = try a.alloc(std.ArrayList(Node), size + 1);
        @memset(incoming, .empty);
        try incoming[0].append(a, .{ .begin = 0, .id = n });
        for (0..size) |begin| {
            var it = self.trie.prefixes(s[offsets[begin]..]);
            var end = begin;
            while (it.next()) |match| {
                const byte_end = offsets[begin] + match.len;
                while (offsets[end] < byte_end) end += 1;
                if (offsets[end] != byte_end) continue;
                for (self.choices[match.id]) |r| {
                    if (begin == 0 and r[0] == '-') continue;
                    const last = r[r.len - 1];
                    if (contains(r, '\'')) {
                        if (end != size or last != '\'') continue;
                    } else if (end == size and !vowel(last) and last != '-' and last != '.') continue;
                    try incoming[end].append(a, .{ .begin = begin, .score = ctx.score(begin, end, r), .rom = r, .id = match.id });
                }
            }
        }
        for (incoming[1..]) |column| {
            for (column.items) |*node| node.findBestPredecessor(ctx, n, incoming);
        }
        var eos = Node{ .begin = size, .id = n };
        eos.findBestPredecessor(ctx, n, incoming);
        var tail = eos.prev orelse return null;
        const buf = try a.alloc(u8, size * 7);
        var i = buf.len;
        while (tail.prev) |prev| : (tail = prev) {
            i -= tail.rom.len;
            @memcpy(buf[i..][0..tail.rom.len], tail.rom);
        }
        if (try kana(a, buf[i..])) |pron| return pron;
        return constrained(a, ctx, &eos, incoming, buf);
    }
};
fn accent(a: Allocator, s: Bytes) !u8 {
    var it = jp.Moras.init(s);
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

fn predicted(a: Allocator, pron: Bytes) !lat.Part {
    return .{ .pron = pron, .accents = try a.dupe(u8, &.{try accent(a, pron)}) };
}
fn transliterate(l: *lat.Lattice, i: usize, end: usize, s: Bytes) !bool {
    const a = l.a;
    const model = if (l.model.foreign) |*conv| conv else null;
    var parts: std.ArrayList(lat.Part) = .empty;
    var inputs = std.mem.tokenizeScalar(u8, s, ' ');
    while (inputs.next()) |input| {
        if (try romaji(a, input)) |pron| {
            try parts.append(a, try predicted(a, pron));
            continue;
        }
        const icu = try Icu.get(l.icu);
        if (model) |m| {
            if (try m.convert(a, icu, input)) |pron| {
                try parts.append(a, try predicted(a, pron));
                continue;
            }
        }
        const latin = try icu.latin(a, input, if (model) |m| m.supported else "āēīōūĀĒĪŌŪ");
        var words = std.mem.tokenizeScalar(u8, latin, ' ');
        const before = parts.items.len;
        while (words.next()) |w| {
            const p = try romaji(a, w) orelse if (model) |m| try m.convert(a, icu, w) orelse return false else return false;
            try parts.append(a, try predicted(a, p));
        }
        if (parts.items.len == before) return false;
    }
    if (parts.items.len == 0) return false;
    (try l.add(i, end, parts.items, null)).foreign_type = .ASWD;
    return true;
}
pub const letters = [_]Bytes{ "えー", "びー", "しー", "でぃー", "いー", "えふ", "じー", "えいち", "あい", "じぇー", "けー", "える", "えむ", "えぬ", "おー", "ぴー", "きゅー", "あーる", "えす", "てぃー", "ゆー", "ぶい", "だぶりゅー", "えっくす", "わい", "ぜっと" };

pub fn populate(l: *lat.Lattice, i: usize, start: usize, end: usize) !bool {
    for (l.text.cats[i..end]) |category| {
        if (jp.letter(category)) break;
    } else return false;
    const s = l.text.slice(start, end);
    const word = try transliterate(l, i, end, s);
    var vowels: usize = 0;
    var lower: usize = 0;
    for (s) |c| {
        if (!std.ascii.isAlphabetic(c)) return word;
        if (contains("AEIOUY", std.ascii.toUpper(c))) vowels += 1;
        if (std.ascii.isLower(c)) lower += 1;
    }
    if (s.len > 4 and vowels != 0 and vowels != s.len and lower > 1 and l.pos[start].url == .NONE) return word;
    const parts = try l.a.alloc(lat.Part, s.len);
    for (parts, s, 0..) |*p, c, j| p.* = .{ .pron = letters[std.ascii.toUpper(c) - 'A'], .accents = "\x01", .spelling = s[j..][0..1] };
    (try l.add(i, end, parts, null)).foreign_type = .LSEQ;
    return true;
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

test "constrained decoding preserves cross-node kana keys and gemination" {
    const tail = (Prefix{}).extend("atto", false).?;
    const middle = tail.extend("ky", false).?;
    try std.testing.expect(middle.extend("k", true) != null);
    try std.testing.expect(tail.extend("qz", true) == null);
    try std.testing.expect(canConvert("shin.ichi"));
    try std.testing.expect(!canConvert("kky"));
}
