// Copyright 2026 Google LLC. Adapted from JapanesePopulateTimes and TimeZoneData.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const jp = @import("text.zig");
const nums = @import("numbers.zig");
const lat = @import("lattice.zig");
const bin = @import("binary.zig");
const Trie = @import("trie.zig").Trie;
const Lattice = lat.Lattice;
const Parts = std.ArrayList(lat.Part);
const part = nums.part;
const Bytes = []const u8;

pub const Zones = struct {
    table: bin.Table,
    trie: Trie,
    pub fn init(a: std.mem.Allocator, table: bin.Table) !Zones {
        return .{ .table = table, .trie = try Trie.init(a, try table.bytes(1)) };
    }
};

fn clock(l: *Lattice, b: *Parts, h: usize, m: usize, sec: ?Bytes) !void {
    const a = l.a;
    const read = l.model.output == .readings;
    var time = try nums.cardinal(a, try std.fmt.allocPrint(a, "{d}", .{h}), l.model.output);
    const hour = &time.items[time.items.len - 1];
    if (h == 0) hour.* = part(if (read) "れい" else "れー", "零", 1) else hour.* = switch (h % 10) {
        4 => part("よ", "四", 0),
        7 => part("しち", "七", 2),
        9 => part("く", "九", 0),
        else => hour.*,
    };
    try time.append(a, part("じ", "時", 0));
    if (m != 0) {
        const mins = try nums.cardinal(a, try std.fmt.allocPrint(a, "{d}", .{m}), l.model.output);
        const last = &mins.items[mins.items.len - 1];
        last.* = switch (m % 10) {
            0 => part("じゅっ", "十", 0),
            1 => part("いっ", "一", 1),
            6 => part("ろっ", "六", 1),
            8 => part("はっ", "八", 1),
            else => last.*,
        };
        try time.appendSlice(a, mins.items);
        try time.append(a, part(switch (m % 10) {
            0, 1, 3, 4, 6, 8 => "ぷん",
            else => "ふん",
        }, "分", 0));
    }
    if (sec) |s| {
        try time.appendSlice(a, (try nums.cardinal(a, if (std.mem.eql(u8, s, "00")) "0" else s, l.model.output)).items);
        try time.append(a, part(if (read) "びょう" else "びょー", "秒", 1));
    }
    try b.appendSlice(a, time.items);
}
fn offset(l: *Lattice, b: *Parts, s: Bytes) !usize {
    if (s.len < 2 or (s[0] != '+' and s[0] != '-')) return 0;
    var n: usize = 1;
    while (n < s.len and std.ascii.isDigit(s[n])) n += 1;
    if (n < 2 or n > 3) return 0;
    const digits = s[1..n];
    const h = try std.fmt.parseInt(usize, digits, 10);
    if (h > 14) return 0;
    var m: usize = 0;
    if (n + 3 <= s.len and s[n] == ':') {
        for ([_]Bytes{ "00", "30", "45" }) |suffix| if (std.mem.eql(u8, s[n + 1 .. n + 3], suffix)) {
            m = try std.fmt.parseInt(usize, suffix, 10);
            n += 3;
            break;
        };
    }
    if (n < s.len and std.ascii.isDigit(s[n])) return 0;
    try b.append(l.a, if (s[0] == '+') part("ぷらす", "プラス", 0) else part("まいなす", "マイナス", 0));
    if (m == 0) {
        try b.appendSlice(l.a, (try nums.cardinal(l.a, if (h == 0) "0" else digits, l.model.output)).items);
    } else {
        try clock(l, b, h, if (m == 30) 0 else m, null);
        if (m == 30) try b.append(l.a, part("はん", "半", 1));
    }
    return n;
}
fn zone(l: *Lattice, b: *Parts, stop: *usize) !?Bytes {
    const z = &l.model.zones;
    const start = l.skip(stop.*);
    const s = l.text.slice(start, l.last);
    var it = z.trie.prefixes(s);
    var match = it.next() orelse return null;
    while (it.next()) |m| match = m;
    const symbol = s[0..match.len];
    var next = std.mem.trimStart(u8, s[match.len..], " \n");
    if (next.len > 0 and std.ascii.isAlphanumeric(next[0])) return null;
    const entry = try z.table.element(0, match.id);
    const count = if (try entry.field(0) != null) try entry.lenOf(0) else 0;
    const spellings = if (try entry.field(1) != null) try entry.lenOf(1) else 0;
    for (0..count) |k| {
        const raw = try entry.stringAt(0, k);
        const idx = std.mem.findScalar(u8, raw, '_') orelse raw.len;
        try b.append(l.a, .{ .pron = raw[0..idx], .spelling = if (k < spellings) try entry.stringAt(1, k) else "", .accents = if (idx < raw.len) try l.a.dupe(u8, &.{try std.fmt.parseInt(u8, raw[idx + 1 ..], 10)}) else "" });
    }
    var len = match.len;
    if (std.mem.eql(u8, symbol, "GMT") or std.mem.eql(u8, symbol, "UTC")) {
        const n = try offset(l, b, next);
        if (n > 0) {
            next = next[n..];
            len = s.len - next.len;
        }
    }
    for ([_]Bytes{ ".Z", "Z" }) |suffix| {
        if (std.mem.startsWith(u8, next, suffix) and (next.len == suffix.len or !std.ascii.isAlphanumeric(next[suffix.len]))) len = s.len - next.len + suffix.len;
    }
    stop.* = start + try std.unicode.utf8CountCodepoints(s[0..len]);
    return if (count == 0) symbol else "";
}
const Period = enum { am, pm };
fn period(s: Bytes) ?Period {
    if (s.len < 2 or s.len > 5) return null;
    const pm = s[0] == 'p' or s[0] == 'P';
    if (!pm and s[0] != 'a' and s[0] != 'A') return null;
    var k: usize = 1;
    if (s[k] == '.') k += 1;
    if (k < s.len and s[k] == ' ') k += 1;
    if (k >= s.len or s[k] != @as(u8, if (std.ascii.isUpper(s[0])) 'M' else 'm')) return null;
    if (k + 1 != s.len and !(k + 2 == s.len and s[k + 1] == '.')) return null;
    return if (pm) .pm else .am;
}
pub fn populate(l: *Lattice, spans: []const nums.Span) !void {
    var i: usize = 0;
    while (i + 1 < spans.len) {
        i += try populateTime(l, spans[i..]);
    }
}

fn populateTime(l: *Lattice, spans: []const nums.Span) !usize {
    const t = l.text;
    const left = spans[0];
    const right = spans[1];
    if (right.start != left.end + 1 or t.cp[left.end] != ':') return 1;
    if (!left.arabic() or !right.arabic() or left.digits.len > 2 or right.digits.len != 2) return 1;
    if (left.start >= 2 and t.cp[left.start - 1] == ':' and t.cats[left.start - 2] == 'S') return 1;
    const h = left.value();
    const m = right.value();
    if (h > 32 or m >= 60) return 1;
    var start = left.begin;
    var stop = right.end;
    var sec: ?Bytes = null;
    if (spans.len >= 3 and spans[2].start == stop + 1 and spans[2].arabic() and (t.cp[stop] == ':' or t.cp[stop] == '.')) {
        if (spans[2].digits.len > 2 or spans[2].value() > 60) return 1;
        sec = spans[2].digits;
        stop = spans[2].end;
    }
    const consumed: usize = if (sec == null) 2 else 3;
    var affix: ?Period = null;
    var k = start -| 5;
    while (k < start) : (k += 1) {
        if (k > 0 and jp.hasLatinScript(t.cp[k - 1])) continue;
        if (period(t.slice(k, start))) |p| {
            affix = p;
            start = k;
            while (start > 0 and t.cats[start - 1] == 'c') start -= 1;
            break;
        }
    }
    var pm = affix == .pm;
    {
        var after = right.end;
        while (after < l.last and t.cp[after] == ' ') after += 1;
        k = @min(after + 5, l.last);
        while (k > after) : (k -= 1) {
            if (k < l.last and jp.hasLatinScript(t.cp[k])) continue;
            if (period(t.slice(after, k))) |p| {
                pm = pm or p == .pm;
                if (affix == null) {
                    affix = p;
                    stop = k;
                }
                break;
            }
        }
    }
    if (affix == null) {
        var b: Parts = .empty;
        const tz = try zone(l, &b, &stop);
        try clock(l, &b, h, m, sec);
        if (tz) |letters| for (letters, 0..) |c, j| {
            if (std.ascii.isAlphabetic(c)) try b.append(l.a, part(@import("foreign.zig").letters[std.ascii.toLower(c) - 'a'], letters[j..][0..1], 1));
        };
        _ = try l.add(start, stop, b.items, "TIME_OF_DAY_24");
        if (tz != null) return consumed;
    }
    const before = t.slice(0, left.begin);
    if (std.mem.endsWith(u8, before, "ごご") or std.mem.endsWith(u8, before, "ごぜん")) return consumed;
    const hour = if (pm and h < 12) h + 12 else h % 24;
    var b: Parts = .empty;
    try b.append(l.a, if (hour < 13) part("ごぜん", "午前", 1) else part("ごご", "午後", 1));
    try clock(l, &b, if (hour == 0) 12 else if (hour > 12) hour - 12 else hour, m, sec);
    _ = try l.add(start, stop, b.items, "TIME_OF_DAY_12");
    return consumed;
}
