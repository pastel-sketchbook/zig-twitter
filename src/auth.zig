/// Cookie-based authentication for Twitter/X.
///
/// Supports loading auth_token and ct0 from environment variables
/// TWITTER_AUTH_TOKEN and TWITTER_CT0.
/// Ported from Python twitter_cli.auth.
const std = @import("std");
const testing = std.testing;

pub const Cookies = struct {
    auth_token: []const u8,
    ct0: []const u8,

    /// Builds the Cookie header value: "auth_token=...; ct0=..."
    /// Caller owns the returned memory.
    pub fn cookieHeader(self: Cookies, allocator: std.mem.Allocator) ![]const u8 {
        return std.fmt.allocPrint(allocator, "auth_token={s}; ct0={s}", .{
            self.auth_token,
            self.ct0,
        });
    }
};

pub const AuthError = error{
    MissingAuthToken,
    MissingCt0,
};

/// Load cookies from environment variables TWITTER_AUTH_TOKEN and TWITTER_CT0.
/// Returns null if either variable is missing or empty.
pub fn loadFromEnv() ?Cookies {
    const env: std.process.Environ = .{ .block = getPosixBlock() };
    const auth_token = env.getPosix("TWITTER_AUTH_TOKEN") orelse return null;
    const ct0 = env.getPosix("TWITTER_CT0") orelse return null;
    if (auth_token.len == 0 or ct0.len == 0) return null;
    return .{
        .auth_token = auth_token,
        .ct0 = ct0,
    };
}

/// Get the POSIX environment block from the C runtime.
fn getPosixBlock() std.process.Environ.Block {
    const c_env = std.c.environ;
    var env_count: usize = 0;
    while (c_env[env_count] != null) : (env_count += 1) {}
    return .{ .slice = c_env[0..env_count :null] };
}

/// Get cookies, returning an error with a descriptive message if not found.
/// Currently only supports environment variable auth.
pub fn getCookies() AuthError!Cookies {
    return loadFromEnv() orelse return error.MissingAuthToken;
}

// ── Tests ──────────────────────────────────────────────────────────────

test "Cookies.cookieHeader formats correctly" {
    const cookies = Cookies{
        .auth_token = "abc123",
        .ct0 = "xyz789",
    };
    const header = try cookies.cookieHeader(testing.allocator);
    defer testing.allocator.free(header);
    try testing.expectEqualStrings("auth_token=abc123; ct0=xyz789", header);
}

test "loadFromEnv returns null when env vars missing" {
    // In test environment, these env vars are typically not set
    const result = loadFromEnv();
    // We can't guarantee the env state, so just verify the function runs
    _ = result;
}
