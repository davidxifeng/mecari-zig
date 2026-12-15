//! Native inference for Mecari's Japanese pronunciation and pitch models.
//! Share the model across threads and use one analyzer per concurrent request.
const std = @import("std");
const lat = @import("lattice.zig");
const Bytes = []const u8;
const Allocator = std.mem.Allocator;

pub const Model = @import("model.zig");
pub const Output = Model.Output;
pub const Accent = lat.Accent;
pub const Moras = @import("text.zig").Moras;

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

/// A view of a sentence. The analyzer or an OwnedResult owns the storage.
pub const Result = struct {
    normalized: Bytes,
    tokens: []const Token,

    /// Copy the result so it can outlive both the analyzer and its model.
    pub fn clone(self: Result, allocator: Allocator) Allocator.Error!OwnedResult {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        const normalized = try a.dupe(u8, self.normalized);
        const tokens = try a.dupe(Token, self.tokens);
        for (tokens) |*token| {
            token.surface = normalized[token.start..token.end];
            token.pronunciation = try a.dupe(u8, token.pronunciation);
            if (token.kind) |kind| token.kind = try a.dupe(u8, kind);
            const parts = try a.dupe(Part, token.parts);
            for (parts) |*part| {
                part.pronunciation = try a.dupe(u8, part.pronunciation);
                part.spelling = try a.dupe(u8, part.spelling);
            }
            token.parts = parts;
        }
        return .{ .arena = arena, .value = .{ .normalized = normalized, .tokens = tokens } };
    }
};

/// An independent snapshot returned by Result.clone. Release it with deinit.
pub const OwnedResult = struct {
    arena: std.heap.ArenaAllocator,
    value: Result,

    pub fn deinit(self: *OwnedResult) void {
        self.arena.deinit();
        self.* = undefined;
    }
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

    /// The result borrows storage until the next call (even if it fails)
    /// or deinit. Use Result.clone to keep it longer.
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
                .kind = if (n.kind) |kind| @tagName(kind) else null,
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
