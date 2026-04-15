/// Twitter GraphQL API client.
///
/// Ported from Python twitter_cli.client. Provides JSON helpers,
/// URL construction, response parsers, and the TwitterClient struct
/// for authenticated API access.
const std = @import("std");
const json = std.json;
const testing = std.testing;
const Allocator = std.mem.Allocator;

const models = @import("models.zig");
const Author = models.Author;
const Metrics = models.Metrics;
const Tweet = models.Tweet;
const TweetMedia = models.TweetMedia;
const MediaType = models.MediaType;
const UserProfile = models.UserProfile;

const constants = @import("constants.zig");
const config = @import("config.zig");
const auth_mod = @import("auth.zig");

// ── JSON Helpers ──────────────────────────────────────────────────────

/// Key for deepGet: either a string (object key) or an integer (array index).
pub const PathKey = union(enum) {
    str: []const u8,
    idx: usize,
};

/// Helper to create a string path key.
pub fn key(s: []const u8) PathKey {
    return .{ .str = s };
}

/// Helper to create an index path key.
pub fn idx(i: usize) PathKey {
    return .{ .idx = i };
}

/// Safely navigate nested JSON values, supporting both object keys and array indices.
/// Equivalent to Python's `_deep_get(data, *keys)`.
pub fn deepGet(root: json.Value, path: []const PathKey) json.Value {
    var current = root;
    for (path) |p| {
        switch (p) {
            .str => |s| {
                switch (current) {
                    .object => |obj| {
                        current = obj.get(s) orelse return .null;
                    },
                    else => return .null,
                }
            },
            .idx => |i| {
                switch (current) {
                    .array => |arr| {
                        if (i < arr.items.len) {
                            current = arr.items[i];
                        } else {
                            return .null;
                        }
                    },
                    else => return .null,
                }
            },
        }
    }
    return current;
}

/// Extract a string from a JSON value. Returns fallback if not a string.
pub fn asStr(value: json.Value, fallback: []const u8) []const u8 {
    return switch (value) {
        .string => |s| s,
        else => fallback,
    };
}

/// Extract a boolean from a JSON value. Returns fallback if not a bool.
pub fn asBool(value: json.Value, fallback: bool) bool {
    return switch (value) {
        .bool => |b| b,
        else => fallback,
    };
}

/// Extract an integer from a JSON value. Returns fallback if not numeric.
pub fn asInt(value: json.Value, fallback: i64) i64 {
    return switch (value) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => fallback,
    };
}

/// Extract a u64 from a JSON value. Returns fallback if not numeric or negative.
pub fn asU64(value: json.Value, fallback: u64) u64 {
    return switch (value) {
        .integer => |i| if (i >= 0) @intCast(i) else fallback,
        .float => |f| if (f >= 0) @intFromFloat(f) else fallback,
        else => fallback,
    };
}

/// Extract a float from a JSON value. Returns fallback if not numeric.
pub fn asFloat(value: json.Value, fallback: f64) f64 {
    return switch (value) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => fallback,
    };
}

/// Best-effort integer parse, handling commas and float strings.
/// Equivalent to Python `_parse_int(value, default)`.
pub fn parseInt(value: json.Value, default: u64) u64 {
    switch (value) {
        .integer => |i| return if (i >= 0) @intCast(i) else default,
        .float => |f| return if (f >= 0) @intFromFloat(f) else default,
        .string => |s| {
            // Strip commas and whitespace, parse as float then truncate
            var buf: [64]u8 = undefined;
            var len: usize = 0;
            for (s) |c| {
                if (c != ',' and c != ' ') {
                    if (len < buf.len) {
                        buf[len] = c;
                        len += 1;
                    }
                }
            }
            if (len == 0) return default;
            const trimmed = buf[0..len];
            const f = std.fmt.parseFloat(f64, trimmed) catch return default;
            if (f < 0) return default;
            return @intFromFloat(f);
        },
        else => return default,
    }
}

// ── URL Construction ──────────────────────────────────────────────────

/// Characters that are NOT percent-encoded (matching Python urllib.parse.quote default).
/// Unreserved chars: A-Z a-z 0-9 - _ . ~  plus  /
fn isUnreserved(c: u8) bool {
    return (c >= 'A' and c <= 'Z') or
        (c >= 'a' and c <= 'z') or
        (c >= '0' and c <= '9') or
        c == '-' or c == '_' or c == '.' or c == '~';
}

/// Percent-encode a string for URL query parameters.
/// Matches Python `urllib.parse.quote(s)` behavior (encodes everything except unreserved).
/// Caller owns the returned memory.
pub fn percentEncode(allocator: Allocator, input: []const u8) ![]const u8 {
    const hex = "0123456789ABCDEF";
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    errdefer buf.deinit(allocator);
    for (input) |c| {
        if (isUnreserved(c)) {
            try buf.append(allocator, c);
        } else {
            try buf.append(allocator, '%');
            try buf.append(allocator, hex[c >> 4]);
            try buf.append(allocator, hex[c & 0x0F]);
        }
    }
    return buf.toOwnedSlice(allocator);
}

/// Serialize the compile-time feature flags to compact JSON string.
/// E.g. `{"key1":true,"key2":false,...}`
/// Caller owns the returned memory.
pub fn featuresToJson(allocator: Allocator, features: []const constants.FeatureFlag) ![]const u8 {
    // Only include true-valued features in the URL to keep it short.
    // Twitter's API defaults missing features to false.
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    errdefer buf.deinit(allocator);
    try buf.append(allocator, '{');
    var first = true;
    for (features) |f| {
        if (!f.value) continue;
        if (!first) try buf.append(allocator, ',');
        first = false;
        try buf.append(allocator, '"');
        try buf.appendSlice(allocator, f.key);
        try buf.appendSlice(allocator, "\":true");
    }
    try buf.append(allocator, '}');
    return buf.toOwnedSlice(allocator);
}

/// Serialize a json.Value to compact JSON string (no whitespace).
/// Caller owns the returned memory.
pub fn jsonToCompact(allocator: Allocator, value: json.Value) ![]const u8 {
    return try std.fmt.allocPrint(allocator, "{f}", .{json.fmt(value, .{})});
}

/// Build a GraphQL GET URL with encoded variables, features, and optional fieldToggles.
/// Equivalent to Python `_build_graphql_url`.
/// Caller owns the returned memory.
pub fn buildGraphqlUrl(
    allocator: Allocator,
    operation: constants.Operation,
    variables_json: []const u8,
    features_json: []const u8,
    field_toggles_json: ?[]const u8,
) ![]const u8 {
    const encoded_vars = try percentEncode(allocator, variables_json);
    defer allocator.free(encoded_vars);
    const encoded_features = try percentEncode(allocator, features_json);
    defer allocator.free(encoded_features);

    if (field_toggles_json) |ft| {
        const encoded_ft = try percentEncode(allocator, ft);
        defer allocator.free(encoded_ft);
        return try std.fmt.allocPrint(
            allocator,
            "{s}/{s}/{s}?variables={s}&features={s}&fieldToggles={s}",
            .{
                constants.graphql_base_url,
                operation.fallbackQueryId(),
                operation.name(),
                encoded_vars,
                encoded_features,
                encoded_ft,
            },
        );
    }

    return try std.fmt.allocPrint(
        allocator,
        "{s}/{s}/{s}?variables={s}&features={s}",
        .{
            constants.graphql_base_url,
            operation.fallbackQueryId(),
            operation.name(),
            encoded_vars,
            encoded_features,
        },
    );
}

// ── Response Parsers ──────────────────────────────────────────────────

/// Extract the "Bottom" pagination cursor from a timeline content object.
/// Equivalent to Python `_extract_cursor(content)`.
pub fn extractCursor(content: json.Value) ?[]const u8 {
    const cursor_type = asStr(deepGet(content, &.{key("cursorType")}), "");
    if (std.mem.eql(u8, cursor_type, "Bottom")) {
        const val = asStr(deepGet(content, &.{key("value")}), "");
        if (val.len > 0) return val;
    }
    return null;
}

/// Extract Author from user result data.
/// Equivalent to Python `_extract_author(user_data, user_legacy)`.
pub fn extractAuthor(user_data: json.Value, user_legacy: json.Value) Author {
    const user_core = deepGet(user_data, &.{key("core")});

    const core_name = asStr(deepGet(user_core, &.{key("name")}), "");
    const legacy_name = asStr(deepGet(user_legacy, &.{key("name")}), "");
    const data_name = asStr(deepGet(user_data, &.{key("name")}), "Unknown");

    const core_screen = asStr(deepGet(user_core, &.{key("screen_name")}), "");
    const legacy_screen = asStr(deepGet(user_legacy, &.{key("screen_name")}), "");
    const data_screen = asStr(deepGet(user_data, &.{key("screen_name")}), "unknown");

    // Avatar URL: user_data.avatar.image_url || user_legacy.profile_image_url_https
    const avatar_url = asStr(deepGet(user_data, &.{ key("avatar"), key("image_url") }), "");
    const legacy_img = asStr(deepGet(user_legacy, &.{key("profile_image_url_https")}), "");

    const blue_verified = asBool(deepGet(user_data, &.{key("is_blue_verified")}), false);
    const legacy_verified = asBool(deepGet(user_legacy, &.{key("verified")}), false);

    return .{
        .id = asStr(deepGet(user_data, &.{key("rest_id")}), ""),
        .name = if (core_name.len > 0) core_name else if (legacy_name.len > 0) legacy_name else data_name,
        .screen_name = if (core_screen.len > 0) core_screen else if (legacy_screen.len > 0) legacy_screen else data_screen,
        .profile_image_url = if (avatar_url.len > 0) avatar_url else legacy_img,
        .verified = blue_verified or legacy_verified,
    };
}

/// Extract media items from tweet legacy data.
/// Equivalent to Python `_extract_media(legacy)`.
/// Returns a slice of TweetMedia allocated with the given allocator.
pub fn extractMedia(allocator: Allocator, legacy: json.Value) ![]const TweetMedia {
    const media_items = deepGet(legacy, &.{ key("extended_entities"), key("media") });
    const arr = switch (media_items) {
        .array => |a| a,
        else => return &.{},
    };

    var result: std.ArrayListUnmanaged(TweetMedia) = .empty;
    errdefer result.deinit(allocator);

    for (arr.items) |media_item| {
        const media_type_str = asStr(deepGet(media_item, &.{key("type")}), "");
        const width_val = deepGet(media_item, &.{ key("original_info"), key("width") });
        const height_val = deepGet(media_item, &.{ key("original_info"), key("height") });

        const width: ?u32 = switch (width_val) {
            .integer => |i| if (i >= 0) @intCast(i) else null,
            else => null,
        };
        const height: ?u32 = switch (height_val) {
            .integer => |i| if (i >= 0) @intCast(i) else null,
            else => null,
        };

        if (std.mem.eql(u8, media_type_str, "photo")) {
            try result.append(allocator, .{
                .type = .photo,
                .url = asStr(deepGet(media_item, &.{key("media_url_https")}), ""),
                .width = width,
                .height = height,
            });
        } else if (std.mem.eql(u8, media_type_str, "video") or std.mem.eql(u8, media_type_str, "animated_gif")) {
            const media_type: MediaType = if (std.mem.eql(u8, media_type_str, "video")) .video else .animated_gif;

            // Find best MP4 variant (highest bitrate)
            const variants = deepGet(media_item, &.{ key("video_info"), key("variants") });
            const url = findBestMp4(variants) orelse
                asStr(deepGet(media_item, &.{key("media_url_https")}), "");

            try result.append(allocator, .{
                .type = media_type,
                .url = url,
                .width = width,
                .height = height,
            });
        }
    }

    return result.toOwnedSlice(allocator);
}

/// Find the best (highest bitrate) MP4 variant from video_info.variants.
fn findBestMp4(variants: json.Value) ?[]const u8 {
    const arr = switch (variants) {
        .array => |a| a,
        else => return null,
    };

    var best_url: ?[]const u8 = null;
    var best_bitrate: i64 = -1;

    for (arr.items) |variant| {
        const content_type = asStr(deepGet(variant, &.{key("content_type")}), "");
        if (std.mem.eql(u8, content_type, "video/mp4")) {
            const bitrate = asInt(deepGet(variant, &.{key("bitrate")}), 0);
            if (bitrate > best_bitrate) {
                best_bitrate = bitrate;
                const url = asStr(deepGet(variant, &.{key("url")}), "");
                if (url.len > 0) best_url = url;
            }
        }
    }

    return best_url;
}

/// Extract expanded URLs from tweet legacy data.
/// Returns a slice of strings allocated with the given allocator.
pub fn extractUrls(allocator: Allocator, legacy: json.Value) ![]const []const u8 {
    const urls_val = deepGet(legacy, &.{ key("entities"), key("urls") });
    const arr = switch (urls_val) {
        .array => |a| a,
        else => return &.{},
    };

    var result: std.ArrayListUnmanaged([]const u8) = .empty;
    errdefer result.deinit(allocator);

    for (arr.items) |item| {
        const url = asStr(deepGet(item, &.{key("expanded_url")}), "");
        if (url.len > 0) {
            try result.append(allocator, url);
        }
    }

    return result.toOwnedSlice(allocator);
}

// ── Tweet & User Result Parsers ───────────────────────────────────────

/// Parse a single TweetResult JSON object into a Tweet.
/// Handles TweetWithVisibilityResults wrapper, TweetTombstone, retweets, quoted tweets.
/// Equivalent to Python `_parse_tweet_result(result, depth)`.
/// The allocator is used for media/urls/quoted_tweet allocations.
pub fn parseTweetResult(allocator: Allocator, result_val: json.Value, depth: u32) !?Tweet {
    if (depth > 2) return null;

    var tweet_data = result_val;

    // Unwrap TweetWithVisibilityResults
    const typename = asStr(deepGet(result_val, &.{key("__typename")}), "");
    if (std.mem.eql(u8, typename, "TweetWithVisibilityResults")) {
        const inner = deepGet(result_val, &.{key("tweet")});
        if (inner != .null) tweet_data = inner;
    }

    // Skip tombstones
    const td_typename = asStr(deepGet(tweet_data, &.{key("__typename")}), "");
    if (std.mem.eql(u8, td_typename, "TweetTombstone")) return null;

    // Require legacy and core
    const legacy = deepGet(tweet_data, &.{key("legacy")});
    const core = deepGet(tweet_data, &.{key("core")});
    if (legacy != .object or core != .object) return null;

    // Extract user info
    const user = deepGet(core, &.{ key("user_results"), key("result") });
    const user_legacy = deepGet(user, &.{key("legacy")});
    const user_core = deepGet(user, &.{key("core")});

    // Check for retweet
    const rt_result_raw = deepGet(legacy, &.{ key("retweeted_status_result"), key("result") });
    const is_retweet = rt_result_raw != .null;

    var actual_data = tweet_data;
    var actual_legacy = legacy;
    var actual_user = user;
    var actual_user_legacy = user_legacy;

    if (is_retweet) {
        // Unwrap retweet's TweetWithVisibilityResults if needed
        var rt_result = rt_result_raw;
        const rt_typename = asStr(deepGet(rt_result, &.{key("__typename")}), "");
        if (std.mem.eql(u8, rt_typename, "TweetWithVisibilityResults")) {
            const rt_inner = deepGet(rt_result, &.{key("tweet")});
            if (rt_inner != .null) rt_result = rt_inner;
        }

        const rt_legacy = deepGet(rt_result, &.{key("legacy")});
        const rt_core = deepGet(rt_result, &.{key("core")});
        if (rt_legacy == .object and rt_core == .object) {
            actual_data = rt_result;
            actual_legacy = rt_legacy;
            actual_user = deepGet(rt_core, &.{ key("user_results"), key("result") });
            actual_user_legacy = deepGet(actual_user, &.{key("legacy")});
        }
    }

    // Extract media, urls
    const media = try extractMedia(allocator, actual_legacy);
    const urls = try extractUrls(allocator, actual_legacy);

    // Parse quoted tweet (recursive)
    const quoted_val = deepGet(actual_data, &.{ key("quoted_status_result"), key("result") });
    var quoted_tweet: ?*const Tweet = null;
    if (quoted_val == .object) {
        if (try parseTweetResult(allocator, quoted_val, depth + 1)) |qt| {
            const qt_ptr = try allocator.create(Tweet);
            qt_ptr.* = qt;
            quoted_tweet = qt_ptr;
        }
    }

    // Extract author
    const author = extractAuthor(actual_user, actual_user_legacy);

    // Build retweeted_by
    var retweeted_by: ?[]const u8 = null;
    if (is_retweet) {
        const core_screen = asStr(deepGet(user_core, &.{key("screen_name")}), "");
        const legacy_screen = asStr(deepGet(user_legacy, &.{key("screen_name")}), "unknown");
        retweeted_by = if (core_screen.len > 0) core_screen else legacy_screen;
    }

    return Tweet{
        .id = asStr(deepGet(actual_data, &.{key("rest_id")}), ""),
        // Prefer note_tweet full text for long tweets ("Show More")
        .text = blk: {
            const note_text = asStr(deepGet(actual_data, &.{
                key("note_tweet"),
                key("note_tweet_results"),
                key("result"),
                key("text"),
            }), "");
            break :blk if (note_text.len > 0) note_text else asStr(deepGet(actual_legacy, &.{key("full_text")}), "");
        },
        .author = author,
        .metrics = .{
            .likes = parseInt(deepGet(actual_legacy, &.{key("favorite_count")}), 0),
            .retweets = parseInt(deepGet(actual_legacy, &.{key("retweet_count")}), 0),
            .replies = parseInt(deepGet(actual_legacy, &.{key("reply_count")}), 0),
            .quotes = parseInt(deepGet(actual_legacy, &.{key("quote_count")}), 0),
            .views = parseInt(deepGet(actual_data, &.{ key("views"), key("count") }), 0),
            .bookmarks = parseInt(deepGet(actual_legacy, &.{key("bookmark_count")}), 0),
        },
        .created_at = asStr(deepGet(actual_legacy, &.{key("created_at")}), ""),
        .media = media,
        .urls = urls,
        .is_retweet = is_retweet,
        .retweeted_by = retweeted_by,
        .quoted_tweet = quoted_tweet,
        .lang = asStr(deepGet(actual_legacy, &.{key("lang")}), ""),
    };
}

/// Parse a user result object into a UserProfile.
/// Equivalent to Python `_parse_user_result(user_data)`.
pub fn parseUserResult(user_data: json.Value) ?UserProfile {
    const typename = asStr(deepGet(user_data, &.{key("__typename")}), "");
    if (std.mem.eql(u8, typename, "UserUnavailable")) return null;

    const legacy = deepGet(user_data, &.{key("legacy")});
    if (legacy != .object) return null;

    const blue_verified = asBool(deepGet(user_data, &.{key("is_blue_verified")}), false);
    const legacy_verified = asBool(deepGet(legacy, &.{key("verified")}), false);

    // Extract expanded URL from entities.url.urls[0].expanded_url
    const expanded_url = asStr(
        deepGet(legacy, &.{ key("entities"), key("url"), key("urls"), idx(0), key("expanded_url") }),
        "",
    );

    return UserProfile{
        .id = asStr(deepGet(user_data, &.{key("rest_id")}), ""),
        .name = asStr(deepGet(legacy, &.{key("name")}), ""),
        .screen_name = asStr(deepGet(legacy, &.{key("screen_name")}), ""),
        .bio = asStr(deepGet(legacy, &.{key("description")}), ""),
        .location = asStr(deepGet(legacy, &.{key("location")}), ""),
        .url = expanded_url,
        .followers_count = asU64(deepGet(legacy, &.{key("followers_count")}), 0),
        .following_count = asU64(deepGet(legacy, &.{key("friends_count")}), 0),
        .tweets_count = asU64(deepGet(legacy, &.{key("statuses_count")}), 0),
        .likes_count = asU64(deepGet(legacy, &.{key("favourites_count")}), 0),
        .verified = blue_verified or legacy_verified,
        .profile_image_url = asStr(deepGet(legacy, &.{key("profile_image_url_https")}), ""),
        .created_at = asStr(deepGet(legacy, &.{key("created_at")}), ""),
    };
}

// ── Timeline & User List Parsers ──────────────────────────────────────

/// Result of parsing a timeline response: tweets and an optional next cursor.
pub const TimelineParseResult = struct {
    tweets: []Tweet,
    next_cursor: ?[]const u8,
};

/// Result of parsing a user list response: users and an optional next cursor.
pub const UserListParseResult = struct {
    users: []UserProfile,
    next_cursor: ?[]const u8,
};

/// Public result type for paginated tweet fetches (includes cursor for TUI pagination).
pub const PaginatedTweetResult = struct {
    tweets: []Tweet,
    next_cursor: ?[]const u8,
};

/// Public result type for paginated user fetches (includes cursor for TUI pagination).
pub const PaginatedUserResult = struct {
    users: []UserProfile,
    next_cursor: ?[]const u8,
};

/// Parse timeline instructions into tweets and a pagination cursor.
/// `instructions` should be the JSON array from the response path.
/// Equivalent to Python `_parse_timeline_response`.
pub fn parseTimelineEntries(allocator: Allocator, instructions: json.Value) !TimelineParseResult {
    var tweets: std.ArrayListUnmanaged(Tweet) = .empty;
    errdefer tweets.deinit(allocator);
    var next_cursor: ?[]const u8 = null;

    const inst_arr = switch (instructions) {
        .array => |a| a,
        else => return .{ .tweets = &.{}, .next_cursor = null },
    };

    for (inst_arr.items) |instruction| {
        // entries can be in "entries" or "moduleItems"
        const entries_val = blk: {
            const e = deepGet(instruction, &.{key("entries")});
            if (e == .array) break :blk e;
            break :blk deepGet(instruction, &.{key("moduleItems")});
        };

        const entries = switch (entries_val) {
            .array => |a| a,
            else => continue,
        };

        for (entries.items) |entry| {
            const content = deepGet(entry, &.{key("content")});

            // Check for cursor
            if (extractCursor(content)) |cursor| {
                next_cursor = cursor;
            }

            // Direct tweet result
            const item_content = deepGet(content, &.{key("itemContent")});
            const result_val = deepGet(item_content, &.{ key("tweet_results"), key("result") });
            if (result_val != .null) {
                if (try parseTweetResult(allocator, result_val, 0)) |tweet| {
                    try tweets.append(allocator, tweet);
                }
            }

            // Nested items (conversation modules)
            const nested_items = deepGet(content, &.{key("items")});
            if (nested_items == .array) {
                for (nested_items.array.items) |nested_item| {
                    const nested_result = deepGet(
                        nested_item,
                        &.{ key("item"), key("itemContent"), key("tweet_results"), key("result") },
                    );
                    if (nested_result != .null) {
                        if (try parseTweetResult(allocator, nested_result, 0)) |tweet| {
                            try tweets.append(allocator, tweet);
                        }
                    }
                }
            }
        }
    }

    return .{
        .tweets = try tweets.toOwnedSlice(allocator),
        .next_cursor = next_cursor,
    };
}

/// Parse user list instructions (followers/following) into UserProfiles and cursor.
/// Equivalent to Python `_fetch_user_list`'s inner parsing loop.
pub fn parseUserListEntries(allocator: Allocator, instructions: json.Value) !UserListParseResult {
    var users: std.ArrayListUnmanaged(UserProfile) = .empty;
    var next_cursor: ?[]const u8 = null;

    const inst_arr = switch (instructions) {
        .array => |a| a,
        else => return .{ .users = &.{}, .next_cursor = null },
    };

    for (inst_arr.items) |instruction| {
        const entries_val = deepGet(instruction, &.{key("entries")});
        const entries = switch (entries_val) {
            .array => |a| a,
            else => continue,
        };

        for (entries.items) |entry| {
            const content = deepGet(entry, &.{key("content")});
            const entry_type = asStr(deepGet(content, &.{key("entryType")}), "");

            if (std.mem.eql(u8, entry_type, "TimelineTimelineItem")) {
                const item = deepGet(content, &.{key("itemContent")});
                const user_results = deepGet(item, &.{ key("user_results"), key("result") });
                if (user_results != .null) {
                    if (parseUserResult(user_results)) |user| {
                        try users.append(allocator, user);
                    }
                }
            } else if (std.mem.eql(u8, entry_type, "TimelineTimelineCursor")) {
                const cursor_type = asStr(deepGet(content, &.{key("cursorType")}), "");
                if (std.mem.eql(u8, cursor_type, "Bottom")) {
                    next_cursor = asStr(deepGet(content, &.{key("value")}), "");
                    if (next_cursor != null and next_cursor.?.len == 0) next_cursor = null;
                }
            }
        }
    }

    return .{
        .users = users.items,
        .next_cursor = next_cursor,
    };
}

// ── Header Building ───────────────────────────────────────────────────

/// HTTP method for header building.
pub const HttpMethod = enum { GET, POST };

/// Build authenticated headers for Twitter API requests.
/// Returns headers as std.http.Header slices compatible with std.http.Client.
/// Caller owns the returned memory (all strings allocated with the given allocator).
pub fn buildHeaders(allocator: Allocator, cookies: auth_mod.Cookies, method: HttpMethod) ![]const std.http.Header {
    const cookie_header = try cookies.cookieHeader(allocator);

    var headers: std.ArrayListUnmanaged(std.http.Header) = .empty;
    errdefer headers.deinit(allocator);

    try headers.append(allocator, .{ .name = "Authorization", .value = "Bearer " ++ constants.bearer_token });
    try headers.append(allocator, .{ .name = "Cookie", .value = cookie_header });
    try headers.append(allocator, .{ .name = "X-Csrf-Token", .value = cookies.ct0 });
    try headers.append(allocator, .{ .name = "X-Twitter-Active-User", .value = "yes" });
    try headers.append(allocator, .{ .name = "X-Twitter-Auth-Type", .value = "OAuth2Session" });
    try headers.append(allocator, .{ .name = "X-Twitter-Client-Language", .value = "en" });
    try headers.append(allocator, .{ .name = "User-Agent", .value = constants.user_agent });
    try headers.append(allocator, .{ .name = "Origin", .value = "https://x.com" });
    try headers.append(allocator, .{ .name = "Referer", .value = "https://x.com/" });
    try headers.append(allocator, .{ .name = "Accept", .value = "*/*" });
    try headers.append(allocator, .{ .name = "Accept-Language", .value = "en-US,en;q=0.9" });
    try headers.append(allocator, .{ .name = "sec-ch-ua", .value = constants.sec_ch_ua });
    try headers.append(allocator, .{ .name = "sec-ch-ua-mobile", .value = constants.sec_ch_ua_mobile });
    try headers.append(allocator, .{ .name = "sec-ch-ua-platform", .value = constants.sec_ch_ua_platform });
    try headers.append(allocator, .{ .name = "sec-ch-ua-arch", .value = constants.sec_ch_ua_arch });
    try headers.append(allocator, .{ .name = "sec-ch-ua-bitness", .value = constants.sec_ch_ua_bitness });
    try headers.append(allocator, .{ .name = "sec-ch-ua-full-version", .value = constants.sec_ch_ua_full_version });
    try headers.append(allocator, .{ .name = "sec-ch-ua-full-version-list", .value = constants.sec_ch_ua_full_version_list });
    try headers.append(allocator, .{ .name = "sec-ch-ua-model", .value = constants.sec_ch_ua_model });
    try headers.append(allocator, .{ .name = "sec-ch-ua-platform-version", .value = constants.sec_ch_ua_platform_version });
    try headers.append(allocator, .{ .name = "Sec-Fetch-Dest", .value = "empty" });
    try headers.append(allocator, .{ .name = "Sec-Fetch-Mode", .value = "cors" });
    try headers.append(allocator, .{ .name = "Sec-Fetch-Site", .value = "same-origin" });

    if (method == .POST) {
        try headers.append(allocator, .{ .name = "Content-Type", .value = "application/json" });
    }

    return headers.toOwnedSlice(allocator);
}

// ── TwitterClient ─────────────────────────────────────────────────────

pub const TwitterAPIError = error{
    HttpError,
    RateLimited,
    InvalidJson,
    ApiError,
    NotFound,
    Unauthorized,
    NetworkError,
};

/// Result from an API request: parsed JSON and the HTTP status code.
pub const ApiResponse = struct {
    body: []const u8,
    status: std.http.Status,
};

/// Twitter GraphQL API client using cookie authentication.
pub const TwitterClient = struct {
    cookies: auth_mod.Cookies,
    allocator: Allocator,
    io: std.Io,
    request_delay_ms: u64,
    max_retries: u32,
    retry_base_delay_ms: u64,
    max_count: u32,
    http_client: std.http.Client,

    const absolute_max_count: u32 = 500;

    /// Initialize a TwitterClient from cookies and optional rate limit config.
    pub fn init(allocator: Allocator, io: std.Io, cookies: auth_mod.Cookies, rate_limit: ?config.RateLimitConfig) TwitterClient {
        const rl = rate_limit orelse config.RateLimitConfig{};
        return .{
            .cookies = cookies,
            .allocator = allocator,
            .io = io,
            .request_delay_ms = @intFromFloat(rl.request_delay * 1000.0),
            .max_retries = rl.max_retries,
            .retry_base_delay_ms = @intFromFloat(rl.retry_base_delay * 1000.0),
            .max_count = @min(rl.max_count, absolute_max_count),
            .http_client = .{ .allocator = allocator, .io = io },
        };
    }

    /// Release resources held by the HTTP client.
    pub fn deinit(self: *TwitterClient) void {
        self.http_client.deinit();
    }

    /// Build the full set of HTTP headers for a request.
    /// Caller owns returned memory.
    pub fn getHeaders(self: *const TwitterClient, method: HttpMethod) ![]const std.http.Header {
        return buildHeaders(self.allocator, self.cookies, method);
    }

    /// Build a complete GraphQL GET URL for the given operation and variables.
    /// Caller owns returned memory.
    pub fn buildGetUrl(
        self: *const TwitterClient,
        operation: constants.Operation,
        variables: json.Value,
        field_toggles: ?json.Value,
    ) ![]const u8 {
        const vars_json = try jsonToCompact(self.allocator, variables);
        defer self.allocator.free(vars_json);
        const feats_json = try featuresToJson(self.allocator, constants.default_features);
        defer self.allocator.free(feats_json);

        var ft_json: ?[]const u8 = null;
        defer if (ft_json) |f| self.allocator.free(f);
        if (field_toggles) |ft| {
            ft_json = try jsonToCompact(self.allocator, ft);
        }

        return buildGraphqlUrl(self.allocator, operation, vars_json, feats_json, ft_json);
    }

    /// Build the JSON body for a GraphQL POST request.
    /// Returns a compact JSON string. Caller owns returned memory.
    pub fn buildPostBody(
        self: *const TwitterClient,
        operation: constants.Operation,
        variables: json.Value,
        include_features: bool,
    ) ![]const u8 {
        var body = json.ObjectMap.empty;
        try body.put(self.allocator, "variables", variables);
        try body.put(self.allocator, "queryId", .{ .string = operation.fallbackQueryId() });

        if (include_features) {
            var features_obj = json.ObjectMap.empty;
            for (constants.default_features) |f| {
                try features_obj.put(self.allocator, f.key, .{ .bool = f.value });
            }
            try body.put(self.allocator, "features", .{ .object = features_obj });
        }

        return jsonToCompact(self.allocator, .{ .object = body });
    }

    /// Cap and validate the requested count.
    pub fn capCount(self: *const TwitterClient, requested: u32) u32 {
        if (requested == 0) return 0;
        return @min(requested, self.max_count);
    }

    // ── HTTP Execution Layer ──────────────────────────────────────────

    /// Core HTTP request method with retry and exponential backoff.
    /// Handles HTTP 429 (rate limit) and JSON error code 88 (rate limit).
    /// Returns the response body as a string. Caller owns the returned memory.
    pub fn apiRequest(
        self: *TwitterClient,
        url: []const u8,
        method: std.http.Method,
        payload: ?[]const u8,
    ) !ApiResponse {
        const headers = try self.getHeaders(if (method == .POST) .POST else .GET);
        defer self.allocator.free(headers);

        var last_status: std.http.Status = .ok;

        for (0..self.max_retries + 1) |attempt| {
            // Build a writer to capture the response body
            var response_buf: std.Io.Writer.Allocating = .init(self.allocator);
            defer response_buf.deinit();

            const result = self.http_client.fetch(.{
                .location = .{ .url = url },
                .method = method,
                .payload = payload,
                .extra_headers = headers,
                .response_writer = &response_buf.writer,
                .headers = .{
                    .user_agent = .omit, // we set it in extra_headers
                    .accept_encoding = .omit,
                },
            }) catch {
                // Network-level error
                if (attempt < self.max_retries) {
                    const delay = self.retryDelay(attempt);
                    self.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(delay)), .awake) catch {};
                    continue;
                }
                return error.NetworkError;
            };

            last_status = result.status;

            // Rate limited at HTTP level
            if (result.status == .too_many_requests) {
                if (attempt < self.max_retries) {
                    const delay = self.retryDelay(attempt);
                    self.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(delay)), .awake) catch {};
                    continue;
                }
                return error.RateLimited;
            }

            // Other HTTP errors
            if (@intFromEnum(result.status) >= 400) {
                return switch (result.status) {
                    .unauthorized, .forbidden => error.Unauthorized,
                    .not_found => error.NotFound,
                    else => error.HttpError,
                };
            }

            // Extract the response body
            const body = response_buf.toOwnedSlice() catch {
                return error.NetworkError;
            };
            errdefer self.allocator.free(body);

            // Check for JSON-level rate limit error (code 88)
            if (self.checkJsonRateLimit(body)) {
                if (attempt < self.max_retries) {
                    self.allocator.free(body);
                    const delay = self.retryDelay(attempt);
                    self.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(delay)), .awake) catch {};
                    continue;
                }
                return error.RateLimited;
            }

            return .{ .body = body, .status = result.status };
        }

        // Exhausted retries
        if (@intFromEnum(last_status) == 429) return error.RateLimited;
        return error.HttpError;
    }

    /// Check if a JSON response contains a rate limit error (code 88).
    fn checkJsonRateLimit(self: *const TwitterClient, body: []const u8) bool {
        _ = self;
        const parsed = std.json.parseFromSlice(std.json.Value, std.heap.page_allocator, body, .{}) catch return false;
        defer parsed.deinit();
        const errors_val = deepGet(parsed.value, &.{ key("errors"), idx(0), key("code") });
        return asInt(errors_val, 0) == 88;
    }

    /// Compute retry delay with exponential backoff and jitter.
    fn retryDelay(self: *const TwitterClient, attempt: usize) u64 {
        // base_delay * 2^attempt + small jitter
        const base = self.retry_base_delay_ms;
        const shift: u6 = @intCast(@min(attempt, 10));
        const exponential = base *| (@as(u64, 1) << shift);
        // Add deterministic pseudo-jitter based on attempt number
        const jitter = (attempt + 1) * 500; // 500ms, 1000ms, 1500ms...
        return exponential + jitter;
    }

    /// Make an authenticated GET request.
    pub fn apiGet(self: *TwitterClient, url: []const u8) !ApiResponse {
        return self.apiRequest(url, .GET, null);
    }

    /// Make an authenticated GraphQL GET request.
    pub fn graphqlGet(
        self: *TwitterClient,
        operation: constants.Operation,
        variables: json.Value,
        field_toggles: ?json.Value,
    ) !json.Value {
        const url = try self.buildGetUrl(operation, variables, field_toggles);
        defer self.allocator.free(url);

        const response = try self.apiGet(url);
        defer self.allocator.free(response.body);

        const parsed = std.json.parseFromSlice(json.Value, self.allocator, response.body, .{}) catch
            return error.InvalidJson;
        // Note: caller takes ownership via the arena pattern — the parsed.value
        // references memory owned by parsed. We leak the parser here because the
        // caller will use an arena allocator that cleans up everything.
        return parsed.value;
    }

    /// Make an authenticated GraphQL POST request.
    pub fn graphqlPost(
        self: *TwitterClient,
        operation: constants.Operation,
        variables: json.Value,
        include_features: bool,
    ) !json.Value {
        const body_str = try self.buildPostBody(operation, variables, include_features);
        defer self.allocator.free(body_str);

        const url = try operation.graphqlUrl(self.allocator);
        defer self.allocator.free(url);

        const response = try self.apiRequest(url, .POST, body_str);
        defer self.allocator.free(response.body);

        const parsed = std.json.parseFromSlice(json.Value, self.allocator, response.body, .{}) catch
            return error.InvalidJson;
        return parsed.value;
    }

    // ── High-Level Fetch Methods ──────────────────────────────────────

    /// Fetch home timeline ("For You" feed).
    pub fn fetchHomeTimeline(self: *TwitterClient, count_req: u32) ![]Tweet {
        const result = try self.fetchTimeline(.home_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("home"), key("home_timeline_urt"), key("instructions") },
        });
        return result.tweets;
    }

    /// Fetch following feed (latest/chronological).
    pub fn fetchFollowingFeed(self: *TwitterClient, count_req: u32) ![]Tweet {
        const result = try self.fetchTimeline(.home_latest_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("home"), key("home_timeline_urt"), key("instructions") },
        });
        return result.tweets;
    }

    /// Fetch bookmarks.
    pub fn fetchBookmarks(self: *TwitterClient, count_req: u32) ![]Tweet {
        const result = try self.fetchTimeline(.bookmarks, count_req, .{
            .get_instructions_path = &.{ key("data"), key("bookmark_timeline_v2"), key("timeline"), key("instructions") },
            .alt_instructions_path = &.{ key("data"), key("bookmark_timeline"), key("timeline"), key("instructions") },
        });
        return result.tweets;
    }

    /// Fetch a user's tweets by user ID.
    pub fn fetchUserTweets(self: *TwitterClient, user_id: []const u8, count_req: u32) ![]Tweet {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "userId", .{ .string = user_id });
        try extra.put(self.allocator, "withQuickPromoteEligibilityTweetFields", .{ .bool = true });
        try extra.put(self.allocator, "withVoice", .{ .bool = true });
        try extra.put(self.allocator, "withV2Timeline", .{ .bool = true });
        const result = try self.fetchTimeline(.user_tweets, count_req, .{
            .get_instructions_path = &.{ key("data"), key("user"), key("result"), key("timeline_v2"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
        });
        return result.tweets;
    }

    /// Fetch a user's liked tweets by user ID.
    pub fn fetchUserLikes(self: *TwitterClient, user_id: []const u8, count_req: u32) ![]Tweet {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "userId", .{ .string = user_id });
        try extra.put(self.allocator, "includePromotedContent", .{ .bool = false });
        try extra.put(self.allocator, "withClientEventToken", .{ .bool = false });
        try extra.put(self.allocator, "withBirdwatchNotes", .{ .bool = false });
        try extra.put(self.allocator, "withVoice", .{ .bool = true });
        const result = try self.fetchTimeline(.likes, count_req, .{
            .get_instructions_path = &.{ key("data"), key("user"), key("result"), key("timeline_v2"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
        });
        return result.tweets;
    }

    /// Search tweets by query.
    pub fn fetchSearch(self: *TwitterClient, query_str: []const u8, count_req: u32, product: []const u8) ![]Tweet {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "rawQuery", .{ .string = query_str });
        try extra.put(self.allocator, "querySource", .{ .string = "typed_query" });
        try extra.put(self.allocator, "product", .{ .string = product });
        const result = try self.fetchTimeline(.search_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("search_by_raw_query"), key("search_timeline"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
        });
        return result.tweets;
    }

    /// Fetch tweet detail (single tweet with replies).
    pub fn fetchTweetDetail(self: *TwitterClient, tweet_id: []const u8, count_req: u32) ![]Tweet {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "focalTweetId", .{ .string = tweet_id });
        try extra.put(self.allocator, "referrer", .{ .string = "tweet" });
        try extra.put(self.allocator, "with_rux_injections", .{ .bool = false });
        try extra.put(self.allocator, "includePromotedContent", .{ .bool = true });
        try extra.put(self.allocator, "rankingMode", .{ .string = "Relevance" });
        try extra.put(self.allocator, "withCommunity", .{ .bool = true });
        try extra.put(self.allocator, "withQuickPromoteEligibilityTweetFields", .{ .bool = true });
        try extra.put(self.allocator, "withBirdwatchNotes", .{ .bool = true });
        try extra.put(self.allocator, "withVoice", .{ .bool = true });

        var ft = json.ObjectMap.empty;
        try ft.put(self.allocator, "withArticleRichContentState", .{ .bool = true });
        try ft.put(self.allocator, "withArticlePlainText", .{ .bool = false });
        try ft.put(self.allocator, "withGrokAnalyze", .{ .bool = false });
        try ft.put(self.allocator, "withDisallowedReplyControls", .{ .bool = false });

        const result = try self.fetchTimeline(.tweet_detail, count_req, .{
            .get_instructions_path = &.{ key("data"), key("threaded_conversation_with_injections_v2"), key("instructions") },
            .alt_instructions_path = &.{ key("data"), key("tweetResult"), key("result"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
            .field_toggles = .{ .object = ft },
        });
        return result.tweets;
    }

    /// Fetch a Twitter List's timeline.
    pub fn fetchListTimeline(self: *TwitterClient, list_id: []const u8, count_req: u32) ![]Tweet {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "listId", .{ .string = list_id });
        const result = try self.fetchTimeline(.list_latest_tweets_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("list"), key("tweets_timeline"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
        });
        return result.tweets;
    }

    /// Fetch a user profile by screen name.
    pub fn fetchUser(self: *TwitterClient, screen_name: []const u8) !UserProfile {
        // UserByScreenName uses a custom features set (smaller than default)
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "screen_name", .{ .string = screen_name });
        try variables.put(self.allocator, "withSafetyModeUserFields", .{ .bool = true });

        // Build custom features JSON for this endpoint
        const user_features: []const constants.FeatureFlag = &.{
            .{ .key = "hidden_profile_subscriptions_enabled", .value = true },
            .{ .key = "rweb_tipjar_consumption_enabled", .value = true },
            .{ .key = "responsive_web_graphql_exclude_directive_enabled", .value = true },
            .{ .key = "verified_phone_label_enabled", .value = false },
            .{ .key = "subscriptions_verification_info_is_identity_verified_enabled", .value = true },
            .{ .key = "subscriptions_verification_info_verified_since_enabled", .value = true },
            .{ .key = "highlights_tweets_tab_ui_enabled", .value = true },
            .{ .key = "responsive_web_twitter_article_notes_tab_enabled", .value = true },
            .{ .key = "subscriptions_feature_can_gift_premium", .value = true },
            .{ .key = "creator_subscriptions_tweet_preview_api_enabled", .value = true },
            .{ .key = "responsive_web_graphql_skip_user_profile_image_extensions_enabled", .value = false },
            .{ .key = "responsive_web_graphql_timeline_navigation_enabled", .value = true },
        };

        // Build URL manually with custom features
        const vars_json = try jsonToCompact(self.allocator, .{ .object = variables });
        defer self.allocator.free(vars_json);
        const feats_json = try featuresToJson(self.allocator, user_features);
        defer self.allocator.free(feats_json);
        const url = try buildGraphqlUrl(self.allocator, .user_by_screen_name, vars_json, feats_json, null);
        defer self.allocator.free(url);

        const response = try self.apiGet(url);
        defer self.allocator.free(response.body);

        const parsed = std.json.parseFromSlice(json.Value, self.allocator, response.body, .{}) catch
            return error.InvalidJson;
        _ = &parsed; // parsed data lives in allocator

        const result = deepGet(parsed.value, &.{ key("data"), key("user"), key("result") });
        if (result == .null) return error.NotFound;

        return parseUserResult(result) orelse error.NotFound;
    }

    /// Fetch a user's followers by user ID.
    pub fn fetchFollowers(self: *TwitterClient, user_id: []const u8, count_req: u32) ![]UserProfile {
        const result = try self.fetchUserList(.followers, user_id, count_req, &.{ key("data"), key("user"), key("result"), key("timeline"), key("timeline"), key("instructions") }, null);
        return result.users;
    }

    /// Fetch accounts a user is following by user ID.
    pub fn fetchFollowing(self: *TwitterClient, user_id: []const u8, count_req: u32) ![]UserProfile {
        const result = try self.fetchUserList(.following, user_id, count_req, &.{ key("data"), key("user"), key("result"), key("timeline"), key("timeline"), key("instructions") }, null);
        return result.users;
    }

    // ── Paginated Fetch Methods (with cursor) ─────────────────────────

    /// Fetch home timeline with cursor support for pagination.
    pub fn fetchHomeTimelineWithCursor(self: *TwitterClient, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        return self.fetchTimeline(.home_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("home"), key("home_timeline_urt"), key("instructions") },
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch following feed with cursor support for pagination.
    pub fn fetchFollowingFeedWithCursor(self: *TwitterClient, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        return self.fetchTimeline(.home_latest_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("home"), key("home_timeline_urt"), key("instructions") },
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch bookmarks with cursor support for pagination.
    pub fn fetchBookmarksWithCursor(self: *TwitterClient, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        return self.fetchTimeline(.bookmarks, count_req, .{
            .get_instructions_path = &.{ key("data"), key("bookmark_timeline_v2"), key("timeline"), key("instructions") },
            .alt_instructions_path = &.{ key("data"), key("bookmark_timeline"), key("timeline"), key("instructions") },
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch a user's tweets with cursor support for pagination.
    pub fn fetchUserTweetsWithCursor(self: *TwitterClient, user_id: []const u8, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "userId", .{ .string = user_id });
        try extra.put(self.allocator, "withQuickPromoteEligibilityTweetFields", .{ .bool = true });
        try extra.put(self.allocator, "withVoice", .{ .bool = true });
        try extra.put(self.allocator, "withV2Timeline", .{ .bool = true });
        return self.fetchTimeline(.user_tweets, count_req, .{
            .get_instructions_path = &.{ key("data"), key("user"), key("result"), key("timeline_v2"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch a user's liked tweets with cursor support for pagination.
    pub fn fetchUserLikesWithCursor(self: *TwitterClient, user_id: []const u8, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "userId", .{ .string = user_id });
        try extra.put(self.allocator, "includePromotedContent", .{ .bool = false });
        try extra.put(self.allocator, "withClientEventToken", .{ .bool = false });
        try extra.put(self.allocator, "withBirdwatchNotes", .{ .bool = false });
        try extra.put(self.allocator, "withVoice", .{ .bool = true });
        return self.fetchTimeline(.likes, count_req, .{
            .get_instructions_path = &.{ key("data"), key("user"), key("result"), key("timeline_v2"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
            .initial_cursor = cursor_val,
        });
    }

    /// Search tweets with cursor support for pagination.
    pub fn fetchSearchWithCursor(self: *TwitterClient, query_str: []const u8, count_req: u32, product: []const u8, cursor_val: ?[]const u8) !PaginatedTweetResult {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "rawQuery", .{ .string = query_str });
        try extra.put(self.allocator, "querySource", .{ .string = "typed_query" });
        try extra.put(self.allocator, "product", .{ .string = product });
        return self.fetchTimeline(.search_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("search_by_raw_query"), key("search_timeline"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch a Twitter List's timeline with cursor support for pagination.
    pub fn fetchListTimelineWithCursor(self: *TwitterClient, list_id: []const u8, count_req: u32, cursor_val: ?[]const u8) !PaginatedTweetResult {
        var extra = json.ObjectMap.empty;
        try extra.put(self.allocator, "listId", .{ .string = list_id });
        return self.fetchTimeline(.list_latest_tweets_timeline, count_req, .{
            .get_instructions_path = &.{ key("data"), key("list"), key("tweets_timeline"), key("timeline"), key("instructions") },
            .extra_variables = .{ .object = extra },
            .override_base_variables = true,
            .initial_cursor = cursor_val,
        });
    }

    /// Fetch a user's followers with cursor support for pagination.
    pub fn fetchFollowersWithCursor(self: *TwitterClient, user_id: []const u8, count_req: u32, cursor_val: ?[]const u8) !PaginatedUserResult {
        return self.fetchUserList(.followers, user_id, count_req, &.{ key("data"), key("user"), key("result"), key("timeline"), key("timeline"), key("instructions") }, cursor_val);
    }

    /// Fetch accounts a user is following with cursor support for pagination.
    pub fn fetchFollowingWithCursor(self: *TwitterClient, user_id: []const u8, count_req: u32, cursor_val: ?[]const u8) !PaginatedUserResult {
        return self.fetchUserList(.following, user_id, count_req, &.{ key("data"), key("user"), key("result"), key("timeline"), key("timeline"), key("instructions") }, cursor_val);
    }

    // ── Write Methods ─────────────────────────────────────────────────

    /// Create a new tweet. Returns the new tweet's ID.
    pub fn createTweet(self: *TwitterClient, text: []const u8, reply_to_id: ?[]const u8) ![]const u8 {
        var media_obj = json.ObjectMap.empty;
        try media_obj.put(self.allocator, "media_entities", .{ .array = json.Array.init(self.allocator) });
        try media_obj.put(self.allocator, "possibly_sensitive", .{ .bool = false });

        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_text", .{ .string = text });
        try variables.put(self.allocator, "media", .{ .object = media_obj });
        try variables.put(self.allocator, "semantic_annotation_ids", .{ .array = json.Array.init(self.allocator) });
        try variables.put(self.allocator, "dark_request", .{ .bool = false });

        if (reply_to_id) |rid| {
            var reply_obj = json.ObjectMap.empty;
            try reply_obj.put(self.allocator, "in_reply_to_tweet_id", .{ .string = rid });
            try reply_obj.put(self.allocator, "exclude_reply_user_ids", .{ .array = json.Array.init(self.allocator) });
            try variables.put(self.allocator, "reply", .{ .object = reply_obj });
        }

        const data = try self.graphqlPost(.create_tweet, .{ .object = variables }, true);

        const tweet_id = asStr(deepGet(data, &.{
            key("data"), key("create_tweet"), key("tweet_results"), key("result"), key("rest_id"),
        }), "");
        if (tweet_id.len == 0) return error.ApiError;
        return tweet_id;
    }

    /// Delete a tweet by ID.
    pub fn deleteTweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        try variables.put(self.allocator, "dark_request", .{ .bool = false });
        _ = try self.graphqlPost(.delete_tweet, .{ .object = variables }, false);
    }

    /// Like a tweet.
    pub fn likeTweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        _ = try self.graphqlPost(.favorite_tweet, .{ .object = variables }, false);
    }

    /// Unlike a tweet.
    pub fn unlikeTweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        try variables.put(self.allocator, "dark_request", .{ .bool = false });
        _ = try self.graphqlPost(.unfavorite_tweet, .{ .object = variables }, false);
    }

    /// Retweet a tweet.
    pub fn retweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        try variables.put(self.allocator, "dark_request", .{ .bool = false });
        _ = try self.graphqlPost(.create_retweet, .{ .object = variables }, false);
    }

    /// Undo a retweet.
    pub fn unretweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "source_tweet_id", .{ .string = tweet_id });
        try variables.put(self.allocator, "dark_request", .{ .bool = false });
        _ = try self.graphqlPost(.delete_retweet, .{ .object = variables }, false);
    }

    /// Bookmark a tweet.
    pub fn bookmarkTweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        _ = try self.graphqlPost(.create_bookmark, .{ .object = variables }, false);
    }

    /// Remove a bookmark.
    pub fn unbookmarkTweet(self: *TwitterClient, tweet_id: []const u8) !void {
        var variables = json.ObjectMap.empty;
        try variables.put(self.allocator, "tweet_id", .{ .string = tweet_id });
        _ = try self.graphqlPost(.delete_bookmark, .{ .object = variables }, false);
    }

    // ── Internal: Paginated Fetch ─────────────────────────────────────

    const TimelineFetchOptions = struct {
        get_instructions_path: []const PathKey,
        alt_instructions_path: ?[]const PathKey = null,
        extra_variables: json.Value = .null,
        override_base_variables: bool = false,
        field_toggles: ?json.Value = null,
        initial_cursor: ?[]const u8 = null,
    };

    /// Generic paginated timeline fetcher.
    /// Mirrors Python's `_fetch_timeline`: pages through results with cursor,
    /// deduplicates by tweet ID, respects count cap.
    fn fetchTimeline(
        self: *TwitterClient,
        operation: constants.Operation,
        count_req: u32,
        opts: TimelineFetchOptions,
    ) !PaginatedTweetResult {
        const count = self.capCount(count_req);
        if (count == 0) return .{ .tweets = &.{}, .next_cursor = null };

        var tweets: std.ArrayListUnmanaged(Tweet) = .empty;
        var seen_ids: std.StringHashMapUnmanaged(void) = .empty;
        var cursor: ?[]const u8 = opts.initial_cursor;

        // max_attempts prevents infinite loops
        const max_attempts: u32 = @as(u32, @intFromFloat(@ceil(@as(f64, @floatFromInt(count)) / 20.0))) + 2;
        var attempts: u32 = 0;

        while (tweets.items.len < count and attempts < max_attempts) {
            attempts += 1;

            // Build variables for this page
            var variables = json.ObjectMap.empty;
            const remaining: u32 = count - @as(u32, @intCast(tweets.items.len));
            const page_count: u32 = @min(remaining + 5, 40);

            if (opts.override_base_variables) {
                try variables.put(self.allocator, "count", .{ .integer = @intCast(page_count) });
            } else {
                try variables.put(self.allocator, "count", .{ .integer = @intCast(page_count) });
                try variables.put(self.allocator, "includePromotedContent", .{ .bool = false });
                try variables.put(self.allocator, "latestControlAvailable", .{ .bool = true });
                try variables.put(self.allocator, "requestContext", .{ .string = "launch" });
            }

            // Merge extra variables
            if (opts.extra_variables != .null) {
                var it = opts.extra_variables.object.iterator();
                while (it.next()) |entry| {
                    try variables.put(self.allocator, entry.key_ptr.*, entry.value_ptr.*);
                }
            }

            // Add cursor for pagination
            if (cursor) |c| {
                try variables.put(self.allocator, "cursor", .{ .string = c });
            }

            // Execute the request
            const data = try self.graphqlGet(operation, .{ .object = variables }, opts.field_toggles);

            // Extract instructions from response
            var instructions = deepGet(data, opts.get_instructions_path);
            if (instructions == .null) {
                if (opts.alt_instructions_path) |alt| {
                    instructions = deepGet(data, alt);
                }
            }
            if (instructions == .null) break;

            // Parse timeline entries
            const result = try parseTimelineEntries(self.allocator, instructions);

            // Deduplicate and collect
            var new_count: usize = 0;
            for (result.tweets) |tweet| {
                if (tweet.id.len == 0) continue;
                const gop = try seen_ids.getOrPut(self.allocator, tweet.id);
                if (!gop.found_existing) {
                    try tweets.append(self.allocator, tweet);
                    new_count += 1;
                }
            }

            // Update cursor
            cursor = result.next_cursor;

            // Break if no new tweets or no cursor
            if (new_count == 0 or cursor == null) break;

            // Rate limit delay between pages
            if (tweets.items.len < count and self.request_delay_ms > 0) {
                self.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(self.request_delay_ms)), .awake) catch {};
            }
        }

        // Trim to requested count
        const final_tweets = if (tweets.items.len > count)
            tweets.items[0..count]
        else
            tweets.items;

        return .{ .tweets = final_tweets, .next_cursor = cursor };
    }

    /// Generic paginated user list fetcher (for followers/following).
    fn fetchUserList(
        self: *TwitterClient,
        operation: constants.Operation,
        user_id: []const u8,
        count_req: u32,
        instructions_path: []const PathKey,
        initial_cursor: ?[]const u8,
    ) !PaginatedUserResult {
        const count = self.capCount(count_req);
        if (count == 0) return .{ .users = &.{}, .next_cursor = null };

        var users: std.ArrayListUnmanaged(UserProfile) = .empty;
        var seen_ids: std.StringHashMapUnmanaged(void) = .empty;
        var cursor: ?[]const u8 = initial_cursor;

        const max_attempts: u32 = @as(u32, @intFromFloat(@ceil(@as(f64, @floatFromInt(count)) / 20.0))) + 2;
        var attempts: u32 = 0;

        while (users.items.len < count and attempts < max_attempts) {
            attempts += 1;

            var variables = json.ObjectMap.empty;
            const remaining: u32 = count - @as(u32, @intCast(users.items.len));
            const page_count: u32 = @min(remaining + 5, 40);

            try variables.put(self.allocator, "userId", .{ .string = user_id });
            try variables.put(self.allocator, "count", .{ .integer = @intCast(page_count) });
            try variables.put(self.allocator, "includePromotedContent", .{ .bool = false });

            if (cursor) |c| {
                try variables.put(self.allocator, "cursor", .{ .string = c });
            }

            const data = try self.graphqlGet(operation, .{ .object = variables }, null);
            const instructions = deepGet(data, instructions_path);
            if (instructions == .null) break;

            const result = try parseUserListEntries(self.allocator, instructions);

            var new_count: usize = 0;
            for (result.users) |user| {
                if (user.id.len == 0) continue;
                const gop = try seen_ids.getOrPut(self.allocator, user.id);
                if (!gop.found_existing) {
                    try users.append(self.allocator, user);
                    new_count += 1;
                }
            }

            cursor = result.next_cursor;
            if (new_count == 0 or cursor == null) break;

            if (users.items.len < count and self.request_delay_ms > 0) {
                self.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(self.request_delay_ms)), .awake) catch {};
            }
        }

        const final_users = if (users.items.len > count)
            users.items[0..count]
        else
            users.items;

        return .{ .users = final_users, .next_cursor = cursor };
    }
};

// ── Tests ──────────────────────────────────────────────────────────────

fn makeTestObject(alloc: Allocator) !json.Value {
    // Build: {"data": {"home": {"timeline": {"instructions": [{"type": "add"}]}}}, "count": 42}
    var add_obj = json.ObjectMap.empty;
    try add_obj.put(alloc, "type", .{ .string = "add" });

    var instructions = json.Array.init(alloc);
    try instructions.append(.{ .object = add_obj });

    var timeline = json.ObjectMap.empty;
    try timeline.put(alloc, "instructions", .{ .array = instructions });

    var home = json.ObjectMap.empty;
    try home.put(alloc, "timeline", .{ .object = timeline });

    var data = json.ObjectMap.empty;
    try data.put(alloc, "home", .{ .object = home });

    var root = json.ObjectMap.empty;
    try root.put(alloc, "data", .{ .object = data });
    try root.put(alloc, "count", .{ .integer = 42 });
    try root.put(alloc, "name", .{ .string = "test" });
    try root.put(alloc, "active", .{ .bool = true });
    try root.put(alloc, "rate", .{ .float = 3.14 });

    return .{ .object = root };
}

test "deepGet navigates nested objects" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("data"), key("home"), key("timeline") });
    // Should be an object with "instructions" key
    switch (result) {
        .object => |obj| try testing.expect(obj.get("instructions") != null),
        else => return error.TestUnexpectedResult,
    }
}

test "deepGet navigates into arrays" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("data"), key("home"), key("timeline"), key("instructions"), idx(0), key("type") });
    try testing.expectEqualStrings("add", asStr(result, ""));
}

test "deepGet returns null for missing keys" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("data"), key("nonexistent") });
    try testing.expect(result == .null);
}

test "deepGet returns null for out-of-bounds array index" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("data"), key("home"), key("timeline"), key("instructions"), idx(99) });
    try testing.expect(result == .null);
}

test "deepGet returns null when indexing non-array" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("data"), idx(0) });
    try testing.expect(result == .null);
}

test "deepGet returns null when keying non-object" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const result = deepGet(root, &.{ key("name"), key("sub") });
    try testing.expect(result == .null);
}

test "asStr returns string value" {
    try testing.expectEqualStrings("hello", asStr(.{ .string = "hello" }, ""));
}

test "asStr returns fallback for non-string" {
    try testing.expectEqualStrings("default", asStr(.{ .integer = 42 }, "default"));
    try testing.expectEqualStrings("default", asStr(.null, "default"));
}

test "asBool returns bool value" {
    try testing.expect(asBool(.{ .bool = true }, false));
    try testing.expect(!asBool(.{ .bool = false }, true));
}

test "asBool returns fallback for non-bool" {
    try testing.expect(!asBool(.{ .string = "true" }, false));
    try testing.expect(asBool(.null, true));
}

test "asInt returns integer value" {
    try testing.expectEqual(@as(i64, 42), asInt(.{ .integer = 42 }, 0));
}

test "asInt converts float to int" {
    try testing.expectEqual(@as(i64, 3), asInt(.{ .float = 3.7 }, 0));
}

test "asInt returns fallback for non-numeric" {
    try testing.expectEqual(@as(i64, -1), asInt(.{ .string = "42" }, -1));
    try testing.expectEqual(@as(i64, 0), asInt(.null, 0));
}

test "asU64 returns unsigned integer" {
    try testing.expectEqual(@as(u64, 100), asU64(.{ .integer = 100 }, 0));
}

test "asU64 returns fallback for negative" {
    try testing.expectEqual(@as(u64, 0), asU64(.{ .integer = -5 }, 0));
}

test "asFloat returns float value" {
    try testing.expectEqual(@as(f64, 3.14), asFloat(.{ .float = 3.14 }, 0.0));
}

test "asFloat converts integer to float" {
    try testing.expectEqual(@as(f64, 42.0), asFloat(.{ .integer = 42 }, 0.0));
}

test "asFloat returns fallback for non-numeric" {
    try testing.expectEqual(@as(f64, 1.0), asFloat(.{ .string = "3.14" }, 1.0));
}

test "parseInt with integer value" {
    try testing.expectEqual(@as(u64, 42), parseInt(.{ .integer = 42 }, 0));
}

test "parseInt with float value" {
    try testing.expectEqual(@as(u64, 3), parseInt(.{ .float = 3.7 }, 0));
}

test "parseInt with string integer" {
    try testing.expectEqual(@as(u64, 12345), parseInt(.{ .string = "12345" }, 0));
}

test "parseInt with string containing commas" {
    try testing.expectEqual(@as(u64, 1234567), parseInt(.{ .string = "1,234,567" }, 0));
}

test "parseInt with float string" {
    try testing.expectEqual(@as(u64, 99), parseInt(.{ .string = "99.7" }, 0));
}

test "parseInt with empty string returns default" {
    try testing.expectEqual(@as(u64, 0), parseInt(.{ .string = "" }, 0));
}

test "parseInt with null returns default" {
    try testing.expectEqual(@as(u64, 5), parseInt(.null, 5));
}

test "parseInt with negative integer returns default" {
    try testing.expectEqual(@as(u64, 0), parseInt(.{ .integer = -10 }, 0));
}

test "parseInt with invalid string returns default" {
    try testing.expectEqual(@as(u64, 0), parseInt(.{ .string = "not_a_number" }, 0));
}

test "deepGet combined with asStr" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const name = asStr(deepGet(root, &.{key("name")}), "unknown");
    try testing.expectEqualStrings("test", name);
}

test "deepGet combined with asInt" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const root = try makeTestObject(alloc);
    const count = asInt(deepGet(root, &.{key("count")}), 0);
    try testing.expectEqual(@as(i64, 42), count);
}

// ── URL Construction Tests ────────────────────────────────────────────

test "percentEncode leaves unreserved chars unchanged" {
    const result = try percentEncode(testing.allocator, "hello-world_123.~");
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("hello-world_123.~", result);
}

test "percentEncode encodes special characters" {
    const result = try percentEncode(testing.allocator, "{\"key\":true}");
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("%7B%22key%22%3Atrue%7D", result);
}

test "percentEncode encodes spaces and colons" {
    const result = try percentEncode(testing.allocator, "a b:c");
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("a%20b%3Ac", result);
}

test "percentEncode with empty string" {
    const result = try percentEncode(testing.allocator, "");
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("", result);
}

test "featuresToJson produces compact JSON with only true values" {
    const features = [_]constants.FeatureFlag{
        .{ .key = "feature_a", .value = true },
        .{ .key = "feature_b", .value = false },
    };
    const result = try featuresToJson(testing.allocator, &features);
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("{\"feature_a\":true}", result);
}

test "featuresToJson with empty features" {
    const features = [_]constants.FeatureFlag{};
    const result = try featuresToJson(testing.allocator, &features);
    defer testing.allocator.free(result);
    try testing.expectEqualStrings("{}", result);
}

test "featuresToJson with default features produces non-empty JSON" {
    const result = try featuresToJson(testing.allocator, constants.default_features);
    defer testing.allocator.free(result);
    // Should start with { and end with }
    try testing.expect(result.len > 2);
    try testing.expect(result[0] == '{');
    try testing.expect(result[result.len - 1] == '}');
    // Should contain a known feature
    try testing.expect(std.mem.indexOf(u8, result, "responsive_web_graphql_exclude_directive_enabled") != null);
}

test "jsonToCompact produces compact output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var obj = json.ObjectMap.empty;
    try obj.put(alloc, "count", .{ .integer = 20 });
    try obj.put(alloc, "active", .{ .bool = true });

    const result = try jsonToCompact(alloc, .{ .object = obj });
    // Should be compact (no spaces around colons/commas)
    try testing.expect(std.mem.indexOf(u8, result, "\"count\"") != null);
    try testing.expect(std.mem.indexOf(u8, result, "20") != null);
}

test "buildGraphqlUrl produces correct URL structure" {
    const vars = "{\"count\":20}";
    const feats = "{\"feature\":true}";
    const result = try buildGraphqlUrl(
        testing.allocator,
        .home_timeline,
        vars,
        feats,
        null,
    );
    defer testing.allocator.free(result);

    // Should start with the GraphQL base URL
    try testing.expect(std.mem.startsWith(u8, result, constants.graphql_base_url));
    // Should contain the query ID and operation name
    try testing.expect(std.mem.indexOf(u8, result, constants.Operation.home_timeline.fallbackQueryId()) != null);
    try testing.expect(std.mem.indexOf(u8, result, "HomeTimeline") != null);
    // Should contain variables= and features=
    try testing.expect(std.mem.indexOf(u8, result, "?variables=") != null);
    try testing.expect(std.mem.indexOf(u8, result, "&features=") != null);
    // Should NOT contain fieldToggles
    try testing.expect(std.mem.indexOf(u8, result, "fieldToggles") == null);
}

test "buildGraphqlUrl includes fieldToggles when provided" {
    const vars = "{\"count\":20}";
    const feats = "{\"feature\":true}";
    const toggles = "{\"withArticle\":true}";
    const result = try buildGraphqlUrl(
        testing.allocator,
        .tweet_detail,
        vars,
        feats,
        toggles,
    );
    defer testing.allocator.free(result);

    // Should contain fieldToggles
    try testing.expect(std.mem.indexOf(u8, result, "&fieldToggles=") != null);
}

// ── Response Parser Tests ─────────────────────────────────────────────

test "extractCursor returns cursor for Bottom type" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var content = json.ObjectMap.empty;
    try content.put(alloc, "cursorType", .{ .string = "Bottom" });
    try content.put(alloc, "value", .{ .string = "scroll_cursor_abc123" });

    const cursor = extractCursor(.{ .object = content });
    try testing.expect(cursor != null);
    try testing.expectEqualStrings("scroll_cursor_abc123", cursor.?);
}

test "extractCursor returns null for Top cursor type" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var content = json.ObjectMap.empty;
    try content.put(alloc, "cursorType", .{ .string = "Top" });
    try content.put(alloc, "value", .{ .string = "some_value" });

    const cursor = extractCursor(.{ .object = content });
    try testing.expect(cursor == null);
}

test "extractCursor returns null for missing cursorType" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var content = json.ObjectMap.empty;
    try content.put(alloc, "value", .{ .string = "some_value" });

    const cursor = extractCursor(.{ .object = content });
    try testing.expect(cursor == null);
}

test "extractCursor returns null for null input" {
    const cursor = extractCursor(.null);
    try testing.expect(cursor == null);
}

test "extractAuthor from legacy data" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "rest_id", .{ .string = "12345" });
    try user_data.put(alloc, "is_blue_verified", .{ .bool = true });

    var user_legacy = json.ObjectMap.empty;
    try user_legacy.put(alloc, "name", .{ .string = "John Doe" });
    try user_legacy.put(alloc, "screen_name", .{ .string = "johndoe" });
    try user_legacy.put(alloc, "profile_image_url_https", .{ .string = "https://pbs.twimg.com/john.jpg" });

    const author = extractAuthor(.{ .object = user_data }, .{ .object = user_legacy });
    try testing.expectEqualStrings("12345", author.id);
    try testing.expectEqualStrings("John Doe", author.name);
    try testing.expectEqualStrings("johndoe", author.screen_name);
    try testing.expectEqualStrings("https://pbs.twimg.com/john.jpg", author.profile_image_url);
    try testing.expect(author.verified);
}

test "extractAuthor prefers core over legacy" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var core = json.ObjectMap.empty;
    try core.put(alloc, "name", .{ .string = "CoreName" });
    try core.put(alloc, "screen_name", .{ .string = "core_handle" });

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "rest_id", .{ .string = "999" });
    try user_data.put(alloc, "core", .{ .object = core });

    var user_legacy = json.ObjectMap.empty;
    try user_legacy.put(alloc, "name", .{ .string = "LegacyName" });
    try user_legacy.put(alloc, "screen_name", .{ .string = "legacy_handle" });

    const author = extractAuthor(.{ .object = user_data }, .{ .object = user_legacy });
    try testing.expectEqualStrings("CoreName", author.name);
    try testing.expectEqualStrings("core_handle", author.screen_name);
}

test "extractAuthor falls back to defaults" {
    const author = extractAuthor(.null, .null);
    try testing.expectEqualStrings("Unknown", author.name);
    try testing.expectEqualStrings("unknown", author.screen_name);
    try testing.expectEqualStrings("", author.id);
    try testing.expect(!author.verified);
}

test "extractMedia with photo" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Build: {"extended_entities": {"media": [{"type": "photo", "media_url_https": "https://pic.jpg", "original_info": {"width": 800, "height": 600}}]}}
    var original_info = json.ObjectMap.empty;
    try original_info.put(alloc, "width", .{ .integer = 800 });
    try original_info.put(alloc, "height", .{ .integer = 600 });

    var media_item = json.ObjectMap.empty;
    try media_item.put(alloc, "type", .{ .string = "photo" });
    try media_item.put(alloc, "media_url_https", .{ .string = "https://pic.jpg" });
    try media_item.put(alloc, "original_info", .{ .object = original_info });

    var media_arr = json.Array.init(alloc);
    try media_arr.append(.{ .object = media_item });

    var ext_entities = json.ObjectMap.empty;
    try ext_entities.put(alloc, "media", .{ .array = media_arr });

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "extended_entities", .{ .object = ext_entities });

    const media = try extractMedia(alloc, .{ .object = legacy });
    try testing.expectEqual(@as(usize, 1), media.len);
    try testing.expectEqual(MediaType.photo, media[0].type);
    try testing.expectEqualStrings("https://pic.jpg", media[0].url);
    try testing.expectEqual(@as(u32, 800), media[0].width.?);
    try testing.expectEqual(@as(u32, 600), media[0].height.?);
}

test "extractMedia with video selects best bitrate" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Build video with two MP4 variants of different bitrates
    var variant_low = json.ObjectMap.empty;
    try variant_low.put(alloc, "content_type", .{ .string = "video/mp4" });
    try variant_low.put(alloc, "bitrate", .{ .integer = 256000 });
    try variant_low.put(alloc, "url", .{ .string = "https://video-low.mp4" });

    var variant_high = json.ObjectMap.empty;
    try variant_high.put(alloc, "content_type", .{ .string = "video/mp4" });
    try variant_high.put(alloc, "bitrate", .{ .integer = 2176000 });
    try variant_high.put(alloc, "url", .{ .string = "https://video-high.mp4" });

    var variant_m3u8 = json.ObjectMap.empty;
    try variant_m3u8.put(alloc, "content_type", .{ .string = "application/x-mpegURL" });
    try variant_m3u8.put(alloc, "url", .{ .string = "https://video.m3u8" });

    var variants = json.Array.init(alloc);
    try variants.append(.{ .object = variant_low });
    try variants.append(.{ .object = variant_m3u8 });
    try variants.append(.{ .object = variant_high });

    var video_info = json.ObjectMap.empty;
    try video_info.put(alloc, "variants", .{ .array = variants });

    var media_item = json.ObjectMap.empty;
    try media_item.put(alloc, "type", .{ .string = "video" });
    try media_item.put(alloc, "video_info", .{ .object = video_info });
    try media_item.put(alloc, "media_url_https", .{ .string = "https://fallback.jpg" });

    var media_arr = json.Array.init(alloc);
    try media_arr.append(.{ .object = media_item });

    var ext_entities = json.ObjectMap.empty;
    try ext_entities.put(alloc, "media", .{ .array = media_arr });

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "extended_entities", .{ .object = ext_entities });

    const media = try extractMedia(alloc, .{ .object = legacy });
    try testing.expectEqual(@as(usize, 1), media.len);
    try testing.expectEqual(MediaType.video, media[0].type);
    try testing.expectEqualStrings("https://video-high.mp4", media[0].url);
}

test "extractMedia returns empty for missing extended_entities" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "full_text", .{ .string = "no media" });

    const media = try extractMedia(alloc, .{ .object = legacy });
    try testing.expectEqual(@as(usize, 0), media.len);
}

test "extractMedia returns empty for null input" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const media = try extractMedia(alloc, .null);
    try testing.expectEqual(@as(usize, 0), media.len);
}

test "extractUrls extracts expanded URLs" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var url1 = json.ObjectMap.empty;
    try url1.put(alloc, "expanded_url", .{ .string = "https://example.com/article" });
    try url1.put(alloc, "url", .{ .string = "https://t.co/abc" });

    var url2 = json.ObjectMap.empty;
    try url2.put(alloc, "expanded_url", .{ .string = "https://github.com/repo" });

    var urls_arr = json.Array.init(alloc);
    try urls_arr.append(.{ .object = url1 });
    try urls_arr.append(.{ .object = url2 });

    var entities = json.ObjectMap.empty;
    try entities.put(alloc, "urls", .{ .array = urls_arr });

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "entities", .{ .object = entities });

    const urls = try extractUrls(alloc, .{ .object = legacy });
    try testing.expectEqual(@as(usize, 2), urls.len);
    try testing.expectEqualStrings("https://example.com/article", urls[0]);
    try testing.expectEqualStrings("https://github.com/repo", urls[1]);
}

test "extractUrls returns empty for no URLs" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const urls = try extractUrls(alloc, .null);
    try testing.expectEqual(@as(usize, 0), urls.len);
}

// ── Tweet/User Result Parser Tests ────────────────────────────────────

/// Helper to build a minimal tweet result JSON for testing.
fn buildMinimalTweetResult(alloc: Allocator) !json.Value {
    // Build legacy
    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "full_text", .{ .string = "Hello from Zig!" });
    try legacy.put(alloc, "favorite_count", .{ .integer = 42 });
    try legacy.put(alloc, "retweet_count", .{ .integer = 10 });
    try legacy.put(alloc, "reply_count", .{ .integer = 5 });
    try legacy.put(alloc, "quote_count", .{ .integer = 2 });
    try legacy.put(alloc, "bookmark_count", .{ .integer = 1 });
    try legacy.put(alloc, "created_at", .{ .string = "Mon Jan 01 00:00:00 +0000 2024" });
    try legacy.put(alloc, "lang", .{ .string = "en" });

    // Build user
    var user_legacy = json.ObjectMap.empty;
    try user_legacy.put(alloc, "name", .{ .string = "Test User" });
    try user_legacy.put(alloc, "screen_name", .{ .string = "testuser" });
    try user_legacy.put(alloc, "profile_image_url_https", .{ .string = "https://pbs.twimg.com/test.jpg" });

    var user_result = json.ObjectMap.empty;
    try user_result.put(alloc, "rest_id", .{ .string = "111" });
    try user_result.put(alloc, "legacy", .{ .object = user_legacy });

    var user_results = json.ObjectMap.empty;
    try user_results.put(alloc, "result", .{ .object = user_result });

    var core = json.ObjectMap.empty;
    try core.put(alloc, "user_results", .{ .object = user_results });

    // Build views
    var views = json.ObjectMap.empty;
    try views.put(alloc, "count", .{ .string = "1000" });

    // Build root result
    var result = json.ObjectMap.empty;
    try result.put(alloc, "rest_id", .{ .string = "tweet123" });
    try result.put(alloc, "legacy", .{ .object = legacy });
    try result.put(alloc, "core", .{ .object = core });
    try result.put(alloc, "views", .{ .object = views });

    return .{ .object = result };
}

test "parseTweetResult parses basic tweet" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const result = try buildMinimalTweetResult(alloc);
    const tweet = try parseTweetResult(alloc, result, 0);
    try testing.expect(tweet != null);

    const t = tweet.?;
    try testing.expectEqualStrings("tweet123", t.id);
    try testing.expectEqualStrings("Hello from Zig!", t.text);
    try testing.expectEqualStrings("testuser", t.author.screen_name);
    try testing.expectEqualStrings("Test User", t.author.name);
    try testing.expectEqual(@as(u64, 42), t.metrics.likes);
    try testing.expectEqual(@as(u64, 10), t.metrics.retweets);
    try testing.expectEqual(@as(u64, 5), t.metrics.replies);
    try testing.expectEqual(@as(u64, 2), t.metrics.quotes);
    try testing.expectEqual(@as(u64, 1000), t.metrics.views);
    try testing.expectEqual(@as(u64, 1), t.metrics.bookmarks);
    try testing.expectEqualStrings("en", t.lang);
    try testing.expect(!t.is_retweet);
    try testing.expect(t.retweeted_by == null);
    try testing.expect(t.quoted_tweet == null);
}

test "parseTweetResult handles TweetWithVisibilityResults wrapper" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const inner = try buildMinimalTweetResult(alloc);

    // Wrap in TweetWithVisibilityResults
    var wrapper = json.ObjectMap.empty;
    try wrapper.put(alloc, "__typename", .{ .string = "TweetWithVisibilityResults" });
    try wrapper.put(alloc, "tweet", inner);

    const tweet = try parseTweetResult(alloc, .{ .object = wrapper }, 0);
    try testing.expect(tweet != null);
    try testing.expectEqualStrings("tweet123", tweet.?.id);
}

test "parseTweetResult returns null for TweetTombstone" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var tombstone = json.ObjectMap.empty;
    try tombstone.put(alloc, "__typename", .{ .string = "TweetTombstone" });

    const tweet = try parseTweetResult(alloc, .{ .object = tombstone }, 0);
    try testing.expect(tweet == null);
}

test "parseTweetResult returns null for missing legacy/core" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var result = json.ObjectMap.empty;
    try result.put(alloc, "rest_id", .{ .string = "123" });
    // No legacy or core

    const tweet = try parseTweetResult(alloc, .{ .object = result }, 0);
    try testing.expect(tweet == null);
}

test "parseTweetResult returns null at depth > 2" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const result = try buildMinimalTweetResult(alloc);
    const tweet = try parseTweetResult(alloc, result, 3);
    try testing.expect(tweet == null);
}

test "parseTweetResult handles retweet" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Build the original tweet (the one being retweeted)
    var orig_legacy = json.ObjectMap.empty;
    try orig_legacy.put(alloc, "full_text", .{ .string = "Original tweet text" });
    try orig_legacy.put(alloc, "favorite_count", .{ .integer = 100 });
    try orig_legacy.put(alloc, "retweet_count", .{ .integer = 50 });
    try orig_legacy.put(alloc, "reply_count", .{ .integer = 0 });
    try orig_legacy.put(alloc, "quote_count", .{ .integer = 0 });
    try orig_legacy.put(alloc, "bookmark_count", .{ .integer = 0 });
    try orig_legacy.put(alloc, "created_at", .{ .string = "2024-01-01" });
    try orig_legacy.put(alloc, "lang", .{ .string = "en" });

    var orig_user_legacy = json.ObjectMap.empty;
    try orig_user_legacy.put(alloc, "name", .{ .string = "Original Author" });
    try orig_user_legacy.put(alloc, "screen_name", .{ .string = "original" });

    var orig_user_result = json.ObjectMap.empty;
    try orig_user_result.put(alloc, "rest_id", .{ .string = "222" });
    try orig_user_result.put(alloc, "legacy", .{ .object = orig_user_legacy });

    var orig_user_results = json.ObjectMap.empty;
    try orig_user_results.put(alloc, "result", .{ .object = orig_user_result });

    var orig_core = json.ObjectMap.empty;
    try orig_core.put(alloc, "user_results", .{ .object = orig_user_results });

    var orig_tweet = json.ObjectMap.empty;
    try orig_tweet.put(alloc, "rest_id", .{ .string = "orig_tweet_456" });
    try orig_tweet.put(alloc, "legacy", .{ .object = orig_legacy });
    try orig_tweet.put(alloc, "core", .{ .object = orig_core });

    // Build the retweeted_status_result in the outer legacy
    var rt_status_result = json.ObjectMap.empty;
    try rt_status_result.put(alloc, "result", .{ .object = orig_tweet });

    // Build the retweeter
    var rt_user_legacy = json.ObjectMap.empty;
    try rt_user_legacy.put(alloc, "name", .{ .string = "Retweeter" });
    try rt_user_legacy.put(alloc, "screen_name", .{ .string = "retweeter" });

    var rt_user_result = json.ObjectMap.empty;
    try rt_user_result.put(alloc, "rest_id", .{ .string = "333" });
    try rt_user_result.put(alloc, "legacy", .{ .object = rt_user_legacy });

    var rt_user_results = json.ObjectMap.empty;
    try rt_user_results.put(alloc, "result", .{ .object = rt_user_result });

    var rt_core = json.ObjectMap.empty;
    try rt_core.put(alloc, "user_results", .{ .object = rt_user_results });

    // Build outer legacy with retweeted_status_result
    var outer_legacy = json.ObjectMap.empty;
    try outer_legacy.put(alloc, "full_text", .{ .string = "RT @original: Original tweet text" });
    try outer_legacy.put(alloc, "retweeted_status_result", .{ .object = rt_status_result });
    try outer_legacy.put(alloc, "favorite_count", .{ .integer = 0 });
    try outer_legacy.put(alloc, "retweet_count", .{ .integer = 0 });
    try outer_legacy.put(alloc, "reply_count", .{ .integer = 0 });
    try outer_legacy.put(alloc, "quote_count", .{ .integer = 0 });
    try outer_legacy.put(alloc, "bookmark_count", .{ .integer = 0 });
    try outer_legacy.put(alloc, "created_at", .{ .string = "2024-01-02" });
    try outer_legacy.put(alloc, "lang", .{ .string = "en" });

    // Build outer tweet
    var outer_tweet = json.ObjectMap.empty;
    try outer_tweet.put(alloc, "rest_id", .{ .string = "rt_tweet_789" });
    try outer_tweet.put(alloc, "legacy", .{ .object = outer_legacy });
    try outer_tweet.put(alloc, "core", .{ .object = rt_core });

    const tweet = try parseTweetResult(alloc, .{ .object = outer_tweet }, 0);
    try testing.expect(tweet != null);

    const t = tweet.?;
    // Should unwrap to the original tweet
    try testing.expectEqualStrings("orig_tweet_456", t.id);
    try testing.expectEqualStrings("Original tweet text", t.text);
    try testing.expectEqualStrings("original", t.author.screen_name);
    try testing.expect(t.is_retweet);
    try testing.expect(t.retweeted_by != null);
    try testing.expectEqualStrings("retweeter", t.retweeted_by.?);
    try testing.expectEqual(@as(u64, 100), t.metrics.likes);
}

test "parseUserResult parses basic user" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "name", .{ .string = "Jane Doe" });
    try legacy.put(alloc, "screen_name", .{ .string = "janedoe" });
    try legacy.put(alloc, "description", .{ .string = "Software engineer" });
    try legacy.put(alloc, "location", .{ .string = "San Francisco" });
    try legacy.put(alloc, "followers_count", .{ .integer = 5000 });
    try legacy.put(alloc, "friends_count", .{ .integer = 200 });
    try legacy.put(alloc, "statuses_count", .{ .integer = 1000 });
    try legacy.put(alloc, "favourites_count", .{ .integer = 3000 });
    try legacy.put(alloc, "profile_image_url_https", .{ .string = "https://pbs.twimg.com/jane.jpg" });
    try legacy.put(alloc, "created_at", .{ .string = "2015-01-01" });

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "rest_id", .{ .string = "user100" });
    try user_data.put(alloc, "is_blue_verified", .{ .bool = true });
    try user_data.put(alloc, "legacy", .{ .object = legacy });

    const user = parseUserResult(.{ .object = user_data });
    try testing.expect(user != null);

    const u = user.?;
    try testing.expectEqualStrings("user100", u.id);
    try testing.expectEqualStrings("Jane Doe", u.name);
    try testing.expectEqualStrings("janedoe", u.screen_name);
    try testing.expectEqualStrings("Software engineer", u.bio);
    try testing.expectEqualStrings("San Francisco", u.location);
    try testing.expectEqual(@as(u64, 5000), u.followers_count);
    try testing.expectEqual(@as(u64, 200), u.following_count);
    try testing.expectEqual(@as(u64, 1000), u.tweets_count);
    try testing.expectEqual(@as(u64, 3000), u.likes_count);
    try testing.expect(u.verified);
    try testing.expectEqualStrings("https://pbs.twimg.com/jane.jpg", u.profile_image_url);
}

test "parseUserResult returns null for UserUnavailable" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "__typename", .{ .string = "UserUnavailable" });

    const user = parseUserResult(.{ .object = user_data });
    try testing.expect(user == null);
}

test "parseUserResult returns null for missing legacy" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "rest_id", .{ .string = "123" });
    // No legacy object

    const user = parseUserResult(.{ .object = user_data });
    try testing.expect(user == null);
}

test "parseUserResult extracts expanded URL from entities" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Build entities.url.urls[0].expanded_url
    var url_obj = json.ObjectMap.empty;
    try url_obj.put(alloc, "expanded_url", .{ .string = "https://jane.dev" });

    var urls_arr = json.Array.init(alloc);
    try urls_arr.append(.{ .object = url_obj });

    var url_container = json.ObjectMap.empty;
    try url_container.put(alloc, "urls", .{ .array = urls_arr });

    var entities = json.ObjectMap.empty;
    try entities.put(alloc, "url", .{ .object = url_container });

    var legacy = json.ObjectMap.empty;
    try legacy.put(alloc, "name", .{ .string = "Jane" });
    try legacy.put(alloc, "screen_name", .{ .string = "jane" });
    try legacy.put(alloc, "entities", .{ .object = entities });

    var user_data = json.ObjectMap.empty;
    try user_data.put(alloc, "rest_id", .{ .string = "456" });
    try user_data.put(alloc, "legacy", .{ .object = legacy });

    const user = parseUserResult(.{ .object = user_data });
    try testing.expect(user != null);
    try testing.expectEqualStrings("https://jane.dev", user.?.url);
}

// ── Timeline Parser Tests ─────────────────────────────────────────────

/// Helper to build a timeline entry wrapping a tweet result.
fn buildTimelineEntry(alloc: Allocator, tweet_result: json.Value) !json.Value {
    var tweet_results = json.ObjectMap.empty;
    try tweet_results.put(alloc, "result", tweet_result);

    var item_content = json.ObjectMap.empty;
    try item_content.put(alloc, "tweet_results", .{ .object = tweet_results });

    var content = json.ObjectMap.empty;
    try content.put(alloc, "itemContent", .{ .object = item_content });

    var entry = json.ObjectMap.empty;
    try entry.put(alloc, "content", .{ .object = content });
    return .{ .object = entry };
}

/// Helper to build a cursor entry.
fn buildCursorEntry(alloc: Allocator, cursor_type: []const u8, value: []const u8) !json.Value {
    var content = json.ObjectMap.empty;
    try content.put(alloc, "cursorType", .{ .string = cursor_type });
    try content.put(alloc, "value", .{ .string = value });

    var entry = json.ObjectMap.empty;
    try entry.put(alloc, "content", .{ .object = content });
    return .{ .object = entry };
}

test "parseTimelineEntries parses tweets and cursor" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweet_result = try buildMinimalTweetResult(alloc);
    const tweet_entry = try buildTimelineEntry(alloc, tweet_result);
    const cursor_entry = try buildCursorEntry(alloc, "Bottom", "next_page_cursor");

    var entries = json.Array.init(alloc);
    try entries.append(tweet_entry);
    try entries.append(cursor_entry);

    var instruction = json.ObjectMap.empty;
    try instruction.put(alloc, "entries", .{ .array = entries });

    var instructions = json.Array.init(alloc);
    try instructions.append(.{ .object = instruction });

    const result = try parseTimelineEntries(alloc, .{ .array = instructions });
    try testing.expectEqual(@as(usize, 1), result.tweets.len);
    try testing.expectEqualStrings("tweet123", result.tweets[0].id);
    try testing.expect(result.next_cursor != null);
    try testing.expectEqualStrings("next_page_cursor", result.next_cursor.?);
}

test "parseTimelineEntries returns empty for null instructions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const result = try parseTimelineEntries(alloc, .null);
    try testing.expectEqual(@as(usize, 0), result.tweets.len);
    try testing.expect(result.next_cursor == null);
}

test "parseTimelineEntries handles nested items (conversation modules)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tweet_result = try buildMinimalTweetResult(alloc);

    // Build nested item: {item: {itemContent: {tweet_results: {result: ...}}}}
    var tweet_results = json.ObjectMap.empty;
    try tweet_results.put(alloc, "result", tweet_result);

    var item_content = json.ObjectMap.empty;
    try item_content.put(alloc, "tweet_results", .{ .object = tweet_results });

    var item = json.ObjectMap.empty;
    try item.put(alloc, "itemContent", .{ .object = item_content });

    var nested_item = json.ObjectMap.empty;
    try nested_item.put(alloc, "item", .{ .object = item });

    var nested_items = json.Array.init(alloc);
    try nested_items.append(.{ .object = nested_item });

    // Build content with items array
    var content = json.ObjectMap.empty;
    try content.put(alloc, "items", .{ .array = nested_items });

    var entry = json.ObjectMap.empty;
    try entry.put(alloc, "content", .{ .object = content });

    var entries = json.Array.init(alloc);
    try entries.append(.{ .object = entry });

    var instruction = json.ObjectMap.empty;
    try instruction.put(alloc, "entries", .{ .array = entries });

    var instructions = json.Array.init(alloc);
    try instructions.append(.{ .object = instruction });

    const result = try parseTimelineEntries(alloc, .{ .array = instructions });
    try testing.expectEqual(@as(usize, 1), result.tweets.len);
    try testing.expectEqualStrings("tweet123", result.tweets[0].id);
}

// ── Header & Client Tests ─────────────────────────────────────────────

test "buildHeaders includes required auth headers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const cookies = auth_mod.Cookies{
        .auth_token = "test_token",
        .ct0 = "test_ct0",
    };

    const headers = try buildHeaders(alloc, cookies, .GET);

    // Check we have a reasonable number of headers
    try testing.expect(headers.len >= 16);

    // Find and verify key headers
    var found_auth = false;
    var found_csrf = false;
    var found_cookie = false;
    for (headers) |h| {
        if (std.mem.eql(u8, h.name, "Authorization")) {
            try testing.expect(std.mem.startsWith(u8, h.value, "Bearer "));
            found_auth = true;
        }
        if (std.mem.eql(u8, h.name, "X-Csrf-Token")) {
            try testing.expectEqualStrings("test_ct0", h.value);
            found_csrf = true;
        }
        if (std.mem.eql(u8, h.name, "Cookie")) {
            try testing.expect(std.mem.indexOf(u8, h.value, "auth_token=test_token") != null);
            found_cookie = true;
        }
    }
    try testing.expect(found_auth);
    try testing.expect(found_csrf);
    try testing.expect(found_cookie);
}

test "buildHeaders includes Content-Type for POST" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const cookies = auth_mod.Cookies{
        .auth_token = "t",
        .ct0 = "c",
    };

    const get_headers = try buildHeaders(alloc, cookies, .GET);
    const post_headers = try buildHeaders(alloc, cookies, .POST);

    // POST should have one more header (Content-Type)
    try testing.expectEqual(get_headers.len + 1, post_headers.len);

    var found_content_type = false;
    for (post_headers) |h| {
        if (std.mem.eql(u8, h.name, "Content-Type")) {
            try testing.expectEqualStrings("application/json", h.value);
            found_content_type = true;
        }
    }
    try testing.expect(found_content_type);
}

test "TwitterClient.init uses default rate limits" {
    const cookies = auth_mod.Cookies{
        .auth_token = "tok",
        .ct0 = "csrf",
    };
    const client = TwitterClient.init(testing.allocator, testing.io, cookies, null);
    try testing.expectEqual(@as(u64, 2500), client.request_delay_ms);
    try testing.expectEqual(@as(u32, 3), client.max_retries);
    try testing.expectEqual(@as(u64, 5000), client.retry_base_delay_ms);
    try testing.expectEqual(@as(u32, 200), client.max_count);
}

test "TwitterClient.init respects custom rate limits" {
    const cookies = auth_mod.Cookies{
        .auth_token = "tok",
        .ct0 = "csrf",
    };
    const rl = @import("config.zig").RateLimitConfig{
        .request_delay = 1.0,
        .max_retries = 5,
        .retry_base_delay = 10.0,
        .max_count = 100,
    };
    const client = TwitterClient.init(testing.allocator, testing.io, cookies, rl);
    try testing.expectEqual(@as(u64, 1000), client.request_delay_ms);
    try testing.expectEqual(@as(u32, 5), client.max_retries);
    try testing.expectEqual(@as(u64, 10000), client.retry_base_delay_ms);
    try testing.expectEqual(@as(u32, 100), client.max_count);
}

test "TwitterClient.capCount enforces max" {
    const cookies = auth_mod.Cookies{
        .auth_token = "tok",
        .ct0 = "csrf",
    };
    const client = TwitterClient.init(testing.allocator, testing.io, cookies, null);
    try testing.expectEqual(@as(u32, 50), client.capCount(50));
    try testing.expectEqual(@as(u32, 200), client.capCount(999));
    try testing.expectEqual(@as(u32, 0), client.capCount(0));
}

test "TwitterClient.buildGetUrl produces valid URL" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const cookies = auth_mod.Cookies{
        .auth_token = "tok",
        .ct0 = "csrf",
    };
    const client = TwitterClient.init(alloc, testing.io, cookies, null);

    var variables = json.ObjectMap.empty;
    try variables.put(alloc, "count", .{ .integer = 20 });

    const url = try client.buildGetUrl(.home_timeline, .{ .object = variables }, null);
    try testing.expect(std.mem.startsWith(u8, url, "https://x.com/i/api/graphql/"));
    try testing.expect(std.mem.indexOf(u8, url, "HomeTimeline") != null);
    try testing.expect(std.mem.indexOf(u8, url, "variables=") != null);
    try testing.expect(std.mem.indexOf(u8, url, "features=") != null);
}

test "TwitterClient.buildPostBody includes queryId and features" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const cookies = auth_mod.Cookies{
        .auth_token = "tok",
        .ct0 = "csrf",
    };
    const client = TwitterClient.init(alloc, testing.io, cookies, null);

    var variables = json.ObjectMap.empty;
    try variables.put(alloc, "tweet_id", .{ .string = "12345" });

    const body = try client.buildPostBody(.favorite_tweet, .{ .object = variables }, true);
    // Should contain queryId and variables
    try testing.expect(std.mem.indexOf(u8, body, "queryId") != null);
    try testing.expect(std.mem.indexOf(u8, body, "variables") != null);
    try testing.expect(std.mem.indexOf(u8, body, "features") != null);
    try testing.expect(std.mem.indexOf(u8, body, "12345") != null);
}
