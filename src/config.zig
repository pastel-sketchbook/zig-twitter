/// Configuration for zig-twitter.
///
/// Defines the Config struct with defaults, ported from Python twitter_cli.config.
const std = @import("std");
const testing = std.testing;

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
