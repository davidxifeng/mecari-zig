// Copyright 2026 Google LLC. Adapted from the Mecari semiotic populators.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const Lattice = @import("lattice.zig").Lattice;
const Bytes = []const u8;
const jp = @import("text.zig");
const Part = @import("lattice.zig").Part;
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

pub fn cardinal(a: Allocator, digits: Bytes, reading: bool) !Parts {
    var b: Parts = .empty;
    const hundreds = [_]Bytes{ "", "ひゃく", "にひゃく", "さんびゃく", "よんひゃく", "ごひゃく", "ろっぴゃく", "ななひゃく", "はっぴゃく", if (reading) "きゅうひゃく" else "きゅーひゃく" };
    const thousands = [_]Bytes{ "", "いっせん", "にせん", "さんぜん", "よんせん", "ごせん", "ろくせん", "ななせん", "はっせん", if (reading) "きゅうせん" else "きゅーせん" };
    const groups = [_]Part{ part("", "", 0), part("まん", "万", 1), part("おく", "億", 0), part(if (reading) "ちょう" else "ちょー", "兆", 0), part(if (reading) "けい" else "けー", "京", 1) };
    var group = false;
    if (digits.len > 20) return error.NumberTooLong;
    for (digits, 0..) |byte, i| {
        const d = byte - '0';
        const k = digits.len - i - 1;
        if (d != 0) {
            group = true;
            switch (k % 4) {
                3 => {
                    if (d == 1 and (k == 3 or !eq(u8, digits[i + 1 ..][0..3], "000"))) try b.append(a, part("せん", "千", 1)) else try b.append(a, part(thousands[d], try std.mem.concat(a, u8, &.{ numerals[d], "千" }), if (d == 2 or d == 5) 2 else 3));
                },
                2 => try b.append(a, part(hundreds[d], if (d == 1) "百" else try std.mem.concat(a, u8, &.{ numerals[d], "百" }), ([_]u8{ 0, 2, 3, 1, 1, 3, 4, 2, 4, 1 })[d])),
                1 => {
                    if (d != 1) try b.append(a, digit(d, reading, false));
                    try b.append(a, part(if (reading) "じゅう" else "じゅー", "十", 1));
                },
                else => try b.append(a, digit(d, reading, false)),
            }
        }
        if (k != 0 and k % 4 == 0 and group) {
            const large = groups[k / 4];
            if (k >= 12 and (d != 0 or eq(u8, b.items[b.items.len - 1].spelling, "十"))) {
                const last = &b.items[b.items.len - 1];
                const p: Bytes = switch (d) {
                    0 => "じゅっ",
                    1 => "いっ",
                    6 => if (k == 16) "ろっ" else last.pron,
                    8 => "はっ",
                    else => last.pron,
                };
                last.* = part(try std.mem.concat(a, u8, &.{ p, large.pron }), try std.mem.concat(a, u8, &.{ last.spelling, large.spelling }), ([_]u8{ 0, 0, 1, 1, 1, 0, 0, 2, 0, 0 })[d]);
            } else try b.append(a, large);
            group = false;
        }
    }
    if (b.items.len == 0) try b.append(a, digit(0, reading, false));
    return b;
}

fn alternatives(l: *Lattice, i: usize, end: usize, parts: []Part, kind: Bytes, short: Bytes) !void {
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

fn unit(c: u21) ?u128 {
    return switch (c) {
        '十', '拾' => 10,
        '百' => 100,
        '千' => 1000,
        '万', '萬' => 10000,
        '億' => 100000000,
        '兆' => 1000000000000,
        '京' => 10000000000000000,
        else => null,
    };
}
/// Parse descending base-ten powers inside descending groups of four digits.
/// Preserve plain digit runs for the serial-number and leading-zero paths.
pub fn mixedValue(cps: []const u21) ?struct { value: u128, len: usize } {
    var total: u128 = 0;
    var group: u128 = 0;
    var digits: u128 = 0;
    var small: u128 = 10000;
    var large: u128 = 100000000000000000000;
    var any = false;
    var len: usize = 0;
    var pending = false;
    for (cps) |cp| {
        if (digitValue(cp)) |d| {
            if (digits >= 10000000000000000000) return null;
            digits = digits * 10 + d;
            pending = true;
        } else if (cp == ',' and pending and groupEnd(cps, len) != null) {
            len += 1;
            continue;
        } else if (unit(cp)) |u| {
            if (u < 10000) {
                if (u >= small or digits > 9) break;
                group += u * (if (pending) digits else 1);
                small = u;
            } else {
                if (u >= large or (group == 0 and !pending) or group + digits >= 100000000000000000000 / u) break;
                total += (group + digits) * u;
                group = 0;
                small = 10000;
                large = u;
            }
            any = true;
            digits = 0;
            pending = false;
        } else break;
        len += 1;
    }
    const value = total + group + digits;
    if (!any or value >= 100000000000000000000) return null;
    return .{ .value = value, .len = len };
}
fn addDigits(l: *Lattice, i: usize, end: usize, digits: Bytes, arabic: bool) !void {
    const a = l.a;
    const reading = l.model.output == .readings;
    if (digits.len <= 20 and (digits[0] != '0' or digits.len <= 2)) {
        const b = try cardinal(a, digits, reading);
        if (l.model.output == .tenji and digits.len > 1) {
            for (b.items) |*p| if (eq(u8, p.pron, "きゅー")) {
                p.pron = "きゅう";
            };
        }
        _ = try l.add(i, end, b.items, if (end - l.skip(i) == 1) "INTEGER_OR_DIGIT" else "INTEGER");
        try @import("money.zig").populate(l, i, end, b.items, digits, "", false);
    }
    const has_zero = std.mem.findScalar(u8, digits, '0') != null;
    for (0..3) |variant| {
        if (variant == 0 and digits.len == 1 and digits[0] != '2' and digits[0] != '5') continue;
        if (variant > 0 and !has_zero) continue;
        const parts = try a.alloc(Part, digits.len);
        for (parts, digits) |*p, c| {
            p.* = if (c != '0' or variant == 0) digit(c - '0', reading, true) else if (variant == 1) part(if (l.model.output == .prons) "れー" else "れい", "零", 1) else part("まる", "丸", 0);
        }
        try alternatives(l, i, end, parts, ([_]Bytes{ "DIGITS", "DIGITS_ZERO_REI", "DIGITS_ZERO_MARU" })[variant], ([_]Bytes{ "DIGITS_S", "DIGITS_ZERO_REI_S", "DIGITS_ZERO_MARU_S" })[variant]);
    }
    if (arabic and (digits.len > 1 or digits[0] != '0')) {
        const en = [_]Bytes{ "ぜろ", "わん", "つー", "すりー", "ふぉー", "ふぁいぶ", "しっくす", "せぶん", "えいと", "ないん" };
        const spell = [_]Bytes{ "ゼロ", "ワン", "ツー", "スリー", "フォー", "ファイブ", "シックス", "セブン", "エイト", "ナイン" };
        const parts = try a.alloc(Part, digits.len);
        for (parts, digits) |*p, c| p.* = part(en[c - '0'], spell[c - '0'], if (c == '3') 2 else 1);
        _ = try l.add(i, end, parts, "DIGITS_EN");
    }
}

pub fn decimalParts(l: *Lattice, whole: Bytes, frac: Bytes) !Parts {
    const a = l.a;
    const reading = l.model.output == .readings;
    var b = try cardinal(a, whole, reading);
    if (l.model.output == .tenji) for (b.items) |*p| {
        if (eq(u8, p.pron, "きゅー")) p.pron = "きゅう";
    };
    const last = &b.items[b.items.len - 1];
    const zero = part(if (l.model.output == .prons) "れー" else "れい", "零", 1);
    const use_rei = eq(u8, last.pron, "ぜろ");
    if (use_rei) last.* = zero;
    if (eq(u8, last.pron, "に") or eq(u8, last.pron, "ご")) last.pron = if (eq(u8, last.pron, "に")) "にー" else "ごー";
    if (eq(u8, last.pron, "いち") or eq(u8, last.pron, "はち") or eq(u8, last.spelling, "十")) last.pron = try std.mem.concat(a, u8, &.{ last.pron[0 .. last.pron.len - 3], "っ" });
    try b.append(a, part("てん", "点", 0));
    for (frac) |c| try b.append(a, if (c == '0' and use_rei) zero else digit(c - '0', l.model.output != .prons, frac.len > 1));
    return b;
}
fn decimal(l: *Lattice, i: usize, end: usize, whole: Bytes, frac: Bytes) !usize {
    const a = l.a;
    const reading = l.model.output == .readings;
    var b = try decimalParts(l, whole, frac);
    var stop = end;
    if (l.model.output != .tenji and end < l.last) {
        if (unit(l.text.cp[end])) |u| {
            if (u >= 100) {
                const next = if (end + 1 < l.last) unit(l.text.cp[end + 1]) orelse 0 else 0;
                const exponent: usize = if (u == 100 and next == 10000) 6 else if (u == 1000 and next == 10000) 7 else 0;
                if (exponent != 0) {
                    if (try @import("money.zig").scaled(l, whole, frac, exponent)) |scaled| {
                        b = try Parts.initCapacity(a, scaled.len);
                        b.appendSliceAssumeCapacity(scaled);
                        stop += 2;
                    }
                } else {
                    const p = &b.items[b.items.len - 1];
                    const d = frac[frac.len - 1] - '0';
                    if (eq(u8, p.pron, "にー") or eq(u8, p.pron, "ごー")) p.pron = p.pron[0..3];
                    if (u == 1000 and d == 1) {
                        p.* = part("いっせん", "一千", 3);
                    } else if ((u == 100 and (d == 3 or d == 6 or d == 8)) or (u == 1000 and (d == 3 or d == 8))) {
                        p.* = (try cardinal(a, try std.fmt.allocPrint(a, "{d}", .{u * d}), reading)).items[0];
                    } else {
                        try b.append(a, switch (u) {
                            100 => part("ひゃく", "百", 2),
                            1000 => part("せん", "千", 1),
                            10000 => part("まん", "万", 1),
                            100000000 => part("おく", "億", 0),
                            1000000000000 => part(if (reading) "ちょう" else "ちょー", "兆", 0),
                            10000000000000000 => part(if (reading) "けい" else "けー", "京", 1),
                            else => unreachable,
                        });
                    }
                    stop += 1;
                }
            }
        }
    }
    try alternatives(l, i, stop, b.items, "DECIMAL", "DECIMAL_S");
    try @import("money.zig").populate(l, i, stop, b.items, whole, frac, end != stop);
    return stop;
}
pub const Span = struct {
    begin: usize,
    start: usize,
    end: usize,
    digits: Bytes,
    decimal: bool = false,
    arabic: bool = true,

    fn asYear(s: Span) bool {
        return s.digits.len >= 2 and s.digits.len <= 4 and (s.digits[0] != '0' or (s.digits.len == 2 and s.digits[1] != '0'));
    }
    fn simple(s: Span) bool {
        return s.arabic and !s.decimal and s.digits.len <= 20 and (s.digits.len == 1 or s.digits[0] != '0');
    }
    pub fn value(s: Span) usize {
        return std.fmt.parseInt(usize, s.digits, 10) catch std.math.maxInt(usize);
    }
};
fn date(l: *Lattice, year: ?Span, month: Span, maybe_day: ?Span, era: ?Part, kind: Bytes) !void {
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
        try b.appendSlice(a, (try cardinal(a, y.digits, read)).items);
        if (y.value() % 10 == 4) b.items[b.items.len - 1] = part("よ", "", 1);
        try b.append(a, part("ねん", "年", 0));
    }
    var m = try cardinal(a, month.digits, read);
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
            const d = try cardinal(a, day.digits, read);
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
    if (c < 128 and year.start >= 2 and (l.text.cats[year.start - 2] == 'A' or jp.digit(l.text.cp[year.start - 2]))) return null;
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
fn dates(l: *Lattice, spans: []const Span) !void {
    const left = spans[0];
    const right = spans[1];
    if (right.start != left.end + 1) return;
    const cp = l.text.cp;
    const sep = cp[left.end];
    if (sep != '/' and sep != '-' and sep != '.') return;
    if (left.start >= 2 and blocked(sep, cp[left.start - 1]) and jp.digit(cp[left.start - 2])) return;
    if (right.end + 1 < l.last and blocked(sep, cp[right.end]) and jp.digit(cp[right.end + 1])) {
        if (spans.len < 3 or cp[right.end] != sep or spans[2].start != right.end + 1) return;
        const third = spans[2];
        if (third.end + 1 < l.last and blocked(sep, cp[third.end]) and jp.digit(cp[third.end + 1])) return;
        const era = regnalEra(l, left);
        if (era == null and left.digits.len + right.digits.len + third.digits.len == 3) return;
        if (era != null and sep != '/') try date(l, left, right, third, era, "DATE_RYMD");
        if (left.asYear()) try date(l, left, right, third, null, "DATE_YMD");
        if (third.asYear()) {
            try date(l, third, right, left, null, "DATE_DMY");
            try date(l, third, left, right, null, "DATE_MDY");
        }
    } else {
        try date(l, null, left, right, null, "DATE_MD");
        if (left.digits.len == 1 and right.digits.len == 1) return;
        try date(l, null, right, left, null, "DATE_DM");
        if (right.asYear()) try date(l, right, left, null, null, "DATE_MY");
        if (left.asYear() and left.digits.len > 2) try date(l, left, right, null, null, "DATE_YM");
    }
}
fn fraction(l: *Lattice, begin: usize, end: usize, whole: ?Span, num: Bytes, den: Bytes) !void {
    const a = l.a;
    const read = l.model.output == .readings;
    var b: Parts = .empty;
    if (whole) |w| {
        b = try cardinal(a, w.digits, read);
        try b.append(a, part("と", "", 0));
    }
    try b.appendSlice(a, (try cardinal(a, den, read)).items);
    try b.append(a, part("ぶん", "分", 0));
    try b.append(a, part("の", "", 0));
    try b.appendSlice(a, (try cardinal(a, num, read)).items);
    _ = try l.add(if (whole) |w| w.begin else begin, end, b.items, "FRACTION");
}
fn ratioSep(c: u21) bool {
    return c == ':' or c == '∶' or c == '-';
}
fn slash(c: u21) bool {
    return c == '/' or c == '⁄';
}
fn basePrefixed(l: *Lattice, left: Span) !void {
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
    _ = try l.add(left.begin, end, b.items, "BASE_PREFIXED_DIGITS");
}
fn compound(l: *Lattice, spans: []const Span) !void {
    const t = l.text;
    const a = l.a;
    const read = l.model.output == .readings;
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
        while (cursor < spans.len and spans[cursor].end <= k) cursor += 1;
        var begin = k;
        while (begin > 0 and t.cats[begin - 1] == 'c') begin -= 1;
        const whole = if (cursor > 0 and spans[cursor - 1].end == begin and spans[cursor - 1].simple()) spans[cursor - 1] else null;
        try fraction(l, begin, k + 1, whole, frac[0..1], frac[1..]);
    }
    for (spans, 0..) |left, j| {
        try basePrefixed(l, left);
        if (j + 1 == spans.len) break;
        const right = spans[j + 1];
        try dates(l, spans[j..]);
        if (right.start == left.end + 1 and t.cp[left.end] == ':') try @import("time.zig").populate(l, spans[j..]);
        if (!left.simple() or !right.simple()) continue;
        const sep = if (right.start == left.end + 1) t.cp[left.end] else if (right.start == left.end + 3 and t.cp[left.end] == ' ' and t.cp[right.start - 1] == ' ') t.cp[left.end + 1] else continue;
        const prev = if (left.begin == 0) 0 else t.cp[left.begin - 1];
        const stop = l.skip(right.end);
        const next = if (stop >= l.last) 0 else t.cp[stop];
        if (slash(sep) and !slash(prev) and !slash(next)) {
            const whole = if (j > 0 and spans[j - 1].simple() and spans[j - 1].end == left.begin and (spans[j - 1].start == 0 or !slash(t.cp[spans[j - 1].start - 1]))) spans[j - 1] else null;
            try fraction(l, left.begin, right.end, whole, left.digits, right.digits);
        } else if (ratioSep(sep) and !ratioSep(prev) and !ratioSep(next) and !(next == '.' and stop + 1 < l.last and jp.digit(t.cp[stop + 1]))) {
            var b = try cardinal(a, left.digits, read);
            const tail = &b.items[b.items.len - 1];
            if (eq(u8, tail.pron, "いち")) tail.pron = "いっ";
            if (eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
            const zero = part(if (read) "れい" else "れー", "零", 1);
            if (left.digits[0] == '0') tail.* = zero;
            try b.append(a, part("たい", "対", 1));
            try b.appendSlice(a, (try cardinal(a, right.digits, read)).items);
            if (right.digits[0] == '0') b.items[b.items.len - 1] = zero;
            _ = try l.add(left.begin, right.end, b.items, "RATIO");
        }
    }
}

fn groupEnd(cp: []const u21, sep: usize) ?usize {
    var end = sep + 1;
    while (end < cp.len and end <= sep + 5 and jp.digit(cp[end])) end += 1;
    if (end - sep != 4 and end - sep != 5) return null;
    return end;
}
fn years(l: *Lattice, span: Span) !void {
    if (span.digits.len % 4 != 0 or span.digits.len < 8 or l.model.output == .tenji) return;
    var b: Parts = .empty;
    var k: usize = 0;
    while (k < span.digits.len) : (k += 4) {
        if (span.digits[k] != '1' and span.digits[k] != '2') return;
        if (k != 0) try b.append(l.a, .{ .pron = "sil-s" });
        const year = try cardinal(l.a, span.digits[k .. k + 4], l.model.output == .readings);
        try b.appendSlice(l.a, year.items);
    }
    _ = try l.add(span.begin, span.end, b.items, "YEARS_LIST");
}

pub fn populateAll(l: *Lattice) !void {
    const t = l.text;
    var i: usize = 0;
    var spans: std.ArrayList(Span) = .empty;
    while (i < l.last) {
        const start = l.skip(i);
        if (l.model.output != .tenji) if (mixedValue(t.cp[start..l.last])) |mixed| {
            const digits = try std.fmt.allocPrint(l.a, "{d}", .{mixed.value});
            const end = start + mixed.len;
            if (end + 1 < l.last and t.cp[end] == '.' and jp.digit(t.cp[end + 1])) {
                var stop = end + 2;
                while (stop < l.last and jp.digit(t.cp[stop])) stop += 1;
                i = try decimal(l, i, stop, digits, t.slice(end + 1, stop));
                continue;
            }
            const parts = try cardinal(l.a, digits, l.model.output == .readings);
            _ = try l.add(i, end, parts.items, "INTEGER");
            try @import("money.zig").populate(l, i, end, parts.items, digits, "", false);
            i = end;
            continue;
        };
        const arabic = jp.digit(t.cp[start]);
        if (!arabic and (l.model.output == .tenji or digitValue(t.cp[start]) == null)) {
            i = start + 1;
            continue;
        }
        var end = start;
        var digits: std.ArrayList(u8) = .empty;
        var separator: u21 = 0;
        while (end < l.last) {
            const c = t.cp[end];
            if (arabic and (c == ',' or c == '、') and t.cp[start] != '0' and
                (if (separator == 0) end - start <= 4 else separator == c) and groupEnd(t.cp, end) != null and
                (start == 0 or (t.cp[start - 1] != c and unit(t.cp[start - 1]) == null)))
            {
                separator = c;
                end += 1;
                continue;
            }
            if (jp.digit(t.cp[end]) != arabic) break;
            const d = digitValue(t.cp[end]) orelse break;
            try digits.append(l.a, d + '0');
            end += 1;
        }
        const span = Span{ .begin = i, .start = start, .end = end, .digits = digits.items, .arabic = arabic };
        if (digits.items.len <= 20 and (digits.items.len == 1 or digits.items[0] != '0') and end + 1 < l.last and
            (t.cp[end] == '.' or t.cp[end] == '・') and (start == 0 or t.cp[start - 1] != t.cp[end]) and digitValue(t.cp[end + 1]) != null)
        {
            const decimal_arabic = jp.digit(t.cp[end + 1]);
            var stop = end + 1;
            var frac: std.ArrayList(u8) = .empty;
            while (stop < l.last and jp.digit(t.cp[stop]) == decimal_arabic) : (stop += 1) {
                const d = digitValue(t.cp[stop]) orelse break;
                try frac.append(l.a, d + '0');
            }
            const valid_dot = t.cp[end] == '.' or !decimal_arabic or (stop < l.last and t.cp[stop] == '%');
            const repeated = stop + 1 < l.last and t.cp[stop] == t.cp[end] and digitValue(t.cp[stop + 1]) != null;
            if (valid_dot and !repeated and (decimal_arabic or l.model.output != .tenji)) {
                var integer = span;
                integer.decimal = true;
                try spans.append(l.a, integer);
                try spans.append(l.a, .{ .begin = end + 1, .start = end + 1, .end = stop, .digits = frac.items, .decimal = true, .arabic = decimal_arabic });
                i = try decimal(l, i, stop, digits.items, frac.items);
                continue;
            }
        }
        try addDigits(l, i, end, digits.items, arabic);
        if (separator == '、') try years(l, span);
        try spans.append(l.a, span);
        i = end;
    }
    if (l.model.output != .tenji) try compound(l, spans.items);
}

test "grouped cardinals and length limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b = try cardinal(a, "123004", true);
    const expected = [_]Bytes{ "じゅう", "に", "まん", "さんぜん", "よん" };
    try std.testing.expectEqual(expected.len, b.items.len);
    for (expected, b.items) |sound, p| try std.testing.expectEqualStrings(sound, p.pron);
    try std.testing.expectError(error.NumberTooLong, cardinal(a, "123456789012345678901", false));
}
