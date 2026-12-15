// Copyright 2026 Google LLC. Adapted from JapaneseLatticePopulator.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const jp = @import("text.zig");
const Icu = @import("icu.zig");
const Model = @import("root.zig").Model;
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const eq = std.mem.eql;
pub const Accent = struct {
    phrase_start: bool,
    /// One-based mora index within this part. Zero indicates no local downstep.
    downstep: u8,
};
pub const Part = struct {
    accent: ?Accent = null,
    pron: Bytes,
    spelling: Bytes = "",
    accents: Bytes = "",
};
pub const Node = struct {
    begin: usize,
    start: usize,
    end: usize,
    surface: Bytes,
    pron: Bytes,
    spaced: Bytes,
    parts: []Part,
    kind: Bytes = "",
    sandhi: enum { none, num, suffix } = .none,
    foreign_type: Bytes = "",
    inserted: bool = false,
    allowed_prev: std.ArrayList(*Node) = .empty,
    left: ?*Node = null,
    prev: ?*Node = null,
    best: f32 = -std.math.inf(f32),

    pub fn identity(n: *const Node) Bytes {
        return if (n.parts.len != 1 and n.kind.len != 0) n.kind else n.surface;
    }
};
const Position = struct {
    starts: std.ArrayList(*Node) = .empty,
    ends: std.ArrayList(*Node) = .empty,
    right: ?*Node = null,
    left: ?*Node = null,
    url: Bytes = "",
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
    indicators: std.ArrayList(struct { at: usize, token: Bytes }) = .empty,

    scratch: std.ArrayList(u8) = .empty,

    pub fn init(a: Allocator, model: *const Model, raw: Bytes, icu: *?Icu) !Lattice {
        const text = try jp.Text.init(a, raw);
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
    pub fn add(l: *Lattice, i: usize, end: usize, parts: []Part, kind: Bytes) !*Node {
        const a = l.a;
        const start = l.skip(i);
        const node = try a.create(Node);
        var pron = parts[0].pron;
        var spaced = pron;
        if (parts.len > 1) {
            const sounds = try a.alloc(Bytes, parts.len);
            for (parts, sounds) |part, *dst| dst.* = part.pron;
            pron = try std.mem.concat(a, u8, sounds);
            spaced = try std.mem.join(a, " ", sounds);
        }
        if (kind.len > 0) {
            for (l.pos[i].starts.items) |prev| {
                if (prev.end == end and prev.kind.len == 0 and eq(u8, prev.pron, pron)) {
                    prev.kind = kind;
                    prev.parts = parts;
                    prev.spaced = spaced;
                    return prev;
                }
            }
        }
        node.* = .{ .begin = i, .start = start, .end = end, .surface = l.text.slice(start, end), .pron = pron, .parts = parts, .spaced = spaced, .kind = kind };
        try l.pos[i].starts.append(a, node);
        try l.pos[end].ends.append(a, node);
        if (l.pos[i].right == null or l.pos[i].right.?.end < end) l.pos[i].right = node;
        if (l.pos[end].left == null or l.pos[end].left.?.begin > i) l.pos[end].left = node;
        return node;
    }
    pub fn single(l: *Lattice, i: usize, end: usize, pron: Bytes, kind: Bytes) !*Node {
        const parts = try l.a.alloc(Part, 1);
        parts[0] = .{ .pron = pron };
        return l.add(i, end, parts, kind);
    }
    fn insert(l: *Lattice, i: usize, end: usize, id: u32) !void {
        var buf: [4096]u8 = undefined;
        const data = try l.model.lookup(id, &buf);
        var entries = std.mem.splitScalar(u8, data, 1);
        while (entries.next()) |entry| {
            if (entry.len == 0) {
                _ = try l.single(i, end, "*", "");
                continue;
            }
            const parts = try l.a.alloc(Part, 1 + std.mem.countScalar(u8, entry, 2));
            var it = std.mem.splitScalar(u8, entry, 2);
            for (parts) |*p| p.* = try decode(l.a, it.next().?);
            _ = try l.add(i, end, parts, "");
        }
    }
    fn dictionary(l: *Lattice) !void {
        const t = l.text;
        var i: usize = 0;
        while (i < l.last) {
            const start = l.skip(i);
            if (t.valid(i)) {
                var matches = l.model.words.prefixes(t.slice(start, l.last));
                var end = start;
                while (matches.next()) |m| {
                    while (end < l.last and t.offsets[end] - t.offsets[start] < m.len) end += 1;
                    if (t.valid(end) and t.offsets[end] - t.offsets[start] == m.len) try l.insert(i, end, m.id);
                }
            }
            i = start + 1;
        }
    }
    fn unknown(l: *Lattice, i: usize, end: usize, allow: bool) !void {
        const start = l.skip(i);
        const t = l.text;
        const s = t.slice(start, end);
        if (t.cats[start] == 'A') {
            const lower = try std.ascii.allocLowerString(l.a, s);
            if (!eq(u8, lower, s)) {
                var matches = l.model.words.prefixes(lower);
                while (matches.next()) |m| if (m.len == s.len) return l.insert(i, end, m.id);
            }
        }
        if (!allow) return;
        var is_kana = true;
        for (t.cp[start..end]) |c| if (!jp.kana(c)) {
            is_kana = false;
            break;
        };
        if (is_kana) {
            const bytes = try l.a.alloc(u8, s.len);
            var len: usize = 0;
            for (t.cp[start..end]) |c| len += try std.unicode.utf8Encode(switch (c) {
                'ヵ', 'ヶ', 'ゕ' => 'か',
                'ゖ' => 'け',
                else => jp.hira(c),
            }, bytes[len..]);
            _ = try l.single(i, end, bytes[0..len], "");
            return;
        }
        if (try @import("foreign.zig").populate(l, i, start, end)) return;
        _ = try l.single(i, end, "*", "");
    }
    pub fn populate(l: *Lattice) !void {
        @import("foreign.zig").markUrls(l);
        try l.dictionary();
        try @import("numbers.zig").populateAll(l);
        if (std.mem.findScalar(u8, l.text.cats, 'S') != null or std.mem.findScalar(u8, l.text.cats, 'C') != null) {
            for (0..l.last) |at| {
                const suffix = l.text.slice(at, l.last);
                var it = l.model.salient.prefixes(suffix);
                while (it.next()) |match| try l.indicators.append(l.a, .{ .at = at, .token = suffix[0..match.len] });
            }
        }
        const t = l.text;
        var i: usize = 0;
        while (i < l.last) {
            const start = l.skip(i);
            const c = t.cp[start];
            if (c == '々' and start == i and i > 0) {
                for (l.pos[i].ends.items) |p| {
                    if (p.begin != i - 1 or p.parts.len != 1 or jp.first(p.pron) < 'ぁ') continue;
                    const n = try l.add(i, i + 1, try l.a.dupe(Part, p.parts), "");
                    n.parts[0].spelling = "々";
                    n.left = p;
                }
            }
            var end = start + 1;
            if (c >= 'ァ' and c <= 'ヺ' and !jp.small(c)) {
                while (end < l.last and t.cp[end] >= 0x30a0 and t.cp[end] <= 0x30ff and t.cp[end] != '・') end += 1;
            } else if (t.cats[start] == 'A') {
                // Apostrophes between Latin letters belong to the unknown word.
                while (end < l.last) {
                    const k = if (t.cp[end] == '\'') end + 1 else end;
                    if (k >= l.last or t.cats[k] != 'A') break;
                    if (jp.lowerUpper(t.cp[end - 1], t.cp[k])) break;
                    end = k + 1;
                }
            } else if (t.cats[start] == 'O' or t.cats[start] == 'M' or t.cats[start] == 'E' or t.cats[start] == 'I' or t.cats[start] == 'H') {
                end = t.scriptEnd(start);
            } else if (jp.digit(c) or !t.valid(end)) {
                while (end < l.last and !t.valid(end)) end += 1;
            } else {
                i = end;
                continue;
            }
            if (l.pos[i].right) |known| if (known.end >= end) {
                i = known.end;
                continue;
            };
            if (t.valid(i) and t.valid(end)) try l.unknown(i, end, l.pos[i].right == null or (t.cats[start] == 'A' and std.mem.findScalar(u8, t.slice(start, end), '\'') != null));
            i = end;
        }
        // Complete gaps in both directions, including disconnected dictionary matches.
        var changed = true;
        while (changed) {
            changed = false;
            i = 0;
            while (i < l.last) : (i = l.skip(i) + 1) {
                const left = i == 0 or l.pos[i].left != null;
                const right = l.pos[i].right != null;
                if (left and !right) {
                    var end = l.skip(i) + 1;
                    while (end < l.last and !t.valid(end)) end += 1;
                    try l.unknown(i, end, true);
                    changed = true;
                } else if (!left and right) {
                    var j = i - 1;
                    while (j > 0 and (!t.valid(j) or t.cats[j - 1] == 'c')) j -= 1;
                    try l.unknown(j, i, true);
                    changed = true;
                }
            }
        }
        try @import("counter.zig").apply(l);
    }

    pub fn bestPath(l: *Lattice) ![]*Node {
        if (l.last == 0) return &.{};
        // The plain-text API skips the extra gemination restrictions used
        // by the upstream annotation populator.
        const score = @import("features.zig").score;
        for (l.pos[0..l.last], 0..) |p, i| {
            for (p.starts.items) |n| {
                var best: f32 = if (i == 0) 0 else -std.math.inf(f32);
                for (p.ends.items) |q| {
                    if (n.left != null and n.left != q) continue;
                    if (((q.inserted and q.sandhi == .num) or (n.inserted and n.sandhi == .suffix)) and std.mem.findScalar(*Node, n.allowed_prev.items, q) == null) continue;
                    if (q.best > best) {
                        best = q.best;
                        n.prev = q;
                    }
                }
                n.best = best + try score(l, n);
            }
        }
        var last: ?*Node = null;
        for (l.pos[l.last].ends.items) |n| {
            if (last == null or n.best > last.?.best) last = n;
        }
        if (last == null or !std.math.isFinite(last.?.best)) return error.NoPath;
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
