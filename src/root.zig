//! Native inference for Mecari's Japanese pronunciation and pitch models.
//! Share the model across threads and use one analyzer per concurrent request.
const std = @import("std");
const bin = @import("binary.zig");
const Trie = @import("trie.zig").Trie;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const lat = @import("lattice.zig");
/// Traditional readings, spoken forms, or braille-compatible readings.
pub const Output = enum(u8) { prons, readings, tenji };
pub const Accent = lat.Accent;
/// Japanese mora iterator. Initialize with .{ .rest = kana }.
pub const Moras = @import("text.zig").Moras;

/// Immutable after initialization. May be shared by several analyzers.
pub const Model = struct {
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
    foreign: ?@import("foreign.zig").Converter,

    /// Borrow the model bytes. They must remain valid until deinit.
    pub fn init(allocator: Allocator, data: Bytes) !Model {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        return parse(&arena, data);
    }

    /// Read a model file and own both its bytes and decoded indices.
    pub fn load(allocator: Allocator, io: std.Io, path: Bytes) !Model {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const data = try std.Io.Dir.cwd().readFileAlloc(io, path, arena.allocator(), .limited(512 * 1024 * 1024));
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
        if (data.len < 8 or !(std.mem.eql(u8, data[4..8], "MJL0") or std.mem.eql(u8, data[4..8], "MJLL"))) return error.InvalidModel;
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
        const kind = try pop.number(u8, 6);
        if (kind > 2) return error.InvalidModel;
        const config = try score.child(0);
        if (try config.number(u32, 2) != 3 or try config.number(u32, 0) != 2) return error.UnsupportedFeatures;
        const pitch = if (data[7] == 'L') blk: {
            const accent = try root.nested(2);
            if (try (try accent.child(0)).number(u32, 0) != 2) return error.UnsupportedFeatures;
            break :blk try bin.Index.init(a, try accent.child(1));
        } else null;
        return .{
            .salient = try Trie.init(a, try config.bytes(1)),
            .pitch = pitch,
            .foreign = if (try pop.field(7) != null) try @import("foreign.zig").Converter.init(a, try pop.nested(7)) else null,
            .counters = try pop.nested(1),
            .zones = try @import("time.zig").Zones.init(a, try pop.nested(4)),
            .money = try @import("money.zig").Data.init(a, try pop.nested(3)),
            .output = @fromBackingInt(@intCast(kind)),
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
};

pub const Part = struct {
    pronunciation: Bytes,
    spelling: Bytes,
    accent: ?Accent,
};

pub const Token = struct {
    /// Byte offsets in Result.normalized. The range excludes leading spaces.
    start: usize,
    end: usize,
    surface: Bytes,
    pronunciation: Bytes,
    parts: []const Part,
    /// Semiotic class such as INTEGER, MONEY or DATE_YMD, when applicable.
    kind: ?Bytes,
};

pub const Result = struct {
    normalized: Bytes,
    tokens: []const Token,
};

/// Reusable per-thread scratch space. The model must outlive the analyzer.
pub const Analyzer = struct {
    model: *const Model,
    arena: std.heap.ArenaAllocator,

    // An ICU transliterator is mutable. Keep it private to this analyzer.
    icu: ?@import("icu.zig") = null,

    pub fn init(allocator: Allocator, model: *const Model) Analyzer {
        return .{ .model = model, .arena = std.heap.ArenaAllocator.init(allocator) };
    }

    pub fn deinit(self: *Analyzer) void {
        if (self.icu) |*icu| icu.deinit();
        self.arena.deinit();
        self.* = undefined;
    }

    /// The result borrows storage until the next analyze call or deinit.
    pub fn analyze(self: *Analyzer, input: Bytes) !Result {
        _ = self.arena.reset(.retain_capacity);
        const a = self.arena.allocator();
        var lattice = try lat.Lattice.init(a, self.model, input, &self.icu);
        try lattice.populate();
        const path = try lattice.bestPath();
        const tokens = try a.alloc(Token, path.len);
        for (tokens, path) |*token, n| {
            const parts = try a.alloc(Part, n.parts.len);
            for (parts, n.parts) |*out, p| out.* = .{
                .pronunciation = p.pron,
                .spelling = p.spelling,
                .accent = p.accent,
            };
            token.* = .{
                .start = lattice.text.offsets[n.start],
                .end = lattice.text.offsets[n.end],
                .surface = n.surface,
                .pronunciation = n.pron,
                .parts = parts,
                .kind = if (n.kind.len == 0) null else n.kind,
            };
        }
        return .{ .normalized = lattice.text.bytes, .tokens = tokens };
    }
};

test {
    _ = @import("tests.zig");
    _ = @import("numbers.zig");
    _ = @import("numeric_spans.zig");
    _ = @import("foreign.zig");
    _ = @import("url.zig");
    _ = @import("romaji.zig");
}
