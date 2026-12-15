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
    const c = jp.first(r);
    const foreign = jp.category(jp.first(s)) == 'A' or eq(u8, s, "%") or (jp.category(jp.first(s)) == 'G' and (s.len == 3 or jp.category(jp.first(s[3..])) == 'G'));
    return switch (c) {
        'あ', 'い', 'う', 'え', 'お', 'が', 'ぎ', 'ぐ', 'げ', 'ご', 'ざ', 'ず', 'ぜ', 'ぞ', 'だ', 'ぢ', 'づ', 'で', 'ど', 'ま'...'も', 'ら'...'ろ' => 1,
        'じ' => switch (jp.first(r[3..])) {
            'ゃ', 'ゅ', 'ょ' => 2,
            else => 4,
        },
        'な'...'の' => if ((starts(u8, s, "ナノ") or starts(u8, s, "n")) and starts(u8, r, "なの")) 0 else 3,
        'ば', 'び', 'ぶ', 'べ', 'ぼ' => 1,
        'ぱ', 'ぴ', 'ぷ', 'ぺ', 'ぽ' => if (foreign) 6 else 0,
        'か', 'き', 'く', 'け', 'こ' => if (foreign) 5 else 7,
        'さ', 'し', 'す', 'せ', 'そ', 'た', 'ち' => 8,
        'は', 'ひ', 'ふ', 'へ', 'ほ' => blk: {
            if (jp.first(r[3..]) == 'ー') break :blk 0;
            var it = (std.unicode.Utf8View.init(s) catch return 0).iterator();
            while (it.nextCodepoint()) |cp| if (jp.category(cp) == 'C') break :blk 9;
            break :blk 0;
        },
        'つ', 'て', 'と' => 8,
        'わ' => if (eq(u8, s, "羽") and eq(u8, r, "わ")) 10 else 0,
        else => 0,
    };
}
/// Category feature consumed by the pitch model.
pub fn category(data: bin.Table, s: Bytes, r: Bytes) !?Bytes {
    const rules = try data.child(1);
    if (try rules.find(0, s) != null) return s;
    var key: [256]u8 = undefined;
    if (s.len > key.len) return null;
    const entry = try (try data.child(0)).find(0, std.ascii.lowerString(&key, s)) orelse return null;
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
    var value: ?u8 = std.fmt.parseInt(u8, text, 10) catch if (text.len == 3 and !std.ascii.isDigit(text[0])) numbers.digitValue(jp.first(text)) else null;
    if (numbers.mixedValue(cps)) |m| {
        if (m.len == cps.len) value = std.math.cast(u8, m.value);
    }
    if (value) |v| if (v > 9 and v != 10 and v != 14 and v != 17 and v != 24 and v != 27) {
        value = null;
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
        for (0..try entry.lenOf(0)) |j| if (eq(u8, try entry.stringAt(0, j), text)) return try entry.child(1);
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
    for (endings) |e| {
        if (!std.mem.endsWith(u8, change.num, e.pron)) continue;
        for (0..try rule.lenOf(field)) |j| {
            const m = try rule.element(field, j);
            if (try m.number(u8, 0) != e.val) continue;
            const limit = try m.number(u8, 5);
            if (limit > 0 and frac >= limit) return change;
            const mode = try m.number(u8, 3);
            if (mode == 1 or mode == 2) out.suffix = try rewrite(l.a, change.suffix, mode) else if (try m.field(4) != null) out.suffix = try m.bytes(4);
            if (try m.field(2) != null) {
                out.num = try std.mem.concat(l.a, u8, &.{ change.num[0 .. change.num.len - e.pron.len], try m.bytes(2) });
            } else if (try m.number(u8, 1) != 0) out.num = try std.mem.concat(l.a, u8, &.{ change.num[0 .. change.num.len - 3], "っ" });
            return out;
        }
    }
    return out;
}
fn changeFor(l: *lat.Lattice, num: *lat.Node, suf: *lat.Node) !?Change {
    const s = suf.surface;
    var buf: [256]u8 = undefined;
    if (s.len > buf.len) return null;
    const data = l.model.counters;
    const entry = try (try data.child(0)).find(0, std.ascii.lowerString(&buf, s)) orelse return null;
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
    const frac = if (std.mem.findScalar(u8, num.surface, '.')) |pos| num.surface.len - pos - 1 else 0;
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
// Existing dictionary readings remain freely connected. A cloned reading
// may connect only to the partner that licensed the change.
fn changedNode(l: *lat.Lattice, src: *lat.Node, ending: Bytes) !*lat.Node {
    const last = src.parts.len - 1;
    outer: for (l.pos[src.begin].starts.items) |n| {
        if (n.end != src.end or n.parts.len != src.parts.len or n.left != null or !eq(u8, n.parts[last].pron, ending)) continue;
        for (n.parts[0..last], src.parts[0..last]) |p, q| if (!eq(u8, p.pron, q.pron)) continue :outer;
        if (src.kind.len != 0) n.kind = src.kind;
        return n;
    }
    const parts = try l.a.dupe(lat.Part, src.parts);
    parts[last].pron = ending;
    const result = try l.add(src.begin, src.end, parts, src.kind);
    result.inserted = true;
    return result;
}
fn tenjiNumber(n: *const lat.Node) bool {
    if (n.parts.len != 1 or n.end - n.start != 1) return false;
    const cp = jp.first(n.surface);
    switch (cp) {
        '十' => return eq(u8, n.pron, "じゅー") or eq(u8, n.pron, "じゅっ"),
        '百' => return std.mem.endsWith(u8, n.pron, "ゃく") or std.mem.endsWith(u8, n.pron, "ゃっ"),
        '千' => return eq(u8, n.pron, "せん") or eq(u8, n.pron, "ぜん"),
        '万' => return eq(u8, n.pron, "まん"),
        else => {},
    }
    const d = numbers.digitValue(cp) orelse return false;
    return eq(u8, n.pron, ([_]Bytes{ "ぜろ", "いち", "に", "さん", "よん", "ご", "ろく", "なな", "はち", "きゅー" })[d]);
}
pub fn apply(l: *lat.Lattice) !void {
    for (l.pos[0..l.last]) |*pos| {
        const left = pos.ends.items.len;
        const right = pos.starts.items.len;
        for (0..left) |li| {
            const num = pos.ends.items[li];
            if (num.sandhi == .num) continue;
            if (!starts(u8, num.kind, "INTEGER") and !eq(u8, num.kind, "DECIMAL") and !eq(u8, num.kind, "FRACTION") and !eq(u8, num.surface, "何") and !(l.model.output == .tenji and tenjiNumber(num))) continue;
            for (0..right) |ri| {
                const suf = pos.starts.items[ri];
                if (suf.kind.len != 0 or suf.parts.len != 1 or suf.left != null) continue;
                const change = try changeFor(l, num, suf) orelse continue;
                const num_changed = !eq(u8, change.num, num.parts[num.parts.len - 1].pron);
                const suf_changed = !eq(u8, change.suffix, suf.pron);
                if (!num_changed and !suf_changed) continue;
                const lhs = if (num_changed) try changedNode(l, num, change.num) else num;
                const rhs = if (suf_changed) try changedNode(l, suf, change.suffix) else suf;
                if (num_changed) lhs.sandhi = .num;
                if (suf_changed) rhs.sandhi = .suffix;
                if (lhs.inserted or rhs.inserted) try rhs.allowed_prev.append(l.a, lhs);
            }
        }
    }
}
