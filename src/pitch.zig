// Copyright 2026 Google LLC. Adapted from JapaneseAccentFeatureExtractor,
// JapaneseAccentState and JapaneseAnalyzerWithLinearAccentScorer.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const jp = @import("text.zig");
const lat = @import("lattice.zig");
const Index = @import("binary.zig").Index;
const Node = lat.Node;
const Part = lat.Part;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const eq = std.mem.eql;
const max_moras = 31;
const after = 2 * (max_moras + 1);
const missing = 255;

fn pause(p: Bytes) bool {
    return std.mem.startsWith(u8, p, "sil") or eq(u8, p, "*");
}
fn number(s: Bytes) bool {
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |c| switch (c) {
        '0'...'9', '零', '〇', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十', '百', '千', '万', '億', '兆', '参', '壱', '弐', '拾', '阡', '萬' => {},
        else => return false,
    };
    return s.len > 0;
}
fn questionIndex(path: []*Node, cats: Bytes) usize {
    var q: usize = 0;
    var i = path.len;
    while (i > 0) {
        i -= 1;
        const n = path[i];
        if (n.start + 1 != n.end or !jp.punctuation(cats[n.start])) {
            if (q > 0) return q;
            if (i != 0 and eq(u8, n.surface, "か") and (eq(u8, path[i - 1].surface, "です") or eq(u8, path[i - 1].surface, "ます"))) return i;
            break;
        }
        if (q > 0 or eq(u8, n.surface, "?") or eq(u8, n.surface, "？")) q = i;
    }
    return q;
}
fn spellingOf(n: *Node, p: *Part) Bytes {
    if (p.spelling.len > 0) return p.spelling;
    if (n.parts.len == 1) return n.surface;
    return if (pause(p.pron) or eq(u8, p.pron, "∅")) "" else p.pron;
}
const Unit = struct {
    word: usize,
    part: *Part,
    spelling: Bytes,
    count: usize = 0,
    fn pron(self: Unit) Bytes {
        return if (std.mem.startsWith(u8, self.part.pron, "sil")) "sil" else self.part.pron;
    }
};

const Features = struct {
    a: Allocator,
    list: std.ArrayList(Bytes) = .empty,
    longest: usize = 0,
    fn add(f: *Features, parts: []const Bytes) !void {
        const key = try std.mem.concat(f.a, u8, parts);
        f.longest = @max(f.longest, key.len);
        try f.list.append(f.a, key);
    }
    fn num(f: *Features, x: usize) !Bytes {
        return std.fmt.allocPrint(f.a, "{d}", .{x});
    }
    fn collect(f: *Features, l: *const lat.Lattice, path: []*Node, units: []Unit, k: usize, moras: []const Bytes, q: usize) !void {
        const u = units[k];
        const i = u.word;
        const n = path[i];
        const s = n.surface;
        const p = u.part.pron;
        const m = moras.len;
        const nm = try f.num(m);
        if (q != 0) {
            const explicit = eq(u8, path[q].surface, "?") or eq(u8, path[q].surface, "？");
            const end = q + @as(usize, @intFromBool(!explicit));
            const detail = try std.mem.concat(f.a, u8, &.{ "Q(", path[end - 1].surface, ")" });
            for ([_]Bytes{ "Q", detail }) |feat| {
                if (i < 6) try f.add(&.{ feat, try f.num(i), "_W:", s, "_P:", n.pron });
                // The upstream comparison promotes the signed RHS to size_t.
                if (end >= 6 and i >= end - 6) {
                    const delta = if (i < end) try std.fmt.allocPrint(f.a, "-{d}", .{end - i}) else try f.num(i - end);
                    try f.add(&.{ feat, delta, "_W:", s, "_P:", n.pron });
                }
            }
        }
        if (number(s)) try f.add(&.{"N"});
        if (n.parts.len == 1) {
            if (try @import("counter.zig").category(f.a, l.model.counters, s, p)) |category| {
                try f.add(&.{"C"});
                try f.add(&.{ "C:", category });
            }
        }
        var it = std.unicode.Utf8View.initUnchecked(p).iterator();
        while (it.nextCodepoint()) |c| switch (c) {
            'ゃ', 'ゅ', 'ょ', 'ー', 'ん', 'っ' => {
                try f.add(&.{"SP"});
                break;
            },
            else => {},
        };
        for (u.part.accents) |x| {
            if (x == 0) try f.add(&.{"LA:0"}) else if (x == m) try f.add(&.{"LA:-1"}) else if (m >= 2 and x == m - 1) try f.add(&.{ "LA:-2_", moras[m - 2], moras[m - 1] }) else if (m >= 3 and x == m - 2) try f.add(&.{ "LA:-3_", moras[m - 3], moras[m - 2] });
        }
        for (moras, 0..) |mo, j| try f.add(&.{ "M-", try f.num(m - j), ":", mo });
        if (m > 2) try f.add(&.{ "M-2..-1:", moras[m - 2], moras[m - 1] });
        for (moras, 0..) |mo, j| try f.add(&.{ "NM:", nm, "_M", try f.num(j + 1), ":", mo });
        for (u.part.accents) |x| if (x <= m) {
            try f.add(&.{ "NM:", nm, "_LEX:", try f.num(x) });
        };
        try f.add(&.{ "NM:", nm });
        const wl = if (i > 0) path[i - 1].surface else "";
        const wr = if (i + 1 < path.len) path[i + 1].surface else "";
        try f.add(&.{ "WL1:", wl });
        try f.add(&.{ "W:", s });
        try f.add(&.{ "WR1:", wr });
        const pl = if (k > 0) units[k - 1].pron() else "sil";
        const pll = if (k > 1) units[k - 2].pron() else "sil";
        const pr = if (k + 1 < units.len) units[k + 1].pron() else "sil";
        const prr = if (k + 2 < units.len) units[k + 2].pron() else "sil";
        const sl = if (k > 0) units[k - 1].spelling else "sil";
        // ReverseSubNodesIterator::node() points at the base iterator.
        // SL2 uses that node's fallback spelling and the preceding part's pron.
        const sll = if (k > 1) spellingOf(path[units[k - 1].word], units[k - 2].part) else "sil";
        const sr = if (k + 1 < units.len) units[k + 1].spelling else "sil";
        const srr = if (k + 2 < units.len) units[k + 2].spelling else "sil";
        for (u.part.accents) |x| if (x <= m) {
            const lex = try f.num(x);
            try f.add(&.{ "NM:", nm, "_LEX:", lex, "_PL1:", pl });
            try f.add(&.{ "NM:", nm, "_LEX:", lex, "_PR1:", pr });
        };
        try f.add(&.{ "W:", s, "_P:", p });
        try f.add(&.{ "WR1:", wr, "_PR1:", pr });
        try f.add(&.{ "PL1:", try f.num(pl.len) });
        try f.add(&.{ "PR1NM:", try f.num(pr.len) });
        try f.add(&.{ "PL1:", pl, "_P:", p, "_PR1:", pr });
        if (!eq(u8, pl, "sil") or !eq(u8, pll, "sil")) try f.add(&.{ "PL2:", pll, "_PL1:", pl });
        try f.add(&.{ "PL1:", pl, "_P:", p });
        const left = try std.mem.concat(f.a, u8, &.{ "SL2:", sll, "_PL2:", pll, "_SL1:", sl, "_PL1:", pl, "_" });
        const center = try std.mem.concat(f.a, u8, &.{ "S:", u.spelling, "_P:", p });
        const right = try std.mem.concat(f.a, u8, &.{ "_SR1:", sr, "_PR1:", pr });
        const far = try std.mem.concat(f.a, u8, &.{ "_SR2:", srr, "_PR2:", prr });
        try f.add(&.{ left, center });
        try f.add(&.{ center, right, far });
        try f.add(&.{ left, center, right });
        try f.add(&.{ left, center, right, far });
        try f.add(&.{ "PL1:", pl });
        try f.add(&.{ "PL2:", pll });
        try f.add(&.{ "PR1:", pr, "_PR2:", prr });
        try f.add(&.{ "P:", p, "_PR1:", pr });
        try f.add(&.{ "PR1:", pr });
        try f.add(&.{ "PR2:", prr });
        try f.add(&.{ "P:", p });
        const t = l.text;
        const cats = t.cats;
        const c = cats[n.begin..][0..1];
        try f.add(&.{ "C0:", c });
        try f.add(&.{ "C0:", c, "_NM:", nm });
        try f.add(&.{ "C-1:", cats[n.end - 1 .. n.end], "_NM:", nm });
        try f.add(&.{ "WC:", cats[n.begin..n.end] });
        if (i > 0) {
            const prev = path[i - 1];
            const last = cats[prev.end - 1 .. prev.end];
            const ch = t.slice(prev.end - 1, prev.end);
            try f.add(&.{ "WL1C:", cats[prev.start..prev.end] });
            try f.add(&.{ "L1C-1:", last, "_C0:", c });
            try f.add(&.{ "L1C-1:", last, "_W:", s });
            try f.add(&.{ "L1CH-1:", ch, "_CH0:", t.slice(n.begin, n.begin + 1) });
            try f.add(&.{ "L1CH-1:", ch });
        }
        if (i + 1 < path.len) {
            const next = path[i + 1];
            const r = cats[next.start..][0..1];
            const ch = t.slice(next.start, next.start + 1);
            try f.add(&.{ "WR1C:", cats[next.start..next.end] });
            try f.add(&.{ "CH-1:", t.slice(n.end - 1, n.end), "_R1CH0:", ch });
            try f.add(&.{ "R1CH0:", ch });
            try f.add(&.{ "C0:", c, "_R1C0:", r });
            try f.add(&.{ "W:", s, "_R1C0:", r });
            if (i + 2 < path.len) {
                const rr = cats[path[i + 2].start..][0..1];
                try f.add(&.{ "C0:", c, "_R2C0:", rr });
                try f.add(&.{ "R1C0:", r, "_R2C0:", rr });
                try f.add(&.{ "WR1:", wr, "_R2C0:", rr });
            }
        }
    }
    fn emission(f: Features, index: *const Index, buf: []u8, id: u8, m: usize) f32 {
        const down = id >> 1;
        const prefix = std.fmt.bufPrint(buf, "AL:{s}{s}{d}:", .{ if (id & 1 == 1) "^" else "", if (down == 0) "" else "-", if (down == 0) 0 else m + 1 - down }) catch unreachable;
        var score: f32 = 0;
        for (f.list.items) |key| {
            @memcpy(buf[prefix.len..][0..key.len], key);
            score += index.weight(buf[0 .. prefix.len + key.len]);
        }
        return score;
    }
};
fn edge(index: *const Index, l: Unit, ls: u8, r: Unit, rs: u8) f32 {
    var b: [96]u8 = undefined;
    var score = index.weight(std.fmt.bufPrint(&b, "{d}:{d}", .{ ls, rs }) catch unreachable);
    score += index.weight(std.fmt.bufPrint(&b, "{d}/{d}:{d}/{d}", .{ l.count, ls, r.count, rs }) catch unreachable);
    for (l.part.accents) |a| for (r.part.accents) |z| {
        score += index.weight(std.fmt.bufPrint(&b, "{d}/{d}/{d}:{d}/{d}/{d}", .{ l.count, a, ls, r.count, z, rs }) catch unreachable);
    };
    return score;
}
const PhraseRule = enum {
    any,
    required,
    forbidden,

    fn allows(rule: PhraseRule, label: usize, moras: []const Bytes) bool {
        if ((rule == .required and label & 1 == 0) or (rule == .forbidden and label & 1 != 0)) return false;
        const down = label >> 1;
        if (down == 0) return true;
        const mo = moras[down - 1];
        return !eq(u8, mo, "っ") and !eq(u8, mo, "ー") and !eq(u8, mo, "ん");
    }
};

const PhraseRules = struct {
    prev: Bytes = "sil",
    fn advance(rules: *PhraseRules, p: Bytes) PhraseRule {
        if (eq(u8, p, "∅")) return .forbidden;
        const prev = rules.prev;
        rules.prev = p;
        if (pause(prev)) return .required;
        const first = jp.first(p);
        const yoon = first == 'ー' or (first < 'ァ' and jp.small(first));
        if (prev.len != 0 and yoon and !std.mem.endsWith(u8, prev, "ん")) return .forbidden;
        return .any;
    }
};

const State = struct {
    id: u8,
    score: f32,
    prev: ?*const State,
    part: *Part,
    fn allows(from: State, to: u8) bool {
        return to & 1 != 0 or (from.id >= 2) == (to == after);
    }
};
pub fn predict(l: *const lat.Lattice, path: []*Node, index: *const Index) !void {
    const a = l.a;
    var list: std.ArrayList(Unit) = .empty;
    for (path, 0..) |n, i| for (n.parts) |*p| {
        const spelling = spellingOf(n, p);
        try list.append(a, .{ .word = i, .part = p, .spelling = spelling });
    };
    const units = list.items;
    const q = questionIndex(path, l.text.cats);
    var prev: []State = &.{};
    var prev_k: usize = 0;
    var rules = PhraseRules{};
    var winner: ?*State = null;
    for (units, 0..) |*unit, k| {
        const p = unit.part.pron;
        const rule = rules.advance(p);
        var it = jp.Moras{ .rest = p };
        var moras: [max_moras]Bytes = undefined;
        while (it.next()) |mo| {
            if (unit.count < moras.len) moras[unit.count] = mo;
            unit.count += 1;
        }
        const m = unit.count;
        if (pause(p) or eq(u8, p, "∅") or p.len > 3 * max_moras or m == 0) continue;
        var f = Features{ .a = a };
        try f.collect(l, path, units, k, moras[0..m], q);
        const key = try a.alloc(u8, f.longest + 16);
        const column = try a.alloc(State, 2 * (m + 1) + 1);
        var count: usize = 0;
        const threshold = if (winner) |w| w.score - 20 else -std.math.inf(f32);
        winner = null;
        for (0..2 * (m + 1)) |label| {
            if (!rule.allows(label, moras[0..m])) continue;
            // Prefer a phrase start in the initial column, falling back to
            // continuations only if phrase starts are forbidden.
            if (prev.len == 0 and rule != .forbidden and label & 1 == 0) continue;
            const em = f.emission(index, key, @intCast(label), m);
            for (0..if (label == 0 and prev.len > 0) @as(usize, 2) else 1) |choice| {
                const id: u8 = if (choice == 1) after else @intCast(label);
                var best = State{ .id = id, .score = if (prev.len == 0) em else -std.math.inf(f32), .prev = null, .part = unit.part };
                for (prev) |*from| {
                    if (from.score < threshold or !from.allows(id)) continue;
                    const trans = if (k == prev_k + 1) edge(index, units[prev_k], from.id, unit.*, id) else edge(index, units[prev_k], from.id, units[prev_k + 1], missing) + edge(index, units[k - 1], missing, unit.*, id);
                    const candidate = from.score + trans + em;
                    if (candidate > best.score) {
                        best.score = candidate;
                        best.prev = from;
                    }
                }
                if (prev.len != 0 and best.prev == null) continue;
                column[count] = best;
                if (winner == null or best.score > winner.?.score) winner = &column[count];
                count += 1;
            }
        }
        if (count == 0) return error.NoPath;
        prev = column[0..count];
        prev_k = k;
    }
    var cur: ?*const State = winner;
    while (cur) |state| : (cur = state.prev) {
        state.part.accent = .{ .phrase_start = state.id & 1 != 0, .downstep = if (state.id == after) 0 else state.id >> 1 };
    }
}
