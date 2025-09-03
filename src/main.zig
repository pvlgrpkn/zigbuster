const std = @import("std");
const engine_dir = @import("engine_dir.zig");

fn help() !void {
    const err = std.fs.File.stderr();
    try err.writeAll(
        \\zigbuster — fast directory discovery (MVP)\n\\
        \\usage:\n\\  zig build run -- dir --url https://target [--wordlist list.txt] [--output out.ndjson]\n\\                 [--concurrency 32] [--timeout 5000]\n\\\n\\  zig build run -- version\n\\\n\\notes:\n\\  - NDJSON output writes one JSON object per line.\n\\  - A wordlist may be provided with --wordlist or piped via stdin.\n\\\n
    );
}

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa_state.deinit();
    const gpa = gpa_state.allocator();

    const args = try std.process.argsAlloc(gpa);
    defer std.process.argsFree(gpa, args);

    if (args.len <= 1) return help();
    const cmd = args[1];

    if (std.mem.eql(u8, cmd, "version")) {
        try std.fs.File.stdout().writeAll("zigbuster 0.1.0 (Zig 0.16)\n");
        return;
    }
    if (!std.mem.eql(u8, cmd, "dir")) return help();

    var url: ?[]const u8 = null;
    var wordlist: ?[]const u8 = null;
    var output: ?[]const u8 = null;
    var concurrency: u32 = 32;
    var timeout_ms: u32 = 5000;

    var i: usize = 2;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--url") and i + 1 < args.len) {
            i += 1;
            url = args[i];
        } else if (std.mem.eql(u8, a, "--wordlist") and i + 1 < args.len) {
            i += 1;
            wordlist = args[i];
        } else if (std.mem.eql(u8, a, "--output") and i + 1 < args.len) {
            i += 1;
            output = args[i];
        } else if (std.mem.eql(u8, a, "--concurrency") and i + 1 < args.len) {
            i += 1;
            concurrency = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, a, "--timeout") and i + 1 < args.len) {
            i += 1;
            timeout_ms = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, a, "--help")) {
            return help();
        } else {
            return help();
        }
    }
    if (url == null) return help();

    const cfg = engine_dir.Config{
        .base_url = url.?,
        .timeout_ms = timeout_ms,
        .concurrency = concurrency,
    };

    if (wordlist) |path| {
        var file = try std.fs.cwd().openFile(path, .{});
        defer file.close();
        var in_buf: [4096]u8 = undefined;
        var rdr_impl = file.reader(&in_buf);
        const reader: *std.Io.Reader = &rdr_impl.interface;

        if (output) |out_path| {
            var outfile = try std.fs.cwd().createFile(out_path, .{ .truncate = true });
            defer outfile.close();
            var out_buf: [8192]u8 = undefined;
            var w_impl = outfile.writer(&out_buf);
            const writer: *std.Io.Writer = &w_impl.interface;
            try engine_dir.run(gpa, cfg, reader, writer);
            try writer.flush();
        } else {
            var out_buf: [8192]u8 = undefined;
            var w_impl = std.fs.File.stdout().writer(&out_buf);
            const writer: *std.Io.Writer = &w_impl.interface;
            try engine_dir.run(gpa, cfg, reader, writer);
            try writer.flush();
        }
    } else {
        var in_buf: [4096]u8 = undefined;
        var rdr_impl = std.fs.File.stdin().reader(&in_buf);
        const reader: *std.Io.Reader = &rdr_impl.interface;

        if (output) |out_path| {
            var outfile = try std.fs.cwd().createFile(out_path, .{ .truncate = true });
            defer outfile.close();
            var out_buf: [8192]u8 = undefined;
            var w_impl = outfile.writer(&out_buf);
            const writer: *std.Io.Writer = &w_impl.interface;
            try engine_dir.run(gpa, cfg, reader, writer);
            try writer.flush();
        } else {
            var out_buf: [8192]u8 = undefined;
            var w_impl = std.fs.File.stdout().writer(&out_buf);
            const writer: *std.Io.Writer = &w_impl.interface;
            try engine_dir.run(gpa, cfg, reader, writer);
            try writer.flush();
        }
    }
}
