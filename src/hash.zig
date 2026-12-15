// FarmHash 1.1, farmhashmk::Hash32. Copyright 2014 Google, Inc. See NOTICE.
const std = @import("std");
const c1 = 0xcc9e2d51;
const c2 = 0x1b873593;
fn read(s: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, s[i..][0..4], .little);
}
fn rotate(x: u32, comptime r: u5) u32 {
    return std.math.rotr(u32, x, r);
}
fn step(x: u32) u32 {
    return rotate(x, 19) *% 5 +% 0xe6546b64;
}
fn mur(a: u32, h: u32) u32 {
    return step(h ^ (rotate(a *% c1, 17) *% c2));
}
fn mix(x: u32) u32 {
    const a = (x ^ (x >> 16)) *% 0x85ebca6b;
    const b = (a ^ (a >> 13)) *% 0xc2b2ae35;
    return b ^ (b >> 16);
}
pub fn hash(s: []const u8) u32 {
    const n: u32 = @truncate(s.len);
    if (n <= 4) {
        var b: u32 = 0;
        var c: u32 = 9;
        for (s) |byte| {
            const signed: i8 = @bitCast(byte);
            b = b *% c1 +% @as(u32, @bitCast(@as(i32, signed)));
            c ^= b;
        }
        return mix(mur(b, mur(n, c)));
    }
    if (n <= 12) {
        const a = n +% read(s, 0);
        const b = n * 5 +% read(s, n - 4);
        const c = 9 +% read(s, (n >> 1) & 4);
        return mix(mur(c, mur(b, mur(a, n * 5))));
    }
    if (n <= 24) {
        const d = read(s, n >> 1);
        const f = read(s, n - 4);
        const c = read(s, n - 8);
        var a = rotate(read(s, (n >> 1) - 4), 12) +% f;
        var h = mur(c, d *% c1 +% n) +% a;
        a = rotate(a, 3) +% c;
        h = mur(read(s, 0), h) +% a;
        a = rotate(a +% f, 12) +% d;
        return mix(mur(read(s, 4), h) +% a);
    }
    var g = n *% c1;
    var f = rotate(g +% (rotate(read(s, n - 20) *% c1, 17) *% c2), 19) +% 113;
    var h = mur(read(s, n - 16), mur(read(s, n - 4), n));
    g = mur(read(s, n - 12), mur(read(s, n - 8), g));
    var i: usize = 0;
    while (i + 20 < n) : (i += 20) {
        const a = read(s, i);
        const b = read(s, i + 4);
        const c = read(s, i + 8);
        const d = read(s, i + 12);
        const e = read(s, i + 16);
        h = mur(d, h +% a) +% e;
        g = mur(c, g +% b) +% a;
        f = mur(b +% (e *% c1), f +% c) +% d;
        f +%= g;
        g +%= f;
    }
    inline for (.{ g, f }) |x| {
        const y = rotate(rotate(x, 11) *% c1, 17) *% c1;
        h = rotate(step(h +% y), 17) *% c1;
    }
    return h;
}
