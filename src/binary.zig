// Copyright 2026 Google LLC. Adapted to Zig from Subako NLP and Gloop.
// SPDX-License-Identifier: Apache-2.0
const std = @import("std");
const Bitmap = @import("bitmap.zig");
const hash = @import("hash.zig").hash;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const invalid = error.InvalidModel;

pub fn get(comptime T: type, data: Bytes, at: usize) !T {
    if (data.len -| at < @sizeOf(T)) return invalid;
    return std.mem.readInt(T, data[at..][0..@sizeOf(T)], .little);
}

/// Little-endian FlatBuffers view. All offsets are relative to the enclosing buffer.
pub const Table = struct {
    data: Bytes,
    pos: usize,
    vtable: Bytes,

    pub fn root(data: Bytes) !Table {
        return init(data, try get(u32, data, 0));
    }
    fn init(data: Bytes, pos: usize) !Table {
        const off = try get(i32, data, pos);
        const start = std.math.cast(usize, @as(i64, @intCast(pos)) - off) orelse return invalid;
        const len = try get(u16, data, start);
        if (len < 4 or len > data.len - start) return invalid;
        return .{ .data = data, .pos = pos, .vtable = data[start..][0..len] };
    }
    pub fn field(self: Table, index: usize) !?usize {
        const i = 4 + 2 * index;
        if (i >= self.vtable.len) return null;
        const off = try get(u16, self.vtable, i);
        if (off == 0) return null;
        if (off >= self.data.len - self.pos) return invalid;
        return self.pos + off;
    }
    pub fn number(self: Table, comptime T: type, index: usize) !T {
        return get(T, self.data, try self.field(index) orelse return 0);
    }
    fn indirect(self: Table, index: usize) !usize {
        const p = try self.field(index) orelse return invalid;
        const n = try get(u32, self.data, p);
        if (n < 4 or n > self.data.len - p) return invalid;
        return p + n;
    }
    pub fn child(self: Table, index: usize) !Table {
        return init(self.data, try self.indirect(index));
    }
    pub fn vector(self: Table, index: usize, width: usize) !Bytes {
        const p = try self.indirect(index);
        const n = try get(u32, self.data, p);
        const data = self.data[p + 4 ..];
        if (n > data.len / width) return invalid;
        return data[0 .. n * width];
    }
    pub fn bytes(self: Table, index: usize) !Bytes {
        return self.vector(index, 1);
    }
    pub fn stringAt(self: Table, index: usize, i: usize) !Bytes {
        const p = try self.indirect(index);
        if (i >= try get(u32, self.data, p)) return invalid;
        const slot = p + 4 + i * 4;
        const addr = slot + try get(u32, self.data, slot);
        const n = try get(u32, self.data, addr);
        if (n > self.data.len - addr - 4) return invalid;
        return self.data[addr + 4 ..][0..n];
    }
    pub fn element(self: Table, index: usize, i: usize) !Table {
        const p = try self.indirect(index);
        if (i >= try get(u32, self.data, p)) return invalid;
        const slot = p + 4 + i * 4;
        return init(self.data, slot + try get(u32, self.data, slot));
    }
    pub fn lenOf(self: Table, index: usize) !usize {
        if (try self.field(index) == null) return 0;
        return (try self.vector(index, 4)).len / 4;
    }
    pub fn find(self: Table, index: usize, key: Bytes) !?Table {
        var l: usize = 0;
        var r = try self.lenOf(index);
        while (l < r) {
            const i = (l + r) / 2;
            const item = try self.element(index, i);
            switch (std.mem.order(u8, try item.bytes(0), key)) {
                .eq => return item,
                .lt => l = i + 1,
                .gt => r = i,
            }
        }
        return null;
    }
    pub fn nested(self: Table, index: usize) !Table {
        return root(try self.bytes(index));
    }
};

pub fn take(data: *Bytes, n: usize) !Bytes {
    if (n > data.len) return invalid;
    const head = data.*[0..n];
    data.* = data.*[n..];
    return head;
}
pub fn varint(data: *Bytes) !u32 {
    var n: u32 = 0;
    for (0..5) |i| {
        const byte = (try take(data, 1))[0];
        if (i == 4 and byte > 15) return invalid;
        n |= @as(u32, byte & 127) << @intCast(7 * i);
        if (byte < 128) return n;
    }
    return invalid;
}
pub fn bit(data: Bytes, i: usize) bool {
    return (data[i / 8] & (@as(u8, 1) << @truncate(i))) != 0;
}
pub fn packedInt(data: Bytes, index: usize, width: u6) u32 {
    const i = index * width;
    const p = i / 8;
    var word: u64 = 0;
    if (data.len - p >= 8) {
        word = std.mem.readInt(u64, data[p..][0..8], .little);
    } else {
        for (data[p..], 0..) |byte, j| word |= @as(u64, byte) << @intCast(j * 8);
    }
    return @truncate((word >> @as(u3, @truncate(i))) & ((@as(u64, 1) << width) - 1));
}

/// The i-th 1 occurs at i + (key >> width). Ignore the optional select indexes
/// when walking the stream in order.
pub const EliasFano = struct {
    count: usize,
    max: u32,
    high: Bytes,
    low: Bytes,
    width: u6,
    pos: usize = 0,
    index: usize = 0,
    pub fn init(data: Bytes) !EliasFano {
        var rest = data;
        const version = try varint(&rest);
        if (version != 3 and version != 2) return error.UnsupportedEncoding;
        _ = try varint(&rest);
        const count: usize = try varint(&rest);
        const max = try varint(&rest);
        const width = try varint(&rest);
        if (width > 32) return invalid;
        const bits = count + (@as(usize, max) >> @intCast(width));
        const high = try take(&rest, (bits + 8) / 8);
        if (rest.len < (count * width + 7) / 8) return invalid;
        return .{ .count = count, .max = max, .width = @intCast(width), .high = high, .low = rest };
    }
    pub fn next(self: *EliasFano) !u32 {
        if (self.index >= self.count) return invalid;
        while (self.pos < self.high.len * 8 and !bit(self.high, self.pos)) self.pos += 1;
        if (self.pos >= self.high.len * 8) return invalid;
        const result = ((self.pos - self.index) << self.width) | packedInt(self.low, self.index, self.width);
        if (result > self.max) return invalid;
        self.index += 1;
        self.pos += 1;
        return @intCast(result);
    }
};

/// Use each zero in the high stream as a bucket delimiter. The ordinal of
/// the k-th zero minus k gives the number of keys preceding that delimiter.
/// Keep low bits and quantized weights in the model without unpacking them.
pub const Index = struct {
    high: Bitmap,
    max_bucket: usize,
    low: Bytes,
    width: u6,
    codebook: Bytes,
    indices: Bytes,
    encoding: Encoding,

    const Encoding = enum(u8) { direct = 1, quantized8 = 2, quantized16 = 3 };

    fn loadIndices(comptime T: type, weights: Table, count: usize, entries: usize) !Bytes {
        const data = try weights.vector(1, @sizeOf(T));
        if (data.len / @sizeOf(T) != count) return invalid;
        if (entries <= std.math.maxInt(T)) {
            for (0..count) |i| {
                if (try get(T, data, i * @sizeOf(T)) >= entries) return invalid;
            }
        }
        return data;
    }

    pub fn init(a: Allocator, t: Table) !Index {
        const ef = try EliasFano.init(try t.bytes(0));
        const raw = try t.number(u8, 1);
        if (try t.number(u8, 3) != 0) return error.UnsupportedEncoding;
        const encoding = std.enums.fromInt(Encoding, raw) orelse return error.UnsupportedEncoding;
        const weights = try t.child(2);
        const codebook = try weights.vector(0, 4);
        const entries = codebook.len / 4;
        const indices: Bytes = switch (encoding) {
            .direct => if (entries == ef.count) "" else return invalid,
            .quantized8 => try loadIndices(u8, weights, ef.count, entries),
            .quantized16 => try loadIndices(u16, weights, ef.count, entries),
        };
        const max_bucket = @as(usize, ef.max) >> ef.width;
        return .{
            .high = try Bitmap.init(a, ef.high, ef.count + max_bucket, ef.count, .zeros),
            .max_bucket = max_bucket,
            .width = ef.width,
            .low = ef.low,
            .encoding = encoding,
            .indices = indices,
            .codebook = codebook,
        };
    }
    pub fn weight(self: *const Index, key: Bytes) f32 {
        const fp: usize = hash(key);
        const b = fp >> self.width;
        if (b > self.max_bucket) return 0;
        const pos = if (b == 0) 0 else self.high.select(.zero, b - 1) + 1;
        const first = pos - b;
        const needle = fp - (b << self.width);
        for (first..first + self.high.runOfOnes(pos)) |i| {
            const k = packedInt(self.low, i, self.width);
            if (k == needle) {
                const j: usize = switch (self.encoding) {
                    .direct => i,
                    .quantized8 => self.indices[i],
                    .quantized16 => std.mem.readInt(u16, self.indices[2 * i ..][0..2], .little),
                };
                return @bitCast(std.mem.readInt(u32, self.codebook[j * 4 ..][0..4], .little));
            }
            if (k > needle) break;
        }
        return 0;
    }
};
