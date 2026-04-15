/// Configuration for zig-twitter.
///
/// Defines the Config struct with defaults, ported from Python twitter_cli.config.
/// Supports loading from TOML config files.
const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const FilterMode = enum {
    top_n,
    score,
    all,
};

pub const FilterWeights = struct {
    likes: f64 = 1.0,
    retweets: f64 = 3.0,
    replies: f64 = 2.0,
    bookmarks: f64 = 5.0,
    views_log: f64 = 0.5,
};

pub const FilterConfig = struct {
    mode: FilterMode = .top_n,
    top_n: u32 = 20,
    min_score: f64 = 50.0,
    exclude_retweets: bool = false,
    weights: FilterWeights = .{},
};

pub const FetchConfig = struct {
    count: u32 = 50,
};

pub const RateLimitConfig = struct {
    request_delay: f64 = 2.5,
    max_retries: u32 = 3,
    retry_base_delay: f64 = 5.0,
    max_count: u32 = 200,
};

pub const Config = struct {
    fetch: FetchConfig = .{},
    filter: FilterConfig = .{},
    rate_limit: RateLimitConfig = .{},
};

/// Returns the default configuration.
pub fn defaultConfig() Config {
    return .{};
}

/// Load a Config from a TOML string, merging over defaults.
/// Unknown keys are silently ignored. Parse errors on values
/// cause that key to be skipped (keeping the default).
pub fn loadConfigFromString(toml: []const u8) Config {
    var cfg = defaultConfig();
    var section: Section = .none;

    var iter = std.mem.splitScalar(u8, toml, '\n');
    while (iter.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, &.{ ' ', '\t', '\r' });
        if (line.len == 0 or line[0] == '#') continue;

        // Section header
        if (line[0] == '[') {
            section = parseSection(line);
            continue;
        }

        // Key = value
        const eq_pos = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq_pos], &.{ ' ', '\t' });
        const val = std.mem.trim(u8, line[eq_pos + 1 ..], &.{ ' ', '\t' });

        switch (section) {
            .fetch => applyFetch(&cfg.fetch, key, val),
            .filter => applyFilter(&cfg.filter, key, val),
            .filter_weights => applyWeights(&cfg.filter.weights, key, val),
            .rate_limit => applyRateLimit(&cfg.rate_limit, key, val),
            .none => {},
        }
    }
    return cfg;
}

/// Load a Config from a TOML file at the given path, merged over defaults.
/// If the file cannot be read, returns the default config.
pub fn loadConfigFromFile(io: Io, path: []const u8) Config {
    var buf: [8192]u8 = undefined;
    const contents = Io.Dir.cwd().readFile(io, path, &buf) catch return defaultConfig();
    return loadConfigFromString(contents);
}

/// Get the POSIX environment block from the C runtime.
fn getPosixBlock() std.process.Environ.Block {
    const c_env = std.c.environ;
    var env_count: usize = 0;
    while (c_env[env_count] != null) : (env_count += 1) {}
    return .{ .slice = c_env[0..env_count :null] };
}

/// Try default config paths: ./config.toml, then ~/.config/zig-twitter/config.toml.
/// Returns the default config if no file is found.
pub fn loadConfig(io: Io) Config {
    // Try current directory first
    if (loadConfigFromFileIfExists(io, "config.toml")) |cfg| return cfg;

    // Try XDG / home directory
    const env: std.process.Environ = .{ .block = getPosixBlock() };
    const home = env.getPosix("HOME") orelse return defaultConfig();
    var path_buf: [512]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "{s}/.config/zig-twitter/config.toml", .{home}) catch return defaultConfig();
    if (loadConfigFromFileIfExists(io, path)) |cfg| return cfg;

    return defaultConfig();
}

fn loadConfigFromFileIfExists(io: Io, path: []const u8) ?Config {
    var buf: [8192]u8 = undefined;
    const contents = Io.Dir.cwd().readFile(io, path, &buf) catch return null;
    return loadConfigFromString(contents);
}

// ── TOML helpers ──────────────────────────────────────────────────────

const Section = enum {
    none,
    fetch,
    filter,
    filter_weights,
    rate_limit,
};

fn parseSection(line: []const u8) Section {
    // Strip brackets: "[section]" -> "section"
    const end = std.mem.indexOfScalar(u8, line, ']') orelse return .none;
    if (end < 2) return .none;
    const name = std.mem.trim(u8, line[1..end], &.{ ' ', '\t' });

    if (std.mem.eql(u8, name, "fetch")) return .fetch;
    if (std.mem.eql(u8, name, "filter")) return .filter;
    if (std.mem.eql(u8, name, "filter.weights")) return .filter_weights;
    if (std.mem.eql(u8, name, "rateLimit")) return .rate_limit;
    return .none;
}

fn applyFetch(fetch: *FetchConfig, key: []const u8, val: []const u8) void {
    if (std.mem.eql(u8, key, "count")) {
        fetch.count = parseU32(val) orelse return;
    }
}

fn applyFilter(filter: *FilterConfig, key: []const u8, val: []const u8) void {
    if (std.mem.eql(u8, key, "mode")) {
        const s = stripQuotes(val);
        if (std.mem.eql(u8, s, "topN") or std.mem.eql(u8, s, "top_n")) {
            filter.mode = .top_n;
        } else if (std.mem.eql(u8, s, "score")) {
            filter.mode = .score;
        } else if (std.mem.eql(u8, s, "all")) {
            filter.mode = .all;
        }
    } else if (std.mem.eql(u8, key, "topN")) {
        filter.top_n = parseU32(val) orelse return;
    } else if (std.mem.eql(u8, key, "minScore")) {
        filter.min_score = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "excludeRetweets")) {
        filter.exclude_retweets = parseBool(val) orelse return;
    }
}

fn applyWeights(weights: *FilterWeights, key: []const u8, val: []const u8) void {
    if (std.mem.eql(u8, key, "likes")) {
        weights.likes = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "retweets")) {
        weights.retweets = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "replies")) {
        weights.replies = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "bookmarks")) {
        weights.bookmarks = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "views_log")) {
        weights.views_log = parseF64(val) orelse return;
    }
}

fn applyRateLimit(rl: *RateLimitConfig, key: []const u8, val: []const u8) void {
    if (std.mem.eql(u8, key, "requestDelay")) {
        rl.request_delay = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "maxRetries")) {
        rl.max_retries = parseU32(val) orelse return;
    } else if (std.mem.eql(u8, key, "retryBaseDelay")) {
        rl.retry_base_delay = parseF64(val) orelse return;
    } else if (std.mem.eql(u8, key, "maxCount")) {
        rl.max_count = parseU32(val) orelse return;
    }
}

fn stripQuotes(s: []const u8) []const u8 {
    if (s.len >= 2 and s[0] == '"' and s[s.len - 1] == '"') return s[1 .. s.len - 1];
    if (s.len >= 2 and s[0] == '\'' and s[s.len - 1] == '\'') return s[1 .. s.len - 1];
    return s;
}

fn parseU32(s: []const u8) ?u32 {
    return std.fmt.parseInt(u32, s, 10) catch return null;
}

fn parseF64(s: []const u8) ?f64 {
    return std.fmt.parseFloat(f64, s) catch return null;
}

fn parseBool(s: []const u8) ?bool {
    if (std.mem.eql(u8, s, "true")) return true;
    if (std.mem.eql(u8, s, "false")) return false;
    return null;
}

// ── Tests ──────────────────────────────────────────────────────────────

test "defaultConfig has expected fetch count" {
    const cfg = defaultConfig();
    try testing.expectEqual(@as(u32, 50), cfg.fetch.count);
}

test "defaultConfig has expected filter defaults" {
    const cfg = defaultConfig();
    try testing.expectEqual(FilterMode.top_n, cfg.filter.mode);
    try testing.expectEqual(@as(u32, 20), cfg.filter.top_n);
    try testing.expectEqual(@as(f64, 50.0), cfg.filter.min_score);
    try testing.expect(!cfg.filter.exclude_retweets);
}

test "defaultConfig has expected filter weights" {
    const w = defaultConfig().filter.weights;
    try testing.expectEqual(@as(f64, 1.0), w.likes);
    try testing.expectEqual(@as(f64, 3.0), w.retweets);
    try testing.expectEqual(@as(f64, 2.0), w.replies);
    try testing.expectEqual(@as(f64, 5.0), w.bookmarks);
    try testing.expectEqual(@as(f64, 0.5), w.views_log);
}

test "defaultConfig has expected rate limit defaults" {
    const rl = defaultConfig().rate_limit;
    try testing.expectEqual(@as(f64, 2.5), rl.request_delay);
    try testing.expectEqual(@as(u32, 3), rl.max_retries);
    try testing.expectEqual(@as(f64, 5.0), rl.retry_base_delay);
    try testing.expectEqual(@as(u32, 200), rl.max_count);
}

test "Config can be customized" {
    const cfg = Config{
        .fetch = .{ .count = 100 },
        .filter = .{
            .mode = .score,
            .min_score = 75.0,
            .exclude_retweets = true,
            .weights = .{ .likes = 2.0 },
        },
        .rate_limit = .{ .max_retries = 5 },
    };
    try testing.expectEqual(@as(u32, 100), cfg.fetch.count);
    try testing.expectEqual(FilterMode.score, cfg.filter.mode);
    try testing.expectEqual(@as(f64, 75.0), cfg.filter.min_score);
    try testing.expect(cfg.filter.exclude_retweets);
    try testing.expectEqual(@as(f64, 2.0), cfg.filter.weights.likes);
    // Non-overridden weights keep defaults
    try testing.expectEqual(@as(f64, 3.0), cfg.filter.weights.retweets);
    try testing.expectEqual(@as(u32, 5), cfg.rate_limit.max_retries);
}

test "loadConfigFromString: full TOML config" {
    const toml =
        \\[fetch]
        \\count = 100
        \\
        \\[filter]
        \\mode = "score"
        \\topN = 10
        \\minScore = 75.5
        \\excludeRetweets = true
        \\
        \\[filter.weights]
        \\likes = 2.0
        \\retweets = 4.0
        \\replies = 1.5
        \\bookmarks = 6.0
        \\views_log = 0.8
        \\
        \\[rateLimit]
        \\requestDelay = 3.0
        \\maxRetries = 5
        \\retryBaseDelay = 10.0
        \\maxCount = 500
    ;
    const cfg = loadConfigFromString(toml);

    try testing.expectEqual(@as(u32, 100), cfg.fetch.count);
    try testing.expectEqual(FilterMode.score, cfg.filter.mode);
    try testing.expectEqual(@as(u32, 10), cfg.filter.top_n);
    try testing.expectEqual(@as(f64, 75.5), cfg.filter.min_score);
    try testing.expect(cfg.filter.exclude_retweets);
    try testing.expectEqual(@as(f64, 2.0), cfg.filter.weights.likes);
    try testing.expectEqual(@as(f64, 4.0), cfg.filter.weights.retweets);
    try testing.expectEqual(@as(f64, 1.5), cfg.filter.weights.replies);
    try testing.expectEqual(@as(f64, 6.0), cfg.filter.weights.bookmarks);
    try testing.expectEqual(@as(f64, 0.8), cfg.filter.weights.views_log);
    try testing.expectEqual(@as(f64, 3.0), cfg.rate_limit.request_delay);
    try testing.expectEqual(@as(u32, 5), cfg.rate_limit.max_retries);
    try testing.expectEqual(@as(f64, 10.0), cfg.rate_limit.retry_base_delay);
    try testing.expectEqual(@as(u32, 500), cfg.rate_limit.max_count);
}

test "loadConfigFromString: partial config keeps defaults" {
    const toml =
        \\[fetch]
        \\count = 200
    ;
    const cfg = loadConfigFromString(toml);

    try testing.expectEqual(@as(u32, 200), cfg.fetch.count);
    // Everything else stays default
    try testing.expectEqual(FilterMode.top_n, cfg.filter.mode);
    try testing.expectEqual(@as(u32, 20), cfg.filter.top_n);
    try testing.expectEqual(@as(f64, 1.0), cfg.filter.weights.likes);
    try testing.expectEqual(@as(u32, 3), cfg.rate_limit.max_retries);
}

test "loadConfigFromString: empty string returns defaults" {
    const cfg = loadConfigFromString("");
    try testing.expectEqual(@as(u32, 50), cfg.fetch.count);
    try testing.expectEqual(FilterMode.top_n, cfg.filter.mode);
}

test "loadConfigFromString: comments and blank lines are ignored" {
    const toml =
        \\# This is a comment
        \\
        \\[fetch]
        \\# Another comment
        \\count = 75
        \\
    ;
    const cfg = loadConfigFromString(toml);
    try testing.expectEqual(@as(u32, 75), cfg.fetch.count);
}

test "loadConfigFromString: invalid values keep defaults" {
    const toml =
        \\[fetch]
        \\count = not_a_number
        \\
        \\[filter]
        \\minScore = invalid
    ;
    const cfg = loadConfigFromString(toml);
    try testing.expectEqual(@as(u32, 50), cfg.fetch.count);
    try testing.expectEqual(@as(f64, 50.0), cfg.filter.min_score);
}

test "loadConfigFromString: filter mode variants" {
    const cfg1 = loadConfigFromString("[filter]\nmode = \"topN\"");
    try testing.expectEqual(FilterMode.top_n, cfg1.filter.mode);

    const cfg2 = loadConfigFromString("[filter]\nmode = \"all\"");
    try testing.expectEqual(FilterMode.all, cfg2.filter.mode);

    const cfg3 = loadConfigFromString("[filter]\nmode = \"score\"");
    try testing.expectEqual(FilterMode.score, cfg3.filter.mode);
}

test "loadConfigFromString: unknown sections and keys are ignored" {
    const toml =
        \\[unknown]
        \\foo = bar
        \\
        \\[fetch]
        \\count = 30
        \\unknownKey = 999
    ;
    const cfg = loadConfigFromString(toml);
    try testing.expectEqual(@as(u32, 30), cfg.fetch.count);
}

test "loadConfig: returns defaults when no file exists" {
    // loadConfig will not find config.toml in test cwd/.config
    // This just verifies it doesn't crash and returns defaults
    const cfg = loadConfig(testing.io);
    try testing.expectEqual(@as(u32, 50), cfg.fetch.count);
}
