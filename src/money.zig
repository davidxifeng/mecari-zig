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

fn spelling(code: Bytes, pron: Bytes, sub: bool) Bytes {
    if (eq(u8, code, "JPY")) {
        if (sub) return "銭";
        if (eq(u8, pron, "にほんえん")) return "日本円";
        if (eq(u8, pron, "えん")) return "円";
    } else if (sub) {
        if (eq(u8, pron, "せんと")) return "セント";
        if (eq(u8, pron, "ぺんす")) return "ペンス";
    } else {
        if (eq(u8, pron, "どる")) return "ドル";
        if (eq(u8, pron, "ぽんど")) return "ポンド";
        if (eq(u8, pron, "ゆーろ")) return "ユーロ";
    }
    return "";
}

fn unit(a: Allocator, info: bin.Table, country: bool, sub: bool) ![]Part {
    const base: usize = if (sub) 4 else 2;
    const preferred = base + @as(usize, @intFromBool(!country));
    const fallback = base + @as(usize, @intFromBool(country));
    var parts: Parts = .empty;
    if (try info.field(preferred) == null and try info.field(fallback) == null) {
        if (sub) return &.{};
        // VerbalizeUnit spells an otherwise unknown ISO 4217 code.
        const code = try info.bytes(0);
        for (code, 0..) |c, i| {
            if (!std.ascii.isAlphabetic(c)) return &.{};
            const pron = @import("foreign.zig").letters[std.ascii.toUpper(c) - 'A'];
            try parts.append(a, nums.part(pron, code[i..][0..1], 1));
        }
        return parts.items;
    }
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
    if (parts.items.len == 1) parts.items[0].spelling = spelling(try info.bytes(0), parts.items[0].pron, sub);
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
    if (!sub and eq(u8, first.pron, "えん") and eq(u8, tail.pron, "よん")) tail.pron = "よ";
    if (!sub and eq(u8, first.pron, "ぽんど") and eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
    if (sub and (eq(u8, first.pron, "せん") or eq(u8, first.pron, "せんと"))) {
        if (eq(u8, tail.pron, "いち")) tail.pron = "いっ";
        if (eq(u8, tail.pron, "はち")) tail.pron = "はっ";
        if (eq(u8, tail.pron, "じゅー")) tail.pron = "じゅっ";
    }
    try parts.appendSlice(a, currency);
}

const Amount = struct {
    end: usize,
    whole: Bytes,
    fraction: Bytes,
    magnitude: []const u21,

    const Options = struct { kind: Bytes, country: bool, allow_subunits: bool };

    fn asSubunits(self: Amount, info: bin.Table, digits: *[3]u8) !?Bytes {
        const scale: usize = switch (try info.number(u8, 1)) {
            0 => 2,
            1 => 3,
            else => return null,
        };
        const frac = std.mem.trimEnd(u8, self.fraction, "0");
        if (frac.len > scale) return null;
        @memcpy(digits[0..frac.len], frac);
        @memset(digits[frac.len..scale], '0');
        return std.mem.trimStart(u8, digits[0..scale], "0");
    }

    fn getVerbalizationOptions(self: Amount, info: bin.Table, mode: u8, allow_subunits: bool, out: *[4]Options) ![]const Options {
        const frac = std.mem.trimEnd(u8, self.fraction, "0").len > 0;
        const whole = !frac or std.mem.trimStart(u8, self.whole, "0").len != 0;
        var digits: [3]u8 = undefined;
        const sub = allow_subunits and frac and self.magnitude.len == 0 and try self.asSubunits(info, &digits) != null;
        const country = try info.field(2) != null;
        const sub_country = try info.field(4) != null;
        var options = std.ArrayList(Options).initBuffer(out);
        if (mode != 1 or !country) {
            if (sub or !frac) options.appendAssumeCapacity(.{ .kind = "MONEY", .country = false, .allow_subunits = true });
            if (frac) options.appendAssumeCapacity(.{ .kind = "MONEY_AS_DECIMAL", .country = false, .allow_subunits = false });
        }
        if (mode != 2) {
            if ((sub and (if (whole) country else sub_country)) or (!frac and country))
                options.appendAssumeCapacity(.{ .kind = "MONEY_WITH_COUNTRY", .country = true, .allow_subunits = true });
            if (country and frac) options.appendAssumeCapacity(.{ .kind = "MONEY_WITH_COUNTRY_AS_DECIMAL", .country = true, .allow_subunits = false });
        }
        return options.items;
    }

    fn verbalizeMonetary(self: Amount, l: *lat.Lattice, info: bin.Table, option: Options, parts: *Parts) !bool {
        const a = l.a;
        const whole = std.mem.trimStart(u8, self.whole, "0");
        const has_subunit = try info.field(4) != null or try info.field(5) != null;
        if (option.allow_subunits and has_subunit and self.magnitude.len == 0 and std.mem.trimEnd(u8, self.fraction, "0").len > 0) {
            var digits: [3]u8 = undefined;
            if (try self.asSubunits(info, &digits)) |subunits| {
                if (whole.len != 0) {
                    if (whole.len > 20) return false;
                    const num = try nums.cardinal(a, whole, l.model.output);
                    const primary = try unit(a, info, option.country, false);
                    if (primary.len == 0) return false;
                    try append(a, parts, num.items, primary, false);
                }
                const sub = try nums.cardinal(a, subunits, l.model.output);
                const secondary = try unit(a, info, option.country, true);
                if (secondary.len == 0) return false;
                try append(a, parts, sub.items, secondary, true);
                return true;
            }
        }
        const number = try nums.verbalize(l, if (whole.len == 0) "0" else whole, self.fraction, self.magnitude, true) orelse return false;
        const primary = try unit(a, info, option.country, false);
        if (primary.len == 0) return false;
        try append(a, parts, number, primary, false);
        return true;
    }

    fn emit(self: Amount, l: *lat.Lattice, begin: usize, end: usize, id: u16, mode: u8, prefix: []const Part) !void {
        const info = try l.model.money.table.element(0, id);
        var options: [4]Options = undefined;
        for (try self.getVerbalizationOptions(info, mode, prefix.len == 0, &options)) |option| {
            var parts: Parts = .empty;
            try parts.appendSlice(l.a, prefix);
            if (try self.verbalizeMonetary(l, info, option, &parts)) _ = try l.add(begin, end, parts.items, option.kind);
        }
    }
};

const Extent = struct {
    magnitude: []const u21 = &.{},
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
    return .{ .end = stop, .magnitude = switch (power) {
        3 => &.{'千'},
        6 => &.{ '百', '万' },
        9 => &.{ '十', '億' },
        12 => &.{'兆'},
        else => unreachable,
    } };
}

// MatchMoneyAmount uses the same ordered spans as dates and ratios, including
// optional groupings and Kanji. Do not rescan the range as ASCII digits.
fn matchAmount(l: *lat.Lattice, spans: []const nums.Span) Amount {
    const first = spans[0];
    const decimal = first.decimal_int and spans.len > 1 and spans[1].quantity != null;
    const last = if (decimal) spans[1] else first;
    const ext = if (decimal and last.hasQuantity()) Extent{
        .magnitude = l.text.cp[last.quantity.?..last.end],
        .end = last.end,
    } else quantity(l, last.end);
    return .{ .end = ext.end, .whole = first.digits, .fraction = if (decimal) last.digits else "", .magnitude = ext.magnitude };
}

fn range(l: *lat.Lattice, begin: usize, first: Amount, spans: []const nums.Span, id: u16, country: u8) !void {
    const next: usize = if (first.fraction.len == 0) 1 else 2;
    if (next >= spans.len) return;
    const marker = l.skip(first.end);
    if (marker == l.last or (l.text.cp[marker] != '-' and l.text.cp[marker] != '~' and l.text.cp[marker] != '〜')) return;
    if (spans[next].start != l.skip(marker + 1)) return;
    const tail = matchAmount(l, spans[next..]);
    const magnitude = if (first.magnitude.len == 0) tail.magnitude else first.magnitude;
    var prefix: Parts = .empty;
    const number = try nums.verbalize(l, first.whole, first.fraction, magnitude, false) orelse return;
    try prefix.appendSlice(l.a, number);
    try prefix.append(l.a, nums.part("から", "", 0));
    try tail.emit(l, begin, tail.end, id, country, prefix.items);
}

pub fn populate(l: *lat.Lattice, all: []const nums.Span) !void {
    const data = &l.model.money;
    const t = l.text;
    for (all, 0..) |span, index| {
        if (span.quantity != null) continue;
        const spans = all[index..];
        const i = span.begin;
        const amount = matchAmount(l, spans);
        const next = l.skip(amount.end);
        const following = t.slice(next, l.last);
        if (data.after.match(following)) |m| {
            var stop = next;
            while (stop < l.last and t.offsets[stop] - t.offsets[next] < m.len) stop += 1;
            if (t.offsets[stop] - t.offsets[next] == m.len and (stop == l.last or boundary(t.cats[stop])))
                try amount.emit(l, i, stop, m.id, m.country, &.{});
        }
        if (i == 0) continue;
        const prefix = t.slice(0, i);
        const size = @min(prefix.len, data.max_len);
        const rev = try l.a.dupe(u8, prefix[prefix.len - size ..]);
        std.mem.reverse(u8, rev);
        if (data.before.match(rev)) |m| {
            // Eurozone legacy symbols only qualify after an amount.
            if (try (try data.table.element(0, m.id)).number(u8, 6) != 0) continue;
            var begin = i;
            while (begin > 0 and t.offsets[i] - t.offsets[begin] < m.len) begin -= 1;
            if (t.offsets[i] - t.offsets[begin] != m.len or (begin > 0 and !boundary(t.cats[begin - 1]))) continue;
            while (begin > 0 and t.cats[begin - 1] == 'c') begin -= 1;
            try amount.emit(l, begin, amount.end, m.id, m.country, &.{});
            try range(l, begin, amount, spans, m.id, m.country);
        }
    }
}
