// Copyright 2026 Google LLC. Adapted from JapaneseMonetaryData,
// JapanesePopulateMoney and JapaneseMonetaryVerbalization.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const bin = @import("binary.zig");
const Trie = @import("trie.zig").Trie;
const lat = @import("lattice.zig");
const nums = @import("numbers.zig");
const Part = lat.Part;
const Parts = std.ArrayList(Part);
const Bytes = []const u8;
const eq = std.mem.eql;
const Allocator = std.mem.Allocator;

const Symbols = struct {
    trie: Trie,
    records: Bytes,

    fn init(a: Allocator, table: bin.Table, field: usize) !Symbols {
        const trie = try Trie.init(a, try table.bytes(field + 1));
        const records = try table.vector(field, 4);
        if (trie.count != records.len / 4) return error.InvalidModel;
        return .{ .trie = trie, .records = records };
    }

    fn match(self: *const Symbols, input: Bytes) ?struct { len: usize, id: u16, country: u8 } {
        var iter = self.trie.prefixes(input);
        var longest = iter.next() orelse return null;
        while (iter.next()) |m| longest = m;
        const rec = self.records[4 * @as(usize, longest.id) ..][0..4];
        return .{ .len = longest.len, .id = std.mem.readInt(u16, rec[0..2], .little), .country = rec[2] };
    }
};

pub const Data = struct {
    table: bin.Table,
    before: Symbols,
    after: Symbols,
    max_len: usize,

    pub fn init(a: Allocator, table: bin.Table) !Data {
        return .{
            .table = table,
            .before = try Symbols.init(a, table, 3),
            .after = try Symbols.init(a, table, 1),
            .max_len = try table.number(u16, 5),
        };
    }
};

fn spelling(pron: Bytes) Bytes {
    inline for (.{ .{ "えん", "円" }, .{ "にほんえん", "日本円" }, .{ "せん", "銭" }, .{ "どる", "ドル" }, .{ "ゆーろ", "ユーロ" }, .{ "ぽんど", "ポンド" }, .{ "せんと", "セント" }, .{ "ぺんす", "ペンス" } }) |pair| {
        if (eq(u8, pron, pair[0])) return pair[1];
    }
    return "";
}

fn unit(a: Allocator, info: bin.Table, country: bool, sub: bool) ![]Part {
    const base: usize = if (sub) 4 else 2;
    const preferred = base + @as(usize, @intFromBool(!country));
    const fallback = base + @as(usize, @intFromBool(country));
    var parts: Parts = .empty;
    if (try info.field(preferred) == null and try info.field(fallback) == null) return &.{};
    const raw = try info.bytes(if (try info.field(preferred) != null) preferred else fallback);
    var it = std.mem.tokenizeScalar(u8, raw, ' ');
    while (it.next()) |p| {
        var item = Part{ .pron = p };
        if (std.mem.findScalar(u8, p, '_')) |split| {
            item.pron = p[0..split];
            const accent = std.fmt.parseInt(u8, p[split + 1 ..], 10) catch return error.InvalidModel;
            item.accents = try a.dupe(u8, &.{accent});
        }
        try parts.append(a, item);
    }
    if (parts.items.len == 1) parts.items[0].spelling = spelling(parts.items[0].pron);
    return parts.items;
}

fn append(a: Allocator, parts: *Parts, number: []const Part, currency: []Part, sub: bool) !void {
    try parts.appendSlice(a, number);
    const tail = &parts.items[parts.items.len - 1];
    const first = &currency[0];
    if (sub and eq(u8, first.pron, "ぺんす") and number.len == 1 and eq(u8, tail.pron, "いち")) {
        first.pron = "ぺにー";
        first.spelling = "ペニー";
    }
    if (eq(u8, first.pron, "えん") and eq(u8, tail.pron, "よん")) tail.pron = "よ";
    if (eq(u8, first.pron, "ぽんど") and eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
    if (sub and (eq(u8, first.pron, "せん") or eq(u8, first.pron, "せんと"))) {
        if (eq(u8, tail.pron, "いち")) tail.pron = "いっ";
        if (eq(u8, tail.pron, "はち")) tail.pron = "はっ";
        if (eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
    }
    try parts.appendSlice(a, currency);
}

const Amount = struct {
    number: []const Part,
    whole: Bytes,
    fraction: Bytes,
    quantity: bool = false,
    prefix: []const Part = &.{},

    fn emit(self: Amount, l: *lat.Lattice, begin: usize, end: usize, id: u16, country_mode: u8) !void {
        const a = l.a;
        const read = l.model.output == .readings;
        const info = try l.model.money.table.element(0, id);
        const has_country = try info.field(2) != null;
        const frac = std.mem.trimEnd(u8, self.fraction, "0");
        const scale: usize = switch (try info.number(u8, 1)) {
            0 => 2,
            1 => 3,
            else => 0,
        };
        const has_sub = self.prefix.len == 0 and frac.len != 0 and frac.len <= scale and !self.quantity;
        const zero = std.mem.trimStart(u8, self.whole, "0").len == 0;
        for ([_]bool{ false, true }) |country| {
            if (if (country) country_mode == 2 or !has_country else country_mode == 1 and has_country) continue;
            const primary = try unit(a, info, country, false);
            if (primary.len == 0) continue;
            if (has_sub or frac.len == 0) {
                const secondary: []Part = if (has_sub) try unit(a, info, country, true) else &.{};
                if (!has_sub or (secondary.len != 0 and !(country and zero and try info.field(4) == null))) {
                    var parts: Parts = .empty;
                    try parts.appendSlice(a, self.prefix);
                    if (!has_sub or !zero) {
                        const num = if (!self.quantity and self.fraction.len > 0) (try nums.cardinal(a, self.whole, read)).items else self.number;
                        try append(a, &parts, num, primary, false);
                    }
                    if (has_sub) {
                        var digits = [_]u8{ '0', '0', '0' };
                        @memcpy(digits[0..frac.len], frac);
                        const sub = try nums.cardinal(a, std.mem.trimStart(u8, digits[0..scale], "0"), read);
                        try append(a, &parts, sub.items, secondary, true);
                    }
                    _ = try l.add(begin, end, parts.items, if (country) "MONEY_WITH_COUNTRY" else "MONEY");
                }
            }
            if (frac.len != 0) {
                var parts: Parts = .empty;
                try parts.appendSlice(a, self.prefix);
                const num = if (!self.quantity and frac.len < self.fraction.len and frac.len > 0) (try nums.decimalParts(l, self.whole, frac)).items else self.number;
                try append(a, &parts, num, primary, false);
                _ = try l.add(begin, end, parts.items, if (country) "MONEY_WITH_COUNTRY_AS_DECIMAL" else "MONEY_AS_DECIMAL");
            }
        }
    }
};

const Extent = struct {
    power: usize = 0,
    end: usize,
};
fn boundary(c: u8) bool {
    return c != 'A' and c != 'H' and c != 'I';
}
fn quantity(l: *lat.Lattice, end: usize) Extent {
    const start = l.skip(end);
    var stop = start;
    while (stop < l.last and l.text.cats[stop] == 'A') stop += 1;
    const s = l.text.slice(start, stop);
    const power: usize = blk: {
        if (eq(u8, s, "k") or eq(u8, s, "THOUSAND") or eq(u8, s, "Thousand") or eq(u8, s, "thousand")) break :blk 3;
        if (s.len == 0) return .{ .end = end };
        const rest = s[1..];
        const short = rest.len == 0;
        const abbreviated = short or eq(u8, rest, "n") or eq(u8, rest, "N");
        const illion = eq(u8, rest, "illion") or eq(u8, rest, "ILLION");
        switch (s[0]) {
            'm', 'M' => if (short or illion) break :blk 6,
            'b', 'B' => if (abbreviated or illion) break :blk 9,
            't', 'T' => if (abbreviated or eq(u8, rest, "rillion") or eq(u8, rest, "RILLION")) break :blk 12,
            else => {},
        }
        return .{ .end = end };
    };
    if (stop < l.last and !boundary(l.text.cats[stop])) return .{ .end = end };
    return .{ .end = stop, .power = power };
}

// Convert the Western magnitude to a Japanese group of four digits, keeping
// fractional digits exact. For example, 3.2 million is read as 320 万.
pub fn scaled(l: *lat.Lattice, whole: Bytes, frac: Bytes, power: usize) !?[]const Part {
    const shift: usize = switch (power) {
        6 => 2,
        7 => 3,
        9 => 1,
        else => 0,
    };
    const group = power - shift;
    const a = l.a;
    const read = l.model.output == .readings;
    const digits = try a.alloc(u8, whole.len + power);
    @memcpy(digits[0..whole.len], whole);
    @memset(digits[whole.len..], '0');
    const n = @min(shift, frac.len);
    @memcpy(digits[whole.len..][0..n], frac[0..n]);
    const rest = std.mem.trimEnd(u8, frac[n..], "0");
    const integral = std.mem.trimStart(u8, digits[0 .. digits.len - if (rest.len == 0) @as(usize, 0) else group], "0");
    if (integral.len > 20) return null;
    if (rest.len == 0) return (try nums.cardinal(a, integral, read)).items;
    var out = try nums.decimalParts(l, integral, rest);
    if (group > 0) {
        const last = &out.items[out.items.len - 1];
        if (eq(u8, last.pron, "にー") or eq(u8, last.pron, "ごー")) last.pron = last.pron[0..3];
        try out.append(a, switch (group) {
            3 => nums.part("せん", "千", 1),
            4 => nums.part("まん", "万", 1),
            8 => nums.part("おく", "億", 0),
            12 => nums.part(if (read) "ちょう" else "ちょー", "兆", 0),
            else => unreachable,
        });
    }
    return out.items;
}

fn range(l: *lat.Lattice, begin: usize, first: Amount, ext: Extent, id: u16, country: u8) !void {
    const t = l.text;
    const marker = l.skip(ext.end);
    if (marker == l.last or (t.cp[marker] != '-' and t.cp[marker] != '~' and t.cp[marker] != '〜')) return;
    const start = l.skip(marker + 1);
    var stop = start;
    while (stop < l.last and @import("text.zig").digit(t.cp[stop])) stop += 1;
    if (stop == start or stop - start > 20) return;
    const whole = t.slice(start, stop);
    var frac: Bytes = "";
    if (stop + 1 < l.last and t.cp[stop] == '.' and @import("text.zig").digit(t.cp[stop + 1])) {
        const dot = stop;
        stop += 1;
        while (stop < l.last and @import("text.zig").digit(t.cp[stop])) stop += 1;
        frac = t.slice(dot + 1, stop);
    }
    const last = quantity(l, stop);
    var prefix: Parts = .empty;
    const number = if (ext.power == 0 and last.power != 0) try scaled(l, first.whole, first.fraction, last.power) orelse return else first.number;
    try prefix.appendSlice(l.a, number);
    try prefix.append(l.a, nums.part("から", "", 0));
    const tail = Amount{ .number = try scaled(l, whole, frac, last.power) orelse return, .whole = whole, .fraction = frac, .quantity = last.power != 0, .prefix = prefix.items };
    try tail.emit(l, begin, last.end, id, country);
}

pub fn populate(l: *lat.Lattice, i: usize, end: usize, number: []const Part, whole: Bytes, fraction: Bytes, has_quantity: bool) !void {
    if (l.model.output == .tenji) return;
    const data = &l.model.money;
    const t = l.text;
    const ext = if (has_quantity) Extent{ .end = end } else quantity(l, end);
    const amount = Amount{
        .number = if (ext.power > 0) try scaled(l, whole, fraction, ext.power) orelse return else number,
        .whole = whole,
        .fraction = fraction,
        .quantity = has_quantity or ext.power != 0,
    };
    const next = l.skip(ext.end);
    const following = t.slice(next, l.last);
    if (data.after.match(following)) |m| {
        var stop = next;
        while (stop < l.last and t.offsets[stop] - t.offsets[next] < m.len) stop += 1;
        if (t.offsets[stop] - t.offsets[next] == m.len and (stop == l.last or boundary(t.cats[stop])))
            try amount.emit(l, i, stop, m.id, m.country);
    }
    if (i == 0) return;
    const prefix = t.slice(0, i);
    const size = @min(prefix.len, data.max_len);
    const rev = try l.a.dupe(u8, prefix[prefix.len - size ..]);
    std.mem.reverse(u8, rev);
    if (data.before.match(rev)) |m| {
        var begin = i;
        while (begin > 0 and t.offsets[i] - t.offsets[begin] < m.len) begin -= 1;
        if (t.offsets[i] - t.offsets[begin] != m.len or (begin > 0 and !boundary(t.cats[begin - 1]))) return;
        while (begin > 0 and t.cats[begin - 1] == 'c') begin -= 1;
        try amount.emit(l, begin, ext.end, m.id, m.country);
        try range(l, begin, amount, ext, m.id, m.country);
    }
}
