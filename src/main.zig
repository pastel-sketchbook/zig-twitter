const std = @import("std");

pub fn main() !void {
    const stdout = std.io.GenericWriter(std.posix.fd_t, std.posix.WriteError, std.posix.write){
        .context = std.posix.STDOUT_FILENO,
    };
    try stdout.writeAll("zig-twitter v0.1.0\n");
}
