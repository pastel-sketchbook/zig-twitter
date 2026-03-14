/// Terminal output formatting for tweets and user profiles.
///
/// ANSI-based table and detail views, ported from Python twitter_cli.formatter.
const std = @import("std");
const testing = std.testing;

const models = @import("models.zig");
const Tweet = models.Tweet;
const TweetMedia = models.TweetMedia;
const MediaType = models.MediaType;
const UserProfile = models.UserProfile;

/// Format a number with K/M suffixes for compact display.
pub fn formatNumber(buf: []u8, n: u64) []const u8 {
    const f: f64 = @floatFromInt(n);
    if (n >= 1_000_000) {
        const len = std.fmt.bufPrint(buf, "{d:.1}M", .{f / 1_000_000.0}) catch return "?";
        return buf[0..len.len];
    }
    if (n >= 1_000) {
        const len = std.fmt.bufPrint(buf, "{d:.1}K", .{f / 1_000.0}) catch return "?";
        return buf[0..len.len];
    }
    const len = std.fmt.bufPrint(buf, "{d}", .{n}) catch return "?";
    return buf[0..len.len];
}

/// Format a tweet as a single-line summary for table display.
/// Caller owns the returned memory.
pub fn formatTweetLine(tweet: Tweet, index: usize, allocator: std.mem.Allocator) ![]const u8 {
    var likes_buf: [16]u8 = undefined;
    var rts_buf: [16]u8 = undefined;
    var replies_buf: [16]u8 = undefined;
    var views_buf: [16]u8 = undefined;

    const likes_str = formatNumber(&likes_buf, tweet.metrics.likes);
    const rts_str = formatNumber(&rts_buf, tweet.metrics.retweets);
    const replies_str = formatNumber(&replies_buf, tweet.metrics.replies);
    const views_str = formatNumber(&views_buf, tweet.metrics.views);

    // Truncate text to 80 chars
    const max_text_len = 80;
    const text_display = if (tweet.text.len > max_text_len)
        tweet.text[0..max_text_len]
    else
        tweet.text;

    const score_str = if (tweet.score > 0)
        try std.fmt.allocPrint(allocator, "{d:.1}", .{tweet.score})
    else
        try allocator.dupe(u8, "-");

    defer allocator.free(score_str);

    return std.fmt.allocPrint(
        allocator,
        "{d:>3}  @{s}{s}  {s}  ❤️{s} 🔄{s} 💬{s} 👁️{s}  [{s}]",
        .{
            index + 1,
            tweet.author.screen_name,
            if (tweet.author.verified) " ✓" else "",
            text_display,
            likes_str,
            rts_str,
            replies_str,
            views_str,
            score_str,
        },
    );
}

/// Format a tweet detail view.
/// Caller owns the returned memory.
pub fn formatTweetDetail(tweet: Tweet, allocator: std.mem.Allocator) ![]const u8 {
    var likes_buf: [16]u8 = undefined;
    var rts_buf: [16]u8 = undefined;
    var replies_buf: [16]u8 = undefined;
    var bookmarks_buf: [16]u8 = undefined;
    var views_buf: [16]u8 = undefined;

    var list = std.array_list.Managed(u8).init(allocator);
    errdefer list.deinit();
    const writer = list.writer();

    // Author line
    try writer.print("@{s}{s} ({s})", .{
        tweet.author.screen_name,
        if (tweet.author.verified) " ✓" else "",
        tweet.author.name,
    });

    // Tweet text
    try writer.print("\n\n{s}", .{tweet.text});

    // Media section
    if (tweet.media.len > 0) {
        try writer.writeAll("\n");
        for (tweet.media) |m| {
            const prefix = switch (m.type) {
                .photo => "📷",
                .video => "🎬",
                .animated_gif => "🔄",
            };
            try writer.print("\n{s} {s}", .{ prefix, m.url });
        }
    }

    // URLs section
    if (tweet.urls.len > 0) {
        try writer.writeAll("\n");
        for (tweet.urls) |url| {
            const prefix = if (isYouTubeUrl(url)) "▶️" else "🔗";
            try writer.print("\n{s} {s}", .{ prefix, url });
        }
    }

    // Metrics line
    try writer.print("\n\n❤️ {s}  🔄 {s}  💬 {s}  🔖 {s}  👁️ {s}", .{
        formatNumber(&likes_buf, tweet.metrics.likes),
        formatNumber(&rts_buf, tweet.metrics.retweets),
        formatNumber(&replies_buf, tweet.metrics.replies),
        formatNumber(&bookmarks_buf, tweet.metrics.bookmarks),
        formatNumber(&views_buf, tweet.metrics.views),
    });

    // Timestamp line
    try writer.print("\n🕐 {s} · https://x.com/{s}/status/{s}", .{
        tweet.created_at,
        tweet.author.screen_name,
        tweet.id,
    });

    return list.toOwnedSlice();
}

fn isYouTubeUrl(url: []const u8) bool {
    return std.mem.indexOf(u8, url, "youtube.com") != null or
        std.mem.indexOf(u8, url, "youtu.be") != null;
}

/// Format a user profile for display.
/// Caller owns the returned memory.
pub fn formatUserProfile(user: UserProfile, allocator: std.mem.Allocator) ![]const u8 {
    var followers_buf: [16]u8 = undefined;
    var following_buf: [16]u8 = undefined;
    var tweets_buf: [16]u8 = undefined;
    var likes_buf: [16]u8 = undefined;

    return std.fmt.allocPrint(
        allocator,
        \\@{s}{s} ({s})
        \\{s}
        \\👥 {s} followers · {s} following · {s} tweets · {s} likes
        \\🔗 x.com/{s}
    ,
        .{
            user.screen_name,
            if (user.verified) " ✓" else "",
            user.name,
            if (user.bio.len > 0) user.bio else "(no bio)",
            formatNumber(&followers_buf, user.followers_count),
            formatNumber(&following_buf, user.following_count),
            formatNumber(&tweets_buf, user.tweets_count),
            formatNumber(&likes_buf, user.likes_count),
            user.screen_name,
        },
    );
}

/// Format filter statistics summary.
/// Caller owns the returned memory.
pub fn formatFilterStats(original_count: usize, filtered_count: usize, allocator: std.mem.Allocator) ![]const u8 {
    return std.fmt.allocPrint(
        allocator,
        "📊 Filter: {d} → {d} tweets",
        .{ original_count, filtered_count },
    );
}

// ── Tests ──────────────────────────────────────────────────────────────

test "formatNumber under 1000" {
    var buf: [16]u8 = undefined;
    try testing.expectEqualStrings("0", formatNumber(&buf, 0));
    try testing.expectEqualStrings("999", formatNumber(&buf, 999));
    try testing.expectEqualStrings("42", formatNumber(&buf, 42));
}

test "formatNumber thousands" {
    var buf: [16]u8 = undefined;
    try testing.expectEqualStrings("1.0K", formatNumber(&buf, 1000));
    try testing.expectEqualStrings("5.5K", formatNumber(&buf, 5500));
    try testing.expectEqualStrings("999.9K", formatNumber(&buf, 999_900));
}

test "formatNumber millions" {
    var buf: [16]u8 = undefined;
    try testing.expectEqualStrings("1.0M", formatNumber(&buf, 1_000_000));
    try testing.expectEqualStrings("2.5M", formatNumber(&buf, 2_500_000));
}

test "formatTweetLine produces expected output" {
    const tweet = Tweet{
        .id = "123",
        .text = "Hello world",
        .author = .{ .id = "1", .name = "Test User", .screen_name = "testuser", .verified = true },
        .metrics = .{ .likes = 10, .retweets = 5, .replies = 3, .views = 1000 },
        .created_at = "2024-01-01",
        .score = 42.5,
    };
    const line = try formatTweetLine(tweet, 0, testing.allocator);
    defer testing.allocator.free(line);

    try testing.expect(std.mem.indexOf(u8, line, "@testuser") != null);
    try testing.expect(std.mem.indexOf(u8, line, "Hello world") != null);
    try testing.expect(std.mem.indexOf(u8, line, "42.5") != null);
}

test "formatTweetDetail includes tweet link" {
    const tweet = Tweet{
        .id = "456",
        .text = "Test tweet",
        .author = .{ .id = "1", .name = "Author", .screen_name = "author" },
        .metrics = .{ .likes = 100 },
        .created_at = "2024-01-01",
    };
    const detail = try formatTweetDetail(tweet, testing.allocator);
    defer testing.allocator.free(detail);

    try testing.expect(std.mem.indexOf(u8, detail, "x.com/author/status/456") != null);
    try testing.expect(std.mem.indexOf(u8, detail, "Test tweet") != null);
}

test "formatUserProfile includes screen name and stats" {
    const user = UserProfile{
        .id = "100",
        .name = "Jane",
        .screen_name = "jane",
        .bio = "Builder",
        .followers_count = 5000,
        .following_count = 200,
    };
    const profile = try formatUserProfile(user, testing.allocator);
    defer testing.allocator.free(profile);

    try testing.expect(std.mem.indexOf(u8, profile, "@jane") != null);
    try testing.expect(std.mem.indexOf(u8, profile, "5.0K followers") != null);
    try testing.expect(std.mem.indexOf(u8, profile, "Builder") != null);
}

test "formatFilterStats" {
    const stats = try formatFilterStats(50, 20, testing.allocator);
    defer testing.allocator.free(stats);
    try testing.expect(std.mem.indexOf(u8, stats, "50") != null);
    try testing.expect(std.mem.indexOf(u8, stats, "20") != null);
}

test "formatTweetDetail includes media and urls" {
    const media = [_]TweetMedia{
        .{ .type = .photo, .url = "https://pbs.twimg.com/media/photo1.jpg" },
    };
    const urls = [_][]const u8{
        "https://www.youtube.com/watch?v=abc123",
    };
    const tweet = Tweet{
        .id = "789",
        .text = "Check this out",
        .author = .{ .id = "1", .name = "Tester", .screen_name = "tester" },
        .metrics = .{ .likes = 50 },
        .created_at = "2024-06-01",
        .media = &media,
        .urls = &urls,
    };
    const detail = try formatTweetDetail(tweet, testing.allocator);
    defer testing.allocator.free(detail);

    try testing.expect(std.mem.indexOf(u8, detail, "📷 https://pbs.twimg.com/media/photo1.jpg") != null);
    try testing.expect(std.mem.indexOf(u8, detail, "▶️ https://www.youtube.com/watch?v=abc123") != null);
}
