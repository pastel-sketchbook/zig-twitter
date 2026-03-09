/// Tweet filtering and engagement scoring.
///
/// Scores tweets by a weighted engagement formula and filters by
/// configurable rules (topN, min score, language, retweet exclusion).
/// Ported from Python twitter_cli.filter.
const std = @import("std");
const testing = std.testing;
const math = std.math;

const models = @import("models.zig");
const Tweet = models.Tweet;
const Metrics = models.Metrics;
const cfg = @import("config.zig");
const FilterConfig = cfg.FilterConfig;
const FilterWeights = cfg.FilterWeights;
const FilterMode = cfg.FilterMode;

/// Calculate engagement score for a single tweet.
///
/// Formula:
///   score = w_likes × likes
///         + w_retweets × retweets
///         + w_replies × replies
///         + w_bookmarks × bookmarks
///         + w_views_log × log10(max(views, 1))
pub fn scoreTweet(tweet: Tweet, weights: FilterWeights) f64 {
    const m = tweet.metrics;
    const views_f: f64 = @floatFromInt(@max(m.views, 1));
    return weights.likes * @as(f64, @floatFromInt(m.likes)) +
        weights.retweets * @as(f64, @floatFromInt(m.retweets)) +
        weights.replies * @as(f64, @floatFromInt(m.replies)) +
        weights.bookmarks * @as(f64, @floatFromInt(m.bookmarks)) +
        weights.views_log * @log10(views_f);
}

/// Round to one decimal place.
fn roundTo1(val: f64) f64 {
    return @round(val * 10.0) / 10.0;
}

/// Filter and rank tweets according to the filter configuration.
/// Returns a new slice allocated with the given allocator. Caller owns the memory.
/// The returned tweets have their score field set.
pub fn filterTweets(
    tweets: []const Tweet,
    filter_config: FilterConfig,
    allocator: std.mem.Allocator,
) ![]Tweet {
    // 1. Collect tweets that pass pre-filters
    var filtered: std.ArrayListUnmanaged(Tweet) = .empty;
    defer filtered.deinit(allocator);

    for (tweets) |tweet| {
        // Exclude retweets if configured
        if (filter_config.exclude_retweets and tweet.is_retweet) continue;

        // Score the tweet
        var scored = tweet;
        scored.score = roundTo1(scoreTweet(tweet, filter_config.weights));
        try filtered.append(allocator, scored);
    }

    // 2. Sort by score descending
    std.mem.sortUnstable(Tweet, filtered.items, {}, struct {
        fn lessThan(_: void, a: Tweet, b: Tweet) bool {
            return b.score < a.score;
        }
    }.lessThan);

    // 3. Apply filter mode
    const items = filtered.items;
    const result_len = switch (filter_config.mode) {
        .top_n => @min(items.len, filter_config.top_n),
        .score => blk: {
            var count: usize = 0;
            for (items) |t| {
                if (t.score >= filter_config.min_score) count += 1 else break;
            }
            break :blk count;
        },
        .all => items.len,
    };

    const result = try allocator.alloc(Tweet, result_len);
    @memcpy(result, items[0..result_len]);
    return result;
}

// ── Tests ──────────────────────────────────────────────────────────────

fn makeTweet(id: []const u8, likes: u64, retweets: u64, replies: u64, views: u64, bookmarks: u64) Tweet {
    return .{
        .id = id,
        .text = "test",
        .author = .{ .id = "1", .name = "Test", .screen_name = "test" },
        .metrics = .{
            .likes = likes,
            .retweets = retweets,
            .replies = replies,
            .views = views,
            .bookmarks = bookmarks,
        },
        .created_at = "",
    };
}

test "scoreTweet with default weights" {
    const tweet = makeTweet("1", 10, 5, 3, 1000, 2);
    const score = scoreTweet(tweet, .{});
    // 1.0*10 + 3.0*5 + 2.0*3 + 5.0*2 + 0.5*log10(1000)
    // = 10 + 15 + 6 + 10 + 0.5*3 = 42.5
    try testing.expectApproxEqAbs(@as(f64, 42.5), score, 0.01);
}

test "scoreTweet with zero views uses log10(1) = 0" {
    const tweet = makeTweet("1", 0, 0, 0, 0, 0);
    const score = scoreTweet(tweet, .{});
    try testing.expectEqual(@as(f64, 0.0), score);
}

test "scoreTweet with custom weights" {
    const tweet = makeTweet("1", 100, 0, 0, 1, 0);
    const score = scoreTweet(tweet, .{ .likes = 2.0, .retweets = 0, .replies = 0, .bookmarks = 0, .views_log = 0 });
    try testing.expectEqual(@as(f64, 200.0), score);
}

test "filterTweets topN mode returns top N by score" {
    const tweets = [_]Tweet{
        makeTweet("a", 1, 0, 0, 1, 0),
        makeTweet("b", 100, 0, 0, 1, 0),
        makeTweet("c", 50, 0, 0, 1, 0),
    };
    const result = try filterTweets(&tweets, .{ .mode = .top_n, .top_n = 2 }, testing.allocator);
    defer testing.allocator.free(result);

    try testing.expectEqual(@as(usize, 2), result.len);
    try testing.expectEqualStrings("b", result[0].id);
    try testing.expectEqualStrings("c", result[1].id);
}

test "filterTweets score mode filters by min score" {
    const tweets = [_]Tweet{
        makeTweet("low", 1, 0, 0, 1, 0),
        makeTweet("high", 100, 50, 30, 100000, 20),
    };
    const result = try filterTweets(&tweets, .{ .mode = .score, .min_score = 50.0 }, testing.allocator);
    defer testing.allocator.free(result);

    try testing.expectEqual(@as(usize, 1), result.len);
    try testing.expectEqualStrings("high", result[0].id);
}

test "filterTweets all mode returns everything sorted" {
    const tweets = [_]Tweet{
        makeTweet("a", 1, 0, 0, 1, 0),
        makeTweet("b", 100, 0, 0, 1, 0),
    };
    const result = try filterTweets(&tweets, .{ .mode = .all }, testing.allocator);
    defer testing.allocator.free(result);

    try testing.expectEqual(@as(usize, 2), result.len);
    try testing.expectEqualStrings("b", result[0].id);
    try testing.expectEqualStrings("a", result[1].id);
}

test "filterTweets excludes retweets when configured" {
    var rt = makeTweet("rt", 100, 0, 0, 1, 0);
    rt.is_retweet = true;
    const tweets = [_]Tweet{
        makeTweet("orig", 50, 0, 0, 1, 0),
        rt,
    };
    const result = try filterTweets(&tweets, .{ .mode = .all, .exclude_retweets = true }, testing.allocator);
    defer testing.allocator.free(result);

    try testing.expectEqual(@as(usize, 1), result.len);
    try testing.expectEqualStrings("orig", result[0].id);
}

test "filterTweets sets score on returned tweets" {
    const tweets = [_]Tweet{makeTweet("1", 10, 0, 0, 1, 0)};
    const result = try filterTweets(&tweets, .{ .mode = .all }, testing.allocator);
    defer testing.allocator.free(result);

    try testing.expect(result[0].score > 0);
}

test "filterTweets empty input returns empty" {
    const tweets = [_]Tweet{};
    const result = try filterTweets(&tweets, .{}, testing.allocator);
    defer testing.allocator.free(result);
    try testing.expectEqual(@as(usize, 0), result.len);
}
