//! Japanese inference model. Immutable after construction and shareable
//! between analyzers. Deinitialize it after all analyzers have finished.
const std = @import("std");
const bin = @import("binary.zig");
const Trie = @import("trie.zig").Trie;
const Converter = @import("foreign.zig").Converter;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const Model = @This();

/// Traditional readings, spoken forms, or braille-compatible readings.
pub const Output = enum(u8) { prons, readings, tenji };

arena: std.heap.ArenaAllocator,
output: Output,
words: Trie,
salient: Trie,
readings: Trie,
mapping: Bytes,
width: u6,
weights: bin.Index,
pitch: ?bin.Index,
counters: bin.Table,
zones: @import("time.zig").Zones,
money: @import("money.zig").Data,
foreign: ?Converter,

/// Borrow the model bytes. They must remain valid until deinit.
pub fn init(allocator: Allocator, data: Bytes) !Model {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    return parse(&arena, data);
}

/// Read a model relative to the current working directory.
pub fn load(allocator: Allocator, io: std.Io, path: Bytes) !Model {
    return loadFromDir(allocator, io, .cwd(), path);
}

/// Read a model relative to dir. The model owns the bytes and indices.
pub fn loadFromDir(allocator: Allocator, io: std.Io, dir: std.Io.Dir, path: Bytes) !Model {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const data = try dir.readFileAlloc(io, path, arena.allocator(), .limited(512 * 1024 * 1024));
    return parse(&arena, data);
}

pub fn deinit(self: *Model) void {
    self.arena.deinit();
    self.* = undefined;
}

pub fn hasPitch(self: *const Model) bool {
    return self.pitch != null;
}

fn parse(arena: *std.heap.ArenaAllocator, data: Bytes) !Model {
    const a = arena.allocator();
    if (data.len < 8) return error.InvalidModel;
    const has_pitch = std.mem.eql(u8, data[4..8], "MJLL");
    if (!has_pitch and !std.mem.eql(u8, data[4..8], "MJL0")) return error.InvalidModel;

    const root = try bin.Table.root(data);
    const pop = try root.nested(0);
    const dict = try pop.nested(5);
    const entries = try dict.child(0);
    const readings = try dict.child(1);
    const map = try readings.child(1);
    const width = try map.number(u64, 0);
    const k = try map.field(0) orelse return error.InvalidModel;
    if (width > 32 or width == 0 or try bin.get(u64, map.data, k + 8) != 0) return error.UnsupportedEncoding;
    const mapping = try map.bytes(1);
    const words = try Trie.init(a, try entries.bytes(0));
    if (mapping.len * 8 < words.count * width) return error.InvalidModel;

    const score = try root.nested(1);
    const output = std.enums.fromInt(Output, try pop.number(u8, 6)) orelse return error.InvalidModel;
    const config = try score.child(0);
    if (try config.number(u32, 2) != 3 or try config.number(u32, 0) != 2) return error.UnsupportedFeatures;
    const pitch = if (has_pitch) blk: {
        const accent = try root.nested(2);
        if (try (try accent.child(0)).number(u32, 0) != 2) return error.UnsupportedFeatures;
        break :blk try bin.Index.init(a, try accent.child(1));
    } else null;
    return .{
        .salient = try Trie.init(a, try config.bytes(1)),
        .pitch = pitch,
        .foreign = if (try pop.field(7) != null) try Converter.init(a, try pop.nested(7)) else null,
        .counters = try pop.nested(1),
        .zones = try @import("time.zig").Zones.init(a, try pop.nested(4)),
        .money = try @import("money.zig").Data.init(a, try pop.nested(3)),
        .output = output,
        .words = words,
        .readings = try Trie.init(a, try readings.bytes(0)),
        .width = @intCast(width),
        .mapping = mapping,
        .weights = try bin.Index.init(a, try score.child(1)),
        .arena = arena.*,
    };
}

/// Decode an internal dictionary entry. The returned bytes borrow buf.
pub fn lookup(self: *const Model, id: u32, buf: []u8) !Bytes {
    if (id >= self.words.count) return error.InvalidModel;
    const rid = bin.packedInt(self.mapping, id, self.width);
    return self.readings.reverse(rid, buf);
}
