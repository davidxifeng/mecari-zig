// Copyright 2026 Google LLC. Adapted from JapaneseLatticePopulator.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const jp = @import("text.zig");
const url = @import("url.zig");
const Icu = @import("icu.zig");
const Model = @import("model.zig");
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const eq = std.mem.eql;
pub const Accent = struct {
    phrase_start: bool,
    /// One-based mora index within this part. Zero indicates no local downstep.
    downstep: u8,

    /// Write the Mecari pitch marker, e.g. ^3 or >0.
    pub fn format(self: Accent, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.writeByte(if (self.phrase_start) '^' else '>');
        try writer.print("{d}", .{self.downstep});
    }
};
pub const Part = struct {
    accent: ?Accent = null,
    pron: Bytes,
    spelling: Bytes = "",
    accents: Bytes = "",
};
// Tag names are the exact feature keys and public Token.kind strings.
// A plain dictionary or unknown node has no semiotic kind.
pub const Kind = enum {
    INTEGER,
    DIGITS,
    DIGITS_S,
    DIGITS_ZERO_REI,
    DIGITS_ZERO_REI_S,
    DIGITS_ZERO_MARU,
    DIGITS_ZERO_MARU_S,
    DIGITS_EN,
    DECIMAL,
    DECIMAL_S,
    BASE_PREFIXED_DIGITS,
    FRACTION,
    RATIO,
    TIME_OF_DAY_12,
    TIME_OF_DAY_24,
    DATE_RYMD,
    DATE_YMD,
    DATE_DMY,
    DATE_MDY,
    DATE_MD,
    DATE_DM,
    DATE_MY,
    DATE_YM,
    YEARS_LIST,
    MONEY,
    MONEY_AS_DECIMAL,
    MONEY_WITH_COUNTRY,
    MONEY_WITH_COUNTRY_AS_DECIMAL,
};

pub const Node = struct {
    begin: usize,
    start: usize,
    end: usize,
    surface: Bytes,
    pron: Bytes,
    spaced: Bytes,
    parts: []Part,
    kind: ?Kind = null,
    sandhi: enum { none, num, suffix } = .none,
    foreign_type: ?enum { ASWD, LSEQ } = null,
    marked: bool = false,
    reachable: bool = false,
    score: f32 = 0,
    allowed_prev: std.ArrayList(*Node) = .empty,
    prev: ?*Node = null,
    best: f32 = -std.math.inf(f32),

    pub fn constrain(n: *Node, a: Allocator, predecessor: *Node) !void {
        if (std.mem.findScalar(*Node, n.allowed_prev.items, predecessor) == null)
            try n.allowed_prev.append(a, predecessor);
    }

    pub fn identity(n: *const Node) Bytes {
        if (n.parts.len != 1) {
            if (n.kind) |kind| return @tagName(kind);
        }
        return n.surface;
    }
};
const Position = struct {
    starts: std.ArrayList(*Node) = .empty,
    ends: std.ArrayList(*Node) = .empty,
    right: ?*Node = null,
    left: ?*Node = null,
    preceding_letter: ?usize = null,
    following_letter: ?usize = null,
    url: url.Kind = .NONE,
    ambiguous: bool = false,
    valid: bool = true,
};

fn decode(a: Allocator, raw: Bytes) !Part {
    const pron = try a.alloc(u8, raw.len * 5);
    var i: usize = 0;
    var j: usize = 0;
    while (i < raw.len and raw[i] != 3 and raw[i] <= 94) : (i += 1) {
        const code = raw[i];
        if (code < 4) return error.InvalidModel;
        if (code <= 8) {
            const sounds = [_]Bytes{ "∅", "sil-s", "sil-m", "sil-l", "ー" };
            const s = sounds[code - 4];
            @memcpy(pron[j..][0..s.len], s);
            j += s.len;
        } else j += try std.unicode.utf8Encode('ぁ' + @as(u21, code) - 9, pron[j..]);
    }
    const begin = i;
    while (i < raw.len and raw[i] > 94) i += 1;
    const accents = try a.alloc(u8, i - begin);
    for (accents, raw[begin..i]) |*dest, b| dest.* = b - 95;
    if (i < raw.len and raw[i] != 3) return error.InvalidModel;
    return .{ .pron = pron[0..j], .accents = accents, .spelling = if (i < raw.len) try a.dupe(u8, raw[i + 1 ..]) else "" };
}

pub const Lattice = struct {
    a: Allocator,
    model: *const Model,
    text: jp.Text,
    icu: *?Icu,
    pos: []Position,
    last: usize,
    indicators: std.ArrayList(struct { indices: std.ArrayList(usize), token: Bytes }) = .empty,

    scratch: std.ArrayList(u8) = .empty,

    pub fn init(a: Allocator, model: *const Model, raw: Bytes, icu: *?Icu) !Lattice {
        const text = try jp.Text.init(a, raw, icu);
        const pos = try a.alloc(Position, text.cp.len + 1);
        @memset(pos, .{});
        var last = text.cp.len;
        while (last > 0 and text.cats[last - 1] == 'c') last -= 1;
        return .{ .a = a, .model = model, .icu = icu, .text = text, .pos = pos, .last = last };
    }
    pub fn skip(l: *const Lattice, i: usize) usize {
        var j = i;
        while (j < l.last and l.text.cats[j] == 'c') j += 1;
        return j;
    }
    pub fn add(l: *Lattice, i: usize, end: usize, parts: []Part, kind: ?Kind) !*Node {
        const a = l.a;
        const start = l.skip(i);
        var pron = parts[0].pron;
        var spaced = pron;
        if (parts.len > 1) {
            const sounds = try a.alloc(Bytes, parts.len);
            for (parts, sounds) |part, *dst| dst.* = part.pron;
            pron = try std.mem.concat(a, u8, sounds);
            spaced = try std.mem.join(a, " ", sounds);
        }
        if (kind != null) {
            var found: ?*Node = null;
            for (l.pos[i].starts.items) |prev| {
                if (prev.end == end and prev.kind == null and eq(u8, prev.pron, pron)) {
                    prev.kind = kind;
                    prev.parts = parts;
                    prev.spaced = spaced;
                    found = prev;
                }
            }
            if (found) |prev| return prev;
        }
        const node = try a.create(Node);
        node.* = .{ .begin = i, .start = start, .end = end, .surface = l.text.slice(start, end), .pron = pron, .parts = parts, .spaced = spaced, .kind = kind };
        try l.pos[i].starts.append(a, node);
        try l.pos[end].ends.append(a, node);
        if (l.pos[i].right == null or l.pos[i].right.?.end < end) l.pos[i].right = node;
        if (l.pos[end].left == null or l.pos[end].left.?.begin > i) l.pos[end].left = node;
        return node;
    }
    fn single(l: *Lattice, i: usize, end: usize, pron: Bytes) !void {
        const parts = try l.a.alloc(Part, 1);
        parts[0] = .{ .pron = pron };
        _ = try l.add(i, end, parts, null);
    }
    fn insert(l: *Lattice, i: usize, end: usize, id: u32) !void {
        if (l.scratch.items.len == 0) try l.scratch.resize(l.a, 256);
        const data = while (true) {
            break l.model.lookup(id, l.scratch.items) catch |err| switch (err) {
                error.PronunciationTooLong => {
                    try l.scratch.resize(l.a, 2 * l.scratch.items.len);
                    continue;
                },
                else => return err,
            };
        };
        var entries = std.mem.splitScalar(u8, data, 1);
        while (entries.next()) |entry| {
            if (entry.len == 0) {
                try l.single(i, end, "*");
                continue;
            }
            const parts = try l.a.alloc(Part, 1 + std.mem.countScalar(u8, entry, 2));
            var it = std.mem.splitScalar(u8, entry, 2);
            for (parts) |*p| p.* = try decode(l.a, it.next().?);
            _ = try l.add(i, end, parts, null);
        }
    }
    fn dictionary(l: *Lattice) !void {
        const t = l.text;
        var i: usize = 0;
        while (i < l.last) {
            const start = l.skip(i);
            if (l.pos[i].valid) {
                var matches = l.model.words.prefixes(t.slice(start, l.last));
                var end = start;
                while (matches.next()) |m| {
                    while (end < l.last and t.offsets[end] - t.offsets[start] < m.len) end += 1;
                    if (l.pos[end].valid and t.offsets[end] - t.offsets[start] == m.len) try l.insert(i, end, m.id);
                }
            }
            i = start + 1;
        }
    }
    fn transformed(l: *Lattice, i: usize, end: usize, original: Bytes, key: Bytes) !bool {
        if (eq(u8, original, key)) return false;
        var matches = l.model.words.prefixes(key);
        while (matches.next()) |m| if (m.len == key.len) {
            try l.insert(i, end, m.id);
            return true;
        };
        return false;
    }
    fn unknown(l: *Lattice, i: usize, end: usize, allow: bool) !void {
        const start = l.skip(i);
        const t = l.text;
        const s = t.slice(start, end);
        // Dictionary lookup uses the transformed key but preserves the
        // original span, even when case folding changes the UTF-8 length.
        if (s.len == end - start) {
            if (try l.transformed(i, end, s, try std.ascii.allocLowerString(l.a, s))) return;
        } else {
            const icu = try Icu.get(l.icu);
            if (try l.transformed(i, end, s, try icu.foldCase(l.a, s))) return;
            if (try l.transformed(i, end, s, try icu.normalize(l.a, s, true))) return;
        }
        if (!allow) return;
        if (try jp.kanaReading(l.a, t.cp[start..end])) |pron| {
            try l.single(i, end, pron);
            return;
        }
        if (try @import("foreign.zig").populate(l, i, start, end)) return;
        try l.single(i, end, "*");
    }
    // Erase both adjacency entries and rebuild the longest-context caches
    // used by the feature extractor. Preserve insertion order on score ties.
    fn removeNode(l: *Lattice, n: *Node, at: usize) void {
        const begin = &l.pos[n.begin];
        const end = &l.pos[n.end];
        _ = begin.starts.orderedRemove(at);
        _ = end.ends.orderedRemove(std.mem.findScalar(*Node, end.ends.items, n).?);
        if (begin.right == n) {
            begin.right = null;
            for (begin.starts.items) |q| {
                if (begin.right == null or q.end > begin.right.?.end) begin.right = q;
            }
        }
        // BaseJapaneseLattice::DeleteFromEnd recomputes the context with
        // max_element(begin), even when the deleted node was not cached.
        // Insert uses the opposite comparison. Both affect W-1 features.
        end.left = null;
        for (end.ends.items) |q| {
            if (end.left == null or q.begin > end.left.?.begin) end.left = q;
        }
    }

    fn hasNext(l: *const Lattice, n: *Node) bool {
        if (n.end == l.last) return true;
        for (l.pos[n.end].starts.items) |next| if (connected(n, next)) return true;
        return false;
    }

    fn deleteIncomplete(l: *Lattice, span: *Node, i: usize) void {
        var index: usize = 0;
        while (index < l.pos[i].starts.items.len) {
            const n = l.pos[i].starts.items[index];
            if ((i != span.begin or n.end != span.end) and n.end <= span.end and
                ((i != 0 and l.pos[i].ends.items.len == 0) or
                    !l.hasNext(n)))
            {
                l.removeNode(n, index);
            } else index += 1;
        }
    }

    // SemioticLatticePopulator::Finish runs after the fallback pass and
    // before counter sandhi. Deleting one gap can expose another on either side.
    fn finishSemiotics(l: *Lattice) !void {
        var spans: std.ArrayList(*Node) = .empty;
        for (l.pos) |p| {
            const first = spans.items.len;
            next: for (p.starts.items) |n| {
                if (n.kind == null) continue;
                for (spans.items[first..]) |s| if (s.end == n.end) continue :next;
                try spans.append(l.a, n);
            }
        }
        for (spans.items) |span| {
            for (span.begin..span.end) |i| {
                var index: usize = 0;
                while (index < l.pos[i].starts.items.len) {
                    const n = l.pos[i].starts.items[index];
                    if (n.end <= span.end and (n.marked or (n.parts.len == 1 and eq(u8, n.pron, "*")))) {
                        l.removeNode(n, index);
                    } else index += 1;
                }
            }
        }
        for (spans.items) |span| {
            for (span.begin..span.end) |i| l.deleteIncomplete(span, i);
            var i = span.end;
            while (i > span.begin) {
                i -= 1;
                l.deleteIncomplete(span, i);
            }
        }
    }

    fn populateIterationMark(l: *Lattice) !void {
        for (l.text.cp, 0..) |c, i| {
            if (i == 0 or c != '々') continue;
            for (l.pos[i].ends.items) |prev| {
                if (prev.begin != i - 1 or prev.parts.len != 1) continue;
                if (eq(u8, prev.pron, "∅") or eq(u8, prev.pron, "*") or std.mem.startsWith(u8, prev.pron, "sil")) continue;
                const node = try l.add(i, i + 1, try l.a.dupe(Part, prev.parts), null);
                node.parts[0].spelling = "々";
                try node.constrain(l.a, prev);
            }
        }
    }

    fn populateUnknownNodes(l: *Lattice) !void {
        const t = l.text;
        var i: usize = 0;
        while (i < l.last) {
            const start = i;
            const end = t.matchUnknown(start) orelse {
                i += 1;
                continue;
            };
            i = end;
            var from = start;
            while (from > 0 and t.cats[from - 1] == 'c') from -= 1;
            const longest = l.pos[from].right;
            if (longest) |known| {
                if (known.end >= end) {
                    i = known.end;
                    continue;
                }
                if (known.end + 2 == end) {
                    if (l.pos[known.end].right) |next| {
                        if (eq(u8, next.surface, "'s")) {
                            i = next.end;
                            continue;
                        }
                    }
                }
            }
            if (hasSemiotic(l.pos[from].starts.items) or hasSemiotic(l.pos[end].ends.items)) continue;
            if (!l.pos[from].valid or !l.pos[end].valid) continue;
            const surface = t.slice(start, end);
            const apostrophe = jp.caseSensitive(t.cp[start]) and std.mem.findScalar(u8, surface[0 .. surface.len - 1], '\'') != null;
            try l.unknown(from, end, longest == null or apostrophe);
        }
    }

    fn populateFallback(l: *Lattice) !void {
        var inserted = true;
        while (inserted) {
            inserted = false;
            var pos: usize = 0;
            while (pos < l.last) {
                const begin = l.skip(pos);
                const has_left = pos == 0 or l.pos[pos].ends.items.len > 0;
                const has_right = l.pos[pos].starts.items.len > 0;
                if (!has_left and has_right) {
                    var from = pos;
                    while (from > 0) {
                        from -= 1;
                        while (from > 0 and l.text.cats[from - 1] == 'c') from -= 1;
                        if (l.skip(from) < pos and l.pos[from].valid and l.pos[pos].valid) {
                            try l.unknown(from, pos, true);
                            inserted = true;
                            break;
                        }
                    }
                } else if (has_left and !has_right) {
                    var end = begin + 1;
                    while (end <= l.last) : (end += 1) {
                        if (l.pos[pos].valid and l.pos[end].valid) {
                            try l.unknown(pos, end, true);
                            inserted = true;
                            break;
                        }
                    }
                }
                pos = begin + 1;
            }
        }
    }

    pub fn populate(l: *Lattice) !void {
        var urls = url.Iterator{ .text = l.text.cp };
        while (urls.next()) |span| {
            for (l.pos[span.begin..span.end]) |*p| p.url = span.kind;
        }
        for (l.pos, 0..) |*p, i| p.valid = l.text.valid(i);
        try l.dictionary();
        try @import("numbers.zig").populateAll(l);
        try l.populateIterationMark();
        try l.populateUnknownNodes();
        try l.populateFallback();
        try l.finishSemiotics();
        try @import("counter.zig").apply(l);
    }

    fn analyzeLattice(l: *Lattice) !void {
        var tokens: std.StringHashMapUnmanaged(usize) = .empty;
        var letter: ?usize = null;
        for (l.text.cats, 0..) |category, at| {
            l.pos[at].preceding_letter = letter;
            if (jp.letter(category)) letter = at;
            const suffix = l.text.slice(at, l.text.cp.len);
            var it = l.model.salient.prefixes(suffix);
            while (it.next()) |match| {
                const token = suffix[0..match.len];
                const entry = try tokens.getOrPut(l.a, token);
                if (!entry.found_existing) {
                    entry.value_ptr.* = l.indicators.items.len;
                    try l.indicators.append(l.a, .{ .indices = .empty, .token = token });
                }
                try l.indicators.items[entry.value_ptr.*].indices.append(l.a, at);
            }
        }
        letter = null;
        var i = l.text.cp.len;
        while (i > 0) {
            i -= 1;
            if (jp.letter(l.text.cats[i])) letter = i;
            l.pos[i].following_letter = letter;
        }
    }

    fn hasSemiotic(nodes: []const *Node) bool {
        for (nodes) |n| if (n.kind != null) return true;
        return false;
    }

    pub fn connected(q: *Node, n: *Node) bool {
        return n.allowed_prev.items.len == 0 or std.mem.findScalar(*Node, n.allowed_prev.items, q) != null;
    }

    pub fn fullyConnectedLeft(l: *const Lattice, n: *const Node) bool {
        return n.allowed_prev.items.len == 0 or n.allowed_prev.items.len == l.pos[n.begin].ends.items.len;
    }

    pub fn predecessors(l: *const Lattice, n: *const Node) []const *Node {
        return if (l.fullyConnectedLeft(n)) l.pos[n.begin].ends.items else n.allowed_prev.items;
    }

    // Subako UnreachableNodes and AmbiguousSpansRange. A cut point has no
    // crossing reachable nodes and no restricted incoming edges. Only spans
    // starting with multiple reachable alternatives get feature vectors.
    fn markAmbiguity(l: *Lattice) void {
        for (l.pos[0..l.last], 0..) |p, i| {
            for (p.starts.items) |n| {
                n.reachable = i == 0 or for (p.ends.items) |q| {
                    if (q.reachable and connected(q, n)) break true;
                } else false;
            }
        }
        var j = l.last;
        while (j > 0) {
            j -= 1;
            for (l.pos[j].starts.items) |n| {
                if (!n.reachable or n.end == l.last) continue;
                n.reachable = for (l.pos[n.end].starts.items) |r| {
                    if (r.reachable and connected(n, r)) break true;
                } else false;
            }
        }
        var frontier: usize = 0;
        var ambiguous = false;
        for (l.pos[0..l.last], 0..) |*p, i| {
            var cut = i == frontier;
            var count: usize = 0;
            for (p.starts.items) |n| {
                if (!n.reachable) continue;
                count += 1;
                frontier = @max(frontier, n.end);
                if (cut) for (p.ends.items) |q| {
                    if (!connected(q, n)) {
                        cut = false;
                        break;
                    }
                };
            }
            if (cut) ambiguous = count > 1;
            p.ambiguous = ambiguous;
        }
    }

    fn populateScore(l: *Lattice) !void {
        l.markAmbiguity();
        for (l.pos) |p| {
            if (p.ambiguous) break;
        } else return;
        try l.analyzeLattice();
        for (l.pos) |p| {
            if (!p.ambiguous) continue;
            for (p.starts.items) |n| n.score = try @import("features.zig").score(l, n);
        }
    }

    // TextLatticeViterbiDecoder::FindBestPredecessor. Add the right node
    // score before comparison so rounded ties select the first predecessor.
    fn findBestPredecessor(l: *const Lattice, n: *Node) void {
        if (n.begin == 0) {
            n.best = n.score;
            return;
        }
        for (l.predecessors(n)) |q| {
            if (q.begin != 0 and q.prev == null) continue;
            const score = q.best + n.score;
            if (n.prev == null or score > n.best) {
                n.prev = q;
                n.best = score;
            }
        }
    }

    pub fn bestPath(l: *Lattice) ![]*Node {
        if (l.last == 0) return &.{};
        try l.populateScore();
        for (l.pos) |p| {
            for (p.ends.items) |n| l.findBestPredecessor(n);
        }
        var last: ?*Node = null;
        for (l.pos[l.last].ends.items) |n| {
            if (last == null or n.best > last.?.best) last = n;
        }
        // Decode returns an empty path when EOS is unreachable.
        if (last == null or !std.math.isFinite(last.?.best)) return &.{};
        var path: std.ArrayList(*Node) = .empty;
        while (last) |n| {
            try path.append(l.a, n);
            last = n.prev;
        }
        std.mem.reverse(*Node, path.items);
        if (l.model.pitch) |*index| try @import("pitch.zig").predict(l, path.items, index);
        return path.items;
    }
};
