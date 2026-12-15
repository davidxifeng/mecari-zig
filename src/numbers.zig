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

fn part(pron: Bytes, spelling: Bytes, accent: u8) Part {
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

fn cardinal(a: Allocator, digits: Bytes, reading: bool) !Parts {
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

fn yenParts(a: Allocator, number: []const Part) ![]Part {
    const parts = try a.alloc(Part, number.len + 1);
    @memcpy(parts[0..number.len], number);
    const last = &parts[number.len - 1];
    if (eq(u8, last.pron, "よん")) last.pron = "よ";
    parts[number.len] = part("えん", "円", 1);
    return parts;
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
fn addMoney(l: *Lattice, i: usize, end: usize, number: []const Part, kind: Bytes) !void {
    if (l.model.output == .tenji) return;
    const a = l.a;
    const t = l.text;
    if (end < l.last and t.cp[end] == '円') {
        _ = try l.add(i, end + 1, try yenParts(a, number), kind);
    }
    const start = l.skip(i);
    const dollar = part("どる", "ドル", 1);
    const euro = Part{ .pron = "ゆーろ", .spelling = "ユーロ" };
    if (start > 0) {
        const c = t.cp[start - 1];
        const suffix = switch (c) {
            '¥', '￥' => part("えん", "円", 1),
            '$' => dollar,
            '€' => euro,
            '£' => part("ぽんど", "ポンド", 1),
            else => null,
        };
        if (suffix) |s| {
            var j = start - 1;
            while (j > 0 and t.cats[j - 1] == 'c') j -= 1;
            const parts = try l.a.alloc(Part, number.len + 1);
            @memcpy(parts[0..number.len], number);
            const last = &parts[number.len - 1];
            if (eq(u8, s.pron, "えん") and eq(u8, last.pron, "よん")) last.pron = "よ";
            if (c == '£' and eq(u8, last.pron, "じゅー")) last.pron = "じゅっ";
            parts[number.len] = s;
            _ = try l.add(j, end, parts, kind);
        }
    }
    inline for (.{ dollar, euro }) |suffix| {
        if (std.mem.startsWith(u8, t.slice(end, l.last), suffix.spelling)) {
            const parts = try a.alloc(Part, number.len + 1);
            @memcpy(parts[0..number.len], number);
            parts[number.len] = suffix;
            _ = try l.add(i, end + suffix.spelling.len / 3, parts, kind);
        }
    }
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
        try addMoney(l, i, end, b.items, "MONEY");
    }
    const has_zero = std.mem.findScalar(u8, digits, '0') != null;
    for (0..3) |variant| {
        if (variant == 0 and digits.len == 1 and digits[0] != '2' and digits[0] != '5') continue;
        if (variant > 0 and !has_zero) continue;
        const parts = try a.alloc(Part, digits.len);
        for (parts, digits) |*p, c| {
            p.* = if (c != '0' or variant == 0) digit(c - '0', l.model.output != .prons, true) else if (variant == 1) part(if (l.model.output == .prons) "れー" else "れい", "零", 1) else part("まる", "丸", 0);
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

fn decimal(l: *Lattice, i: usize, end: usize, whole: Bytes, frac: Bytes) !usize {
    const a = l.a;
    const reading = l.model.output == .readings;
    var b = try cardinal(a, whole, reading);
    const last = &b.items[b.items.len - 1];
    const zero = part(if (l.model.output == .prons) "れー" else "れい", "零", 1);
    const use_rei = eq(u8, last.pron, "ぜろ");
    if (use_rei) last.* = zero;
    if (eq(u8, last.pron, "に") or eq(u8, last.pron, "ご")) last.pron = if (eq(u8, last.pron, "に")) "にー" else "ごー";
    if (eq(u8, last.pron, "いち") or eq(u8, last.pron, "はち") or eq(u8, last.spelling, "十")) last.pron = try std.mem.concat(a, u8, &.{ last.pron[0 .. last.pron.len - 3], "っ" });
    try b.append(a, part("てん", "点", 0));
    for (frac) |c| try b.append(a, if (c == '0' and use_rei) zero else digit(c - '0', l.model.output != .prons, frac.len > 1));
    var stop = end;
    if (l.model.output != .tenji and end < l.last) {
        if (unit(l.text.cp[end])) |u| {
            if (u >= 10000) {
                const p = &b.items[b.items.len - 1];
                if (eq(u8, p.pron, "にー") or eq(u8, p.pron, "ごー")) p.pron = p.pron[0..3];
                const group = try cardinal(a, try std.fmt.allocPrint(a, "{d}", .{u}), reading);
                try b.append(a, group.items[group.items.len - 1]);
                stop += 1;
            }
        }
        if (l.text.cp[end] == '円' and frac.len <= 2) {
            const main = try cardinal(a, whole, reading);
            var money: Parts = .empty;
            try money.appendSlice(a, try yenParts(a, main.items));
            const sub = try cardinal(a, if (frac.len == 2) frac else try std.mem.concat(a, u8, &.{ frac, "0" }), reading);
            const tail = &sub.items[sub.items.len - 1];
            if (eq(u8, tail.pron, "いち") or eq(u8, tail.pron, "はち") or eq(u8, tail.spelling, "十"))
                tail.pron = try std.mem.concat(a, u8, &.{ tail.pron[0 .. tail.pron.len - 3], "っ" });
            try money.appendSlice(a, sub.items);
            try money.append(a, part("せん", "銭", 1));
            _ = try l.add(i, end + 1, money.items, "MONEY");
        }
    }
    try alternatives(l, i, stop, b.items, "DECIMAL", "DECIMAL_S");
    try addMoney(l, i, stop, b.items, "MONEY_AS_DECIMAL");
    return stop;
}
const Span = struct {
    begin: usize,
    start: usize,
    end: usize,
    digits: Bytes,
    fn value(s: Span) usize {
        return std.fmt.parseInt(usize, s.digits, 10) catch std.math.maxInt(usize);
    }
};
fn date(l: *Lattice, year: ?Span, month: Span, day: Span) !void {
    const mm = month.value();
    const dd = day.value();
    if (mm < 1 or mm > 12 or dd < 1 or dd > 31) return;
    const read = l.model.output == .readings;
    const a = l.a;
    var b: Parts = .empty;
    if (year) |y| {
        b = try cardinal(a, y.digits, read);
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
    switch (dd) {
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
    }
    _ = try l.add(if (year) |y| y.begin else month.begin, day.end, b.items, if (year != null) "DATE_YMD" else "DATE_MD");
}
fn compound(l: *Lattice, spans: []const Span) !void {
    const a = l.a;
    const read = l.model.output == .readings;
    for (spans, 0..) |left, j| {
        if (j + 1 >= spans.len or left.digits.len > 20) continue;
        const right = spans[j + 1];
        if (right.start != left.end + 1 or right.digits.len > 20) continue;
        const sep = l.text.cp[left.end];
        if (sep == '/' or sep == '-' or sep == '.') {
            if (j + 2 < spans.len and left.digits.len == 4 and spans[j + 2].start == right.end + 1 and l.text.cp[right.end] == sep)
                try date(l, left, right, spans[j + 2]);
            if (sep == '/' and right.value() != 0) {
                if (left.digits.len <= 2 and right.digits.len <= 2) try date(l, null, left, right);
                var b = try cardinal(a, right.digits, read);
                try b.append(a, part("ぶん", "分", 0));
                try b.append(a, part("の", "", 0));
                try b.appendSlice(a, (try cardinal(a, left.digits, read)).items);
                _ = try l.add(left.begin, right.end, b.items, "FRACTION");
            }
        }
        if (sep == ':') {
            var b = try cardinal(a, left.digits, read);
            try b.append(a, part("たい", "対", 1));
            try b.appendSlice(a, (try cardinal(a, right.digits, read)).items);
            _ = try l.add(left.begin, right.end, b.items, "RATIO");
            const h = left.value();
            const m = right.value();
            if (h > 32 or m > 60 or right.digits.len != 2) continue;
            var time = try cardinal(a, left.digits, read);
            const hour = &time.items[time.items.len - 1];
            if (h == 0) hour.* = part(if (read) "れい" else "れー", "零", 1) else hour.* = switch (h % 10) {
                4 => part("よ", "四", 0),
                7 => part("しち", "七", 1),
                9 => part("く", "九", 0),
                else => hour.*,
            };
            try time.append(a, part("じ", "時", 0));
            if (m != 0) {
                const mins = try cardinal(a, right.digits, read);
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
            var stop = right.end;
            if (j + 2 < spans.len) {
                const sec = spans[j + 2];
                if (sec.start == stop + 1 and l.text.cp[stop] == ':' and sec.digits.len == 2 and sec.value() <= 60) {
                    try time.appendSlice(a, (try cardinal(a, sec.digits, read)).items);
                    try time.append(a, part(if (read) "びょう" else "びょー", "秒", 1));
                    stop = sec.end;
                }
            }
            _ = try l.add(left.begin, stop, time.items, "TIME_OF_DAY_24");
        }
    }
}
pub fn populateAll(l: *Lattice) !void {
    const t = l.text;
    var i: usize = 0;
    var spans: std.ArrayList(Span) = .empty;
    while (i < l.last) {
        const start = l.skip(i);
        if (l.model.output != .tenji) if (mixedValue(t.cp[start..l.last])) |mixed| {
            const digits = try std.fmt.allocPrint(l.a, "{d}", .{mixed.value});
            const parts = try cardinal(l.a, digits, l.model.output == .readings);
            const end = start + mixed.len;
            _ = try l.add(i, end, parts.items, "INTEGER");
            try addMoney(l, i, end, parts.items, "MONEY");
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
        while (end < l.last) {
            if (arabic and t.cp[end] == ',' and end + 3 < l.last and jp.digit(t.cp[end + 1]) and jp.digit(t.cp[end + 2]) and jp.digit(t.cp[end + 3]) and (end + 4 == l.last or !jp.digit(t.cp[end + 4]))) {
                end += 1;
                continue;
            }
            if (jp.digit(t.cp[end]) != arabic) break;
            const d = digitValue(t.cp[end]) orelse break;
            try digits.append(l.a, d + '0');
            end += 1;
        }
        if (arabic and end + 1 < l.last and t.cp[end] == '.' and jp.digit(t.cp[end + 1]) and digits.items.len <= 20) {
            var stop = end + 2;
            while (stop < l.last and jp.digit(t.cp[stop])) stop += 1;
            i = try decimal(l, i, stop, digits.items, t.slice(end + 1, stop));
            continue;
        }
        try addDigits(l, i, end, digits.items, arabic);
        try spans.append(l.a, .{ .begin = i, .start = start, .end = end, .digits = digits.items });
        i = end;
    }
    if (l.model.output != .tenji) try compound(l, spans.items);
}

test "grouped cardinals and yen have distinct final readings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b = try cardinal(a, "123004", true);
    const expected = [_]Bytes{ "じゅう", "に", "まん", "さんぜん", "よん" };
    try std.testing.expectEqual(expected.len, b.items.len);
    for (expected, b.items) |sound, p| try std.testing.expectEqualStrings(sound, p.pron);
    const amount = try yenParts(a, b.items);
    try std.testing.expectEqualStrings("よ", amount[4].pron);
    try std.testing.expectEqualStrings("えん", amount[5].pron);
    try std.testing.expectEqualStrings("よん", b.items[4].pron);
    try std.testing.expectError(error.NumberTooLong, cardinal(a, "123456789012345678901", false));
}
