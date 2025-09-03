const std = @import("std");

pub const Finding = struct {
    url: []const u8,
    method: []const u8,
    status: u16,
    bytes: usize,
    words: usize = 0,
    lines: usize = 0,
    source: []const u8,
    depth: u32 = 0,
    duration_ms: u32,
};

pub fn writeFindingNdjson(w: anytype, f: Finding) !void {
    try w.print(
        "{{\"url\":\"{s}\",\"method\":\"{s}\",\"status\":{d},\"bytes\":{d},\"words\":{d},\"lines\":{d},\"source\":\"{s}\",\"depth\":{d},\"duration_ms\":{d}}}\n",
        .{
            f.url,         f.method, f.status, f.bytes,
            f.words,       f.lines,  f.source, f.depth,
            f.duration_ms,
        },
    );
}

pub inline fn nowMillis() u64 {
    return @as(u64, @intCast(std.time.milliTimestamp()));
}
