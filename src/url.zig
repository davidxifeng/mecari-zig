// Copyright 2026 Google LLC. Adapted from mecari/semiotic/url_matcher.cc
// and subako_nlp/text_matchers/text_matchers.h.
// SPDX-License-Identifier: Apache-2.0
//! URL spans used by the Japanese model. Keep the ordered alternatives and
//! failure positions of the upstream matcher, including partial captures.
const std = @import("std");
const jp = @import("text.zig");
const Text = []const u21;

pub const Kind = enum(u8) {
    NONE = 0,
    URL_SCHEME = 1,
    URL_USER = 2,
    URL_DOMAIN = 3,
    URL_IP = 4,
    URL_MAC = 5,
    URL_PORT = 6,
    URL_PATH_QUERY_FRAGMENT = 7,
};

pub const Span = struct { kind: Kind, begin: usize, end: usize };

// Subako's MatchResult stores failures as -(next_pos + 1). Keep the two
// fields independent so that a failed match still tells FindUrls where to resume.
const Result = struct {
    ok: bool,
    next: usize,

    fn success(pos: usize) Result {
        return .{ .ok = true, .next = pos };
    }
    fn failure(pos: usize) Result {
        return .{ .ok = false, .next = pos };
    }
};
const Matcher = *const fn (Text, usize) Result;

fn range(comptime lo: u21, comptime hi: u21) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            if (at == t.len) return .failure(at);
            return .{ .ok = lo <= t[at] and t[at] <= hi, .next = at + 1 };
        }
    }.match;
}

fn eq(comptime c: u21) Matcher {
    return range(c, c);
}

fn seq(comptime items: anytype) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            var r = Result.success(at);
            inline for (items) |item| {
                r = item(t, r.next);
                if (!r.ok) return r;
            }
            return r;
        }
    }.match;
}

fn anyOf(comptime items: anytype) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            var farthest = at;
            inline for (items) |item| {
                const r = item(t, at);
                if (r.ok) return r;
                farthest = @max(farthest, r.next);
            }
            return .failure(farthest);
        }
    }.match;
}

fn opt(comptime item: Matcher) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            const r = item(t, at);
            return if (r.ok) r else .success(at);
        }
    }.match;
}

// Peek(Not(item)) consumes nothing, including when the peek fails.
fn notAhead(comptime item: Matcher) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            return .{ .ok = !item(t, at).ok, .next = at };
        }
    }.match;
}

fn repeat(t: Text, start: usize, min: usize, max: usize, comptime item: Matcher) Result {
    var at = start;
    var count: usize = 0;
    while (true) {
        const r = item(t, at);
        if (!r.ok) return if (count < min) r else .success(at);
        at = r.next;
        count += 1;
        // Subako tests equality after a successful repetition.
        if (count == max) return .success(at);
    }
}

fn times(comptime min: usize, comptime max: usize, comptime item: Matcher) Matcher {
    return struct {
        fn match(t: Text, at: usize) Result {
            return repeat(t, at, min, max, item);
        }
    }.match;
}

fn asciiAlpha(c: u21) bool {
    return c < 128 and std.ascii.isAlphabetic(@intCast(c));
}

fn asciiAlnum(c: u21) bool {
    return asciiAlpha(c) or jp.digit(c);
}

fn consumeScheme(t: Text, begin: usize) Result {
    var i = begin;
    while (i < t.len and asciiAlpha(t[i])) i += 1;
    if (i - begin > 12 or i + 3 > t.len or !std.mem.eql(u21, t[i..][0..3], &.{ ':', '/', '/' })) return .failure(0);
    return .success(i + 3);
}

fn consumeUser(t: Text, begin: usize) Result {
    if (begin == t.len or !asciiAlnum(t[begin])) return .failure(0);
    var i = begin + 1;
    while (i < t.len) : (i += 1) {
        const c = t[i];
        if (c == '@') {
            const prev = t[i - 1];
            if (asciiAlnum(prev) or prev == '_' or prev == '-') return .success(i + 1);
            break;
        }
        if (!asciiAlnum(c) and c != '_' and c != '-' and c != '.' and c != '+' and c != '~') break;
    }
    return .failure(0);
}

const digit = range('0', '9');
const hex = anyOf(.{ digit, range('a', 'f'), range('A', 'F') });
const segment6 = times(1, 4, hex);
const rightContext6 = notAhead(seq(.{ eq(':'), anyOf(.{ hex, eq(':') }) }));

// Eq("::") examines two UTF-8 bytes even on failure, unlike two Eq(':')s.
fn doubleColon(t: Text, at: usize) Result {
    if (at + 1 < t.len and t[at] == ':' and t[at + 1] == ':') return .success(at + 2);
    var bytes: usize = 0;
    var end = at;
    while (end < t.len and bytes < 2) {
        bytes += std.unicode.utf8CodepointSequenceLength(t[end]) catch unreachable;
        if (bytes > 2) break;
        end += 1;
    }
    return .failure(end);
}

fn matchIpAddr(t: Text, begin: usize) Result {
    const segment4 = comptime anyOf(.{
        seq(.{ eq('1'), digit, opt(digit) }),
        seq(.{ eq('2'), anyOf(.{ seq(.{ range('0', '4'), digit }), seq(.{ eq('5'), range('0', '4') }) }) }),
        seq(.{ digit, opt(digit) }),
    });
    const ipv4 = comptime seq(.{
        times(3, 3, seq(.{ segment4, eq('.') })),              segment4,
        notAhead(anyOf(.{ digit, seq(.{ eq('.'), digit }) })),
    });
    const full6 = comptime seq(.{ times(7, 7, seq(.{ segment6, eq(':') })), segment6, rightContext6 });
    const full = anyOf(.{ ipv4, full6 })(t, begin);
    if (full.ok) return full;

    const segmentColon = comptime seq(.{ segment6, eq(':') });
    const leading = seq(.{ doubleColon, opt(seq(.{ times(0, 7, segmentColon), segment6 })), rightContext6 })(t, begin);
    if (leading.ok) return leading;

    const left = seq(.{ times(1, 6, seq(.{ segmentColon, notAhead(eq(':')) })), segment6, doubleColon })(t, begin);
    if (!left.ok) return .failure(@max(full.next, left.next));
    const colons = std.mem.countScalar(u21, t[begin..left.next], ':');
    const prefix = repeat(t, left.next, 0, 7 -| colons, segmentColon);
    const tail = segment6(t, prefix.next);
    const right = rightContext6(t, if (tail.ok) tail.next else left.next);
    if (right.ok) return right;
    return .failure(@max(full.next, right.next));
}

fn matchMacAddr(t: Text, begin: usize) Result {
    return seq(.{ times(5, 5, seq(.{ hex, hex, anyOf(.{ eq('-'), eq(':') }) })), hex, hex })(t, begin);
}

fn consumePort(t: Text, begin: usize) Result {
    if (begin == t.len or t[begin] != ':') return .failure(0);
    var i = begin + 1;
    while (i < t.len and jp.digit(t[i])) : (i += 1) {
        if (i == begin + 6) return .failure(0);
    }
    return if (i > begin + 1) .success(i) else .failure(0);
}

fn urlChar(c: u21) bool {
    return asciiAlnum(c) or (c < 128 and std.mem.findScalar(u8, "-._~:/?#[]@!$&'()*+,;=%", @intCast(c)) != null);
}

fn consumePathQueryFragment(t: Text, begin: usize) Result {
    if (begin == t.len or (t[begin] != '/' and t[begin] != '?' and t[begin] != '#')) return .failure(0);
    var i = begin + 1;
    while (i < t.len and urlChar(t[i])) : (i += 1) {
        if (t[i] == '.' and (i + 1 == t.len or !urlChar(t[i + 1]))) break;
    }
    return .success(i);
}

fn matchDomain(t: Text, begin: usize) Result {
    var i = begin;
    var last = Result.failure(0);
    while (i < t.len) {
        const start = i;
        while (i < t.len and (jp.caseSensitive(t[i]) or t[i] == '_' or t[i] == '-')) i += 1;
        if (start == i) break;
        last = .success(i);
        if (i == t.len or t[i] != '.') break;
        i += 1;
    }
    return last;
}

// The upstream BUILD rule inserts exactly two spellings per TLD.
fn confidentTld(tld: Text) bool {
    if (tld.len == 0) return false;
    const upper = tld[0] >= 'A' and tld[0] <= 'Z';
    var lines = std.mem.tokenizeScalar(u8, @embedFile("data/tlds.txt"), '\n');
    next: while (lines.next()) |line| {
        if (line.len != tld.len) continue;
        for (line, tld) |c, cp| {
            if (cp != (if (upper) std.ascii.toUpper(c) else c)) continue :next;
        }
        return true;
    }
    return false;
}

const Captures = struct {
    spans: [5]Span = undefined,
    len: usize = 0,
    next: usize = 0,

    fn capture(self: *Captures, t: Text, at: *usize, comptime kind: Kind, comptime required: bool) bool {
        const matcher: Matcher = switch (kind) {
            .URL_SCHEME => consumeScheme,
            .URL_USER => consumeUser,
            .URL_DOMAIN => matchDomain,
            .URL_IP => matchIpAddr,
            .URL_MAC => matchMacAddr,
            .URL_PORT => consumePort,
            .URL_PATH_QUERY_FRAGMENT => consumePathQueryFragment,
            .NONE => unreachable,
        };
        const r = matcher(t, at.*);
        if (!r.ok) {
            if (required) self.next = r.next;
            return false;
        }
        self.spans[self.len] = .{ .kind = kind, .begin = at.*, .end = r.next };
        self.len += 1;
        self.next = r.next;
        at.* = r.next;
        return true;
    }

    fn requireAny(self: *Captures, t: Text, at: *usize, comptime kinds: []const Kind) bool {
        var farthest = at.*;
        inline for (kinds) |kind| {
            if (self.capture(t, at, kind, true)) return true;
            farthest = @max(farthest, self.next);
        }
        self.next = farthest;
        return false;
    }
};

fn matchUrlWithScheme(t: Text, begin: usize) Captures {
    var at = begin;
    var result: Captures = .{};
    if (!result.capture(t, &at, .URL_SCHEME, true)) return result;
    _ = result.capture(t, &at, .URL_USER, false);
    if (!result.requireAny(t, &at, &.{ .URL_DOMAIN, .URL_IP, .URL_MAC })) return result;
    _ = result.capture(t, &at, .URL_PORT, false);
    _ = result.capture(t, &at, .URL_PATH_QUERY_FRAGMENT, false);
    return result;
}

fn matchUrlWithoutScheme(t: Text, begin: usize) Captures {
    var at = begin;
    var result: Captures = .{};
    _ = result.capture(t, &at, .URL_USER, false);
    if (result.capture(t, &at, .URL_DOMAIN, true)) {
        const domain = t[result.spans[result.len - 1].begin..at];
        const dot = std.mem.findScalarLast(u21, domain, '.') orelse return .{};
        if (!confidentTld(domain[dot + 1 ..])) {
            result.len = 0;
            return result;
        }
    } else if (!result.requireAny(t, &at, &.{ .URL_IP, .URL_MAC })) return result;
    _ = result.capture(t, &at, .URL_PORT, false);
    _ = result.capture(t, &at, .URL_PATH_QUERY_FRAGMENT, false);
    return result;
}

fn matchUrl(t: Text, begin: usize) Captures {
    var result = matchUrlWithScheme(t, begin);
    if (result.len == 0) {
        const next = result.next;
        result = matchUrlWithoutScheme(t, begin);
        if (result.len == 0) result.next = @max(next, result.next);
    }
    if (result.len != 0) result.next = @min(result.spans[result.len - 1].end, result.next);
    return result;
}

pub const Iterator = struct {
    text: Text,
    pos: usize = 0,
    captured: Captures = .{},
    index: usize = 0,

    pub fn next(self: *Iterator) ?Span {
        const t = self.text;
        while (self.index == self.captured.len) {
            if (self.pos == t.len) return null;
            if (!asciiAlnum(t[self.pos]) and t[self.pos] != ':') {
                self.pos += 1;
                continue;
            }
            self.captured = matchUrl(t, self.pos);
            self.index = 0;
            if (self.captured.next > self.pos) {
                self.pos = self.captured.next;
            } else {
                self.pos += 1;
                while (self.pos < t.len and asciiAlnum(t[self.pos])) self.pos += 1;
            }
        }
        defer self.index += 1;
        return self.captured.spans[self.index];
    }
};

test "URL matcher preserves case, partial captures and failure positions" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "site.aC", "0000000" },
        .{ "site.AC", "3333333" },
        .{ "http://café.jp/", "111111133333337" },
        .{ "1::1", "0000" },
        .{ "2001:db8::2", "44444444444" },
        .{ "http://[2001:db8::2]/", "111111104444444444400" },
        .{ "https://user@example.com:12345/path.", "111111112222233333333333666666777770" },
        .{ "192.168.0.255", "0000000000000" },
        .{ "192.168.0.254", "4444444444444" },
        .{ "00:0a:85:9a:63:16", "55555555555555555" },
        .{ "約site.jp:123456", "033333330000000" },
    };
    for (cases) |item| {
        var cps: [64]u21 = undefined;
        var it = (try std.unicode.Utf8View.init(item[0])).iterator();
        var len: usize = 0;
        while (it.nextCodepoint()) |c| : (len += 1) cps[len] = c;
        var types: [64]u8 = @splat('0');
        var iter = Iterator{ .text = cps[0..len] };
        while (iter.next()) |span| @memset(types[span.begin..span.end], '0' + @backingInt(span.kind));
        try std.testing.expectEqualStrings(item[1], types[0..len]);
    }
}
