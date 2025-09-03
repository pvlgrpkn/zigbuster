const std = @import("std");
const types = @import("types.zig");

const Finding = types.Finding;
const writeFindingNdjson = types.writeFindingNdjson;
const nowMillis = types.nowMillis;

pub const Config = struct {
    base_url: []const u8,
    timeout_ms: u32 = 5000,
    concurrency: u32 = 32,
};

const WorkQueue = struct {
    mutex: std.Thread.Mutex = .{},
    cond: std.Thread.Condition = .{},
    list: std.ArrayListUnmanaged([]u8) = .{},
    closed: bool = false,

    const Self = @This();

    fn push(self: *Self, allocator: std.mem.Allocator, item: []u8) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.list.append(allocator, item);
        self.cond.signal();
    }

    fn pop(self: *Self) ?[]u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        while (self.list.items.len == 0) {
            if (self.closed) return null;
            self.cond.wait(&self.mutex);
        }
        return self.list.pop();
    }

    fn close(self: *Self) void {
        self.mutex.lock();
        self.closed = true;
        self.mutex.unlock();
        self.cond.broadcast();
    }

    fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        for (self.list.items) |item| allocator.free(item);
        self.list.deinit(allocator);
    }
};

pub fn run(
    gpa: std.mem.Allocator,
    cfg: Config,
    words_reader: *std.Io.Reader,
    out_writer: *std.Io.Writer,
) !void {
    var queue = WorkQueue{};
    defer queue.deinit(gpa);

    const workers = try gpa.alloc(std.Thread, cfg.concurrency);
    defer gpa.free(workers);
    var w: usize = 0;
    while (w < cfg.concurrency) : (w += 1) {
        workers[w] = try std.Thread.spawn(.{}, worker, .{ gpa, cfg, &queue, out_writer });
    }

    var first_line = true;
    while (true) {
        const next = words_reader.*.takeDelimiterExclusive('\n');
        if (next) |raw| {
            const trimmed = std.mem.trimRight(u8, raw, "\r");
            if (trimmed.len == 0) {
                if (first_line) first_line = false;
                continue;
            }
            const bom = "\xEF\xBB\xBF";
            const cleaned = if (first_line and std.mem.startsWith(u8, trimmed, bom))
                trimmed[bom.len..]
            else
                trimmed;

            first_line = false;

            const copy = try gpa.dupe(u8, cleaned);
            try queue.push(gpa, copy);
        } else |err| {
            switch (err) {
                error.EndOfStream => break,
                error.StreamTooLong => return err,
                error.ReadFailed => return err,
                else => return err,
            }
        }
    }

    queue.close();
    for (workers) |thr| thr.join();
}

fn worker(
    gpa: std.mem.Allocator,
    cfg: Config,
    queue: *WorkQueue,
    out_writer: *std.Io.Writer,
) !void {
    var client = std.http.Client{ .allocator = gpa };
    defer client.deinit();

    while (true) {
        const word = queue.pop() orelse break;
        defer gpa.free(word);

        {
            var arena = std.heap.ArenaAllocator.init(gpa);
            defer arena.deinit();
            const alloc = arena.allocator();

            const start_ms = nowMillis();

            const base = cfg.base_url;
            const needs_slash: bool = !std.mem.endsWith(u8, base, "/");
            const slash_delta: usize = if (needs_slash) 1 else 0;

            const url_len: usize = base.len + slash_delta + word.len;
            var url = try alloc.alloc(u8, url_len);

            @memcpy(url[0..base.len], base);
            var off: usize = base.len;
            if (needs_slash) {
                url[off] = '/';
                off += 1;
            }
            @memcpy(url[off .. off + word.len], word);

            var status_code: u16 = 0;
            var bytes_total: usize = 0;

            const uri = std.Uri.parse(url) catch {
                const dur_ms: u32 = @intCast(nowMillis() - start_ms);
                const finding = Finding{
                    .url = url,
                    .method = "GET",
                    .status = 0,
                    .bytes = 0,
                    .source = "dir",
                    .duration_ms = dur_ms,
                };
                try writeFindingNdjson(out_writer, finding);
                continue;
            };

            var allocating = std.Io.Writer.Allocating.init(alloc);
            defer allocating.deinit();

            const resp = client.fetch(.{
                .method = .GET,
                .location = .{ .uri = uri },
                .response_writer = &allocating.writer,
            }) catch {
                const dur_ms: u32 = @intCast(nowMillis() - start_ms);
                const finding = Finding{
                    .url = url,
                    .method = "GET",
                    .status = 0,
                    .bytes = 0,
                    .source = "dir",
                    .duration_ms = dur_ms,
                };
                try writeFindingNdjson(out_writer, finding);
                continue;
            };

            status_code = @intFromEnum(resp.status);
            bytes_total = allocating.written().len;

            const dur_ms: u32 = @intCast(nowMillis() - start_ms);
            const finding = Finding{
                .url = url,
                .method = "GET",
                .status = status_code,
                .bytes = bytes_total,
                .source = "dir",
                .duration_ms = dur_ms,
            };
            try writeFindingNdjson(out_writer, finding);
        }
    }
}
