/// CLI entry point for zig-twitter.
///
/// Ported from Python twitter_cli.cli. Provides all read and write
/// commands for the Twitter/X API using cookie-based authentication.
///
/// Usage:
///     zig-twitter <command> [options]
///
/// Read commands:
///     feed [--type for-you|following] [--max N] [--json] [--filter] [--input FILE] [--output FILE]
///     favorites [--max N] [--json] [--filter] [--output FILE]
///     search <query> [--type Top|Latest|Photos|Videos] [--max N] [--json] [--filter]
///     user <screen_name>
///     user-posts <screen_name> [--max N] [--json]
///     likes <screen_name> [--max N] [--json] [--filter]
///     tweet <id_or_url> [--max N] [--json]
///     list <list_id> [--max N] [--json] [--filter]
///     followers <screen_name> [--max N] [--json]
///     following <screen_name> [--max N] [--json]
///
/// Write commands:
///     post <text> [--reply-to ID]
///     delete <tweet_id>
///     like <tweet_id>
///     unlike <tweet_id>
///     rt <tweet_id>
///     unrt <tweet_id>
///     favorite <tweet_id>
///     unfavorite <tweet_id>
///
/// Global options:
///     --help, -h       Show help
///     --version, -V    Show version
const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const auth_mod = @import("auth.zig");
const config_mod = @import("config.zig");
const client_mod = @import("client.zig");
const filter_mod = @import("filter.zig");
const formatter = @import("formatter.zig");
const serialization = @import("serialization.zig");
const models = @import("models.zig");

const version = "0.1.0";

/// Module-level Io instance, set once in main() and used by all command runners.
/// In tests, use std.testing.io instead.
var global_io: Io = undefined;

// ── Argument parsing ──────────────────────────────────────────────────

/// Feed type: algorithmic ("for-you") or chronological ("following").
pub const FeedType = enum {
    for_you,
    following,

    pub fn fromStr(s: []const u8) ?FeedType {
        if (std.mem.eql(u8, s, "for-you")) return .for_you;
        if (std.mem.eql(u8, s, "following")) return .following;
        return null;
    }
};

/// Search product tab.
pub const SearchProduct = enum {
    top,
    latest,
    photos,
    videos,

    pub fn fromStr(s: []const u8) ?SearchProduct {
        // Case-insensitive comparison
        if (s.len == 0) return null;
        if (eqlIgnoreCase(s, "top")) return .top;
        if (eqlIgnoreCase(s, "latest")) return .latest;
        if (eqlIgnoreCase(s, "photos")) return .photos;
        if (eqlIgnoreCase(s, "videos")) return .videos;
        return null;
    }

    pub fn toStr(self: SearchProduct) []const u8 {
        return switch (self) {
            .top => "Top",
            .latest => "Latest",
            .photos => "Photos",
            .videos => "Videos",
        };
    }
};

/// Parsed CLI command.
pub const Command = union(enum) {
    help: void,
    version: void,

    // Read commands
    feed: FeedOptions,
    favorites: TimelineOptions,
    search: SearchOptions,
    user: UserOptions,
    user_posts: UserTimelineOptions,
    likes: UserTimelineOptions,
    tweet: TweetOptions,
    list: ListOptions,
    followers: UserListOptions,
    following: UserListOptions,

    // Write commands
    post: PostOptions,
    delete: TweetIdOptions,
    like: TweetIdOptions,
    unlike: TweetIdOptions,
    rt: TweetIdOptions,
    unrt: TweetIdOptions,
    favorite: TweetIdOptions,
    unfavorite: TweetIdOptions,
};

pub const FeedOptions = struct {
    feed_type: FeedType = .for_you,
    max_count: ?u32 = null,
    as_json: bool = false,
    do_filter: bool = false,
    input_file: ?[]const u8 = null,
    output_file: ?[]const u8 = null,
    cursor: ?[]const u8 = null,
};

pub const TimelineOptions = struct {
    max_count: ?u32 = null,
    as_json: bool = false,
    do_filter: bool = false,
    output_file: ?[]const u8 = null,
    cursor: ?[]const u8 = null,
};

pub const SearchOptions = struct {
    query: []const u8,
    product: SearchProduct = .top,
    max_count: ?u32 = null,
    as_json: bool = false,
    do_filter: bool = false,
    cursor: ?[]const u8 = null,
};

pub const UserTimelineOptions = struct {
    screen_name: []const u8,
    max_count: ?u32 = null,
    as_json: bool = false,
    do_filter: bool = false,
    cursor: ?[]const u8 = null,
};

pub const TweetOptions = struct {
    tweet_id: []const u8,
    max_count: ?u32 = null,
    as_json: bool = false,
    cursor: ?[]const u8 = null,
};

pub const ListOptions = struct {
    list_id: []const u8,
    max_count: ?u32 = null,
    as_json: bool = false,
    do_filter: bool = false,
    cursor: ?[]const u8 = null,
};

pub const UserListOptions = struct {
    screen_name: []const u8,
    max_count: ?u32 = null,
    as_json: bool = false,
    cursor: ?[]const u8 = null,
};

pub const UserOptions = struct {
    screen_name: []const u8,
    as_json: bool = false,
};

pub const TweetIdOptions = struct { tweet_id: []const u8 };

pub const PostOptions = struct {
    text: []const u8,
    reply_to: ?[]const u8 = null,
};

pub const ParseError = error{
    MissingCommand,
    UnknownCommand,
    MissingArgument,
    InvalidOption,
    InvalidValue,
};

/// Parse CLI arguments into a Command. `args` should NOT include the
/// program name (argv[0]).
pub fn parseArgs(args: []const []const u8) ParseError!Command {
    if (args.len == 0) return ParseError.MissingCommand;

    const cmd = args[0];
    const rest = args[1..];

    // Global flags that can appear as first arg
    if (std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h")) {
        return .{ .help = {} };
    }
    if (std.mem.eql(u8, cmd, "--version") or std.mem.eql(u8, cmd, "-V")) {
        return .{ .version = {} };
    }

    // Read commands
    if (std.mem.eql(u8, cmd, "feed")) return parseFeed(rest);
    if (std.mem.eql(u8, cmd, "favorites")) return parseFavorites(rest);
    if (std.mem.eql(u8, cmd, "search")) return parseSearch(rest);
    if (std.mem.eql(u8, cmd, "user")) return parseUser(rest);
    if (std.mem.eql(u8, cmd, "user-posts")) return parseUserPosts(rest);
    if (std.mem.eql(u8, cmd, "likes")) return parseLikes(rest);
    if (std.mem.eql(u8, cmd, "tweet")) return parseTweet(rest);
    if (std.mem.eql(u8, cmd, "list")) return parseList(rest);
    if (std.mem.eql(u8, cmd, "followers")) return parseFollowers(rest);
    if (std.mem.eql(u8, cmd, "following")) return parseFollowing(rest);

    // Write commands
    if (std.mem.eql(u8, cmd, "post")) return parsePost(rest);
    if (std.mem.eql(u8, cmd, "delete")) return parseWriteCmd(rest, "delete");
    if (std.mem.eql(u8, cmd, "like")) return parseWriteCmd(rest, "like");
    if (std.mem.eql(u8, cmd, "unlike")) return parseWriteCmd(rest, "unlike");
    if (std.mem.eql(u8, cmd, "rt")) return parseWriteCmd(rest, "rt");
    if (std.mem.eql(u8, cmd, "unrt")) return parseWriteCmd(rest, "unrt");
    if (std.mem.eql(u8, cmd, "favorite")) return parseWriteCmd(rest, "favorite");
    if (std.mem.eql(u8, cmd, "unfavorite")) return parseWriteCmd(rest, "unfavorite");

    return ParseError.UnknownCommand;
}

// ── Sub-command parsers ───────────────────────────────────────────────

fn parseFeed(args: []const []const u8) ParseError!Command {
    var opts = FeedOptions{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--type") or std.mem.eql(u8, a, "-t")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.feed_type = FeedType.fromStr(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--input") or std.mem.eql(u8, a, "-i")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.input_file = args[i];
        } else if (std.mem.eql(u8, a, "--output") or std.mem.eql(u8, a, "-o")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.output_file = args[i];
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else {
            return ParseError.InvalidOption;
        }
    }
    return .{ .feed = opts };
}

fn parseFavorites(args: []const []const u8) ParseError!Command {
    var opts = TimelineOptions{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--output") or std.mem.eql(u8, a, "-o")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.output_file = args[i];
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else {
            return ParseError.InvalidOption;
        }
    }
    return .{ .favorites = opts };
}

fn parseSearch(args: []const []const u8) ParseError!Command {
    var opts = SearchOptions{ .query = undefined };
    var query_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--type") or std.mem.eql(u8, a, "-t")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.product = SearchProduct.fromStr(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (query_set) return ParseError.InvalidOption;
            opts.query = a;
            query_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!query_set) return ParseError.MissingArgument;
    return .{ .search = opts };
}

fn parseUser(args: []const []const u8) ParseError!Command {
    if (args.len == 0) return ParseError.MissingArgument;
    var opts = UserOptions{ .screen_name = undefined };
    var name_set = false;
    for (args) |a| {
        if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (!std.mem.startsWith(u8, a, "-")) {
            opts.screen_name = a;
            name_set = true;
        }
    }
    if (!name_set) return ParseError.MissingArgument;
    return .{ .user = opts };
}

fn parseUserPosts(args: []const []const u8) ParseError!Command {
    var opts = UserTimelineOptions{ .screen_name = undefined };
    var name_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (name_set) return ParseError.InvalidOption;
            opts.screen_name = a;
            name_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!name_set) return ParseError.MissingArgument;
    return .{ .user_posts = opts };
}

fn parseLikes(args: []const []const u8) ParseError!Command {
    var opts = UserTimelineOptions{ .screen_name = undefined };
    var name_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (name_set) return ParseError.InvalidOption;
            opts.screen_name = a;
            name_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!name_set) return ParseError.MissingArgument;
    return .{ .likes = opts };
}

fn parseTweet(args: []const []const u8) ParseError!Command {
    var opts = TweetOptions{ .tweet_id = undefined };
    var id_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (id_set) return ParseError.InvalidOption;
            opts.tweet_id = a;
            id_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!id_set) return ParseError.MissingArgument;
    return .{ .tweet = opts };
}

fn parseList(args: []const []const u8) ParseError!Command {
    var opts = ListOptions{ .list_id = undefined };
    var id_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--filter")) {
            opts.do_filter = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (id_set) return ParseError.InvalidOption;
            opts.list_id = a;
            id_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!id_set) return ParseError.MissingArgument;
    return .{ .list = opts };
}

fn parseFollowers(args: []const []const u8) ParseError!Command {
    return parseUserList(args, "followers");
}

fn parseFollowing(args: []const []const u8) ParseError!Command {
    return parseUserList(args, "following");
}

fn parseUserList(args: []const []const u8, comptime which: []const u8) ParseError!Command {
    var opts = UserListOptions{ .screen_name = undefined };
    var name_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max") or std.mem.eql(u8, a, "-n")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.max_count = parseU32(args[i]) orelse return ParseError.InvalidValue;
        } else if (std.mem.eql(u8, a, "--json")) {
            opts.as_json = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.cursor = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (name_set) return ParseError.InvalidOption;
            opts.screen_name = a;
            name_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!name_set) return ParseError.MissingArgument;
    if (comptime std.mem.eql(u8, which, "followers")) {
        return .{ .followers = opts };
    } else {
        return .{ .following = opts };
    }
}

fn parsePost(args: []const []const u8) ParseError!Command {
    var opts = PostOptions{ .text = undefined };
    var text_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--reply-to") or std.mem.eql(u8, a, "-r")) {
            i += 1;
            if (i >= args.len) return ParseError.MissingArgument;
            opts.reply_to = args[i];
        } else if (!std.mem.startsWith(u8, a, "-")) {
            if (text_set) return ParseError.InvalidOption;
            opts.text = a;
            text_set = true;
        } else {
            return ParseError.InvalidOption;
        }
    }
    if (!text_set) return ParseError.MissingArgument;
    return .{ .post = opts };
}

fn parseWriteCmd(args: []const []const u8, comptime cmd: []const u8) ParseError!Command {
    if (args.len == 0) return ParseError.MissingArgument;
    // First non-flag arg is tweet_id
    for (args) |a| {
        if (!std.mem.startsWith(u8, a, "-")) {
            if (comptime std.mem.eql(u8, cmd, "delete")) return .{ .delete = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "like")) return .{ .like = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "unlike")) return .{ .unlike = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "rt")) return .{ .rt = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "unrt")) return .{ .unrt = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "favorite")) return .{ .favorite = .{ .tweet_id = a } };
            if (comptime std.mem.eql(u8, cmd, "unfavorite")) return .{ .unfavorite = .{ .tweet_id = a } };
            // Invariant: cmd is always one of the 7 write commands; all are matched above at comptime.
            unreachable;
        }
    }
    return ParseError.MissingArgument;
}

// ── Helpers ───────────────────────────────────────────────────────────

fn parseU32(s: []const u8) ?u32 {
    return std.fmt.parseInt(u32, s, 10) catch null;
}

fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (std.ascii.toLower(ca) != std.ascii.toLower(cb)) return false;
    }
    return true;
}

/// Extract tweet ID from URL or bare ID string.
/// "https://x.com/user/status/123456" -> "123456"
/// "123456" -> "123456"
fn extractTweetId(raw: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, raw, "/");
    if (std.mem.lastIndexOf(u8, trimmed, "/")) |pos| {
        return trimmed[pos + 1 ..];
    }
    return trimmed;
}

/// Resolve fetch count: use --max if provided, otherwise configured default.
fn resolveFetchCount(max_count: ?u32, configured: u32) u32 {
    if (max_count) |m| return m;
    return @max(configured, 1);
}

/// Strip leading '@' from screen name.
fn stripAt(name: []const u8) []const u8 {
    if (name.len > 0 and name[0] == '@') return name[1..];
    return name;
}

// ── Help text ─────────────────────────────────────────────────────────

const help_text =
    \\zig-twitter v{s} — Twitter/X CLI tool
    \\
    \\Usage: zig-twitter <command> [options]
    \\
    \\Read commands:
    \\  feed        Fetch home timeline (For You / Following)
    \\  favorites   Fetch bookmarked tweets
    \\  search      Search tweets by query
    \\  user        View a user's profile
    \\  user-posts  List a user's tweets
    \\  likes       Show tweets liked by a user
    \\  tweet       View a tweet and its replies
    \\  list        Fetch tweets from a Twitter List
    \\  followers   List followers of a user
    \\  following   List accounts a user is following
    \\
    \\Write commands:
    \\  post        Post a new tweet
    \\  delete      Delete a tweet
    \\  like        Like a tweet
    \\  unlike      Unlike a tweet
    \\  rt          Retweet a tweet
    \\  unrt        Undo a retweet
    \\  favorite    Bookmark a tweet
    \\  unfavorite  Remove a bookmark
    \\
    \\Global options:
    \\  --help, -h       Show this help
    \\  --version, -V    Show version
    \\
    \\Common options (vary per command):
    \\  --max, -n N      Max items to fetch
    \\  --json           Output as JSON
    \\  --filter         Enable score-based filtering
    \\  --type, -t TYPE  Sub-type (feed: for-you|following, search: Top|Latest|Photos|Videos)
    \\  --input, -i FILE Load tweets from JSON file (feed only)
    \\  --output, -o FILE Save tweets to JSON file
    \\  --reply-to, -r ID Reply to tweet ID (post only)
    \\
;

// ── Command execution ─────────────────────────────────────────────────

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    global_io = init.io;

    var stderr_buf: [4096]u8 = undefined;
    var stdout_buf: [4096]u8 = undefined;
    var stderr_writer = Io.File.stderr().writer(init.io, &stderr_buf);
    var stdout_writer = Io.File.stdout().writer(init.io, &stdout_buf);
    const stderr = &stderr_writer.interface;
    const stdout = &stdout_writer.interface;

    // Collect args (skip argv[0])
    var arg_iter = std.process.Args.Iterator.init(init.minimal.args);
    _ = arg_iter.skip(); // skip program name

    var arg_list: std.ArrayListUnmanaged([]const u8) = .empty;
    defer arg_list.deinit(gpa);
    while (arg_iter.next()) |a| {
        try arg_list.append(gpa, a);
    }

    const cmd = parseArgs(arg_list.items) catch |err| {
        switch (err) {
            ParseError.MissingCommand => {
                try stdout.print(help_text, .{version});
                try stdout.flush();
                return;
            },
            ParseError.UnknownCommand => {
                try stderr.print("Error: unknown command '{s}'\n\n", .{arg_list.items[0]});
                try stderr.print(help_text, .{version});
                try stderr.flush();
                std.process.exit(1);
            },
            ParseError.MissingArgument => {
                try stderr.writeAll("Error: missing required argument\n");
                try stderr.flush();
                std.process.exit(1);
            },
            ParseError.InvalidOption => {
                try stderr.writeAll("Error: invalid option\n");
                try stderr.flush();
                std.process.exit(1);
            },
            ParseError.InvalidValue => {
                try stderr.writeAll("Error: invalid value for option\n");
                try stderr.flush();
                std.process.exit(1);
            },
        }
    };

    switch (cmd) {
        .help => {
            try stdout.print(help_text, .{version});
            try stdout.flush();
            return;
        },
        .version => {
            try stdout.print("zig-twitter v{s}\n", .{version});
            try stdout.flush();
            return;
        },
        else => {},
    }

    // Use an arena allocator for command execution so that all allocations
    // made by the client (JSON parse results, extracted media/url slices,
    // quoted tweet pointers, etc.) are freed in bulk when the command finishes.
    // This matches the design intent documented in client.zig graphqlGet().
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const alloc = arena.allocator();

    dispatchCommand(cmd, alloc, stderr, stdout) catch |err| {
        const msg = switch (err) {
            error.NetworkError => "Network error: could not connect to Twitter. Check your internet connection.",
            error.RateLimited => "Rate limited by Twitter. Please wait a few minutes and try again.",
            error.HttpError => "HTTP error from Twitter API. The request was rejected.",
            error.InvalidJson => "Unexpected response from Twitter API (invalid JSON).",
            error.NotFound => "Not found. The user, tweet, or resource does not exist.",
            error.ApiError => "Twitter API returned an error. The operation may have failed.",
            else => "An unexpected error occurred.",
        };
        try stderr.print("Error: {s}\n", .{msg});
        try stderr.flush();
        std.process.exit(1);
    };
}

fn dispatchCommand(cmd: Command, gpa: Allocator, stderr: *IoWriter, stdout: *IoWriter) !void {
    switch (cmd) {
        // Invariant: .help and .version are handled in run() before dispatchCommand is called.
        .help, .version => unreachable,
        .feed => |opts| try runFeed(gpa, opts, stderr, stdout),
        .favorites => |opts| try runFavorites(gpa, opts, stderr, stdout),
        .search => |opts| try runSearch(gpa, opts, stderr, stdout),
        .user => |opts| try runUser(gpa, opts, stderr, stdout),
        .user_posts => |opts| try runUserPosts(gpa, opts, stderr, stdout),
        .likes => |opts| try runLikes(gpa, opts, stderr, stdout),
        .tweet => |opts| try runTweetCmd(gpa, opts, stderr, stdout),
        .list => |opts| try runList(gpa, opts, stderr, stdout),
        .followers => |opts| try runFollowers(gpa, opts, stderr, stdout),
        .following => |opts| try runFollowing(gpa, opts, stderr, stdout),
        .post => |opts| try runPost(gpa, opts, stderr, stdout),
        .delete => |opts| try runWriteAction(gpa, "Deleting tweet", opts.tweet_id, "delete", stderr, stdout),
        .like => |opts| try runWriteAction(gpa, "Liking tweet", opts.tweet_id, "like", stderr, stdout),
        .unlike => |opts| try runWriteAction(gpa, "Unliking tweet", opts.tweet_id, "unlike", stderr, stdout),
        .rt => |opts| try runWriteAction(gpa, "Retweeting", opts.tweet_id, "rt", stderr, stdout),
        .unrt => |opts| try runWriteAction(gpa, "Undoing retweet", opts.tweet_id, "unrt", stderr, stdout),
        .favorite => |opts| try runWriteAction(gpa, "Bookmarking tweet", opts.tweet_id, "favorite", stderr, stdout),
        .unfavorite => |opts| try runWriteAction(gpa, "Removing bookmark", opts.tweet_id, "unfavorite", stderr, stdout),
    }
}

// ── Command runners ───────────────────────────────────────────────────

const IoWriter = std.Io.Writer;

fn getClient(gpa: Allocator, stderr: *IoWriter) !client_mod.TwitterClient {
    const cookies = auth_mod.getCookies() catch {
        try stderr.writeAll("Error: Failed to get Twitter cookies. Set TWITTER_AUTH_TOKEN and TWITTER_CT0 environment variables.\n");
        try stderr.flush();
        std.process.exit(1);
    };
    const cfg = config_mod.loadConfig(global_io);
    return client_mod.TwitterClient.init(gpa, global_io, cookies, cfg.rate_limit);
}

fn outputTweetsJson(tweets: []const models.Tweet, next_cursor: ?[]const u8, gpa: Allocator, stdout: *IoWriter) !void {
    const json_str = try serialization.paginatedTweetsToJsonString(tweets, next_cursor, gpa);
    defer gpa.free(json_str);
    try stdout.writeAll(json_str);
    try stdout.writeAll("\n");
    try stdout.flush();
}

fn outputUsersJson(users: []const models.UserProfile, next_cursor: ?[]const u8, gpa: Allocator, stdout: *IoWriter) !void {
    const json_str = try serialization.paginatedUsersToJsonString(users, next_cursor, gpa);
    defer gpa.free(json_str);
    try stdout.writeAll(json_str);
    try stdout.writeAll("\n");
    try stdout.flush();
}

fn outputTweetTable(tweets: []const models.Tweet, gpa: Allocator, title: []const u8, stdout: *IoWriter) !void {
    try stdout.print("\n{s}\n", .{title});
    try stdout.writeAll(("=" ** 60) ++ "\n");
    for (tweets, 0..) |tweet, i| {
        const line = try formatter.formatTweetLine(tweet, i, gpa);
        defer gpa.free(line);
        try stdout.writeAll(line);
        try stdout.writeAll("\n");
    }
    try stdout.print("\nTotal: {d} tweets\n", .{tweets.len});
    try stdout.flush();
}

fn outputUserTable(users: []const models.UserProfile, gpa: Allocator, title: []const u8, stdout: *IoWriter) !void {
    try stdout.print("\n{s}\n", .{title});
    try stdout.writeAll(("=" ** 60) ++ "\n");
    for (users) |u| {
        const profile_str = try formatter.formatUserProfile(u, gpa);
        defer gpa.free(profile_str);
        try stdout.writeAll(profile_str);
        try stdout.writeAll("\n---\n");
    }
    try stdout.print("\nTotal: {d} users\n", .{users.len});
    try stdout.flush();
}

fn saveTweetsToFile(tweets: []const models.Tweet, path: []const u8, gpa: Allocator, stderr: *IoWriter) !void {
    const json_str = try serialization.tweetsToJsonString(tweets, gpa);
    defer gpa.free(json_str);
    Io.Dir.cwd().writeFile(global_io, .{ .sub_path = path, .data = json_str }) catch {
        try stderr.print("Error: could not write to '{s}'\n", .{path});
        try stderr.flush();
        std.process.exit(1);
    };
    try stderr.print("Saved to {s}\n", .{path});
    try stderr.flush();
}

/// Load tweets from a previously-exported JSON file.
/// Returns an owned slice of Tweets. Caller is responsible for the
/// arena allocator that backs string data.
pub fn loadTweetsFromFile(path: []const u8, allocator: Allocator) ![]models.Tweet {
    const io = if (@import("builtin").is_test) std.testing.io else global_io;
    const contents = Io.Dir.cwd().readFileAlloc(io, path, allocator, Io.Limit.limited(10 * 1024 * 1024)) catch {
        return error.FileNotFound;
    };
    return serialization.tweetsFromJsonString(contents, allocator) catch {
        return error.InvalidJson;
    };
}

fn applyFilter(tweets: []const models.Tweet, do_filter: bool, gpa: Allocator, stderr: *IoWriter) ![]models.Tweet {
    if (!do_filter) {
        // Return a copy as mutable slice
        const result = try gpa.alloc(models.Tweet, tweets.len);
        @memcpy(result, tweets);
        return result;
    }
    const cfg = config_mod.loadConfig(global_io);
    const original_count = tweets.len;
    const filtered = try filter_mod.filterTweets(tweets, cfg.filter, gpa);
    const stats = try formatter.formatFilterStats(original_count, filtered.len, gpa);
    defer gpa.free(stats);
    try stderr.writeAll(stats);
    try stderr.writeAll("\n");
    try stderr.flush();
    return filtered;
}

fn runFeed(gpa: Allocator, opts: FeedOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    if (opts.input_file) |path| {
        try stderr.print("Loading tweets from {s}...\n", .{path});
        try stderr.flush();
        const tweets = loadTweetsFromFile(path, gpa) catch |err| {
            switch (err) {
                error.FileNotFound => try stderr.print("Error: could not open '{s}'\n", .{path}),
                error.InvalidJson => try stderr.print("Error: invalid tweet JSON in '{s}'\n", .{path}),
            }
            try stderr.flush();
            std.process.exit(1);
        };

        try stderr.print("Loaded {d} tweets\n", .{tweets.len});
        try stderr.flush();

        const filtered = try applyFilter(tweets, opts.do_filter, gpa, stderr);
        defer gpa.free(filtered);

        if (opts.output_file) |out_path| {
            try saveTweetsToFile(filtered, out_path, gpa, stderr);
        }

        if (opts.as_json) {
            try outputTweetsJson(filtered, null, gpa, stdout);
            return;
        }

        try outputTweetTable(filtered, gpa, "Loaded tweets", stdout);
        return;
    }

    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);
    const label = if (opts.feed_type == .following) "following feed" else "home timeline";

    try stderr.print("Fetching {s} ({d} tweets)...\n", .{ label, count });
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const result = if (opts.feed_type == .following)
        try client.fetchFollowingFeedWithCursor(count, opts.cursor)
    else
        try client.fetchHomeTimelineWithCursor(count, opts.cursor);

    try stderr.print("Fetched {d} tweets\n", .{result.tweets.len});
    try stderr.flush();

    const filtered = try applyFilter(result.tweets, opts.do_filter, gpa, stderr);
    defer gpa.free(filtered);

    if (opts.output_file) |path| {
        try saveTweetsToFile(filtered, path, gpa, stderr);
    }

    if (opts.as_json) {
        try outputTweetsJson(filtered, result.next_cursor, gpa, stdout);
        return;
    }

    const title_prefix = if (opts.feed_type == .following) "Following" else "Twitter";
    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "{s} -- {d} tweets", .{ title_prefix, filtered.len }) catch "tweets";
    try outputTweetTable(filtered, gpa, title, stdout);
}

fn runFavorites(gpa: Allocator, opts: TimelineOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching favorites ({d} tweets)...\n", .{count});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const result = try client.fetchBookmarksWithCursor(count, opts.cursor);
    try stderr.print("Fetched {d} favorites\n", .{result.tweets.len});
    try stderr.flush();

    const filtered = try applyFilter(result.tweets, opts.do_filter, gpa, stderr);
    defer gpa.free(filtered);

    if (opts.output_file) |path| {
        try saveTweetsToFile(filtered, path, gpa, stderr);
    }

    if (opts.as_json) {
        try outputTweetsJson(filtered, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "Favorites -- {d} tweets", .{filtered.len}) catch "favorites";
    try outputTweetTable(filtered, gpa, title, stdout);
}

fn runSearch(gpa: Allocator, opts: SearchOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Searching '{s}' ({s}, {d} tweets)...\n", .{ opts.query, opts.product.toStr(), count });
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const result = try client.fetchSearchWithCursor(opts.query, count, opts.product.toStr(), opts.cursor);
    try stderr.print("Found {d} tweets\n", .{result.tweets.len});
    try stderr.flush();

    const filtered = try applyFilter(result.tweets, opts.do_filter, gpa, stderr);
    defer gpa.free(filtered);

    if (opts.as_json) {
        try outputTweetsJson(filtered, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [256]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "Search '{s}' ({s}) -- {d} tweets", .{ opts.query, opts.product.toStr(), filtered.len }) catch "search results";
    try outputTweetTable(filtered, gpa, title, stdout);
}

fn runUser(gpa: Allocator, opts: UserOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const name = stripAt(opts.screen_name);
    try stderr.print("Fetching user @{s}...\n", .{name});
    try stderr.flush();

    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const profile = try client.fetchUser(name);

    if (opts.as_json) {
        const json_str = try serialization.userProfileToJsonString(profile, gpa);
        defer gpa.free(json_str);
        try stdout.writeAll(json_str);
        try stdout.writeAll("\n");
        try stdout.flush();
        return;
    }

    const profile_str = try formatter.formatUserProfile(profile, gpa);
    defer gpa.free(profile_str);
    try stdout.writeAll("\n");
    try stdout.writeAll(profile_str);
    try stdout.writeAll("\n");
    try stdout.flush();
}

fn runUserPosts(gpa: Allocator, opts: UserTimelineOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const name = stripAt(opts.screen_name);
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching @{s}'s profile...\n", .{name});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const profile = try client.fetchUser(name);
    try stderr.print("Fetching @{s}'s tweets ({d})...\n", .{ name, count });
    try stderr.flush();
    const result = try client.fetchUserTweetsWithCursor(profile.id, count, opts.cursor);
    try stderr.print("Fetched {d} tweets\n", .{result.tweets.len});
    try stderr.flush();

    if (opts.as_json) {
        try outputTweetsJson(result.tweets, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "@{s} tweets -- {d}", .{ name, result.tweets.len }) catch "user tweets";
    try outputTweetTable(result.tweets, gpa, title, stdout);
}

fn runLikes(gpa: Allocator, opts: UserTimelineOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const name = stripAt(opts.screen_name);
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching @{s}'s profile...\n", .{name});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const profile = try client.fetchUser(name);
    try stderr.print("Fetching @{s}'s likes ({d})...\n", .{ name, count });
    try stderr.flush();
    const result = try client.fetchUserLikesWithCursor(profile.id, count, opts.cursor);
    try stderr.print("Fetched {d} likes\n", .{result.tweets.len});
    try stderr.flush();

    const filtered = try applyFilter(result.tweets, opts.do_filter, gpa, stderr);
    defer gpa.free(filtered);

    if (opts.as_json) {
        try outputTweetsJson(filtered, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "@{s} likes -- {d}", .{ name, filtered.len }) catch "likes";
    try outputTweetTable(filtered, gpa, title, stdout);
}

fn runTweetCmd(gpa: Allocator, opts: TweetOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const tweet_id = extractTweetId(opts.tweet_id);
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching tweet {s}...\n", .{tweet_id});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const tweets = try client.fetchTweetDetail(tweet_id, count);
    try stderr.print("Fetched {d} tweets\n", .{tweets.len});
    try stderr.flush();

    if (opts.as_json) {
        try outputTweetsJson(tweets, null, gpa, stdout);
        return;
    }

    if (tweets.len > 0) {
        const detail = try formatter.formatTweetDetail(tweets[0], gpa);
        defer gpa.free(detail);
        try stdout.writeAll("\n");
        try stdout.writeAll(detail);
        try stdout.writeAll("\n");

        if (tweets.len > 1) {
            var title_buf: [128]u8 = undefined;
            const title = std.fmt.bufPrint(&title_buf, "Replies -- {d}", .{tweets.len - 1}) catch "replies";
            try outputTweetTable(tweets[1..], gpa, title, stdout);
        }
    }
    try stdout.flush();
}

fn runList(gpa: Allocator, opts: ListOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching list {s} ({d} tweets)...\n", .{ opts.list_id, count });
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const result = try client.fetchListTimelineWithCursor(opts.list_id, count, opts.cursor);
    try stderr.print("Fetched {d} tweets\n", .{result.tweets.len});
    try stderr.flush();

    const filtered = try applyFilter(result.tweets, opts.do_filter, gpa, stderr);
    defer gpa.free(filtered);

    if (opts.as_json) {
        try outputTweetsJson(filtered, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "List {s} -- {d} tweets", .{ opts.list_id, filtered.len }) catch "list";
    try outputTweetTable(filtered, gpa, title, stdout);
}

fn runFollowers(gpa: Allocator, opts: UserListOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const name = stripAt(opts.screen_name);
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching @{s}'s profile...\n", .{name});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const profile = try client.fetchUser(name);
    try stderr.print("Fetching followers ({d})...\n", .{count});
    try stderr.flush();
    const result = try client.fetchFollowersWithCursor(profile.id, count, opts.cursor);
    try stderr.print("Fetched {d} followers\n", .{result.users.len});
    try stderr.flush();

    if (opts.as_json) {
        try outputUsersJson(result.users, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "@{s} followers -- {d}", .{ name, result.users.len }) catch "followers";
    try outputUserTable(result.users, gpa, title, stdout);
}

fn runFollowing(gpa: Allocator, opts: UserListOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    const name = stripAt(opts.screen_name);
    const cfg = config_mod.loadConfig(global_io);
    const count = resolveFetchCount(opts.max_count, cfg.fetch.count);

    try stderr.print("Fetching @{s}'s profile...\n", .{name});
    try stderr.flush();
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const profile = try client.fetchUser(name);
    try stderr.print("Fetching following ({d})...\n", .{count});
    try stderr.flush();
    const result = try client.fetchFollowingWithCursor(profile.id, count, opts.cursor);
    try stderr.print("Fetched {d} following\n", .{result.users.len});
    try stderr.flush();

    if (opts.as_json) {
        try outputUsersJson(result.users, result.next_cursor, gpa, stdout);
        return;
    }

    var title_buf: [128]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "@{s} following -- {d}", .{ name, result.users.len }) catch "following";
    try outputUserTable(result.users, gpa, title, stdout);
}

fn runPost(gpa: Allocator, opts: PostOptions, stderr: *IoWriter, stdout: *IoWriter) !void {
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    const action = if (opts.reply_to != null) "Replying" else "Posting tweet";
    try stderr.print("{s}...\n", .{action});
    try stderr.flush();

    const tweet_id = try client.createTweet(opts.text, opts.reply_to);
    try stdout.print("Tweet posted: https://x.com/i/status/{s}\n", .{tweet_id});
    try stdout.flush();
}

fn runWriteAction(gpa: Allocator, action: []const u8, tweet_id: []const u8, comptime which: []const u8, stderr: *IoWriter, stdout: *IoWriter) !void {
    _ = stdout;
    var client = try getClient(gpa, stderr);
    defer client.deinit();

    try stderr.print("{s} {s}...\n", .{ action, tweet_id });
    try stderr.flush();

    if (comptime std.mem.eql(u8, which, "delete")) {
        try client.deleteTweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "like")) {
        try client.likeTweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "unlike")) {
        try client.unlikeTweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "rt")) {
        try client.retweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "unrt")) {
        try client.unretweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "favorite")) {
        try client.bookmarkTweet(tweet_id);
    } else if (comptime std.mem.eql(u8, which, "unfavorite")) {
        try client.unbookmarkTweet(tweet_id);
    }

    try stderr.writeAll("Done.\n");
    try stderr.flush();
}

// ── Tests ─────────────────────────────────────────────────────────────

const testing = std.testing;

test "parseArgs: no args returns MissingCommand" {
    const args: []const []const u8 = &.{};
    try testing.expectError(ParseError.MissingCommand, parseArgs(args));
}

test "parseArgs: --help returns help" {
    const cmd = try parseArgs(&.{"--help"});
    try testing.expect(cmd == .help);
}

test "parseArgs: -h returns help" {
    const cmd = try parseArgs(&.{"-h"});
    try testing.expect(cmd == .help);
}

test "parseArgs: --version returns version" {
    const cmd = try parseArgs(&.{"--version"});
    try testing.expect(cmd == .version);
}

test "parseArgs: -V returns version" {
    const cmd = try parseArgs(&.{"-V"});
    try testing.expect(cmd == .version);
}

test "parseArgs: unknown command returns error" {
    try testing.expectError(ParseError.UnknownCommand, parseArgs(&.{"foobar"}));
}

test "parseArgs: feed with defaults" {
    const cmd = try parseArgs(&.{"feed"});
    const opts = cmd.feed;
    try testing.expectEqual(FeedType.for_you, opts.feed_type);
    try testing.expectEqual(@as(?u32, null), opts.max_count);
    try testing.expect(!opts.as_json);
    try testing.expect(!opts.do_filter);
    try testing.expectEqual(@as(?[]const u8, null), opts.input_file);
    try testing.expectEqual(@as(?[]const u8, null), opts.output_file);
}

test "parseArgs: feed with all options" {
    const cmd = try parseArgs(&.{ "feed", "--type", "following", "--max", "100", "--json", "--filter", "--input", "in.json", "--output", "out.json" });
    const opts = cmd.feed;
    try testing.expectEqual(FeedType.following, opts.feed_type);
    try testing.expectEqual(@as(?u32, 100), opts.max_count);
    try testing.expect(opts.as_json);
    try testing.expect(opts.do_filter);
    try testing.expectEqualStrings("in.json", opts.input_file.?);
    try testing.expectEqualStrings("out.json", opts.output_file.?);
}

test "parseArgs: feed with short options" {
    const cmd = try parseArgs(&.{ "feed", "-t", "following", "-n", "50", "-i", "tweets.json", "-o", "out.json" });
    const opts = cmd.feed;
    try testing.expectEqual(FeedType.following, opts.feed_type);
    try testing.expectEqual(@as(?u32, 50), opts.max_count);
    try testing.expectEqualStrings("tweets.json", opts.input_file.?);
    try testing.expectEqualStrings("out.json", opts.output_file.?);
}

test "parseArgs: feed with invalid type" {
    try testing.expectError(ParseError.InvalidValue, parseArgs(&.{ "feed", "--type", "invalid" }));
}

test "parseArgs: favorites with defaults" {
    const cmd = try parseArgs(&.{"favorites"});
    const opts = cmd.favorites;
    try testing.expectEqual(@as(?u32, null), opts.max_count);
    try testing.expect(!opts.as_json);
    try testing.expect(!opts.do_filter);
}

test "parseArgs: favorites with options" {
    const cmd = try parseArgs(&.{ "favorites", "--max", "20", "--json", "--filter", "--output", "fav.json" });
    const opts = cmd.favorites;
    try testing.expectEqual(@as(?u32, 20), opts.max_count);
    try testing.expect(opts.as_json);
    try testing.expect(opts.do_filter);
    try testing.expectEqualStrings("fav.json", opts.output_file.?);
}

test "parseArgs: search requires query" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"search"}));
}

test "parseArgs: search with query" {
    const cmd = try parseArgs(&.{ "search", "zig lang" });
    const opts = cmd.search;
    try testing.expectEqualStrings("zig lang", opts.query);
    try testing.expectEqual(SearchProduct.top, opts.product);
}

test "parseArgs: search with all options" {
    const cmd = try parseArgs(&.{ "search", "rust vs zig", "--type", "Latest", "--max", "50", "--json", "--filter" });
    const opts = cmd.search;
    try testing.expectEqualStrings("rust vs zig", opts.query);
    try testing.expectEqual(SearchProduct.latest, opts.product);
    try testing.expectEqual(@as(?u32, 50), opts.max_count);
    try testing.expect(opts.as_json);
    try testing.expect(opts.do_filter);
}

test "parseArgs: user requires screen_name" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"user"}));
}

test "parseArgs: user with screen_name" {
    const cmd = try parseArgs(&.{ "user", "elonmusk" });
    try testing.expectEqualStrings("elonmusk", cmd.user.screen_name);
    try testing.expect(!cmd.user.as_json);
}

test "parseArgs: user with --json flag" {
    const cmd = try parseArgs(&.{ "user", "elonmusk", "--json" });
    try testing.expectEqualStrings("elonmusk", cmd.user.screen_name);
    try testing.expect(cmd.user.as_json);
}

test "parseArgs: user --json before screen_name" {
    const cmd = try parseArgs(&.{ "user", "--json", "elonmusk" });
    try testing.expectEqualStrings("elonmusk", cmd.user.screen_name);
    try testing.expect(cmd.user.as_json);
}

test "parseArgs: user-posts with options" {
    const cmd = try parseArgs(&.{ "user-posts", "elonmusk", "--max", "10", "--json" });
    const opts = cmd.user_posts;
    try testing.expectEqualStrings("elonmusk", opts.screen_name);
    try testing.expectEqual(@as(?u32, 10), opts.max_count);
    try testing.expect(opts.as_json);
}

test "parseArgs: likes requires screen_name" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"likes"}));
}

test "parseArgs: likes with options" {
    const cmd = try parseArgs(&.{ "likes", "jack", "--max", "30", "--filter" });
    const opts = cmd.likes;
    try testing.expectEqualStrings("jack", opts.screen_name);
    try testing.expectEqual(@as(?u32, 30), opts.max_count);
    try testing.expect(opts.do_filter);
}

test "parseArgs: tweet requires id" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"tweet"}));
}

test "parseArgs: tweet with id" {
    const cmd = try parseArgs(&.{ "tweet", "123456789" });
    try testing.expectEqualStrings("123456789", cmd.tweet.tweet_id);
}

test "parseArgs: tweet with options" {
    const cmd = try parseArgs(&.{ "tweet", "123456789", "--max", "50", "--json" });
    const opts = cmd.tweet;
    try testing.expectEqualStrings("123456789", opts.tweet_id);
    try testing.expectEqual(@as(?u32, 50), opts.max_count);
    try testing.expect(opts.as_json);
}

test "parseArgs: list requires id" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"list"}));
}

test "parseArgs: list with options" {
    const cmd = try parseArgs(&.{ "list", "12345", "--max", "40", "--json", "--filter" });
    const opts = cmd.list;
    try testing.expectEqualStrings("12345", opts.list_id);
    try testing.expectEqual(@as(?u32, 40), opts.max_count);
    try testing.expect(opts.as_json);
    try testing.expect(opts.do_filter);
}

test "parseArgs: followers requires screen_name" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"followers"}));
}

test "parseArgs: followers with options" {
    const cmd = try parseArgs(&.{ "followers", "ziglangio", "--max", "100", "--json" });
    const opts = cmd.followers;
    try testing.expectEqualStrings("ziglangio", opts.screen_name);
    try testing.expectEqual(@as(?u32, 100), opts.max_count);
    try testing.expect(opts.as_json);
}

test "parseArgs: following with options" {
    const cmd = try parseArgs(&.{ "following", "ziglangio", "--max", "50" });
    const opts = cmd.following;
    try testing.expectEqualStrings("ziglangio", opts.screen_name);
    try testing.expectEqual(@as(?u32, 50), opts.max_count);
    try testing.expect(!opts.as_json);
}

test "parseArgs: post requires text" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"post"}));
}

test "parseArgs: post with text" {
    const cmd = try parseArgs(&.{ "post", "Hello world!" });
    const opts = cmd.post;
    try testing.expectEqualStrings("Hello world!", opts.text);
    try testing.expectEqual(@as(?[]const u8, null), opts.reply_to);
}

test "parseArgs: post with reply-to" {
    const cmd = try parseArgs(&.{ "post", "nice tweet!", "--reply-to", "123456" });
    const opts = cmd.post;
    try testing.expectEqualStrings("nice tweet!", opts.text);
    try testing.expectEqualStrings("123456", opts.reply_to.?);
}

test "parseArgs: post with short reply-to" {
    const cmd = try parseArgs(&.{ "post", "reply text", "-r", "789" });
    try testing.expectEqualStrings("reply text", cmd.post.text);
    try testing.expectEqualStrings("789", cmd.post.reply_to.?);
}

test "parseArgs: delete requires tweet_id" {
    try testing.expectError(ParseError.MissingArgument, parseArgs(&.{"delete"}));
}

test "parseArgs: delete with id" {
    const cmd = try parseArgs(&.{ "delete", "111222333" });
    try testing.expectEqualStrings("111222333", cmd.delete.tweet_id);
}

test "parseArgs: like with id" {
    const cmd = try parseArgs(&.{ "like", "444555" });
    try testing.expectEqualStrings("444555", cmd.like.tweet_id);
}

test "parseArgs: unlike with id" {
    const cmd = try parseArgs(&.{ "unlike", "444555" });
    try testing.expectEqualStrings("444555", cmd.unlike.tweet_id);
}

test "parseArgs: rt with id" {
    const cmd = try parseArgs(&.{ "rt", "666777" });
    try testing.expectEqualStrings("666777", cmd.rt.tweet_id);
}

test "parseArgs: unrt with id" {
    const cmd = try parseArgs(&.{ "unrt", "666777" });
    try testing.expectEqualStrings("666777", cmd.unrt.tweet_id);
}

test "parseArgs: favorite with id" {
    const cmd = try parseArgs(&.{ "favorite", "888999" });
    try testing.expectEqualStrings("888999", cmd.favorite.tweet_id);
}

test "parseArgs: unfavorite with id" {
    const cmd = try parseArgs(&.{ "unfavorite", "888999" });
    try testing.expectEqualStrings("888999", cmd.unfavorite.tweet_id);
}

test "extractTweetId: bare id" {
    try testing.expectEqualStrings("123456", extractTweetId("123456"));
}

test "extractTweetId: URL" {
    try testing.expectEqualStrings("123456", extractTweetId("https://x.com/user/status/123456"));
}

test "extractTweetId: URL with trailing slash" {
    try testing.expectEqualStrings("123456", extractTweetId("https://x.com/user/status/123456/"));
}

test "stripAt: with @" {
    try testing.expectEqualStrings("elonmusk", stripAt("@elonmusk"));
}

test "stripAt: without @" {
    try testing.expectEqualStrings("elonmusk", stripAt("elonmusk"));
}

test "resolveFetchCount: max provided" {
    try testing.expectEqual(@as(u32, 100), resolveFetchCount(100, 50));
}

test "resolveFetchCount: no max uses configured" {
    try testing.expectEqual(@as(u32, 50), resolveFetchCount(null, 50));
}

test "resolveFetchCount: configured zero becomes 1" {
    try testing.expectEqual(@as(u32, 1), resolveFetchCount(null, 0));
}

test "FeedType.fromStr" {
    try testing.expectEqual(FeedType.for_you, FeedType.fromStr("for-you").?);
    try testing.expectEqual(FeedType.following, FeedType.fromStr("following").?);
    try testing.expectEqual(@as(?FeedType, null), FeedType.fromStr("invalid"));
}

test "SearchProduct.fromStr case insensitive" {
    try testing.expectEqual(SearchProduct.top, SearchProduct.fromStr("Top").?);
    try testing.expectEqual(SearchProduct.top, SearchProduct.fromStr("top").?);
    try testing.expectEqual(SearchProduct.latest, SearchProduct.fromStr("Latest").?);
    try testing.expectEqual(SearchProduct.photos, SearchProduct.fromStr("PHOTOS").?);
    try testing.expectEqual(SearchProduct.videos, SearchProduct.fromStr("Videos").?);
    try testing.expectEqual(@as(?SearchProduct, null), SearchProduct.fromStr("invalid"));
}

test "SearchProduct.toStr" {
    try testing.expectEqualStrings("Top", SearchProduct.top.toStr());
    try testing.expectEqualStrings("Latest", SearchProduct.latest.toStr());
    try testing.expectEqualStrings("Photos", SearchProduct.photos.toStr());
    try testing.expectEqualStrings("Videos", SearchProduct.videos.toStr());
}

test "eqlIgnoreCase" {
    try testing.expect(eqlIgnoreCase("Top", "top"));
    try testing.expect(eqlIgnoreCase("LATEST", "latest"));
    try testing.expect(!eqlIgnoreCase("Top", "tops"));
    try testing.expect(!eqlIgnoreCase("a", "b"));
}

test "loadTweetsFromFile round-trip" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Create a temp JSON file with tweets
    const tweets = [_]models.Tweet{
        .{
            .id = "t1",
            .text = "hello from file",
            .author = .{ .id = "a1", .name = "Tester", .screen_name = "tester" },
            .metrics = .{ .likes = 99 },
            .created_at = "2025-01-01",
        },
    };
    const json_str = try serialization.tweetsToJsonString(&tweets, alloc);
    const tmp_path = ".zig-cache/test_tweets.json";
    {
        try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = tmp_path, .data = json_str });
    }
    defer Io.Dir.cwd().deleteFile(testing.io, tmp_path) catch {};

    const loaded = try loadTweetsFromFile(tmp_path, alloc);
    try testing.expectEqual(@as(usize, 1), loaded.len);
    try testing.expectEqualStrings("t1", loaded[0].id);
    try testing.expectEqualStrings("hello from file", loaded[0].text);
    try testing.expectEqual(@as(u64, 99), loaded[0].metrics.likes);
}

test "loadTweetsFromFile returns error for missing file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const result = loadTweetsFromFile("nonexistent_file_12345.json", arena.allocator());
    try testing.expectError(error.FileNotFound, result);
}

test "loadTweetsFromFile returns error for invalid JSON" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const tmp_path = ".zig-cache/test_bad_tweets.json";
    {
        try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = tmp_path, .data = "not valid json at all" });
    }
    defer Io.Dir.cwd().deleteFile(testing.io, tmp_path) catch {};

    const result = loadTweetsFromFile(tmp_path, alloc);
    try testing.expectError(error.InvalidJson, result);
}

test "parseFeed accepts --cursor flag" {
    const cmd = try parseFeed(&.{ "--json", "--cursor", "abc123cursor" });
    switch (cmd) {
        .feed => |opts| {
            try testing.expect(opts.as_json);
            try testing.expectEqualStrings("abc123cursor", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseFeed cursor defaults to null" {
    const cmd = try parseFeed(&.{"--json"});
    switch (cmd) {
        .feed => |opts| {
            try testing.expect(opts.cursor == null);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseFavorites accepts --cursor flag" {
    const cmd = try parseFavorites(&.{ "--json", "--cursor", "fav_cursor" });
    switch (cmd) {
        .favorites => |opts| {
            try testing.expect(opts.as_json);
            try testing.expectEqualStrings("fav_cursor", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseSearch accepts --cursor flag" {
    const cmd = try parseSearch(&.{ "zig lang", "--json", "--cursor", "search_cur" });
    switch (cmd) {
        .search => |opts| {
            try testing.expectEqualStrings("zig lang", opts.query);
            try testing.expectEqualStrings("search_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseUserPosts accepts --cursor flag" {
    const cmd = try parseUserPosts(&.{ "elonmusk", "--cursor", "up_cur" });
    switch (cmd) {
        .user_posts => |opts| {
            try testing.expectEqualStrings("elonmusk", opts.screen_name);
            try testing.expectEqualStrings("up_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseLikes accepts --cursor flag" {
    const cmd = try parseLikes(&.{ "elonmusk", "--cursor", "likes_cur" });
    switch (cmd) {
        .likes => |opts| {
            try testing.expectEqualStrings("likes_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseTweet accepts --cursor flag" {
    const cmd = try parseTweet(&.{ "1234567890", "--cursor", "tweet_cur" });
    switch (cmd) {
        .tweet => |opts| {
            try testing.expectEqualStrings("1234567890", opts.tweet_id);
            try testing.expectEqualStrings("tweet_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseList accepts --cursor flag" {
    const cmd = try parseList(&.{ "list123", "--cursor", "list_cur" });
    switch (cmd) {
        .list => |opts| {
            try testing.expectEqualStrings("list123", opts.list_id);
            try testing.expectEqualStrings("list_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseFollowers accepts --cursor flag" {
    const cmd = try parseFollowers(&.{ "someuser", "--json", "--cursor", "fol_cur" });
    switch (cmd) {
        .followers => |opts| {
            try testing.expectEqualStrings("someuser", opts.screen_name);
            try testing.expectEqualStrings("fol_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseFollowing accepts --cursor flag" {
    const cmd = try parseFollowing(&.{ "someuser", "--cursor", "fing_cur" });
    switch (cmd) {
        .following => |opts| {
            try testing.expectEqualStrings("fing_cur", opts.cursor.?);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parseFeed --cursor requires value" {
    const result = parseFeed(&.{"--cursor"});
    try testing.expectError(ParseError.MissingArgument, result);
}
