// Copyright 2026 Google LLC. Adapted from JapaneseFeatureExtractor v3.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const jp = @import("text.zig");
const lat = @import("lattice.zig");
const Node = lat.Node;
const Index = @import("binary.zig").Index;
const Bytes = []const u8;

fn ratioBucket(num: usize, den: usize) Bytes {
    if (num == den) return "1";
    if (num * 6 <= den) return "(0, 1/6]";
    if (num * 5 <= den) return "(1/6, 1/5]";
    if (num * 4 <= den) return "(1/5, 1/4]";
    if (num * 3 <= den) return "(1/4, 1/3]";
    if (num * 2 <= den) return "(1/3, 1/2]";
    if (num * 3 <= den * 2) return "(1/2, 2/3]";
    if (num * 4 <= den * 3) return "(2/3, 3/4]";
    if (num * 5 <= den * 4) return "(3/4, 4/5]";
    if (num * 6 <= den * 5) return "(4/5, 5/6]";
    return "(5/6, 1]";
}

const Adder = struct {
    index: *const Index,
    sum: f32 = 0,
    key: []u8,
    fn add(f: *Adder, weight: f32, parts: []const Bytes) void {
        var len: usize = 0;
        for (parts) |p| {
            @memcpy(f.key[len..][0..p.len], p);
            len += p.len;
        }
        f.sum += weight * f.index.weight(f.key[0..len]);
    }
    fn foreign(f: *Adder, n: *const Node, url: Bytes) void {
        const kind = @tagName(n.foreign_type orelse return);
        f.add(1, &.{kind});
        if (url.len > 0) f.add(0.5, &.{ kind, ":", url });
        var count = [_]usize{ 0, 0 };
        var longest = [_]usize{ 0, 0 };
        var run = [_]usize{ 0, 0 };
        for (n.surface) |c| {
            if (c >= 128) {
                run = .{ 0, 0 };
                continue;
            }
            const k: usize = @intFromBool(std.mem.findScalar(u8, "AEIOUY", std.ascii.toUpper(c)) != null);
            count[k] += 1;
            run[1 - k] = 0;
            run[k] += 1;
            longest[k] = @max(longest[k], run[k]);
        }
        const buckets = [_]Bytes{ "0", "1", "2", "3", "4", "5", "6+" };
        if (longest[0] > 0) f.add(1, &.{ kind, ":MAX_CONSECUTIVE_CONSONANTS:", if (longest[0] >= 4) ">=4" else buckets[longest[0]] });
        if (longest[1] > 0) f.add(1, &.{ kind, ":MAX_CONSECUTIVE_VOWELS:", if (longest[1] >= 3) ">=3" else buckets[longest[1]] });
        if (count[0] + count[1] != 0) {
            const num = @min(count[0], count[1]);
            const den = @max(count[0], count[1]);
            const ratio: Bytes = if (count[1] == 0) "0" else if (count[0] == 0) "inf" else ratioBucket(num, den);
            f.add(1, &.{ kind, ":VOWEL_TO_CONSONANT_RATIO:", if (num > 0 and count[1] > count[0]) "1 + " else "", ratio });
        }
        f.add(1, &.{ kind, ":LEN", buckets[@min(6, n.surface.len)] });
    }
    fn comparePosition(key: usize, at: usize) std.math.Order {
        return std.math.order(key, at);
    }
    fn salient(f: *Adder, l: *const lat.Lattice, n: *const Node, id: Bytes) void {
        for (l.indicators.items) |item| {
            const positions = item.indices.items;
            const i = std.sort.lowerBound(usize, positions, n.start, comparePosition);
            const here = i < positions.len and positions[i] == n.start;
            if (here or (i > 0 and n.start - positions[i - 1] <= 32))
                f.add(1, &.{ "SALIENT:>=-32:", item.token, ":", id });
            if (i < positions.len and positions[i] - n.start <= 16)
                f.add(1, &.{ "SALIENT:<=16:", item.token, ":", id });
        }
    }
    fn context(f: *Adder, l: *const lat.Lattice, n: *const Node, id: Bytes) void {
        const l1 = l.pos[n.begin].left;
        const r1 = l.pos[n.end].right;
        if (l1) |left| {
            f.add(0.5, &.{ "W-1:", id, "/", left.identity() });
            f.add(0.5, &.{ "C-1:", id, "/", l.text.cats[left.begin..left.end] });
        }
        if (r1) |right| {
            f.add(0.5, &.{ "W+1:", id, "/", right.identity() });
            f.add(0.5, &.{ "C+1:", id, "/", l.text.cats[right.begin..right.end] });
        }
        if (l1) |left| if (l.pos[left.begin].left) |ll| {
            f.add(0.5, &.{ "W2-1:", id, "/", ll.identity(), "/", left.identity() });
        };
        if (r1) |right| if (l.pos[right.end].right) |rr| {
            f.add(0.5, &.{ "W2+1:", id, "/", right.identity(), "/", rr.identity() });
            if (l.pos[rr.end].right) |rrr| f.add(0.5, &.{ "W3+1:", id, "/", right.identity(), "/", rr.identity(), "/", rrr.identity() });
        };
        if (l1 != null and r1 != null) f.add(0.5, &.{ "W2+0:", id, "/", l1.?.identity(), "/", r1.?.identity() });
    }
};

// JapaneseFeatureExtractor::GetSemioticTypeString gives a single digit a
// special feature name. Its node and API classification remain INTEGER.
fn featureKind(n: *const Node) ?Bytes {
    const kind = n.kind orelse return null;
    if (n.end == n.start + 1 and kind == .INTEGER and
        @import("numbers.zig").digitValue(jp.first(n.surface)) != null)
        return "INTEGER_OR_DIGIT";
    return @tagName(kind);
}

pub fn score(l: *lat.Lattice, n: *Node) !f32 {
    const t = l.text;
    const feature_kind = featureKind(n);

    const needed = t.bytes.len + n.spaced.len + 128;
    try l.scratch.resize(l.a, needed);
    var f = Adder{ .index = &l.model.weights, .key = l.scratch.items };
    const len = n.end - n.begin;
    const size: f32 = @floatFromInt(len);
    var buf: [32]u8 = undefined;
    f.add(1, &.{ "W:", n.surface });
    f.add(1, &.{ "C:", t.cats[n.begin..n.end] });
    f.add(1, &.{ "WL:", try std.fmt.bufPrint(&buf, "{d}", .{len}) });
    f.add(@sqrt(size), &.{"SQL"});
    f.add(size * 0.5, &.{"LL"});
    if (n.parts.len == 1 or n.kind == null) {
        f.add(1, &.{ "R:", n.spaced });
        f.add(1, &.{ "WR:", n.surface, "/", n.spaced });
        const plen = @as(f64, @floatFromInt(n.spaced.len)) / 3;
        f.add(@floatCast(@sqrt(plen)), &.{"SQRL"});
        f.add(@floatCast(plen * 0.5), &.{"LRL"});
    }
    for ([2]usize{ n.begin, n.end }, 0..) |at, k| {
        // Upstream compares the initial signed index to a uint32_t position.
        // A negative start therefore skips the entire n-gram window.
        if (at < 2) continue;
        for (at - 2..at + 1) |i| {
            for (1..4) |d| {
                if (i + d >= t.cp.len) break;
                const prefix = ([_]Bytes{ "0_", "-1_", "-2_" })[at - i];
                const suffix = ([_]Bytes{ "1:", "2:", "3:" })[d - 1];
                f.add(0.1, &.{ if (k == 0) "BSS" else "ESS", prefix, suffix, t.slice(i, i + d) });
                f.add(0.1, &.{ if (k == 0) "BCS" else "ECS", prefix, suffix, t.cats[i .. i + d] });
            }
        }
    }
    const url_kind = l.pos[n.start].url;
    const url = if (url_kind == .NONE) "" else @tagName(url_kind);
    if (feature_kind) |kind| {
        const id = try std.mem.concat(l.a, u8, &.{ n.surface, "+", kind });
        f.context(l, n, kind);
        f.context(l, n, id);
        if (n.sandhi == .num) {
            f.context(l, n, try std.mem.concat(l.a, u8, &.{ kind, "+S" }));
            f.context(l, n, try std.mem.concat(l.a, u8, &.{ id, "+S" }));
        }
        if (url.len != 0) {
            f.context(l, n, try std.mem.concat(l.a, u8, &.{ kind, "+", url }));
            f.context(l, n, try std.mem.concat(l.a, u8, &.{ id, "+", url }));
        }
    } else if (n.spaced.len != 0) {
        f.context(l, n, try std.mem.concat(l.a, u8, &.{ n.surface, "+", n.spaced }));
    } else f.context(l, n, n.surface);

    if (n.spaced.len > 0 and url.len > 0) f.add(0.5, &.{ n.surface, "/", n.spaced, ":", url });
    if (feature_kind) |kind| {
        f.add(1, &.{ "S:", kind });
        if (url.len != 0) f.add(0.5, &.{ kind, ":", url });
        f.salient(l, n, kind);
    }
    if (n.sandhi == .num) {
        const last = n.parts[n.parts.len - 1].pron;
        const before = t.slice(n.begin -| 1, n.begin);
        const next = t.slice(n.end, @min(n.end + 1, t.cp.len));
        f.add(1, &.{"CNT_S_NUM"});
        f.add(1, &.{ "CNT_S_NUM_S:", n.surface });
        f.add(1, &.{ "CNT_S_NUM_PN:", last });
        f.add(1, &.{ "CNT_S_NUM_L1+PN:", before, "+", last });
        f.add(1, &.{ "CNT_S_NUM_PN+R1:", last, "+", next });
        f.add(1, &.{ "CNT_S_NUM_L1+SPN+R1:", before, "+", n.surface, "/", last, "+", next });
    } else if (n.sandhi == .suffix) {
        const next = t.slice(n.end, @min(n.end + 1, t.cp.len));
        f.add(1, &.{"CNT_S_SUF"});
        f.add(1, &.{ "CNT_S_SUF_SP:", n.surface, "/", n.pron });
        if (next.len > 0) f.add(1, &.{ "CNT_S_SUF_SP+R1:", n.surface, "/", n.pron, "+", next });
        var longest: ?*Node = null;
        for (l.predecessors(n)) |p| {
            if (p.kind == .INTEGER and (longest == null or p.begin < longest.?.begin)) longest = p;
        }
        if (longest) |num| {
            const before = t.slice(num.begin -| 1, num.begin);
            f.add(1, &.{ "CNT_S_SUF_L1+SP:", num.surface, "+", n.surface, "/", n.pron });
            if (before.len != 0) {
                f.add(1, &.{ "CNT_S_SUF_L2+SP:", before, "+", n.surface, "/", n.pron });
                if (next.len != 0) f.add(1, &.{ "CNT_S_SUF_L2+SP+R1:", before, "+", n.surface, "/", n.pron, "+", next });
            }
        }
    }
    const identity = feature_kind orelse try std.mem.concat(l.a, u8, &.{ n.surface, "/", n.pron });
    inline for (.{ true, false }) |left| {
        const adjacent = if (left) l.predecessors(n) else l.pos[n.end].starts.items;
        var min: ?*Node = null;
        var max: ?*Node = null;
        for (adjacent) |other| {
            if (other.kind == null) continue;
            if (!left and !lat.Lattice.connected(n, other)) continue;
            const length = other.end - other.begin;
            if (min == null or length < min.?.end - min.?.begin) min = other;
            if (max == null or length > max.?.end - max.?.begin) max = other;
        }
        if (min) |short| {
            const long = max.?;
            const key = if (left) ":LS_" else ":RS_";
            f.add(1, &.{ identity, key, "MIN:", featureKind(short).? });
            f.add(0.5, &.{ identity, key, "MAX:", featureKind(long).? });
            inline for (.{ short, long }, 0..) |other, j| {
                const cp = if (left) t.slice(other.begin -| 1, other.begin) else t.slice(other.end, @min(other.end + 1, t.cp.len));
                f.add(if (j == 0) 1 else 0.5, &.{ identity, key, if (j == 0) "MIN" else "MAX", if (left) "-1:" else "+1:", cp });
            }
        }
    }
    f.foreign(n, url);
    const punct = jp.punctuation(t.cats[n.start]) or jp.symbol(t.cats[n.start]);
    inline for (.{ true, false }) |left| {
        const side = if (left) "LEFT" else "RIGHT";
        const nearest = if (left) l.pos[n.begin].preceding_letter else l.pos[n.end].following_letter;
        if (nearest) |i| {
            const distance = if (left) n.begin - i else i - n.end + 1;
            if (distance <= 20) {
                if (n.kind != null or punct or distance != 1) f.add(1, &.{ side, "_LETTER:", t.slice(i, i + 1), "/", identity });
                f.add(1, &.{ side, "_LETTER_CATEGORY:", t.cats[i..][0..1], "/", identity });
            }
        }
    }
    if (n.begin > 0 and n.end < l.last and (std.mem.eql(u8, n.surface, "-") or std.mem.eql(u8, n.surface, "・")) and
        t.cats[n.begin - 1] == 'S' and t.cats[l.skip(n.end)] == 'S')
        f.salient(l, n, try std.mem.concat(l.a, u8, &.{ n.surface, "/", n.pron }));
    return f.sum;
}
