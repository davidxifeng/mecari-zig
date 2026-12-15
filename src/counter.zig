// Copyright 2026 Google LLC. Adapted from SuffixWordVerbalizer.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const bin = @import("binary.zig");
const jp = @import("text.zig");
const Bytes = []const u8;
const eq = std.mem.eql;
const starts = std.mem.startsWith;
const lat = @import("lattice.zig");
const numbers = @import("numbers.zig");

fn general(s: Bytes, r: Bytes) u8 {
    if ((eq(u8, s, "F") or eq(u8, s, "階")) and eq(u8, r, "かい")) return 12;
    if ((starts(u8, s, "キロ") or starts(u8, s, "K") or starts(u8, s, "k")) and starts(u8, r, "きろ")) return 11;
    // GetGeneralCounterCategory matches UTF-8 bytes, including the second
    // byte of the first hiragana and the next three-byte kana.
    if (r.len < 3 or r[0] != 0xe3 or (r[1] != 0x81 and r[1] != 0x82)) return 0;
    const x81 = r[1] == 0x81;
    const u = r[2];
    const next = r[3..@min(r.len, 6)];
    if ((x81 and ((u >= 0x82 and u <= 0xa2 and u % 2 == 0 and u != 0x98) or
        (u >= 0xb0 and u <= 0xbc and u % 3 == 2) or
        u == 0xa5 or u == 0xa7 or u == 0xa9 or u == 0xbe or u == 0xbf)) or
        (!x81 and (u <= 0x82 or (u >= 0x89 and u <= 0x8d)))) return 1;
    if (u == 0x98) return if (eq(u8, next, "ゃ") or eq(u8, next, "ゅ") or eq(u8, next, "ょ")) 2 else 4;
    if (x81 and u >= 0xaa and u <= 0xae) {
        if ((starts(u8, s, "ナノ") or starts(u8, s, "n")) and starts(u8, r, "なの")) return 0;
        return 3;
    }
    const ka = x81 and u >= 0x8b and u <= 0x93 and u % 2 == 1;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    const first = it.nextCodepoint() orelse return 0;
    if (jp.hasLatinScript(first) or first == '%' or
        (jp.hasKatakanaScript(first) and (if (it.nextCodepoint()) |cp| jp.hasKatakanaScript(cp) else true)))
    {
        if (ka) return 5;
        if (x81 and u >= 0xb0 and u <= 0xbd and u % 3 != 1) return 6;
    }
    if (ka) return 7;
    if (x81 and ((u >= 0x95 and u <= 0xa1 and u % 2 == 1) or u == 0xa4 or u == 0xa6 or u == 0xa8)) return 8;
    if (x81 and u >= 0xaf and u <= 0xbb and u % 3 == 1 and !eq(u8, next, "ー")) {
        it.i = 0;
        while (it.nextCodepoint()) |cp| if (jp.hasHanScript(cp)) return 9;
    }
    if (eq(u8, s, "羽") and eq(u8, r, "わ")) return 10;
    return 0;
}
/// Category feature consumed by the pitch model.
pub fn category(a: std.mem.Allocator, data: bin.Table, s: Bytes, r: Bytes) !?Bytes {
    const rules = try data.child(1);
    if (try rules.find(0, s) != null) return s;
    const entry = try (try data.child(0)).find(0, try std.ascii.allocLowerString(a, s)) orelse return null;
    const word = try entry.find(1, r) orelse return null;
    if (try word.field(1) != null) return try word.bytes(1);
    const names = [_]Bytes{
        "NONE",       "DEFAULT_1", "DEFAULT_2", "DEFAULT_3", "DEFAULT_4",
        "DEFAULT_5",  "DEFAULT_6", "DEFAULT_7", "DEFAULT_8", "DEFAULT_9",
        "DEFAULT_10", "KILO",      "KAI_FLOOR",
    };
    return names[general(s, r)];
}

const Table = bin.Table;
const Change = struct { num: Bytes, suffix: Bytes };

fn exception(rule: Table, text: Bytes, cps: []const u21, before: Bytes) !?Table {
    for (0..try rule.lenOf(0)) |i| {
        if (eq(u8, try rule.stringAt(0, i), before)) return null;
    }
    // SuffixWordVerbalizerRules recognizes five exact two-digit spellings.
    // For a single digit it strips at most one leading ASCII zero.
    var number = text;
    const value: ?u8 = blk: {
        inline for (.{ .{ "10", "十", 10 }, .{ "14", "十四", 14 }, .{ "17", "十七", 17 }, .{ "24", "二十四", 24 }, .{ "27", "二十七", 27 } }) |item| {
            if (eq(u8, text, item[0]) or eq(u8, text, item[1])) break :blk item[2];
        }
        if (text.len > 1 and text[0] == '0') number = text[1..];
        break :blk if (cps.len == 1 or (cps.len == 2 and cps[0] == '0')) numbers.digitValue(cps[cps.len - 1]) else null;
    };
    for (0..try rule.lenOf(1)) |i| {
        const entry = try rule.element(1, i);
        if (try entry.field(0) != null and !eq(u8, try entry.bytes(0), before)) continue;
        if (value) |v| if (std.mem.findScalar(u8, try entry.bytes(1), v) != null) return try entry.child(2);
    }
    const digit = numbers.digitValue(cps[cps.len - 1]);
    if (digit) |d| for (0..try rule.lenOf(2)) |i| {
        const entry = try rule.element(2, i);
        if (std.mem.findScalar(u8, try entry.bytes(0), d) != null) return try entry.child(1);
    };
    for (0..try rule.lenOf(3)) |i| {
        const entry = try rule.element(3, i);
        for (0..try entry.lenOf(0)) |j| if (eq(u8, try entry.stringAt(0, j), number)) return try entry.child(1);
    }
    if (try rule.field(4) != null) return try (try rule.child(4)).child(0);
    return null;
}
fn rewrite(a: std.mem.Allocator, s: Bytes, mode: u8) !Bytes {
    const c = jp.first(s);
    const h = c >= 'は' and c <= 'ほ' and c % 3 == 0;
    const voiced = (c >= 'か' and c <= 'ち' and c % 2 == 1) or (c >= 'つ' and c <= 'と' and c % 2 == 0);
    const replacement: u21 = if (c == 'わ') @as(u21, 'は') + mode else if (h or (mode == 1 and voiced)) c + mode else return s;
    const copy = try a.dupe(u8, s);
    _ = try std.unicode.utf8Encode(replacement, copy);
    return copy;
}
fn ruleMatch(l: *lat.Lattice, rule: Table, field: usize, change: Change, frac: usize) !Change {
    const Ending = struct { val: u8, pron: Bytes };
    // IDs are NumPronSuffix values in the counter rule table.
    const endings = [_]Ending{
        .{ .val = 1, .pron = "いち" },
        .{ .val = 3, .pron = "さん" },
        .{ .val = 4, .pron = "よん" },
        .{ .val = 6, .pron = "ろく" },
        .{ .val = 7, .pron = "なな" },
        .{ .val = 8, .pron = "はち" },
        .{ .val = 9, .pron = "きゅー" },
        .{ .val = 9, .pron = "きゅう" },
        .{ .val = 10, .pron = "じゅー" },
        .{ .val = 10, .pron = "じゅう" },
        .{ .val = 90, .pron = "ぜろ" },
        .{ .val = 91, .pron = "なに" },
        .{ .val = 92, .pron = "なん" },
        .{ .val = 100, .pron = "ひゃく" },
        .{ .val = 100, .pron = "びゃく" },
        .{ .val = 100, .pron = "ぴゃく" },
        .{ .val = 101, .pron = "せん" },
        .{ .val = 102, .pron = "まん" },
    };
    var out = change;
    for (0..try rule.lenOf(field)) |j| {
        const m = try rule.element(field, j);
        const value = try m.number(u8, 0);
        for (endings) |e| {
            if (e.val != value or !std.mem.endsWith(u8, change.num, e.pron)) continue;
            const limit = try m.number(u8, 5);
            if (limit > 0 and frac >= limit) return change;
            const mode = try m.number(u8, 3);
            if (mode == 1 or mode == 2) out.suffix = try rewrite(l.a, change.suffix, mode) else if (try m.field(4) != null) out.suffix = try m.bytes(4);
            if (try m.field(2) != null) {
                out.num = try std.mem.concat(l.a, u8, &.{ change.num[0 .. change.num.len - e.pron.len], try m.bytes(2) });
            } else if (try m.number(u8, 1) != 0) {
                switch (value) {
                    1, 4, 6, 8, 10, 100 => out.num = try std.mem.concat(l.a, u8, &.{ change.num[0 .. change.num.len - 3], "っ" }),
                    else => {},
                }
            }
            return out;
        }
    }
    return out;
}
fn changeFor(l: *lat.Lattice, num: *lat.Node, suf: *lat.Node) !?Change {
    const s = suf.surface;
    const data = l.model.counters;
    const entry = try (try data.child(0)).find(0, try std.ascii.allocLowerString(l.a, s)) orelse return null;
    const word = try entry.find(1, suf.pron) orelse return null;
    const rules = try data.child(1);
    var change = Change{ .num = num.parts[num.parts.len - 1].pron, .suffix = suf.pron };
    const item = try rules.find(0, s) orelse try rules.find(0, try std.mem.concat(l.a, u8, &.{ s, "\t", suf.pron }));
    if (item) |match| {
        const rule = try rules.element(1, try match.number(u32, 1));
        const before = l.text.slice(num.begin -| 1, num.begin);
        if (try exception(rule, num.surface, l.text.cp[num.start..num.end], before)) |repl| {
            if (try repl.number(u8, 2) != 0) return null;
            if (try repl.field(0) != null) change.num = try repl.bytes(0);
            if (try repl.field(1) != null) change.suffix = try repl.bytes(1);
            return change;
        }
    }
    const frac = try decimalFractionDigits(l, num);
    if (try word.field(2) != null) change.suffix = try word.bytes(2);
    if (try word.field(1) != null) {
        if (try rules.find(2, try word.bytes(1))) |match| {
            const rule = try rules.element(3, try match.number(u32, 1));
            return try ruleMatch(l, rule, 0, change, frac);
        }
    }
    const cat = general(s, change.suffix);
    for (0..try rules.lenOf(4)) |j| {
        const rule = try rules.element(4, j);
        if (try rule.number(u8, 0) == cat) return try ruleMatch(l, rule, 1, change, frac);
    }
    return change;
}
fn decimalFractionDigits(l: *lat.Lattice, num: *lat.Node) !usize {
    if (!eq(u8, num.kind, "DECIMAL")) return 0;
    const end = @min(l.last, num.end + 1);
    const spans = try @import("numeric_spans.zig").findNumericSpans(l.a, l.text.cp[num.begin..end], l.model.output != .tenji);
    for (spans) |span| {
        if (span.quantity != null and span.end <= num.end - num.begin) return span.digits.len;
    }
    return error.InvalidDecimal;
}

fn findExisting(l: *lat.Lattice, src: *lat.Node, ending: Bytes) ?*lat.Node {
    const last = src.parts.len - 1;
    outer: for (l.pos[src.begin].starts.items) |n| {
        if (n.end != src.end or n.parts.len != src.parts.len or !l.fullyConnectedLeft(n) or !eq(u8, n.parts[last].pron, ending)) continue;
        for (n.parts[0..last], src.parts[0..last]) |p, q| if (!eq(u8, p.pron, q.pron)) continue :outer;
        return n;
    }
    return null;
}

fn tenjiNumber(n: *const lat.Node) bool {
    if (n.parts.len != 1 or n.end - n.start != 1) return false;
    const cp = jp.first(n.surface);
    switch (cp) {
        '十' => return eq(u8, n.pron, "じゅー") or eq(u8, n.pron, "じゅっ"),
        '百' => return n.pron.len == 9 and (jp.first(n.pron) == 'ひ' or jp.first(n.pron) == 'び' or jp.first(n.pron) == 'ぴ') and (eq(u8, n.pron[3..], "ゃく") or eq(u8, n.pron[3..], "ゃっ")),
        '千' => return eq(u8, n.pron, "せん") or eq(u8, n.pron, "ぜん"),
        '万' => return eq(u8, n.pron, "まん"),
        else => {},
    }
    const d = numbers.digitValue(cp) orelse return false;
    return eq(u8, n.pron, ([_]Bytes{ "ぜろ", "いち", "に", "さん", "よん", "ご", "ろく", "なな", "はち", "きゅー" })[d]);
}
fn isNumberNode(n: *const lat.Node, tenji: bool) bool {
    return eq(u8, n.kind, "INTEGER") or eq(u8, n.kind, "DECIMAL") or eq(u8, n.kind, "FRACTION") or
        (eq(u8, n.surface, "何") and n.parts.len == 1 and (eq(u8, n.pron, "なに") or eq(u8, n.pron, "なん"))) or
        std.mem.find(u8, n.surface, "数") != null or std.mem.find(u8, n.surface, "いく") != null or
        (tenji and tenjiNumber(n));
}

const Node = lat.Node;
const Match = struct {
    num: *Node,
    suf: *Node,
    change: Change,
    existing_num: ?*Node,
    existing_suf: ?*Node,
};

fn findAllSandhiAtBoundary(l: *lat.Lattice, at: usize, matches: *std.ArrayList(Match)) !void {
    matches.clearRetainingCapacity();
    for (l.pos[at].ends.items) |num| {
        if (!isNumberNode(num, l.model.output == .tenji)) continue;
        for (l.pos[at].starts.items) |suf| {
            if (suf.kind.len != 0 or suf.parts.len != 1 or !l.fullyConnectedLeft(suf)) continue;
            const change = try changeFor(l, num, suf) orelse continue;
            const num_changed = !eq(u8, change.num, num.parts[num.parts.len - 1].pron);
            const suf_changed = !eq(u8, change.suffix, suf.pron);
            if (!num_changed and !suf_changed) continue;
            const left = if (num_changed) findExisting(l, num, change.num) else num;
            const right = if (suf_changed) findExisting(l, suf, change.suffix) else suf;
            if (num_changed) {
                if (left) |n| n.sandhi = .num;
            }
            if (suf_changed) {
                if (right) |n| n.sandhi = .suffix;
            }
            try matches.append(l.a, .{ .num = num, .suf = suf, .change = change, .existing_num = left, .existing_suf = right });
        }
    }
}

// FullPron joins all but the final subnode with spaces, then appends the
// replacement directly. The resulting key is shared across spans at a boundary.
fn fullPron(a: std.mem.Allocator, n: *Node, ending: Bytes) !Bytes {
    if (n.parts.len == 1) return ending;
    const last = n.parts[n.parts.len - 1].pron;
    return std.mem.concat(a, u8, &.{ n.spaced[0 .. n.spaced.len - last.len - 1], ending });
}

const Clones = std.StringHashMapUnmanaged(*Node);
fn clone(l: *lat.Lattice, clones: *Clones, key: Bytes, src: *Node, ending: Bytes, suffix: bool) !*Node {
    const entry = try clones.getOrPut(l.a, key);
    if (entry.found_existing) return entry.value_ptr.*;
    const parts = try l.a.dupe(lat.Part, src.parts);
    if (suffix) parts[0] = .{ .pron = ending } else parts[parts.len - 1].pron = ending;
    const n = try l.add(src.begin, src.end, parts, "");
    n.kind = src.kind;
    n.sandhi = if (suffix) .suffix else .num;
    entry.value_ptr.* = n;
    return n;
}

fn applySandhiAtBoundary(l: *lat.Lattice, at: usize, matches: []const Match) !void {
    const pos = &l.pos[at];
    const left_count = pos.ends.items.len;
    const right_count = pos.starts.items.len;
    var nums: Clones = .empty;
    var suffixes: Clones = .empty;
    var pairs: std.StringHashMapUnmanaged(void) = .empty;
    for (matches) |m| {
        if (m.num.kind.len != 0) {
            if (m.existing_num) |n| n.kind = m.num.kind;
        }
        const left = try fullPron(l.a, m.num, m.change.num);
        const right = try fullPron(l.a, m.suf, m.change.suffix);
        const key = try std.mem.concat(l.a, u8, &.{ left, "\x00", right });
        if ((try pairs.getOrPut(l.a, key)).found_existing) continue;
        const num = m.existing_num orelse try clone(l, &nums, left, m.num, m.change.num, false);
        const suf = m.existing_suf orelse try clone(l, &suffixes, right, m.suf, m.change.suffix, true);
        try suf.constrain(l.a, num);
    }
    for (pos.starts.items[0..right_count]) |r| {
        for (pos.ends.items[0..left_count]) |left| try r.constrain(l.a, left);
        if (l.fullyConnectedLeft(r)) r.allowed_prev.clearRetainingCapacity();
    }
}

pub fn apply(l: *lat.Lattice) !void {
    var matches: std.ArrayList(Match) = .empty;
    var at: usize = 1;
    while (at < l.last) : (at += 1) {
        try findAllSandhiAtBoundary(l, at, &matches);
        if (matches.items.len != 0) try applySandhiAtBoundary(l, at, matches.items);
    }
}
