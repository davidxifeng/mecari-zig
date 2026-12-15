// Copyright 2026 Google LLC. Adapted from the Mecari semiotic populators.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const lat = @import("lattice.zig");
const Lattice = lat.Lattice;
const Bytes = []const u8;
const jp = @import("text.zig");
const Part = lat.Part;
const Parts = std.ArrayList(Part);
const Allocator = std.mem.Allocator;
const eq = std.mem.eql;

pub fn part(pron: Bytes, spelling: Bytes, accent: u8) Part {
    const values = "\x00\x01\x02\x03\x04";
    return .{ .pron = pron, .spelling = spelling, .accents = values[accent..][0..1] };
}
const numerals = [_]Bytes{ "ゼロ", "一", "二", "三", "四", "五", "六", "七", "八", "九" };
fn digit(d: usize, reading: bool, long: bool) Part {
    const sounds = [_]Bytes{ "ぜろ", "いち", if (long) "にー" else "に", "さん", "よん", if (long) "ごー" else "ご", "ろく", "なな", "はち", if (reading) "きゅう" else "きゅー" };
    return part(sounds[d], numerals[d], ([_]u8{ 1, 2, 1, 0, 1, 1, 2, 1, 2, 1 })[d]);
}
const numeric = @import("numeric_spans.zig");
pub const digitValue = numeric.digitValue;
pub const Span = numeric.Span;

const Output = @import("model.zig").Output;
const Factor = struct { Bytes, Bytes, u8, Bytes };
fn factorPart(f: Factor, reading: bool) Part {
    return part(if (reading) f[1] else f[0], f[3], f[2]);
}

const hundreds = [_]Factor{
    .{ "ひゃく", "ひゃく", 2, "百" },
    .{ "にひゃく", "にひゃく", 3, "二百" },
    .{ "さんびゃく", "さんびゃく", 1, "三百" },
    .{ "よんひゃく", "よんひゃく", 1, "四百" },
    .{ "ごひゃく", "ごひゃく", 3, "五百" },
    .{ "ろっぴゃく", "ろっぴゃく", 4, "六百" },
    .{ "ななひゃく", "ななひゃく", 2, "七百" },
    .{ "はっぴゃく", "はっぴゃく", 4, "八百" },
    .{ "きゅーひゃく", "きゅうひゃく", 1, "九百" },
};
const hundredsSokuon = [_]Factor{
    .{ "ひゃっ", "ひゃっ", 2, "百" },
    .{ "にひゃっ", "にひゃっ", 2, "二百" },
    .{ "さんびゃっ", "さんびゃっ", 1, "三百" },
    .{ "よんひゃっ", "よんひゃっ", 1, "四百" },
    .{ "ごひゃっ", "ごひゃっ", 3, "五百" },
    .{ "ろっぴゃっ", "ろっぴゃっ", 4, "六百" },
    .{ "ななひゃっ", "ななひゃっ", 2, "七百" },
    .{ "はっぴゃっ", "はっぴゃっ", 4, "八百" },
    .{ "きゅーひゃっ", "きゅうひゃっ", 1, "九百" },
};
const thousands = [_]Factor{
    .{ "いっせん", "いっせん", 3, "一千" },
    .{ "にせん", "にせん", 2, "二千" },
    .{ "さんぜん", "さんぜん", 3, "三千" },
    .{ "よんせん", "よんせん", 3, "四千" },
    .{ "ごせん", "ごせん", 2, "五千" },
    .{ "ろくせん", "ろくせん", 3, "六千" },
    .{ "ななせん", "ななせん", 3, "七千" },
    .{ "はっせん", "はっせん", 3, "八千" },
    .{ "きゅーせん", "きゅうせん", 3, "九千" },
};
const trillions = [_]Factor{
    .{ "いっちょー", "いっちょう", 0, "一兆" },
    .{ "にちょー", "にちょう", 1, "二兆" },
    .{ "さんちょー", "さんちょう", 1, "三兆" },
    .{ "よんちょー", "よんちょう", 1, "四兆" },
    .{ "ごちょー", "ごちょう", 0, "五兆" },
    .{ "ろくちょー", "ろくちょう", 0, "六兆" },
    .{ "ななちょー", "ななちょう", 2, "七兆" },
    .{ "はっちょー", "はっちょう", 0, "八兆" },
    .{ "きゅーちょー", "きゅうちょう", 0, "九兆" },
};
const tenQuadrillions = [_]Factor{
    .{ "いっけー", "いっけい", 0, "一京" },
    .{ "にけー", "にけい", 1, "二京" },
    .{ "さんけー", "さんけい", 1, "三京" },
    .{ "よんけー", "よんけい", 1, "四京" },
    .{ "ごけー", "ごけい", 0, "五京" },
    .{ "ろっけー", "ろっけい", 0, "六京" },
    .{ "ななけー", "ななけい", 2, "七京" },
    .{ "はっけー", "はっけい", 0, "八京" },
    .{ "きゅーけー", "きゅうけい", 0, "九京" },
};

fn powerPron(power: u8, output: Output) Part {
    return switch (power) {
        1 => part(if (output == .readings) "じゅう" else "じゅー", "十", 1),
        2 => part("ひゃく", "百", 2),
        3 => part("せん", "千", 1),
        4 => part("まん", "万", 1),
        8 => part("おく", "億", 0),
        12 => part(if (output == .readings) "ちょう" else "ちょー", "兆", 0),
        16 => part(if (output != .prons) "けい" else "けー", "京", 1),
        else => unreachable,
    };
}

// VerbalizeFactor remembers only factors which actually emitted a part.
pub fn cardinal(a: Allocator, digits: Bytes, output: Output) !Parts {
    if (digits.len > numeric.factors.len) return error.NumberTooLong;
    const reading = output == .readings;
    var b: Parts = .empty;
    if (eq(u8, digits, "0")) {
        try b.append(a, digit(0, reading, false));
        return b;
    }
    var prev_factor: u8 = 0;
    var prev_digit: u8 = 0;
    for (digits, numeric.factors[numeric.factors.len - digits.len ..], 0..) |byte, factor, i| {
        const d = byte - '0';
        if (d == 0 and (factor <= 3 or prev_factor >= 4)) continue;
        switch (factor) {
            2 => try b.append(a, factorPart(hundreds[d - 1], reading)),
            3 => {
                const short = d == 1 and (digits.len <= i + 4 or !eq(u8, digits[i + 1 ..][0..3], "000"));
                try b.append(a, if (short) powerPron(3, output) else factorPart(thousands[d - 1], reading));
            },
            12, 16 => {
                if (d != 0) {
                    try b.append(a, if (factor == 12) factorPart(trillions[d - 1], reading) else factorPart(tenQuadrillions[d - 1], output != .prons));
                } else if (prev_factor == 1) {
                    b.items[b.items.len - 1] = if (factor == 12)
                        part(if (reading) "じゅっちょう" else "じゅっちょー", "十兆", 0)
                    else
                        part(if (output != .prons) "じゅっけい" else "じゅっけー", "十京", 0);
                } else {
                    if (factor == 16 and prev_factor == 2) b.items[b.items.len - 1] = factorPart(hundredsSokuon[prev_digit - 1], reading);
                    try b.append(a, powerPron(factor, output));
                }
            },
            else => {
                if (d != 0 and !(d == 1 and factor == 1)) try b.append(a, digit(d, output != .prons, false));
                if (factor != 0) try b.append(a, powerPron(factor, output));
            },
        }
        prev_factor = factor;
        prev_digit = d;
    }
    return b;
}

fn alternatives(l: *Lattice, i: usize, end: usize, parts: []Part, kind: lat.Kind, short: lat.Kind) !void {
    _ = try l.add(i, end, parts, kind);
    const last = parts[parts.len - 1].pron;
    if (eq(u8, last, "にー") or eq(u8, last, "ごー")) {
        // A single shortened digit is already present as the integer.
        if (parts.len == 1) for (l.pos[i].starts.items) |n| {
            if (n.end == end and eq(u8, n.pron, last[0..3])) return;
        };
        const copy = try l.a.dupe(Part, parts);
        copy[parts.len - 1].pron = last[0..3];
        _ = try l.add(i, end, copy, short);
    }
}

fn addDigits(l: *Lattice, span: Span) !void {
    const i = span.begin;
    const end = span.end;
    const digits = span.digits;
    const a = l.a;
    const reading = l.model.output == .readings;
    if (digits.len <= 20 and (digits[0] != '0' or digits.len <= 2)) {
        const b = try cardinal(a, if (digits.len == 2 and digits[0] == '0') digits[1..] else digits, l.model.output);
        _ = try l.add(i, end, b.items, .INTEGER);
    }
    if (span.kanji_power or span.separator == ' ') return;
    const has_zero = std.mem.findScalar(u8, digits, '0') != null;
    const Variant = struct { kind: lat.Kind, short: lat.Kind, zero: ?Part = null };
    const variants = [_]Variant{
        .{ .kind = .DIGITS, .short = .DIGITS_S },
        .{ .kind = .DIGITS_ZERO_REI, .short = .DIGITS_ZERO_REI_S, .zero = part(if (l.model.output == .prons) "れー" else "れい", "零", 1) },
        .{ .kind = .DIGITS_ZERO_MARU, .short = .DIGITS_ZERO_MARU_S, .zero = part("まる", "丸", 0) },
    };
    for (variants) |variant| {
        if (variant.zero == null and digits.len == 1 and digits[0] != '2' and digits[0] != '5') continue;
        if (variant.zero != null and !has_zero) continue;
        const parts = try a.alloc(Part, digits.len);
        const zero = variant.zero orelse digit(0, reading, true);
        for (parts, digits) |*p, c| p.* = if (c == '0') zero else digit(c - '0', reading, true);
        try alternatives(l, i, end, parts, variant.kind, variant.short);
    }
    if (!span.kanji_digit and (digits.len > 1 or digits[0] != '0')) {
        const en = [_]Bytes{ "ぜろ", "わん", "つー", "すりー", "ふぉー", "ふぁいぶ", "しっくす", "せぶん", "えいと", "ないん" };
        const spell = [_]Bytes{ "ゼロ", "ワン", "ツー", "スリー", "フォー", "ファイブ", "シックス", "セブン", "エイト", "ナイン" };
        const parts = try a.alloc(Part, digits.len);
        for (parts, digits) |*p, c| p.* = part(en[c - '0'], spell[c - '0'], if (c == '3') 2 else 1);
        _ = try l.add(i, end, parts, .DIGITS_EN);
    }
}

pub fn decimalParts(l: *Lattice, whole: Bytes, frac: Bytes) !Parts {
    const a = l.a;
    const use_rei = std.mem.trimStart(u8, whole, "0").len == 0;
    var b = try cardinal(a, if (use_rei) "0" else whole, l.model.output);
    const last = &b.items[b.items.len - 1];
    const zero = part(if (l.model.output == .prons) "れー" else "れい", "零", 1);
    if (use_rei) last.* = zero;
    if (eq(u8, last.pron, "に") or eq(u8, last.pron, "ご")) last.pron = if (eq(u8, last.pron, "に")) "にー" else "ごー";
    if (eq(u8, last.pron, "いち") or eq(u8, last.pron, "はち") or eq(u8, last.spelling, "十")) last.pron = try std.mem.concat(a, u8, &.{ last.pron[0 .. last.pron.len - 3], "っ" });
    try b.append(a, part("てん", "点", 0));
    for (frac) |c| try b.append(a, if (c == '0' and use_rei) zero else digit(c - '0', l.model.output != .prons, frac.len > 1));
    return b;
}
// VerbalizeDecimalFromDigits is shared by ordinary numbers and amounts.
// Money may drop a zero fraction and trim trailing zeroes. A range's first
// number and an ordinary decimal preserve them.
pub fn verbalize(l: *Lattice, int_part: Bytes, frac_part: Bytes, magnitude: []const u21, money: bool) !?[]Part {
    const a = l.a;
    const reading = l.model.output == .readings;
    var whole = int_part;
    var frac = frac_part;
    var quantity = magnitude;
    const shift: usize = if (std.mem.eql(u21, quantity, &.{ '百', '万' })) 2 else if (std.mem.eql(u21, quantity, &.{ '千', '万' })) 3 else if (std.mem.eql(u21, quantity, &.{ '十', '億' })) 1 else 0;
    if (shift > 0) {
        const digits = try a.alloc(u8, whole.len + shift);
        @memcpy(digits[0..whole.len], whole);
        // MultiplyBy10 moves just one digit at a time. Only NormalizeQuantity
        // collapses an all-zero integer to a single digit after the shifts.
        var len = whole.len;
        var zero = std.mem.trimStart(u8, whole, "0").len == 0;
        for (0..shift) |_| {
            const next = if (frac.len == 0) '0' else frac[0];
            if (frac.len > 0) frac = frac[1..];
            if (zero and next == '0') continue;
            zero = false;
            digits[len] = next;
            len += 1;
        }
        whole = if (zero) "0" else digits[0..len];
        if (std.mem.trimEnd(u8, frac, "0").len == 0) frac = "";
        quantity = quantity[1..];
    }
    if (money) frac = std.mem.trimEnd(u8, frac, "0");
    if (whole.len > 20) return null;
    if (frac.len == 0) {
        if (quantity.len > 0 and std.mem.trimStart(u8, whole, "0").len != 0) {
            var zeros: usize = 0;
            var previous: u8 = 0;
            for (quantity) |cp| {
                const power = numeric.power(cp) orelse return null;
                if (power <= previous) return null;
                previous = power;
                zeros += power;
            }
            if (whole.len + zeros > 20) return null;
            whole = try std.mem.concat(a, u8, &.{ whole, "00000000000000000000"[0..zeros] });
        }
        return (try cardinal(a, whole, l.model.output)).items;
    }
    var b = try decimalParts(l, whole, frac);
    if (quantity.len == 0) return b.items;
    const p = &b.items[b.items.len - 1];
    const d = frac[frac.len - 1] - '0';
    const pow = numeric.power(quantity[0]) orelse return null;
    if (d == 2 or d == 5) {
        p.* = digit(d, l.model.output != .prons, false);
    } else if (pow == 3 and d == 0) {
        p.* = digit(0, reading, false);
    } else if (pow == 3 and d == 1) {
        p.* = part("いっせん", "一千", 3);
        quantity = quantity[1..];
    } else if ((pow == 2 and (d == 3 or d == 6 or d == 8)) or (pow == 3 and (d == 3 or d == 8))) {
        const digits = [_]u8{ d + '0', '0', '0', '0' };
        p.* = (try cardinal(a, digits[0 .. pow + 1], l.model.output)).items[0];
        quantity = quantity[1..];
    }
    for (quantity) |cp| try b.append(a, powerPron(numeric.power(cp) orelse return null, l.model.output));
    return b.items;
}

fn decimal(l: *Lattice, integer: Span, fraction_span: Span) !void {
    const quantity = l.text.cp[fraction_span.quantity.?..fraction_span.end];
    const parts = try verbalize(l, integer.digits, fraction_span.digits, quantity, false) orelse return;
    const dot = fraction_span.start - 1;
    for (l.pos[dot].starts.items) |n| {
        if (eq(u8, n.surface, ".") and n.parts.len == 1 and eq(u8, n.pron, "てん")) n.marked = true;
    }
    try alternatives(l, integer.begin, fraction_span.end, parts, .DECIMAL, .DECIMAL_S);
}
fn date(l: *Lattice, year: ?Span, month: Span, maybe_day: ?Span, era: ?Part, kind: lat.Kind) !void {
    if (month.hasQuantity() or (maybe_day != null and maybe_day.?.hasQuantity()) or
        (year != null and year.?.hasQuantity())) return;
    const mm = month.value();
    const day = maybe_day orelse month;
    const dd = day.value();
    if (mm < 1 or mm > 12 or dd < 1 or dd > 31) return;
    const read = l.model.output == .readings;
    const a = l.a;
    if (month.digits.len > 2 or day.digits.len > 2) return;
    var b: Parts = .empty;
    if (year) |y| {
        if (era) |e| try b.append(a, e);
        try b.appendSlice(a, (try cardinal(a, y.digits, l.model.output)).items);
        if (y.value() % 10 == 4) b.items[b.items.len - 1] = part("よ", "", 1);
        try b.append(a, part("ねん", "年", 0));
    }
    var m = try cardinal(a, month.digits, l.model.output);
    const last = &m.items[m.items.len - 1];
    last.* = switch (mm) {
        4 => part("し", "四", 0),
        7 => part("しち", "七", 0),
        9 => part("く", "九", 1),
        else => last.*,
    };
    try b.appendSlice(a, m.items);
    try b.append(a, part("がつ", "月", 0));
    if (maybe_day != null) switch (dd) {
        1 => try b.append(a, part("ついたち", "一日", 4)),
        20 => try b.append(a, part("はつか", "二十日", 0)),
        2...10 => {
            const native = [_]Bytes{ "", "", "ふつ", "みっ", "よっ", "いつ", "むい", "なの", if (read) "よう" else "よー", "ここの", if (read) "とう" else "とー" };
            try b.append(a, part(native[dd], if (dd == 10) "十" else numerals[dd], if (dd == 2) 1 else 0));
            try b.append(a, part("か", "日", 0));
        },
        else => {
            const d = try cardinal(a, day.digits, l.model.output);
            for (d.items) |*p| p.accents = "\x00";
            const x = &d.items[d.items.len - 1];
            x.pron = switch (dd % 10) {
                4 => "よっ",
                7 => "しち",
                9 => "く",
                else => x.pron,
            };
            try b.appendSlice(a, d.items);
            try b.append(a, part(if (dd % 10 == 4) "か" else "にち", "日", 0));
        },
    };
    const y = year orelse month;
    var begin = @min(y.begin, month.begin, day.begin);
    if (era != null) {
        begin = y.start - 1;
        while (begin > 0 and l.text.cats[begin - 1] == 'c') begin -= 1;
    }
    _ = try l.add(begin, @max(y.end, month.end, day.end), b.items, kind);
}
fn regnalEra(l: *Lattice, year: Span) ?Part {
    if (year.digits.len > 2 or year.start == 0) return null;
    const c = l.text.cp[year.start - 1];
    if (c < 128 and year.start >= 2 and (jp.hasLatinScript(l.text.cp[year.start - 2]) or l.text.cats[year.start - 2] == 'S')) return null;
    const read = l.model.output == .readings;
    return switch (c) {
        '明', 'm', 'M' => part(if (read) "めいじ" else "めーじ", "明治", 1),
        '大', 't', 'T' => part(if (read) "たいしょう" else "たいしょー", "大正", 0),
        '昭', 's', 'S' => part(if (read) "しょうわ" else "しょーわ", "昭和", 0),
        '平', 'h', 'H' => part(if (read) "へいせい" else "へーせー", "平成", 1),
        '令', 'r', 'R' => part(if (read) "れいわ" else "れーわ", "令和", 1),
        else => null,
    };
}
fn blocked(sep: u21, c: u21) bool {
    return c == sep or c == '/' or c == ':';
}
fn dates(l: *Lattice, spans: []const Span, three: bool) !void {
    const left = spans[0];
    const right = spans[1];
    if (right.start != left.end + 1) return;
    const cp = l.text.cp;
    const sep = cp[left.end];
    if (sep != '/' and sep != '-' and sep != '.') return;
    if (left.start >= 2 and blocked(sep, cp[left.start - 1]) and jp.digit(cp[left.start - 2])) return;
    if (three) {
        if (spans.len < 3 or cp[right.end] != sep or spans[2].start != right.end + 1) return;
        const third = spans[2];
        if (third.end + 1 < l.last and blocked(sep, cp[third.end]) and jp.digit(cp[third.end + 1])) return;
        const era = regnalEra(l, left);
        if (era == null and left.digits.len + right.digits.len + third.digits.len == 3) return;
        if (era != null and sep != '/') try date(l, left, right, third, era, .DATE_RYMD);
        if (left.asYear()) try date(l, left, right, third, null, .DATE_YMD);
        if (third.asYear()) {
            try date(l, third, right, left, null, .DATE_DMY);
            try date(l, third, left, right, null, .DATE_MDY);
        }
    } else {
        if (right.end + 1 < l.last and blocked(sep, cp[right.end]) and jp.digit(cp[right.end + 1])) return;
        try date(l, null, left, right, null, .DATE_MD);
        if (left.digits.len == 1 and right.digits.len == 1) return;
        try date(l, null, right, left, null, .DATE_DM);
        if (right.asYear()) try date(l, right, left, null, null, .DATE_MY);
        if (left.asYear() and left.digits.len > 2) try date(l, left, right, null, null, .DATE_YM);
    }
}
fn fraction(l: *Lattice, begin: usize, end: usize, whole: ?Span, num: Bytes, den: Bytes) !void {
    const a = l.a;
    var b: Parts = .empty;
    if (whole) |w| {
        b = try cardinal(a, w.digits, l.model.output);
        try b.append(a, part("と", "", 0));
    }
    try b.appendSlice(a, (try cardinal(a, den, l.model.output)).items);
    try b.append(a, part("ぶん", "分", 0));
    try b.append(a, part("の", "", 0));
    try b.appendSlice(a, (try cardinal(a, num, l.model.output)).items);
    _ = try l.add(if (whole) |w| w.begin else begin, end, b.items, .FRACTION);
}
fn ratioSep(c: u21) bool {
    return c == ':' or c == '∶' or c == '-';
}
fn slash(c: u21) bool {
    return c == '/' or c == '⁄';
}
fn basePrefixed(l: *Lattice, spans: []const Span) !void {
    const left = spans[0];
    const t = l.text;
    if (!left.simple() or !eq(u8, left.digits, "0") or left.end + 1 >= l.last) return;
    if (left.start > 0 and std.ascii.isAlphanumeric(t.bytes[t.offsets[left.start] - 1])) return;
    const base: u8 = switch (t.cp[left.end]) {
        'x' => 16,
        'o' => 8,
        'b' => 2,
        else => return,
    };
    var end = left.end + 1;
    while (end < l.last and std.ascii.isAlphanumeric(t.bytes[t.offsets[end]])) end += 1;
    if (end == left.end + 1) return;
    if (base != 16 and (spans.len == 1 or spans[1].start != left.end + 1 or spans[1].end != end)) return;
    const read = l.model.output == .readings;
    var b: Parts = .empty;
    try b.append(l.a, switch (base) {
        2 => part("に", "二", 0),
        8 => part("はっ", "八", 0),
        else => part(if (read) "じゅうろく" else "じゅーろく", "十六", 0),
    });
    try b.append(l.a, part(if (read) "しんすう" else "しんすー", "進数", 0));
    const raw = t.slice(left.end + 1, end);
    for (raw, 0..) |c, k| {
        const d = std.fmt.charToDigit(c, base) catch return;
        try b.append(l.a, if (d < 10) digit(d, read, true) else part(@import("foreign.zig").letters[d - 10], raw[k..][0..1], 1));
    }
    _ = try l.add(left.begin, end, b.items, .BASE_PREFIXED_DIGITS);
}
fn validIntPart(l: *Lattice, span: Span, from: usize) bool {
    const cp = l.text.cp;
    if (!span.simple() or (span.start > 0 and slash(cp[span.start - 1]))) return false;
    return span.end + @as(usize, @intFromBool(span.end < l.last and cp[span.end] == ' ')) == from;
}

fn validPair(l: *Lattice, left: Span, right: Span, comptime ratio: bool) bool {
    const cp = l.text.cp;
    if (!left.simple() or !right.simple()) return false;
    const separator = if (ratio) ratioSep else slash;
    if (left.begin > 0 and separator(cp[left.begin - 1])) return false;
    const i = left.end;
    if (right.start == i + 1) {
        if (!separator(cp[i])) return false;
    } else if (right.start != i + 3 or cp[i] != ' ' or !separator(cp[i + 1]) or cp[i + 2] != ' ') return false;
    const end = right.end + @as(usize, @intFromBool(right.end < l.last and cp[right.end] == ' '));
    if (end == l.last) return true;
    return !separator(cp[end]) and !(ratio and cp[end] == '.' and end + 1 < l.last and jp.number(cp[end + 1]));
}

fn populateFractions(l: *Lattice, spans: []const Span) !void {
    const t = l.text;
    var cursor: usize = 0;
    for (t.cp[0..l.last], 0..) |c, k| {
        const frac: Bytes = switch (c) {
            '¼' => "14",
            '½' => "12",
            '¾' => "34",
            '⅐' => "17",
            '⅑' => "19",
            '⅒' => "110",
            '⅓' => "13",
            '⅔' => "23",
            '⅕' => "15",
            '⅖' => "25",
            '⅗' => "35",
            '⅘' => "45",
            '⅙' => "16",
            '⅚' => "56",
            '⅛' => "18",
            '⅜' => "38",
            '⅝' => "58",
            '⅞' => "78",
            '↉' => "03",
            else => continue,
        };
        var whole: ?Span = null;
        while (cursor < spans.len and spans[cursor].end <= k) : (cursor += 1) {
            if (validIntPart(l, spans[cursor], k)) {
                whole = spans[cursor];
                break;
            }
        }
        var begin = k;
        while (begin > 0 and t.cats[begin - 1] == 'c') begin -= 1;
        try fraction(l, begin, k + 1, whole, frac[0..1], frac[1..]);
    }
    var i: usize = 0;
    while (i + 1 < spans.len) : (i += 1) {
        if (i + 2 < spans.len and validIntPart(l, spans[i], spans[i + 1].start) and validPair(l, spans[i + 1], spans[i + 2], false)) {
            try fraction(l, spans[i].begin, spans[i + 2].end, spans[i], spans[i + 1].digits, spans[i + 2].digits);
            i += 2;
        } else if (validPair(l, spans[i], spans[i + 1], false)) {
            try fraction(l, spans[i].begin, spans[i + 1].end, null, spans[i].digits, spans[i + 1].digits);
            i += 1;
        }
    }
}

fn populateRatios(l: *Lattice, spans: []const Span) !void {
    const a = l.a;
    const read = l.model.output == .readings;
    var i: usize = 0;
    while (i + 1 < spans.len) : (i += 1) {
        const left = spans[i];
        const right = spans[i + 1];
        if (!validPair(l, left, right, true)) continue;
        i += 1;
        var b = try cardinal(a, left.digits, l.model.output);
        const tail = &b.items[b.items.len - 1];
        if (eq(u8, tail.pron, "いち")) tail.pron = "いっ";
        if (eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
        const zero = part(if (read) "れい" else "れー", "零", 1);
        if (left.digits[0] == '0') tail.* = zero;
        try b.append(a, part("たい", "対", 1));
        try b.appendSlice(a, (try cardinal(a, right.digits, l.model.output)).items);
        if (right.digits[0] == '0') b.items[b.items.len - 1] = zero;
        _ = try l.add(left.begin, right.end, b.items, .RATIO);
    }
}

fn populateDates(l: *Lattice, spans: []const Span) !void {
    for (0..spans.len -| 2) |j| try dates(l, spans[j..], true);
    for (0..spans.len -| 1) |j| try dates(l, spans[j..], false);
}

fn years(l: *Lattice, span: Span) !void {
    if (span.digits.len % 4 != 0 or span.digits.len == 0 or l.model.output == .tenji) return;
    var b: Parts = .empty;
    var k: usize = 0;
    while (k < span.digits.len) : (k += 4) {
        if (span.digits[k] != '1' and span.digits[k] != '2') return;
        if (k != 0) try b.append(l.a, .{ .pron = "sil-s" });
        const year = try cardinal(l.a, span.digits[k .. k + 4], l.model.output);
        try b.appendSlice(l.a, year.items);
    }
    _ = try l.add(span.begin, span.end, b.items, .YEARS_LIST);
}

pub fn populateAll(l: *Lattice) !void {
    const spans = try numeric.findNumericSpans(l.a, l.text.cp[0..l.last], l.model.output != .tenji);
    var i: usize = 0;
    while (i < spans.len) : (i += 1) {
        const span = spans[i];
        if (span.decimal_int) {
            if (i + 1 >= spans.len or spans[i + 1].quantity == null) continue;
            i += 1;
            try decimal(l, span, spans[i]);
        } else if (span.digits.len != 0) try addDigits(l, span);
    }
    if (l.model.output == .tenji) return;
    try populateFractions(l, spans);
    try populateRatios(l, spans);
    for (0..spans.len) |i_span| try basePrefixed(l, spans[i_span..]);
    try @import("time.zig").populate(l, spans);
    try populateDates(l, spans);
    for (spans) |span| {
        if (span.separator == '、' and span.arabic() and !span.decimal_int and span.quantity == null)
            try years(l, span);
    }
    try @import("money.zig").populate(l, spans);
}

test "grouped cardinals and length limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b = try cardinal(a, "123004", .readings);
    const expected = [_]Bytes{ "じゅう", "に", "まん", "さんぜん", "よん" };
    try std.testing.expectEqual(expected.len, b.items.len);
    for (expected, b.items) |sound, p| try std.testing.expectEqualStrings(sound, p.pron);
    try std.testing.expectError(error.NumberTooLong, cardinal(a, "123456789012345678901", .prons));
}
