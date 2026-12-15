// Copyright 2026 Google LLC. Adapted from IcuTransliteratorToLatin.
// SPDX-License-Identifier: Apache-2.0
//! ICU's C API, for normalization and foreign words. ICU on Darwin
//! exports unversioned symbols. Most Linux distributions suffix the ABI.
const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Bytes = []const u8;
const Open = *const fn ([*]const u16, i32, i32, ?[*]const u16, i32, ?*anyopaque, *i32) callconv(.c) ?*anyopaque;
const Close = *const fn (*anyopaque) callconv(.c) void;
const Trans = *const fn (*anyopaque, [*]u16, *i32, i32, i32, *i32, *i32) callconv(.c) void;
const GetNormalizer = *const fn (*i32) callconv(.c) ?*const anyopaque;
const Normalize = *const fn (*const anyopaque, [*]const u16, i32, [*]u16, i32, *i32) callconv(.c) i32;
const Fold = *const fn ([*]u16, i32, [*]const u16, i32, u32, *i32) callconv(.c) i32;

fn resolve(lib: *std.DynLib, comptime T: type, name: []const u8, suffix: []const u8) ?T {
    var buf: [96]u8 = undefined;
    return lib.lookup(T, std.fmt.bufPrintSentinel(&buf, "{s}{s}", .{ name, suffix }, 0) catch return null);
}
const Icu = @This();
lib: std.DynLib,
open: Open,
close: Close,
trans: Trans,
fold: Fold,
nfc: GetNormalizer,
nfkc: GetNormalizer,
normalize_utf16: Normalize,
transliterator: ?*anyopaque = null,

fn bind(lib: *std.DynLib, suffix: Bytes) ?Icu {
    return .{
        .lib = lib.*,
        .open = resolve(lib, Open, "utrans_openU", suffix) orelse return null,
        .close = resolve(lib, Close, "utrans_close", suffix) orelse return null,
        .trans = resolve(lib, Trans, "utrans_transUChars", suffix) orelse return null,
        .nfc = resolve(lib, GetNormalizer, "unorm2_getNFCInstance", suffix) orelse return null,
        .nfkc = resolve(lib, GetNormalizer, "unorm2_getNFKCInstance", suffix) orelse return null,
        .normalize_utf16 = resolve(lib, Normalize, "unorm2_normalize", suffix) orelse return null,
        .fold = resolve(lib, Fold, "u_strFoldCase", suffix) orelse return null,
    };
}

pub fn init() !Icu {
    const path = switch (builtin.os.tag) {
        .macos, .ios, .tvos, .watchos, .visionos => "/usr/lib/libicucore.A.dylib",
        .windows => "icu.dll",
        else => "libicui18n.so",
    };
    var lib = std.DynLib.open(path) catch blk: {
        // Distributions that ship only the runtime omit the unversioned symlink.
        if (builtin.os.tag != .linux) return error.IcuUnavailable;
        var version: usize = 99;
        while (version >= 60) : (version -= 1) {
            var buf: [32]u8 = undefined;
            const versioned = try std.fmt.bufPrint(&buf, "libicui18n.so.{d}", .{version});
            break :blk std.DynLib.open(versioned) catch continue;
        }
        return error.IcuUnavailable;
    };
    errdefer lib.close();
    if (bind(&lib, "")) |icu| return icu;
    var n: usize = 99;
    while (n >= 60) : (n -= 1) {
        var buf: [8]u8 = undefined;
        const suffix = try std.fmt.bufPrint(&buf, "_{d}", .{n});
        if (bind(&lib, suffix)) |icu| return icu;
    }
    return error.IcuUnavailable;
}
pub fn deinit(self: *Icu) void {
    if (self.transliterator) |tr| self.close(tr);
    self.lib.close();
}

pub fn get(slot: *?Icu) !*Icu {
    if (slot.* == null) slot.* = try init();
    return &slot.*.?;
}

pub fn normalize(self: *const Icu, a: Allocator, input: Bytes, compatibility: bool) !Bytes {
    var status: i32 = 0;
    const instance = (if (compatibility) self.nfkc else self.nfc)(&status) orelse return error.IcuConversionFailed;
    const src = try std.unicode.utf8ToUtf16LeAlloc(a, input);
    var dst = try a.alloc(u16, src.len + 8);
    while (true) {
        const len = self.normalize_utf16(instance, src.ptr, @intCast(src.len), dst.ptr, @intCast(dst.len), &status);
        if (status == 15 and len > dst.len) { // U_BUFFER_OVERFLOW_ERROR
            dst = try a.alloc(u16, @intCast(len));
            status = 0;
            continue;
        }
        if (status > 0 or len < 0) return error.IcuConversionFailed;
        return std.unicode.utf16LeToUtf8Alloc(a, dst[0..@intCast(len)]);
    }
}

pub fn foldCase(self: *const Icu, a: Allocator, input: Bytes) !Bytes {
    const src = try std.unicode.utf8ToUtf16LeAlloc(a, input);
    const dst = try a.alloc(u16, src.len * 3 + 1);
    var status: i32 = 0;
    const len = self.fold(dst.ptr, @intCast(dst.len), src.ptr, @intCast(src.len), 0, &status);
    if (status > 0 or len < 0) return error.IcuConversionFailed;
    return std.unicode.utf16LeToUtf8Alloc(a, dst[0..@intCast(len)]);
}

/// The Latin filter excludes every grapheme that the current model accepts.
fn openLatin(self: *const Icu, a: Allocator, supported: Bytes) !*anyopaque {
    const id = try std.mem.concat(a, u8, &.{ "Latin; [^[a-zA-Z'", supported, "]] Latin-ASCII; Lower" });
    const spec = try std.unicode.utf8ToUtf16LeAlloc(a, id);
    var status: i32 = 0;
    const tr = self.open(spec.ptr, @intCast(spec.len), 0, null, 0, null, &status) orelse return error.IcuConversionFailed;
    if (status > 0) {
        self.close(tr);
        return error.IcuConversionFailed;
    }
    return tr;
}
pub fn latin(self: *Icu, a: Allocator, input: Bytes, supported: Bytes) !Bytes {
    var check = std.unicode.Utf8View.initUnchecked(input).iterator();
    while (check.nextCodepointSlice()) |ch| {
        if (!std.ascii.isAlphabetic(ch[0]) and ch[0] != '\'' and std.mem.find(u8, supported, ch) == null) break;
    } else return input;
    if (self.transliterator == null) self.transliterator = try self.openLatin(a, supported);
    const tr = self.transliterator.?;
    var status: i32 = 0;
    const src = try std.unicode.utf8ToUtf16LeAlloc(a, input);
    var capacity = src.len * 4 + 16;
    while (true) {
        const dst = try a.alloc(u16, capacity);
        @memcpy(dst[0..src.len], src);
        var len: i32 = @intCast(src.len);
        var limit = len;
        status = 0;
        self.trans(tr, dst.ptr, &len, @intCast(dst.len), 0, &limit, &status);
        if (status == 15) { // U_BUFFER_OVERFLOW_ERROR
            capacity = @max(capacity * 2, @as(usize, @intCast(len)) + 1);
            continue;
        }
        if (status > 0 or len < 0) return error.IcuConversionFailed;
        const result = try std.unicode.utf16LeToUtf8Alloc(a, dst[0..@intCast(len)]);
        var it = std.unicode.Utf8View.initUnchecked(result).iterator();
        var write: usize = 0;
        while (it.nextCodepointSlice()) |ch| {
            if (!std.ascii.isAlphabetic(ch[0]) and ch[0] != ' ' and ch[0] != '\'' and std.mem.find(u8, supported, ch) == null) continue;
            std.mem.copyForwards(u8, result[write..][0..ch.len], ch);
            write += ch.len;
        }
        return result[0..write];
    }
}
