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
fn kana(a: Allocator, word: Bytes) !?Bytes {
    return kanaImpl(true, a, word);
}
fn kanaImpl(comptime emit: bool, a: Allocator, word: Bytes) !?Bytes {
    var result: std.ArrayList(u8) = .empty;
    const stop = std.mem.endsWith(u8, word, "'");
    var s = word[0 .. word.len - @as(usize, @intFromBool(stop))];
    while (s.len != 0) {
        if (s[0] == '.' or s[0] == '-') {
            if (emit and s[0] == '-') try result.appendSlice(a, "ー");
            s = s[1..];
            continue;
        }
        if (s.len >= 2 and s[0] == s[1] and contains(geminatable, s[0])) {
            if (emit) try result.appendSlice(a, "っ");
            s = s[1..];
        }
        var len: usize = 0;
        while (len < @min(3, s.len) and std.ascii.isLower(s[len])) len += 1;
        while (len != 0) : (len -= 1) {
            const pos = keys.kana[code(s[0..len])];
            if (pos == 0) continue;
            const k = data[pos - 1 ..];
            if (emit) try result.appendSlice(a, k[0..std.mem.findScalar(u8, k, '\t').?]);
            s = s[len..];
            break;
        } else return null;
    }
    if (emit and stop) try result.appendSlice(a, "っ");
    return result.items;
}
fn canConvert(s: Bytes) bool {
    return (kanaImpl(false, undefined, s) catch unreachable) != null;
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
            buf.len = k;
            buf.prepend(&rest);
        }
        if (rest.len != 0) return null;
        if (!start) return buf;
        return if (canConvert(buf.view())) .{} else null;
    }
};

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
    offsets: []const usize,
    classes: Bytes,
    syllable_count: Bytes,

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
        var buf: [128]u8 = undefined;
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
        var gr_buf: [64]u8 = undefined;
        const gr = std.fmt.bufPrint(&gr_buf, "{s}|{s}", .{ g, rom }) catch unreachable;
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
                    var key: [128]u8 = undefined;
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
        rom: Bytes,
        begin: usize,
        score: f32,
        best: f32,
        prev: ?*const Node,
    };
    const Path = struct {
        node: *const Node,
        prefix: Prefix,
        score: f32,
        next: ?*const Path,
    };
    fn constrained(a: Allocator, ctx: Context, n: u32, incoming: []const std.ArrayList(Node), buf: []u8) !?Bytes {
        const paths = try a.alloc(std.ArrayList(Path), incoming.len);
        @memset(paths, .empty);
        const last = incoming.len - 1;
        var end = last;
        while (end != 0) : (end -= 1) {
            for (incoming[end].items) |*p| {
                const out = &paths[p.begin];
                if (end == last) {
                    const prefix = (Prefix{}).extend(p.rom, p.begin == 0) orelse continue;
                    try out.append(a, .{ .node = p, .prefix = prefix, .score = p.score + ctx.edge(p.id, n, n), .next = null });
                    continue;
                }
                // For a fixed node, future transitions depend only on the
                // remaining prefix. Keep the highest scoring path per prefix.
                const first = out.items.len;
                next: for (paths[end].items) |*q| {
                    if (!valid(p.rom, q.node.rom)) continue;
                    const prefix = q.prefix.extend(p.rom, p.begin == 0) orelse continue;
                    const candidate = Path{ .node = p, .prefix = prefix, .score = p.score + ctx.edge(p.id, q.node.id, n) + q.score, .next = q };
                    for (out.items[first..]) |*prior| {
                        if (!std.mem.eql(u8, prior.prefix.view(), prefix.view())) continue;
                        if (candidate.score > prior.score) prior.* = candidate;
                        continue :next;
                    }
                    try out.append(a, candidate);
                }
            }
        }
        var head: ?*const Path = null;
        var best: f32 = -std.math.inf(f32);
        for (paths[0].items) |*path| {
            const score = path.score + ctx.edge(n, path.node.id, n);
            if (score > best) {
                best = score;
                head = path;
            }
        }
        if (head == null) return null;
        var len: usize = 0;
        while (head) |p| {
            @memcpy(buf[len..][0..p.node.rom.len], p.node.rom);
            len += p.node.rom.len;
            head = p.next;
        }
        return kana(a, buf[0..len]);
    }
    fn convert(self: *const Converter, a: Allocator, s: Bytes) !?Bytes {
        // Graph positions count graphemes. Feature keys and trie lookups use UTF-8.
        const offsets = try a.alloc(usize, s.len + 1);
        const classes = try a.alloc(u8, s.len);
        var view = std.unicode.Utf8View.initUnchecked(s).iterator();
        var size: usize = 0;
        while (view.nextCodepointSlice()) |g| {
            offsets[size] = view.i - g.len;
            classes[size] = if (!std.ascii.isAlphabetic(g[0])) 'X' else if (vowel(g[0])) 'V' else 'C';
            size += 1;
        }
        offsets[size] = s.len;
        const ctx = Context{ .index = &self.index, .word = s, .classes = classes[0..size], .offsets = offsets[0 .. size + 1], .syllable_count = syllables(s) };
        const n: u32 = @intCast(self.choices.len);
        // Each position is complete before we take pointers into its incoming list.
        const incoming = try a.alloc(std.ArrayList(Node), size + 1);
        @memset(incoming, .empty);
        for (0..size) |begin| {
            var it = self.trie.prefixes(s[offsets[begin]..]);
            var end = begin;
            while (it.next()) |match| {
                if (match.len > 48) return error.InvalidModel;
                const byte_end = offsets[begin] + match.len;
                while (offsets[end] < byte_end) end += 1;
                if (offsets[end] != byte_end) continue;
                for (self.choices[match.id]) |r| {
                    if (begin == 0 and r[0] == '-') continue;
                    const last = r[r.len - 1];
                    if (contains(r, '\'')) {
                        if (end != size or last != '\'') continue;
                    } else if (end == size and !vowel(last) and last != '-' and last != '.') continue;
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
                    const score = ctx.score(begin, end, r);
                    try incoming[end].append(a, .{ .begin = begin, .score = score, .prev = prev, .best = best + score, .rom = r, .id = match.id });
                }
            }
        }
        var tail: ?*const Node = null;
        var best: f32 = -std.math.inf(f32);
        for (incoming[size].items) |*p| {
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
        if (try kana(a, buf[i..])) |pron| return pron;
        return constrained(a, ctx, n, incoming, buf);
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

fn predicted(a: Allocator, pron: Bytes) !lat.Part {
    return .{ .pron = pron, .accents = try a.dupe(u8, &.{try accent(a, pron)}) };
}
fn transliterate(l: *lat.Lattice, i: usize, end: usize, s: Bytes) !bool {
    const a = l.a;
    const model = if (l.model.foreign) |*conv| conv else null;
    var parts: std.ArrayList(lat.Part) = .empty;
    if (try romaji(a, s)) |pron| {
        try parts.append(a, try predicted(a, pron));
    } else if (s.len == end - l.skip(i)) {
        const m = model orelse return false;
        const pron = try m.convert(a, try std.ascii.allocLowerString(a, s)) orelse return false;
        try parts.append(a, try predicted(a, pron));
    } else {
        if (l.icu.* == null) l.icu.* = try Icu.init();
        const icu = &l.icu.*.?;
        const word = try icu.foldCase(a, s);
        if (model) |m| {
            if (try m.convert(a, word)) |pron| try parts.append(a, try predicted(a, pron));
        }
        if (parts.items.len == 0) {
            const latin = try icu.latin(a, word, if (model) |m| m.supported else "āēīōūĀĒĪŌŪ");
            var words = std.mem.tokenizeScalar(u8, latin, ' ');
            while (words.next()) |w| {
                const p = try romaji(a, w) orelse if (model) |m| try m.convert(a, w) orelse return false else return false;
                try parts.append(a, try predicted(a, p));
            }
        }
    }
    if (parts.items.len == 0) return false;
    (try l.add(i, end, parts.items, "")).foreign_type = "ASWD";
    return true;
}
pub const letters = [_]Bytes{ "えー", "びー", "しー", "でぃー", "いー", "えふ", "じー", "えいち", "あい", "じぇー", "けー", "える", "えむ", "えぬ", "おー", "ぴー", "きゅー", "あーる", "えす", "てぃー", "ゆー", "ぶい", "だぶりゅー", "えっくす", "わい", "ぜっと" };
fn beforeDomainSuffix(text: Bytes) bool {
    if (text.len < 3 or text[0] != '.') return false;
    var end: usize = 1;
    while (end < text.len and std.ascii.isAlphabetic(text[end])) end += 1;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("data/tlds.txt"), '\n');
    while (lines.next()) |line| if (std.ascii.eqlIgnoreCase(line, text[1..end])) return true;
    return false;
}
fn ipv4(domain: Bytes) bool {
    var fields = std.mem.splitScalar(u8, domain, '.');
    for (0..4) |_| {
        const f = fields.next() orelse return false;
        if (f.len == 0 or f.len > 3) return false;
        for (f) |c| if (!std.ascii.isDigit(c)) return false;
        if (f.len == 3 and (f[0] == '0' or (std.fmt.parseInt(u16, f, 10) catch return false) > 254)) return false;
    }
    return fields.next() == null;
}
fn ipv6(host: Bytes) bool {
    if (std.mem.countScalar(u8, host, ':') < 2) return false;
    _ = std.Io.net.Ip6Address.parse(host, 0) catch return false;
    return true;
}
fn macAddress(host: Bytes) bool {
    if (host.len != 17) return false;
    for (host, 0..) |c, i| {
        if (i % 3 == 2) {
            if (c != ':' and c != '-') return false;
        } else if (!std.ascii.isHex(c)) return false;
    }
    return true;
}
pub fn markUrls(l: *lat.Lattice) void {
    const t = l.text;
    var i: usize = 0;
    while (i < l.last) {
        if (t.cp[i] >= 128 or (!std.ascii.isAlphanumeric(@intCast(t.cp[i])) and !(t.cp[i] == ':' and i + 1 < l.last and t.cp[i + 1] == ':'))) {
            i += 1;
            continue;
        }
        var stop = i;
        while (stop < l.last and t.cp[stop] < 128 and (std.ascii.isAlphanumeric(@intCast(t.cp[stop])) or contains("-._~:/?#[]@!$&'()*+,;=%", @intCast(t.cp[stop])))) stop += 1;
        const raw = t.slice(i, stop);
        const scheme = std.mem.find(u8, raw, "://");
        const begin = if (scheme) |p| p + 3 else 0;
        const path = std.mem.findAnyPos(u8, raw, begin, "/?#") orelse raw.len;
        const user = std.mem.findScalarLast(u8, raw[begin..path], '@');
        const host = begin + if (user) |u| u + 1 else 0;
        const authority = raw[host..path];
        const v6 = ipv6(authority);
        const mac = macAddress(authority);
        const port = if (v6 or mac) path else std.mem.findScalarPos(u8, raw, host, ':') orelse path;
        const domain = raw[host..@min(port, path)];
        const dot = std.mem.findScalarLast(u8, domain, '.');
        const ip = v6 or ipv4(domain);
        if (ip or mac or scheme != null or (dot != null and beforeDomainSuffix(domain[dot.?..]))) {
            const host_type: Bytes = if (ip) "URL_IP" else if (mac) "URL_MAC" else "URL_DOMAIN";
            for (l.pos[i..stop], 0..) |*p, j| {
                p.url = if (j < begin) "URL_SCHEME" else if (j < host) "URL_USER" else if (j >= path) "URL_PATH_QUERY_FRAGMENT" else if (j >= port) "URL_PORT" else host_type;
            }
        }
        i = stop;
    }
}
pub fn populate(l: *lat.Lattice, i: usize, start: usize, end: usize) !bool {
    if (!jp.letter(l.text.cats[start])) return false;
    const s = l.text.slice(start, end);
    const word = try transliterate(l, i, end, s);
    var vowels: usize = 0;
    var lower: usize = 0;
    for (s) |c| {
        if (!std.ascii.isAlphabetic(c)) return word;
        if (contains("AEIOUY", std.ascii.toUpper(c))) vowels += 1;
        if (std.ascii.isLower(c)) lower += 1;
    }
    if (s.len > 4 and vowels != 0 and vowels != s.len and lower > 1 and l.pos[start].url.len == 0) return word;
    const parts = try l.a.alloc(lat.Part, s.len);
    for (parts, s, 0..) |*p, c, j| p.* = .{ .pron = letters[std.ascii.toUpper(c) - 'A'], .accents = "\x01", .spelling = s[j..][0..1] };
    (try l.add(i, end, parts, "")).foreign_type = "LSEQ";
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
