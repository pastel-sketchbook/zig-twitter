/// Serialization helpers for Tweet and UserProfile models.
///
/// JSON encode/decode for Tweet and UserProfile, ported from
/// Python twitter_cli.serialization.
const std = @import("std");
const testing = std.testing;
const json = std.json;
const Allocator = std.mem.Allocator;

const models = @import("models.zig");
const Tweet = models.Tweet;
const Author = models.Author;
const Metrics = models.Metrics;
const TweetMedia = models.TweetMedia;
const MediaType = models.MediaType;
const UserProfile = models.UserProfile;

/// Serialize a Tweet to a JSON object value.
/// Caller must manage the lifetime of strings via the arena allocator.
pub fn tweetToJson(tweet: Tweet, allocator: Allocator) !json.Value {
    var obj = json.ObjectMap.empty;

    try obj.put(allocator, "id", .{ .string = tweet.id });
    try obj.put(allocator, "text", .{ .string = tweet.text });
    try obj.put(allocator, "createdAt", .{ .string = tweet.created_at });
    try obj.put(allocator, "isRetweet", .{ .bool = tweet.is_retweet });
    try obj.put(allocator, "lang", .{ .string = tweet.lang });
    try obj.put(allocator, "score", .{ .float = tweet.score });

    if (tweet.retweeted_by) |rb| {
        try obj.put(allocator, "retweetedBy", .{ .string = rb });
    } else {
        try obj.put(allocator, "retweetedBy", .null);
    }

    // Author
    var author_obj = json.ObjectMap.empty;
    try author_obj.put(allocator, "id", .{ .string = tweet.author.id });
    try author_obj.put(allocator, "name", .{ .string = tweet.author.name });
    try author_obj.put(allocator, "screenName", .{ .string = tweet.author.screen_name });
    try author_obj.put(allocator, "profileImageUrl", .{ .string = tweet.author.profile_image_url });
    try author_obj.put(allocator, "verified", .{ .bool = tweet.author.verified });
    try obj.put(allocator, "author", .{ .object = author_obj });

    // Metrics
    var metrics_obj = json.ObjectMap.empty;
    try metrics_obj.put(allocator, "likes", .{ .integer = @intCast(tweet.metrics.likes) });
    try metrics_obj.put(allocator, "retweets", .{ .integer = @intCast(tweet.metrics.retweets) });
    try metrics_obj.put(allocator, "replies", .{ .integer = @intCast(tweet.metrics.replies) });
    try metrics_obj.put(allocator, "quotes", .{ .integer = @intCast(tweet.metrics.quotes) });
    try metrics_obj.put(allocator, "views", .{ .integer = @intCast(tweet.metrics.views) });
    try metrics_obj.put(allocator, "bookmarks", .{ .integer = @intCast(tweet.metrics.bookmarks) });
    try obj.put(allocator, "metrics", .{ .object = metrics_obj });

    // Media
    var media_arr = json.Array.init(allocator);
    for (tweet.media) |m| {
        var media_obj = json.ObjectMap.empty;
        try media_obj.put(allocator, "type", .{ .string = mediaTypeToString(m.type) });
        try media_obj.put(allocator, "url", .{ .string = m.url });
        if (m.width) |w| {
            try media_obj.put(allocator, "width", .{ .integer = @intCast(w) });
        } else {
            try media_obj.put(allocator, "width", .null);
        }
        if (m.height) |h| {
            try media_obj.put(allocator, "height", .{ .integer = @intCast(h) });
        } else {
            try media_obj.put(allocator, "height", .null);
        }
        try media_arr.append(.{ .object = media_obj });
    }
    try obj.put(allocator, "media", .{ .array = media_arr });

    // URLs
    var urls_arr = json.Array.init(allocator);
    for (tweet.urls) |u| {
        try urls_arr.append(.{ .string = u });
    }
    try obj.put(allocator, "urls", .{ .array = urls_arr });

    // Quoted tweet (includes metrics for TUI detail view)
    if (tweet.quoted_tweet) |qt| {
        var qt_obj = json.ObjectMap.empty;
        try qt_obj.put(allocator, "id", .{ .string = qt.id });
        try qt_obj.put(allocator, "text", .{ .string = qt.text });
        var qt_author = json.ObjectMap.empty;
        try qt_author.put(allocator, "screenName", .{ .string = qt.author.screen_name });
        try qt_author.put(allocator, "name", .{ .string = qt.author.name });
        try qt_obj.put(allocator, "author", .{ .object = qt_author });
        var qt_metrics = json.ObjectMap.empty;
        try qt_metrics.put(allocator, "likes", .{ .integer = @intCast(qt.metrics.likes) });
        try qt_metrics.put(allocator, "retweets", .{ .integer = @intCast(qt.metrics.retweets) });
        try qt_metrics.put(allocator, "replies", .{ .integer = @intCast(qt.metrics.replies) });
        try qt_metrics.put(allocator, "views", .{ .integer = @intCast(qt.metrics.views) });
        try qt_obj.put(allocator, "metrics", .{ .object = qt_metrics });
        try obj.put(allocator, "quotedTweet", .{ .object = qt_obj });
    }

    return .{ .object = obj };
}

/// Deserialize a Tweet from a parsed JSON value.
/// Strings reference the original JSON source; use an arena for the parse.
pub fn tweetFromJson(value: json.Value) !Tweet {
    const obj = switch (value) {
        .object => |o| o,
        else => return error.InvalidJson,
    };

    const author_val = obj.get("author") orelse return error.InvalidJson;
    const author_obj = switch (author_val) {
        .object => |o| o,
        else => return error.InvalidJson,
    };

    const metrics_val = obj.get("metrics") orelse return error.InvalidJson;
    const metrics_obj = switch (metrics_val) {
        .object => |o| o,
        else => return error.InvalidJson,
    };

    return Tweet{
        .id = getStringOrEmpty(obj, "id"),
        .text = getStringOrEmpty(obj, "text"),
        .author = .{
            .id = getStringOrEmpty(author_obj, "id"),
            .name = getStringOrEmpty(author_obj, "name"),
            .screen_name = getStringOrEmpty(author_obj, "screenName"),
            .profile_image_url = getStringOrEmpty(author_obj, "profileImageUrl"),
            .verified = getBoolOrFalse(author_obj, "verified"),
        },
        .metrics = .{
            .likes = getU64OrZero(metrics_obj, "likes"),
            .retweets = getU64OrZero(metrics_obj, "retweets"),
            .replies = getU64OrZero(metrics_obj, "replies"),
            .quotes = getU64OrZero(metrics_obj, "quotes"),
            .views = getU64OrZero(metrics_obj, "views"),
            .bookmarks = getU64OrZero(metrics_obj, "bookmarks"),
        },
        .created_at = getStringOrEmpty(obj, "createdAt"),
        .is_retweet = getBoolOrFalse(obj, "isRetweet"),
        .lang = getStringOrEmpty(obj, "lang"),
        .retweeted_by = getOptionalString(obj, "retweetedBy"),
        .score = getF64OrZero(obj, "score"),
    };
}

/// Serialize a UserProfile to a JSON object value.
pub fn userProfileToJson(user: UserProfile, allocator: Allocator) !json.Value {
    var obj = json.ObjectMap.empty;

    try obj.put(allocator, "id", .{ .string = user.id });
    try obj.put(allocator, "name", .{ .string = user.name });
    try obj.put(allocator, "screenName", .{ .string = user.screen_name });
    try obj.put(allocator, "bio", .{ .string = user.bio });
    try obj.put(allocator, "location", .{ .string = user.location });
    try obj.put(allocator, "url", .{ .string = user.url });
    try obj.put(allocator, "followers", .{ .integer = @intCast(user.followers_count) });
    try obj.put(allocator, "following", .{ .integer = @intCast(user.following_count) });
    try obj.put(allocator, "tweets", .{ .integer = @intCast(user.tweets_count) });
    try obj.put(allocator, "likes", .{ .integer = @intCast(user.likes_count) });
    try obj.put(allocator, "verified", .{ .bool = user.verified });
    try obj.put(allocator, "profileImageUrl", .{ .string = user.profile_image_url });
    try obj.put(allocator, "createdAt", .{ .string = user.created_at });

    return .{ .object = obj };
}

/// Serialize a single tweet to a pretty JSON string.
/// Caller owns the returned memory.
pub fn tweetToJsonString(tweet: Tweet, allocator: Allocator) ![]const u8 {
    const value = try tweetToJson(tweet, allocator);
    return try stringifyPretty(value, allocator);
}

/// Serialize a list of tweets to a pretty JSON string.
/// Caller owns the returned memory.
pub fn tweetsToJsonString(tweets: []const Tweet, allocator: Allocator) ![]const u8 {
    var arr = json.Array.init(allocator);
    for (tweets) |t| {
        const val = try tweetToJson(t, allocator);
        try arr.append(val);
    }
    return try stringifyPretty(.{ .array = arr }, allocator);
}

/// Serialize a list of user profiles to a pretty JSON string.
/// Caller owns the returned memory.
pub fn usersToJsonString(users: []const UserProfile, allocator: Allocator) ![]const u8 {
    var arr = json.Array.init(allocator);
    for (users) |u| {
        const val = try userProfileToJson(u, allocator);
        try arr.append(val);
    }
    return try stringifyPretty(.{ .array = arr }, allocator);
}

/// Serialize a single user profile to a pretty JSON string.
/// Caller owns the returned memory.
pub fn userProfileToJsonString(user: UserProfile, allocator: Allocator) ![]const u8 {
    const value = try userProfileToJson(user, allocator);
    return try stringifyPretty(value, allocator);
}

/// Serialize a list of tweets with a pagination cursor as a wrapped JSON object:
/// `{ "tweets": [...], "cursor": "..." | null }`
/// Caller owns the returned memory.
pub fn paginatedTweetsToJsonString(tweets: []const Tweet, cursor: ?[]const u8, allocator: Allocator) ![]const u8 {
    var arr = json.Array.init(allocator);
    for (tweets) |t| {
        const val = try tweetToJson(t, allocator);
        try arr.append(val);
    }
    var obj = json.ObjectMap.empty;
    try obj.put(allocator, "tweets", .{ .array = arr });
    if (cursor) |c| {
        try obj.put(allocator, "cursor", .{ .string = c });
    } else {
        try obj.put(allocator, "cursor", .null);
    }
    return try stringifyPretty(.{ .object = obj }, allocator);
}

/// Serialize a list of users with a pagination cursor as a wrapped JSON object:
/// `{ "users": [...], "cursor": "..." | null }`
/// Caller owns the returned memory.
pub fn paginatedUsersToJsonString(users: []const UserProfile, cursor: ?[]const u8, allocator: Allocator) ![]const u8 {
    var arr = json.Array.init(allocator);
    for (users) |u| {
        const val = try userProfileToJson(u, allocator);
        try arr.append(val);
    }
    var obj = json.ObjectMap.empty;
    try obj.put(allocator, "users", .{ .array = arr });
    if (cursor) |c| {
        try obj.put(allocator, "cursor", .{ .string = c });
    } else {
        try obj.put(allocator, "cursor", .null);
    }
    return try stringifyPretty(.{ .object = obj }, allocator);
}

/// Deserialize a JSON array string into a slice of Tweets.
/// Caller owns the returned slice; individual tweet strings reference the
/// parsed JSON source kept alive by the arena allocator.
pub fn tweetsFromJsonString(json_str: []const u8, allocator: Allocator) ![]Tweet {
    const parsed = try json.parseFromSlice(json.Value, allocator, json_str, .{});
    const arr = switch (parsed.value) {
        .array => |a| a,
        else => return error.InvalidJson,
    };

    var tweets: std.ArrayListUnmanaged(Tweet) = .empty;
    for (arr.items) |item| {
        const tweet = try tweetFromJson(item);
        try tweets.append(allocator, tweet);
    }
    return try tweets.toOwnedSlice(allocator);
}

// ── Helpers ────────────────────────────────────────────────────────────

fn mediaTypeToString(mt: MediaType) []const u8 {
    return switch (mt) {
        .photo => "photo",
        .video => "video",
        .animated_gif => "animated_gif",
    };
}

fn getStringOrEmpty(obj: json.ObjectMap, key: []const u8) []const u8 {
    const val = obj.get(key) orelse return "";
    return switch (val) {
        .string => |s| s,
        else => "",
    };
}

fn getOptionalString(obj: json.ObjectMap, key: []const u8) ?[]const u8 {
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .string => |s| if (s.len > 0) s else null,
        else => null,
    };
}

fn getBoolOrFalse(obj: json.ObjectMap, key: []const u8) bool {
    const val = obj.get(key) orelse return false;
    return switch (val) {
        .bool => |b| b,
        else => false,
    };
}

fn getU64OrZero(obj: json.ObjectMap, key: []const u8) u64 {
    const val = obj.get(key) orelse return 0;
    return switch (val) {
        .integer => |i| if (i >= 0) @intCast(i) else 0,
        .float => |f| if (f >= 0) @intFromFloat(f) else 0,
        else => 0,
    };
}

fn getF64OrZero(obj: json.ObjectMap, key: []const u8) f64 {
    const val = obj.get(key) orelse return 0.0;
    return switch (val) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => 0.0,
    };
}

fn stringifyPretty(value: json.Value, allocator: Allocator) ![]const u8 {
    return try std.fmt.allocPrint(allocator, "{f}", .{json.fmt(value, .{
        .whitespace = .indent_2,
    })});
}

// ── Tests ──────────────────────────────────────────────────────────────

test "tweetToJson round-trip preserves fields" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweet = Tweet{
        .id = "123",
        .text = "Hello world",
        .author = .{
            .id = "1",
            .name = "Test User",
            .screen_name = "testuser",
            .profile_image_url = "https://img.com/pic.jpg",
            .verified = true,
        },
        .metrics = .{
            .likes = 10,
            .retweets = 5,
            .replies = 3,
            .quotes = 1,
            .views = 1000,
            .bookmarks = 2,
        },
        .created_at = "2024-01-01",
        .is_retweet = false,
        .lang = "en",
        .score = 42.5,
    };

    const json_val = try tweetToJson(tweet, alloc);
    const restored = try tweetFromJson(json_val);

    try testing.expectEqualStrings("123", restored.id);
    try testing.expectEqualStrings("Hello world", restored.text);
    try testing.expectEqualStrings("testuser", restored.author.screen_name);
    try testing.expect(restored.author.verified);
    try testing.expectEqual(@as(u64, 10), restored.metrics.likes);
    try testing.expectEqual(@as(u64, 1000), restored.metrics.views);
    try testing.expectEqualStrings("2024-01-01", restored.created_at);
    try testing.expect(!restored.is_retweet);
    try testing.expectEqualStrings("en", restored.lang);
    try testing.expect(restored.retweeted_by == null);
    try testing.expectEqual(@as(f64, 42.5), restored.score);
}

test "tweetToJson with retweet info" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweet = Tweet{
        .id = "456",
        .text = "RT content",
        .author = .{ .id = "1", .name = "Orig", .screen_name = "orig" },
        .metrics = .{},
        .created_at = "2024-01-01",
        .is_retweet = true,
        .retweeted_by = "retweeter",
    };

    const json_val = try tweetToJson(tweet, alloc);
    const restored = try tweetFromJson(json_val);

    try testing.expect(restored.is_retweet);
    try testing.expectEqualStrings("retweeter", restored.retweeted_by.?);
}

test "tweetToJsonString produces valid JSON" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweet = Tweet{
        .id = "789",
        .text = "Test tweet",
        .author = .{ .id = "1", .name = "A", .screen_name = "a" },
        .metrics = .{ .likes = 5 },
        .created_at = "2024-01-01",
    };

    const str = try tweetToJsonString(tweet, alloc);
    // Verify it's parseable JSON
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    const obj = parsed.value.object;
    try testing.expectEqualStrings("789", obj.get("id").?.string);
}

test "tweetsToJsonString produces JSON array" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweets = [_]Tweet{
        .{
            .id = "1",
            .text = "First",
            .author = .{ .id = "1", .name = "A", .screen_name = "a" },
            .metrics = .{},
            .created_at = "",
        },
        .{
            .id = "2",
            .text = "Second",
            .author = .{ .id = "2", .name = "B", .screen_name = "b" },
            .metrics = .{},
            .created_at = "",
        },
    };

    const str = try tweetsToJsonString(&tweets, alloc);
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    try testing.expectEqual(@as(usize, 2), parsed.value.array.items.len);
}

test "userProfileToJson round-trip" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const user = UserProfile{
        .id = "100",
        .name = "Jane Doe",
        .screen_name = "janedoe",
        .bio = "Builder",
        .location = "SF",
        .url = "https://jane.dev",
        .followers_count = 5000,
        .following_count = 200,
        .tweets_count = 1000,
        .likes_count = 3000,
        .verified = true,
        .profile_image_url = "https://img.com/jane.jpg",
        .created_at = "2020-01-01",
    };

    const json_val = try userProfileToJson(user, alloc);
    const obj = json_val.object;
    try testing.expectEqualStrings("100", obj.get("id").?.string);
    try testing.expectEqualStrings("janedoe", obj.get("screenName").?.string);
    try testing.expectEqualStrings("Builder", obj.get("bio").?.string);
    try testing.expectEqual(@as(i64, 5000), obj.get("followers").?.integer);
    try testing.expect(obj.get("verified").?.bool);
}

test "userProfileToJsonString produces valid JSON string" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const user = UserProfile{
        .id = "200",
        .name = "Test User",
        .screen_name = "testuser",
        .bio = "Hello world",
        .verified = false,
    };

    const json_str = try userProfileToJsonString(user, alloc);
    // Should contain key fields as JSON
    try testing.expect(std.mem.indexOf(u8, json_str, "\"screenName\"") != null);
    try testing.expect(std.mem.indexOf(u8, json_str, "\"testuser\"") != null);
    try testing.expect(std.mem.indexOf(u8, json_str, "\"Hello world\"") != null);
    // Should be a valid JSON object (starts with '{')
    try testing.expectEqual(@as(u8, '{'), json_str[0]);
}

test "tweetsFromJsonString parses JSON array back to tweets" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Create tweets, serialize, then deserialize
    const tweets = [_]Tweet{
        .{
            .id = "100",
            .text = "Hello from tweet one",
            .author = .{ .id = "1", .name = "Alice", .screen_name = "alice" },
            .metrics = .{ .likes = 42, .retweets = 7 },
            .created_at = "2024-06-01",
            .lang = "en",
            .score = 10.5,
        },
        .{
            .id = "200",
            .text = "Second tweet here",
            .author = .{ .id = "2", .name = "Bob", .screen_name = "bob", .verified = true },
            .metrics = .{ .views = 9999 },
            .created_at = "2024-06-02",
            .is_retweet = true,
            .retweeted_by = "charlie",
        },
    };

    const json_str = try tweetsToJsonString(&tweets, alloc);
    const restored = try tweetsFromJsonString(json_str, alloc);

    try testing.expectEqual(@as(usize, 2), restored.len);
    try testing.expectEqualStrings("100", restored[0].id);
    try testing.expectEqualStrings("Hello from tweet one", restored[0].text);
    try testing.expectEqualStrings("alice", restored[0].author.screen_name);
    try testing.expectEqual(@as(u64, 42), restored[0].metrics.likes);
    try testing.expectEqual(@as(f64, 10.5), restored[0].score);

    try testing.expectEqualStrings("200", restored[1].id);
    try testing.expect(restored[1].is_retweet);
    try testing.expectEqualStrings("charlie", restored[1].retweeted_by.?);
    try testing.expect(restored[1].author.verified);
}

test "tweetsFromJsonString rejects non-array JSON" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const result = tweetsFromJsonString("{\"id\": \"1\"}", alloc);
    try testing.expectError(error.InvalidJson, result);
}

test "tweetsFromJsonString handles empty array" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const restored = try tweetsFromJsonString("[]", alloc);
    try testing.expectEqual(@as(usize, 0), restored.len);
}

test "paginatedTweetsToJsonString wraps tweets with cursor" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweets = [_]Tweet{
        .{
            .id = "1",
            .text = "First",
            .author = .{ .id = "1", .name = "A", .screen_name = "a" },
            .metrics = .{},
            .created_at = "",
        },
    };

    const str = try paginatedTweetsToJsonString(&tweets, "cursor_abc123", alloc);
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    const obj = parsed.value.object;

    // Should have "tweets" array and "cursor" string
    const tweets_arr = obj.get("tweets").?.array;
    try testing.expectEqual(@as(usize, 1), tweets_arr.items.len);
    try testing.expectEqualStrings("cursor_abc123", obj.get("cursor").?.string);
}

test "paginatedTweetsToJsonString with null cursor" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweets = [_]Tweet{
        .{
            .id = "1",
            .text = "Only",
            .author = .{ .id = "1", .name = "A", .screen_name = "a" },
            .metrics = .{},
            .created_at = "",
        },
    };

    const str = try paginatedTweetsToJsonString(&tweets, null, alloc);
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    const obj = parsed.value.object;

    try testing.expectEqual(@as(usize, 1), obj.get("tweets").?.array.items.len);
    try testing.expect(obj.get("cursor").? == .null);
}

test "paginatedUsersToJsonString wraps users with cursor" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const users = [_]UserProfile{
        .{ .id = "1", .name = "A", .screen_name = "a" },
    };

    const str = try paginatedUsersToJsonString(&users, "user_cursor_xyz", alloc);
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    const obj = parsed.value.object;

    try testing.expectEqual(@as(usize, 1), obj.get("users").?.array.items.len);
    try testing.expectEqualStrings("user_cursor_xyz", obj.get("cursor").?.string);
}

test "usersToJsonString produces JSON array" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const users = [_]UserProfile{
        .{ .id = "1", .name = "A", .screen_name = "a" },
        .{ .id = "2", .name = "B", .screen_name = "b" },
    };

    const str = try usersToJsonString(&users, alloc);
    const parsed = try json.parseFromSlice(json.Value, alloc, str, .{});
    try testing.expectEqual(@as(usize, 2), parsed.value.array.items.len);
}
