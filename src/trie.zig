//! Reader for the MARISA LOUDS tries embedded in Hamlex. Only the outer
//! layer runs forwards. Link targets store labels along a path to the root.
const std = @import("std");
const bin = @import("binary.zig");
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const invalid = error.InvalidModel;

const Bits = struct {
    data: Bytes,
    len: usize,
    ones: usize,

    fn read(rest: *Bytes) !Bits {
        const bytes = try vector(rest);
        const meta = try bin.take(rest, 8);
        const n = try bin.get(u32, meta, 0);
        const ones = try bin.get(u32, meta, 4);
        if (n > bytes.len * 8 or ones > n) return invalid;
        // Rank and select accelerators. We build direct traversal tables below.
        for (0..3) |_| _ = try vector(rest);
        return .{ .data = bytes, .len = n, .ones = ones };
    }
    fn has(self: Bits, i: usize) bool {
        return i < self.len and bin.bit(self.data, i);
    }
};
fn vector(rest: *Bytes) !Bytes {
    const n = try bin.get(u64, try bin.take(rest, 8), 0);
    if (n > rest.len) return invalid;
    const data = try bin.take(rest, @intCast(n));
    _ = try bin.take(rest, @intCast((0 -% n) & 7));
    return data;
}

const Bitmap = @import("bitmap.zig");
pub const Trie = struct {
    louds: Bitmap,
    links: Bitmap,
    terminal: Bitmap,
    count: usize,
    base: Bytes,
    extras: Bytes,
    width: u6,
    next: ?*Trie,
    tail: Bytes,
    ends: Bits,

    pub fn init(a: Allocator, data: Bytes) !Trie {
        var rest = data;
        if (!std.mem.eql(u8, try bin.take(&rest, 16), "We love Marisa.\x00")) return invalid;
        return read(a, &rest, 0);
    }
    fn read(a: Allocator, rest: *Bytes, depth: u8) (error{InvalidModel} || Allocator.Error)!Trie {
        if (depth >= 16) return invalid;
        const louds = try Bits.read(rest);
        const terminal = try Bits.read(rest);
        const links = try Bits.read(rest);
        const base = try vector(rest);
        const extras = try vector(rest);
        const meta = try bin.take(rest, 16);
        const width = try bin.get(u32, meta, 0);
        if (width > 24 or extras.len * 8 < links.ones * width) return invalid;
        const tail = try vector(rest);
        const ends = try Bits.read(rest);
        var next: ?*Trie = null;
        if (links.ones > 0 and tail.len == 0) {
            const child = try a.create(Trie);
            child.* = try read(a, rest, depth + 1);
            next = child;
        }
        _ = try vector(rest);
        _ = try bin.take(rest, 8);
        const n = base.len;
        if (n == 0 or n > std.math.maxInt(u32) or links.len != n or terminal.ones > n or louds.ones != n) return invalid;
        if (louds.len < 2 * n + 1 or (terminal.len != 0 and terminal.len < n)) return invalid;
        return .{
            .louds = try Bitmap.init(a, louds.data, louds.len, n, .both),
            .links = try Bitmap.init(a, links.data, links.len, links.ones, .none),
            .terminal = try Bitmap.init(a, terminal.data, terminal.len, terminal.ones, .ones),
            .count = terminal.ones,
            .base = base,
            .extras = extras,
            .width = @intCast(width),
            .next = next,
            .tail = tail,
            .ends = ends,
        };
    }
    fn parent(self: *const Trie, i: usize) usize {
        const p = self.louds.select(.one, i) -| i -| 1;
        return if (p < i) p else 0;
    }
    fn labelAt(self: *const Trie, i: usize) usize {
        const b = self.base[i];
        if (!self.links.has(i)) return b;
        const extra = bin.packedInt(self.extras, self.links.rank(i), self.width);
        return 256 + (@as(usize, extra) << 8) + b;
    }
    const Out = struct {
        dest: union(enum) { match: Bytes, write: []u8 },
        len: usize = 0,

        fn push(out: *Out, b: u8) bool {
            switch (out.dest) {
                .match => |s| if (out.len >= s.len or s[out.len] != b) return false,
                .write => |buf| {
                    if (out.len >= buf.len) return false;
                    buf[out.len] = b;
                },
            }
            out.len += 1;
            return true;
        }
    };
    fn emit(self: *const Trie, label: usize, out: *Out) bool {
        if (label < 256) return out.push(@intCast(label));
        var j: usize = label - 256;
        if (self.next) |sub| {
            while (j != 0) {
                if (j >= sub.base.len) return false;
                if (!sub.emit(sub.labelAt(j), out)) return false;
                j = sub.parent(j);
            }
            return true;
        }
        while (j < self.tail.len) : (j += 1) {
            if (self.ends.len == 0 and self.tail[j] == 0) return true;
            if (!out.push(self.tail[j])) return false;
            if (self.ends.has(j)) return true;
        }
        return false;
    }
    pub fn reverse(self: *const Trie, id: usize, buf: []u8) !Bytes {
        if (id >= self.count) return invalid;
        var i = self.terminal.select(.one, id);
        if (i >= self.base.len) return invalid;
        var out = Out{ .dest = .{ .write = buf } };
        while (i != 0) {
            const p = out.len;
            if (!self.emit(self.labelAt(i), &out)) return error.PronunciationTooLong;
            std.mem.reverse(u8, buf[p..out.len]);
            i = self.parent(i);
        }
        std.mem.reverse(u8, buf[0..out.len]);
        return buf[0..out.len];
    }
    pub const Match = struct { id: u32, len: usize };
    pub const Iterator = struct {
        trie: *const Trie,
        text: Bytes,
        pos: usize = 0,
        node: usize = 0,
        pub fn next(it: *Iterator) ?Match {
            const t = it.trie;
            while (it.pos < it.text.len) {
                const begin = t.louds.select(.zero, it.node);
                const first = begin - it.node;
                const last = first + t.louds.runOfOnes(begin + 1);
                if (first <= it.node or last > t.base.len) return null;
                for (first..last) |i| {
                    var out = Out{ .dest = .{ .match = it.text[it.pos..] } };
                    if (!t.emit(t.labelAt(i), &out) or out.len == 0) continue;
                    it.pos += out.len;
                    it.node = i;
                    if (t.terminal.has(i)) return .{ .id = @intCast(t.terminal.rank(i)), .len = it.pos };
                    break;
                } else return null;
            }
            return null;
        }
    };
    pub fn prefixes(self: *const Trie, text: Bytes) Iterator {
        return .{ .trie = self, .text = text };
    }
};
