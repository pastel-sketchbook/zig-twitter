/// Data models for zig-twitter.
///
/// Defines Tweet, Author, Metrics, TweetMedia, and UserProfile as Zig structs,
/// ported from the Python twitter_cli.models module.
const std = @import("std");
const testing = std.testing;

pub const Author = struct {
    id: []const u8,
    name: []const u8,
    screen_name: []const u8,
    profile_image_url: []const u8 = "",
    verified: bool = false,
};

pub const Metrics = struct {
    likes: u64 = 0,
    retweets: u64 = 0,
    replies: u64 = 0,
    quotes: u64 = 0,
    views: u64 = 0,
    bookmarks: u64 = 0,
};

pub const MediaType = enum {
    photo,
    video,
    animated_gif,
};

pub const TweetMedia = struct {
    type: MediaType,
    url: []const u8,
    width: ?u32 = null,
    height: ?u32 = null,
};

pub const Tweet = struct {
    id: []const u8,
    text: []const u8,
    author: Author,
    metrics: Metrics,
    created_at: []const u8,
    media: []const TweetMedia = &.{},
    urls: []const []const u8 = &.{},
    is_retweet: bool = false,
    lang: []const u8 = "",
    retweeted_by: ?[]const u8 = null,
    quoted_tweet: ?*const Tweet = null,
    score: f64 = 0.0,
};

pub const UserProfile = struct {
    id: []const u8,
    name: []const u8,
    screen_name: []const u8,
    bio: []const u8 = "",
    location: []const u8 = "",
    url: []const u8 = "",
    followers_count: u64 = 0,
    following_count: u64 = 0,
    tweets_count: u64 = 0,
    likes_count: u64 = 0,
    verified: bool = false,
    profile_image_url: []const u8 = "",
    created_at: []const u8 = "",
};

// ── Tests ──────────────────────────────────────────────────────────────

test "Author creation with defaults" {
    const author = Author{
        .id = "123",
        .name = "Test User",
        .screen_name = "testuser",
    };
    try testing.expectEqualStrings("123", author.id);
    try testing.expectEqualStrings("Test User", author.name);
    try testing.expectEqualStrings("testuser", author.screen_name);
    try testing.expectEqualStrings("", author.profile_image_url);
    try testing.expect(!author.verified);
}

test "Author creation with all fields" {
    const author = Author{
        .id = "456",
        .name = "Verified User",
        .screen_name = "verified",
        .profile_image_url = "https://pbs.twimg.com/profile.jpg",
        .verified = true,
    };
    try testing.expectEqualStrings("456", author.id);
    try testing.expectEqualStrings("https://pbs.twimg.com/profile.jpg", author.profile_image_url);
    try testing.expect(author.verified);
}

test "Metrics defaults to zero" {
    const m = Metrics{};
    try testing.expectEqual(@as(u64, 0), m.likes);
    try testing.expectEqual(@as(u64, 0), m.retweets);
    try testing.expectEqual(@as(u64, 0), m.replies);
    try testing.expectEqual(@as(u64, 0), m.quotes);
    try testing.expectEqual(@as(u64, 0), m.views);
    try testing.expectEqual(@as(u64, 0), m.bookmarks);
}

test "Metrics with values" {
    const m = Metrics{
        .likes = 100,
        .retweets = 50,
        .replies = 25,
        .quotes = 10,
        .views = 10000,
        .bookmarks = 5,
    };
    try testing.expectEqual(@as(u64, 100), m.likes);
    try testing.expectEqual(@as(u64, 10000), m.views);
}

test "TweetMedia with optional dimensions" {
    const photo = TweetMedia{
        .type = .photo,
        .url = "https://pbs.twimg.com/media/photo.jpg",
    };
    try testing.expectEqual(MediaType.photo, photo.type);
    try testing.expect(photo.width == null);
    try testing.expect(photo.height == null);

    const video = TweetMedia{
        .type = .video,
        .url = "https://video.twimg.com/video.mp4",
        .width = 1920,
        .height = 1080,
    };
    try testing.expectEqual(@as(u32, 1920), video.width.?);
    try testing.expectEqual(@as(u32, 1080), video.height.?);
}

test "Tweet creation with defaults" {
    const tweet = Tweet{
        .id = "1234567890",
        .text = "Hello, world!",
        .author = .{
            .id = "1",
            .name = "Test",
            .screen_name = "test",
        },
        .metrics = .{},
        .created_at = "2024-01-01T00:00:00Z",
    };
    try testing.expectEqualStrings("1234567890", tweet.id);
    try testing.expectEqualStrings("Hello, world!", tweet.text);
    try testing.expectEqualStrings("test", tweet.author.screen_name);
    try testing.expectEqual(@as(u64, 0), tweet.metrics.likes);
    try testing.expectEqual(@as(usize, 0), tweet.media.len);
    try testing.expectEqual(@as(usize, 0), tweet.urls.len);
    try testing.expect(!tweet.is_retweet);
    try testing.expectEqualStrings("", tweet.lang);
    try testing.expect(tweet.retweeted_by == null);
    try testing.expect(tweet.quoted_tweet == null);
    try testing.expectEqual(@as(f64, 0.0), tweet.score);
}

test "Tweet with retweet info" {
    const tweet = Tweet{
        .id = "999",
        .text = "RT content",
        .author = .{ .id = "1", .name = "Original", .screen_name = "original" },
        .metrics = .{ .retweets = 42 },
        .created_at = "2024-01-01",
        .is_retweet = true,
        .retweeted_by = "retweeter",
    };
    try testing.expect(tweet.is_retweet);
    try testing.expectEqualStrings("retweeter", tweet.retweeted_by.?);
}

test "Tweet with quoted tweet" {
    const quoted = Tweet{
        .id = "111",
        .text = "Quoted text",
        .author = .{ .id = "2", .name = "Quoted Author", .screen_name = "quoted" },
        .metrics = .{},
        .created_at = "",
    };
    const tweet = Tweet{
        .id = "222",
        .text = "Quoting this",
        .author = .{ .id = "1", .name = "Quoter", .screen_name = "quoter" },
        .metrics = .{},
        .created_at = "2024-01-01",
        .quoted_tweet = &quoted,
    };
    try testing.expect(tweet.quoted_tweet != null);
    try testing.expectEqualStrings("Quoted text", tweet.quoted_tweet.?.text);
    try testing.expectEqualStrings("quoted", tweet.quoted_tweet.?.author.screen_name);
}

test "UserProfile creation with defaults" {
    const user = UserProfile{
        .id = "100",
        .name = "Jane Doe",
        .screen_name = "janedoe",
    };
    try testing.expectEqualStrings("100", user.id);
    try testing.expectEqualStrings("Jane Doe", user.name);
    try testing.expectEqualStrings("janedoe", user.screen_name);
    try testing.expectEqualStrings("", user.bio);
    try testing.expectEqualStrings("", user.location);
    try testing.expectEqualStrings("", user.url);
    try testing.expectEqual(@as(u64, 0), user.followers_count);
    try testing.expectEqual(@as(u64, 0), user.following_count);
    try testing.expectEqual(@as(u64, 0), user.tweets_count);
    try testing.expectEqual(@as(u64, 0), user.likes_count);
    try testing.expect(!user.verified);
    try testing.expectEqualStrings("", user.profile_image_url);
    try testing.expectEqualStrings("", user.created_at);
}

test "UserProfile with all fields" {
    const user = UserProfile{
        .id = "200",
        .name = "Elon Musk",
        .screen_name = "elonmusk",
        .bio = "Mars & Cars",
        .location = "Mars",
        .url = "https://tesla.com",
        .followers_count = 100_000_000,
        .following_count = 500,
        .tweets_count = 30000,
        .likes_count = 10000,
        .verified = true,
        .profile_image_url = "https://pbs.twimg.com/elon.jpg",
        .created_at = "2009-06-02",
    };
    try testing.expectEqualStrings("Mars & Cars", user.bio);
    try testing.expectEqual(@as(u64, 100_000_000), user.followers_count);
    try testing.expect(user.verified);
}
