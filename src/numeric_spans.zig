// Copyright 2026 Google LLC. Adapted from mecari/semiotic/japanese_numeric_spans.cc
// and ParseMixedKanjiCardinal in japanese_number_verbalization.cc.
// SPDX-License-Identifier: Apache-2.0
//! Keep the order of FindNumericSpans. A single forward parse cannot decide
//! whether to retain both a digit group and its individual components.
const std = @import("std");
const jp = @import("text.zig");
const Allocator = std.mem.Allocator;
const Text = []const u21;
const Spans = std.ArrayList(Span);

pub const Span = struct {
    begin: usize, // Upstream begin_ws, including preceding whitespace.
    start: usize, // Upstream begin, excluding whitespace.
    end: usize,
    digits: []const u8 = "",
    separator: u21 = 0,
    kanji_digit: bool = false,
    kanji_power: bool = false,
    decimal_int: bool = false,
    quantity: ?usize = null, // Non-null only on a decimal fraction.

    pub fn arabic(s: Span) bool {
        return !s.kanji_digit and !s.kanji_power;
    }
    fn cardinal(s: Span) bool {
        return s.digits.len > 0 and s.digits.len <= 20 and (s.digits.len == 1 or s.digits[0] != '0');
    }
    pub fn hasQuantity(s: Span) bool {
        return s.quantity != null and s.quantity.? != s.end;
    }
    pub fn simple(s: Span) bool {
        return s.arabic() and !s.decimal_int and s.quantity == null and s.cardinal();
    }
    pub fn asYear(s: Span) bool {
        return s.digits.len >= 2 and s.digits.len <= 4 and (s.digits[0] != '0' or (s.digits.len == 2 and s.digits[1] != '0'));
    }
    pub fn value(s: Span) usize {
        return std.fmt.parseInt(usize, s.digits, 10) catch std.math.maxInt(usize);
    }
    fn prev(s: Span, t: Text) u21 {
        return if (s.start == 0) 0 else t[s.start - 1];
    }
    fn next(s: Span, t: Text) u21 {
        return if (s.end == t.len) 0 else t[s.end];
    }
    fn less(_: void, x: Span, y: Span) bool {
        return if (x.end != y.end) x.end < y.end else x.begin < y.begin;
    }
};

pub fn digitValue(cp: u21) ?u8 {
    return switch (cp) {
        '0'...'9' => @intCast(cp - '0'),
        '零', '〇' => 0,
        '一', '壱' => 1,
        '二', '弐' => 2,
        '三', '参' => 3,
        '四' => 4,
        '五' => 5,
        '六' => 6,
        '七' => 7,
        '八' => 8,
        '九' => 9,
        else => null,
    };
}

pub fn power(cp: u21) ?u8 {
    return switch (cp) {
        '十', '拾' => 1,
        '百' => 2,
        '千' => 3,
        '万', '萬' => 4,
        '億' => 8,
        '兆' => 12,
        '京' => 16,
        else => null,
    };
}

fn groupSeparator(cp: u21) bool {
    return cp == ',' or cp == '、' or cp == ' ';
}

pub const factors = [_]u8{ 3, 2, 1, 16, 3, 2, 1, 12, 3, 2, 1, 8, 3, 2, 1, 4, 3, 2, 1, 0 };

// ParseMixedKanjiCardinal fills the positions from right to left. A power
// reserves a digit that can be replaced by an explicit coefficient.
fn parseMixed(t: Text, buf: *[20]u8) ?[]const u8 {
    if (t.len == 0) return null;
    if (digitValue(t[0]) == 0) return if (t.len == 1) "0" else null;
    var pos: usize = factors.len;
    var pending: ?u8 = null;
    var i = t.len;
    while (i > 0) {
        i -= 1;
        const c = t[i];
        if (groupSeparator(c)) continue;
        if (digitValue(c)) |d| {
            if (pending == null) {
                if (pos == 0) return null;
                pos -= 1;
            }
            buf[pos] = '0' + d;
            pending = null;
        } else {
            const p = power(c) orelse return null;
            if (pending != null and pending.? < 4) buf[pos] = '1';
            pending = p;
            while (pos > 0) {
                pos -= 1;
                buf[pos] = '0';
                if (factors[pos] == p) break;
            } else return null;
        }
    }
    if ((pending orelse 0) > 3 or pos == factors.len) return null;
    if (buf[pos] == '0') buf[pos] = '1';
    return buf[pos..];
}

fn findNextNumber(t: Text, from: usize, allow_kanji: bool) ?Span {
    var i = from;
    while (i < t.len) : (i += 1) {
        if (jp.digit(t[i]) or (allow_kanji and (digitValue(t[i]) != null or (power(t[i]) orelse 4) < 4))) break;
    } else return null;
    var s = Span{ .begin = i, .start = i, .end = i };
    while (s.begin > 0 and jp.category(t[s.begin - 1]) == 'c') s.begin -= 1;
    var has_arabic = false;
    while (i < t.len) : (i += 1) {
        const cp = t[i];
        if (jp.digit(cp)) {
            if (s.kanji_digit) break;
            has_arabic = true;
        } else if (allow_kanji and digitValue(cp) != null and (!has_arabic or s.kanji_digit)) {
            s.kanji_digit = true;
        } else if (allow_kanji and power(cp) != null) {
            s.kanji_power = true;
        } else break;
    }
    s.end = i;
    return s;
}

fn collect(a: Allocator, t: Text, from: usize, allow_kanji: bool, spans: *Spans) !void {
    var i = from;
    while (findNextNumber(t, i, allow_kanji)) |s| {
        i = s.end;
        const next = s.next(t);
        if ((next >= 0x20d0 and next <= 0x20f0) or (next >= 0xfe00 and next <= 0xfe0f)) continue;
        try spans.append(a, s);
    }
}

fn analyze(a: Allocator, t: Text, s: *Span) !void {
    const raw = t[s.start..s.end];
    if (!s.arabic()) {
        for (raw) |cp| {
            if (groupSeparator(cp)) s.separator = cp;
        }
        var buf: [20]u8 = undefined;
        s.digits = if (parseMixed(raw, &buf)) |digits| try a.dupe(u8, digits) else "";
    } else {
        const digits = try a.alloc(u8, raw.len);
        var n: usize = 0;
        for (raw) |cp| {
            if (groupSeparator(cp)) s.separator = cp;
            if (jp.digit(cp)) {
                digits[n] = @intCast(cp);
                n += 1;
            }
        }
        s.digits = digits[0..n];
    }
}

fn validGroup(t: Text, seq: []const Span) bool {
    if (digitValue(t[seq[0].start]) == 0 or seq[0].end - seq[0].start > 4) return false;
    var kanji_digit = seq[0].kanji_digit;
    for (seq[1..]) |s| {
        const len = s.end - s.start;
        if (len != 3 and len != 4) return false;
        if (kanji_digit and s.arabic()) return false;
        kanji_digit = kanji_digit or s.kanji_digit;
    }
    return true;
}

fn mergeSequence(a: Allocator, t: Text, spans: *Spans, begin: usize, end: usize, sep: u21, prev: u21) !void {
    if (begin + 1 == end) return;
    const seq = spans.items[begin..end];
    if (sep != ' ' and seq[0].prev(t) == sep) return;
    const lo = seq[0].start;
    const hi = seq[seq.len - 1].end;
    if (lo >= 2 and hi + 2 <= t.len and t[lo - 1] == '-' and jp.digit(t[lo - 2]) and
        t[hi] == '-' and jp.digit(t[hi + 1])) return;
    if (!validGroup(t, seq)) return;
    var merged = Span{ .begin = seq[0].begin, .start = lo, .end = hi };
    for (seq) |s| {
        merged.kanji_digit = merged.kanji_digit or s.kanji_digit;
        merged.kanji_power = merged.kanji_power or s.kanji_power;
    }
    var buf: [20]u8 = undefined;
    if (!merged.arabic() and parseMixed(t[lo..hi], &buf) == null) return;
    if (sep == ' ' or (prev != 0 and prev != ' ' and prev != sep)) {
        try spans.append(a, merged);
    } else {
        seq[0] = merged;
        for (seq[1..]) |*s| s.end = 0;
    }
}

fn compact(spans: *Spans) void {
    var n: usize = 0;
    for (spans.items) |s| {
        if (s.end == 0) continue;
        spans.items[n] = s;
        n += 1;
    }
    spans.items.len = n;
}

fn mergeDigitSeparatorGroups(a: Allocator, t: Text, spans: *Spans) !void {
    if (spans.items.len < 2) return;
    var begin: usize = 0;
    var sep = spans.items[0].next(t);
    var prev: u21 = 0;
    var end: usize = 1;
    while (end < spans.items.len) : (end += 1) {
        const next = spans.items[end - 1].next(t);
        const consecutive = spans.items[end - 1].end + 1 == spans.items[end].start;
        if (!consecutive or sep != next or !groupSeparator(sep)) {
            try mergeSequence(a, t, spans, begin, end, sep, prev);
            prev = if (consecutive) next else 0;
            begin = end;
            if (!consecutive or next != '.') sep = spans.items[end].next(t);
        }
    }
    try mergeSequence(a, t, spans, begin, end, sep, prev);
    compact(spans);
}

fn quantityStart(t: Text, s: Span) ?usize {
    if (s.separator != 0) return null;
    if (!s.kanji_power) return s.end;
    if (digitValue(t[s.start]) == null) return null;
    var i = s.start + 1;
    while (i < s.end) : (i += 1) {
        if (power(t[i])) |p| {
            if (p == 1) return null;
            if (i + 1 == s.end or (i + 2 == s.end and (power(t[i + 1]) orelse 0) > p)) return i;
            return null;
        }
        if (digitValue(t[i]) == null or jp.digit(t[i]) != jp.digit(t[s.start])) return null;
    }
    return s.end;
}

fn detectDecimals(a: Allocator, t: Text, spans: *Spans) !void {
    const items = spans.items;
    if (items.len < 2) return;
    var last_eligible = false;
    for (items[1..], 1..) |*s, i| {
        const prev = s.prev(t);
        const next = s.next(t);
        const eligible = if ((prev == '.' or (prev == '・' and (s.kanji_digit or next == '%'))) and
            (next != prev or s.end + 1 >= t.len or digitValue(t[s.end + 1]) == null)) quantityStart(t, s.*) else null;
        const whole = &items[i - 1];
        if (!last_eligible and eligible != null and whole.cardinal() and whole.end + 1 == s.start and whole.prev(t) != whole.next(t)) {
            whole.decimal_int = true;
            s.quantity = eligible;
            // Fractional digits are parsed again, this time allowing leading zeroes.
            const frac = t[s.start..eligible.?];
            const digits = try a.alloc(u8, frac.len);
            for (frac, 0..) |c, j| digits[j] = '0' + (digitValue(c) orelse break) else s.digits = digits;
        }
        last_eligible = eligible != null;
    }
    // RemoveSpansStartingWithDecimalFraction, e.g. [8 104] in 99.8 104.3.
    var i: usize = 0;
    while (i < items.len) {
        const s = items[i];
        i += 1;
        if (s.quantity == null) continue;
        while (i < items.len and items[i].begin == s.begin and items[i].end >= s.end) : (i += 1) items[i].end = 0;
    }
    compact(spans);
}

fn fixupMixedKanjiSpans(a: Allocator, t: Text, spans: *Spans) !void {
    const original_size = spans.items.len;
    var changed = false;
    for (0..original_size) |i| {
        const s = spans.items[i];
        if (s.arabic() or s.digits.len != 0 or s.quantity != null) continue;
        try collect(a, t[0..s.end], s.begin, false, spans);
        spans.items[i].end = 0;
        changed = true;
    }
    if (!changed) return;
    compact(spans);
    std.mem.sortUnstable(Span, spans.items, {}, Span.less);
    var i: usize = 1;
    while (i < spans.items.len) : (i += 1) {
        const left = &spans.items[i - 1];
        const right = spans.items[i];
        if (left.begin == right.begin and left.end == right.end) left.end = 0;
    }
    compact(spans);
    try mergeDigitSeparatorGroups(a, t, spans);
    for (spans.items) |*s| {
        if (s.digits.len == 0) try analyze(a, t, s);
    }
    try detectDecimals(a, t, spans);
    std.mem.sortUnstable(Span, spans.items, {}, Span.less);
}

/// The allocator belongs to the sentence arena, including temporary spans.
pub fn findNumericSpans(a: Allocator, t: Text, allow_kanji: bool) ![]const Span {
    var spans: Spans = .empty;
    try collect(a, t, 0, allow_kanji, &spans);
    if (spans.items.len == 0) return &.{};
    try mergeDigitSeparatorGroups(a, t, &spans);
    for (spans.items) |*s| try analyze(a, t, s);
    // SplitOptionalSpans: 京 may also be the first character of a word.
    for (0..spans.items.len) |i| {
        const s = spans.items[i];
        if (t[s.end - 1] != '京') continue;
        var extra = findNextNumber(t[0 .. s.end - 1], s.begin, allow_kanji) orelse continue;
        try analyze(a, t, &extra);
        try spans.append(a, extra);
    }
    std.mem.sortUnstable(Span, spans.items, {}, Span.less);
    try detectDecimals(a, t, &spans);
    try fixupMixedKanjiSpans(a, t, &spans);
    return spans.items;
}

test "different preceding separator retains merged and unmerged spans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const spans = try findNumericSpans(arena.allocator(), &.{ '0', '0', ':', '9', ',', '1', '2', '3' }, true);
    try std.testing.expectEqual(4, spans.len);
    for (spans, [_][]const u8{ "00", "9", "9123", "123" }) |s, digits| try std.testing.expectEqualStrings(digits, s.digits);
    try std.testing.expectEqual(',', spans[2].separator);
}

test "optional kei, leading zero fraction and emoji keycap" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const spans = try findNumericSpans(arena.allocator(), &.{ '一', '京', ' ', '2', '.', '〇', '五', ' ', '3', 0xfe0f, 0x20e3 }, true);
    try std.testing.expectEqual(4, spans.len);
    try std.testing.expectEqualStrings("1", spans[0].digits);
    try std.testing.expectEqualStrings("10000000000000000", spans[1].digits);
    try std.testing.expect(spans[2].decimal_int);
    try std.testing.expectEqualStrings("05", spans[3].digits);
    try std.testing.expectEqual(7, spans[3].quantity.?);
}
