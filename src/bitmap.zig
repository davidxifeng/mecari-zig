//! Succinct rank and select over an unaligned little-endian bit stream.
//! One prefix count per 64 bits and one sample per 64 occurrences.
const std = @import("std");
const Bitmap = @This();
const Allocator = std.mem.Allocator;
const invalid = error.InvalidModel;

data: []const u8,
len: usize,
ranks: []const u32,
zero_samples: []const u32,
one_samples: []const u32,

const Sampling = enum { none, zeros, ones, both };
const Bit = enum { zero, one };

pub fn init(a: Allocator, data: []const u8, len: usize, ones: usize, comptime sampling: Sampling) !Bitmap {
    const sample_zeros = sampling == .zeros or sampling == .both;
    const sample_ones = sampling == .ones or sampling == .both;
    if (len > std.math.maxInt(u32) or len > data.len * 8 or ones > len) return invalid;
    const ranks = try a.alloc(u32, (len + 63) / 64 + 1);
    const zs = try a.alloc(u32, if (sample_zeros) (len - ones + 63) / 64 else 0);
    const os = try a.alloc(u32, if (sample_ones) (ones + 63) / 64 else 0);
    const bm = Bitmap{ .data = data, .len = len, .ranks = ranks, .zero_samples = zs, .one_samples = os };
    var pop: usize = 0;
    var z: usize = 0;
    var o: usize = 0;
    for (0..ranks.len - 1) |i| {
        ranks[i] = @intCast(pop);
        const end = @min(len, 64 * (i + 1));
        const mask = @as(u64, std.math.maxInt(u64)) >> @as(u6, @truncate(0 -% end));
        pop += @popCount(bm.word(i) & mask);
        if (sample_zeros and end - pop > z * 64) {
            if (z >= zs.len) return invalid;
            zs[z] = @intCast(i);
            z += 1;
        }
        if (sample_ones and pop > o * 64) {
            if (o >= os.len) return invalid;
            os[o] = @intCast(i);
            o += 1;
        }
    }
    if (pop != ones) return invalid;
    ranks[ranks.len - 1] = @intCast(pop);
    return bm;
}
fn word(b: Bitmap, i: usize) u64 {
    const bytes = b.data[i * 8 ..];
    if (bytes.len >= 8) return std.mem.readInt(u64, bytes[0..8], .little);
    var value: u64 = 0;
    for (bytes, 0..) |v, j| value |= @as(u64, v) << @intCast(8 * j);
    return value;
}
pub fn has(b: Bitmap, i: usize) bool {
    return i < b.len and b.data[i / 8] & (@as(u8, 1) << @truncate(i)) != 0;
}
/// Number of one bits before i.
pub fn rank(b: Bitmap, i: usize) usize {
    const mask = (@as(u64, 1) << @truncate(i)) - 1;
    return b.ranks[i / 64] + @popCount(b.word(i / 64) & mask);
}
fn before(b: Bitmap, comptime bit: Bit, w: usize) usize {
    return if (bit == .one) b.ranks[w] else w * 64 - b.ranks[w];
}
/// Position of the k-th occurrence, with k starting at zero.
pub fn select(b: Bitmap, comptime bit: Bit, k: usize) usize {
    const samples = if (bit == .one) b.one_samples else b.zero_samples;
    var w: usize = samples[k / 64];
    while (b.before(bit, w + 1) <= k) w += 1;
    const within = k - b.before(bit, w);
    const value = b.word(w);
    const bits = if (bit == .one) value else ~value;
    // Byte-wise prefix counts let us locate the selected byte in one
    // comparison. No byte exceeds 64 and each subtraction starts at 128.
    const lanes = @as(@Vector(8, u8), @bitCast(bits));
    const counts: @Vector(8, u8) = @popCount(lanes);
    const ones: u64 = 0x0101010101010101;
    const prefix = @as(u64, @bitCast(counts)) *% ones;
    const high: u64 = 0x8080808080808080;
    const larger = ((prefix | high) - (within + 1) * ones) & high;
    const shift: u6 = @truncate(@ctz(larger) & ~@as(u7, 7));
    const byte = (bits >> shift) & 255;
    const previous = ((prefix << 8) >> shift) & 255;
    return w * 64 + shift + positions[byte][within - previous];
}
const positions = blk: {
    @setEvalBranchQuota(20000);
    var table: [256][8]u8 = @splat(@splat(0));
    for (&table, 0..) |*row, value| {
        var bits = value;
        var i: usize = 0;
        while (bits != 0) : (bits &= bits - 1) {
            row[i] = @ctz(bits);
            i += 1;
        }
    }
    break :blk table;
};
pub fn runOfOnes(b: Bitmap, at: usize) usize {
    var i = at;
    while (i < b.len) {
        const rest = ~b.word(i / 64) >> @as(u6, @truncate(i));
        if (rest != 0) return @min(b.len, i + @ctz(rest)) - at;
        i = (i / 64 + 1) * 64;
    }
    return b.len - at;
}
