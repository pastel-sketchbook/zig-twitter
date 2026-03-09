/// Shared constants for zig-twitter.
///
/// API URLs, bearer token, default headers, GraphQL query IDs, and feature flags,
/// ported from Python twitter_cli.constants and client.py.
const std = @import("std");
const testing = std.testing;

pub const bearer_token =
    "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs" ++
    "%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA";

pub const user_agent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " ++
    "AppleWebKit/537.36 (KHTML, like Gecko) " ++
    "Chrome/133.0.0.0 Safari/537.36";

pub const sec_ch_ua = "\"Chromium\";v=\"133\", \"Not(A:Brand\";v=\"99\", \"Google Chrome\";v=\"133\"";
pub const sec_ch_ua_mobile = "?0";
pub const sec_ch_ua_platform = "\"macOS\"";

pub const graphql_base_url = "https://x.com/i/api/graphql";

pub const twitter_openapi_url =
    "https://raw.githubusercontent.com/fa0311/twitter-openapi/" ++
    "main/src/config/placeholder.json";

/// GraphQL operation names used by the Twitter/X API.
pub const Operation = enum {
    // Read operations
    home_timeline,
    home_latest_timeline,
    bookmarks,
    user_by_screen_name,
    user_tweets,
    search_timeline,
    likes,
    tweet_detail,
    list_latest_tweets_timeline,
    followers,
    following,
    // Write operations
    create_tweet,
    delete_tweet,
    favorite_tweet,
    unfavorite_tweet,
    create_retweet,
    delete_retweet,
    create_bookmark,
    delete_bookmark,

    /// Returns the API operation name string (e.g. "HomeTimeline").
    pub fn name(self: Operation) []const u8 {
        return switch (self) {
            .home_timeline => "HomeTimeline",
            .home_latest_timeline => "HomeLatestTimeline",
            .bookmarks => "Bookmarks",
            .user_by_screen_name => "UserByScreenName",
            .user_tweets => "UserTweets",
            .search_timeline => "SearchTimeline",
            .likes => "Likes",
            .tweet_detail => "TweetDetail",
            .list_latest_tweets_timeline => "ListLatestTweetsTimeline",
            .followers => "Followers",
            .following => "Following",
            .create_tweet => "CreateTweet",
            .delete_tweet => "DeleteTweet",
            .favorite_tweet => "FavoriteTweet",
            .unfavorite_tweet => "UnfavoriteTweet",
            .create_retweet => "CreateRetweet",
            .delete_retweet => "DeleteRetweet",
            .create_bookmark => "CreateBookmark",
            .delete_bookmark => "DeleteBookmark",
        };
    }

    /// Returns the fallback query ID for this operation.
    pub fn fallbackQueryId(self: Operation) []const u8 {
        return switch (self) {
            .home_timeline => "c-CzHF1LboFilMpsx4ZCrQ",
            .home_latest_timeline => "BKB7oi212Fi7kQtCBGE4zA",
            .bookmarks => "VFdMm9iVZxlU6hD86gfW_A",
            .user_by_screen_name => "1VOOyvKkiI3FMmkeDNxM9A",
            .user_tweets => "E3opETHurmVJflFsUBVuUQ",
            .search_timeline => "nWemVnGJ6A5eQAR5-oQeAg",
            .likes => "lIDpu_NWL7_VhimGGt0o6A",
            .tweet_detail => "xd_EMdYvB9hfZsZ6Idri0w",
            .list_latest_tweets_timeline => "RlZzktZY_9wJynoepm8ZsA",
            .followers => "IOh4aS6UdGWGJUYTqliQ7Q",
            .following => "zx6e-TLzRkeDO_a7p4b3JQ",
            .create_tweet => "IID9x6WsdMnTlXnzXGq8ng",
            .delete_tweet => "VaenaVgh5q5ih7kvyVjgtg",
            .favorite_tweet => "lI07N6Otwv1PhnEgXILM7A",
            .unfavorite_tweet => "ZYKSe-w7KEslx3JhSIk5LA",
            .create_retweet => "ojPdsZsimiJrUGLR1sjUtA",
            .delete_retweet => "iQtK4dl5hBmXewYZuEOKVw",
            .create_bookmark => "aoDbu3RHznuiSkQ9aNM67Q",
            .delete_bookmark => "Wlmlj2-xzyS1GN3a6cj-mQ",
        };
    }

    /// Builds the full GraphQL endpoint URL for this operation.
    /// Caller owns the returned memory.
    pub fn graphqlUrl(self: Operation, allocator: std.mem.Allocator) ![]const u8 {
        return std.fmt.allocPrint(allocator, "{s}/{s}/{s}", .{
            graphql_base_url,
            self.fallbackQueryId(),
            self.name(),
        });
    }
};

/// Default GraphQL feature flags sent with timeline requests.
/// Zig doesn't have dict literals, so we represent these as a compile-time
/// list of key-value pairs that can be serialized to JSON at runtime.
pub const FeatureFlag = struct {
    key: []const u8,
    value: bool,
};

pub const default_features: []const FeatureFlag = &.{
    .{ .key = "rweb_video_screen_enabled", .value = false },
    .{ .key = "profile_label_improvements_pcf_label_in_post_enabled", .value = true },
    .{ .key = "responsive_web_profile_redirect_enabled", .value = false },
    .{ .key = "rweb_tipjar_consumption_enabled", .value = false },
    .{ .key = "verified_phone_label_enabled", .value = false },
    .{ .key = "creator_subscriptions_tweet_preview_api_enabled", .value = true },
    .{ .key = "responsive_web_graphql_timeline_navigation_enabled", .value = true },
    .{ .key = "responsive_web_graphql_skip_user_profile_image_extensions_enabled", .value = false },
    .{ .key = "premium_content_api_read_enabled", .value = false },
    .{ .key = "communities_web_enable_tweet_community_results_fetch", .value = true },
    .{ .key = "c9s_tweet_anatomy_moderator_badge_enabled", .value = true },
    .{ .key = "responsive_web_grok_analyze_button_fetch_trends_enabled", .value = false },
    .{ .key = "responsive_web_grok_analyze_post_followups_enabled", .value = true },
    .{ .key = "responsive_web_jetfuel_frame", .value = true },
    .{ .key = "responsive_web_grok_share_attachment_enabled", .value = true },
    .{ .key = "responsive_web_grok_annotations_enabled", .value = true },
    .{ .key = "articles_preview_enabled", .value = true },
    .{ .key = "responsive_web_edit_tweet_api_enabled", .value = true },
    .{ .key = "graphql_is_translatable_rweb_tweet_is_translatable_enabled", .value = true },
    .{ .key = "view_counts_everywhere_api_enabled", .value = true },
    .{ .key = "longform_notetweets_consumption_enabled", .value = true },
    .{ .key = "responsive_web_twitter_article_tweet_consumption_enabled", .value = true },
    .{ .key = "tweet_awards_web_tipping_enabled", .value = false },
    .{ .key = "content_disclosure_indicator_enabled", .value = true },
    .{ .key = "content_disclosure_ai_generated_indicator_enabled", .value = true },
    .{ .key = "responsive_web_grok_show_grok_translated_post", .value = true },
    .{ .key = "responsive_web_grok_analysis_button_from_backend", .value = true },
    .{ .key = "post_ctas_fetch_enabled", .value = true },
    .{ .key = "freedom_of_speech_not_reach_fetch_enabled", .value = true },
    .{ .key = "standardized_nudges_misinfo", .value = true },
    .{ .key = "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled", .value = true },
    .{ .key = "longform_notetweets_rich_text_read_enabled", .value = true },
    .{ .key = "longform_notetweets_inline_media_enabled", .value = false },
    .{ .key = "responsive_web_grok_image_annotation_enabled", .value = true },
    .{ .key = "responsive_web_grok_imagine_annotation_enabled", .value = true },
    .{ .key = "responsive_web_grok_community_note_auto_translation_is_enabled", .value = false },
    .{ .key = "responsive_web_enhance_cards_enabled", .value = false },
};

// ── Tests ──────────────────────────────────────────────────────────────

test "bearer_token is non-empty" {
    try testing.expect(bearer_token.len > 0);
}

test "user_agent contains Chrome" {
    try testing.expect(std.mem.indexOf(u8, user_agent, "Chrome") != null);
}

test "Operation.name returns correct API name" {
    try testing.expectEqualStrings("HomeTimeline", Operation.home_timeline.name());
    try testing.expectEqualStrings("Bookmarks", Operation.bookmarks.name());
    try testing.expectEqualStrings("CreateTweet", Operation.create_tweet.name());
    try testing.expectEqualStrings("DeleteBookmark", Operation.delete_bookmark.name());
}

test "Operation.fallbackQueryId returns non-empty IDs" {
    const fields = std.meta.fields(Operation);
    inline for (fields) |f| {
        const op: Operation = @enumFromInt(f.value);
        try testing.expect(op.fallbackQueryId().len > 0);
    }
}

test "Operation.graphqlUrl builds correct URL" {
    const url = try Operation.home_timeline.graphqlUrl(testing.allocator);
    defer testing.allocator.free(url);
    try testing.expectEqualStrings(
        "https://x.com/i/api/graphql/c-CzHF1LboFilMpsx4ZCrQ/HomeTimeline",
        url,
    );
}

test "default_features has expected count" {
    try testing.expectEqual(@as(usize, 37), default_features.len);
}

test "default_features first entry is rweb_video_screen_enabled" {
    try testing.expectEqualStrings("rweb_video_screen_enabled", default_features[0].key);
    try testing.expect(!default_features[0].value);
}
