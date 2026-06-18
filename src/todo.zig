const std = @import("std");

pub const Item = struct {
    text: []u8,
    done: bool,
};

pub const Store = struct {
    items: std.ArrayListUnmanaged(Item),

    pub fn init() Store {
        return .{ .items = .{} };
    }

    pub fn deinit(self: *Store, allocator: std.mem.Allocator) void {
        for (self.items.items) |item| {
            allocator.free(item.text);
        }
        self.items.deinit(allocator);
    }

    /// Append a new not-done item with the given text (copied).
    pub fn add(self: *Store, allocator: std.mem.Allocator, text: []const u8) !void {
        const owned = try allocator.dupe(u8, text);
        errdefer allocator.free(owned);
        try self.items.append(allocator, .{ .text = owned, .done = false });
    }

    /// Mark item at 1-based index as done. Idempotent if already done.
    pub fn markDone(self: *Store, index_1based: usize) error{IndexOutOfRange}!void {
        if (index_1based == 0 or index_1based > self.items.items.len) {
            return error.IndexOutOfRange;
        }
        self.items.items[index_1based - 1].done = true;
    }
};

/// Returns false if text contains '\n' or '\r'; true otherwise.
pub fn isValidText(text: []const u8) bool {
    for (text) |c| {
        if (c == '\n' or c == '\r') return false;
    }
    return true;
}

/// Parse a 1-based index from a string of ASCII digits only.
/// Returns null for empty input, any non-digit character, or integer overflow.
pub fn parseIndex(s: []const u8) ?usize {
    if (s.len == 0) return null;
    var result: usize = 0;
    for (s) |c| {
        if (c < '0' or c > '9') return null;
        result = std.math.mul(usize, result, 10) catch return null;
        result = std.math.add(usize, result, c - '0') catch return null;
    }
    return result;
}

// Escape text for line storage: \ -> \\, newline -> \n, tab -> \t
fn escapeText(writer: anytype, text: []const u8) !void {
    for (text) |c| {
        switch (c) {
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\t' => try writer.writeAll("\\t"),
            else => try writer.writeByte(c),
        }
    }
}

// Unescape text read from storage back to its original form.
fn unescapeText(allocator: std.mem.Allocator, escaped: []const u8) ![]u8 {
    var buf: std.ArrayListUnmanaged(u8) = .{};
    errdefer buf.deinit(allocator);
    var i: usize = 0;
    while (i < escaped.len) {
        if (escaped[i] == '\\' and i + 1 < escaped.len) {
            switch (escaped[i + 1]) {
                '\\' => {
                    try buf.append(allocator, '\\');
                    i += 2;
                },
                'n' => {
                    try buf.append(allocator, '\n');
                    i += 2;
                },
                't' => {
                    try buf.append(allocator, '\t');
                    i += 2;
                },
                else => {
                    try buf.append(allocator, escaped[i]);
                    i += 1;
                },
            }
        } else {
            try buf.append(allocator, escaped[i]);
            i += 1;
        }
    }
    return buf.toOwnedSlice(allocator);
}

/// Parse DB bytes into a Store. Each non-empty line: `<0|1>\t<escaped-text>`.
/// Handles both LF and CRLF line endings.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Store {
    var store = Store.init();
    errdefer store.deinit(allocator);

    var it = std.mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |raw_line| {
        // Strip a single trailing CR to handle CRLF line endings.
        const line: []const u8 = if (raw_line.len > 0 and raw_line[raw_line.len - 1] == '\r')
            raw_line[0 .. raw_line.len - 1]
        else
            raw_line;

        if (line.len == 0) continue;

        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.InvalidFormat;
        const flag = line[0..tab];
        const escaped = line[tab + 1 ..];

        const done: bool = if (std.mem.eql(u8, flag, "1"))
            true
        else if (std.mem.eql(u8, flag, "0"))
            false
        else
            return error.InvalidFormat;

        const text = try unescapeText(allocator, escaped);
        errdefer allocator.free(text);
        try store.items.append(allocator, .{ .text = text, .done = done });
    }
    return store;
}

/// Serialize a Store to the writer in the line-based DB format.
pub fn serialize(store: *const Store, writer: anytype) !void {
    for (store.items.items) |item| {
        try writer.writeByte(if (item.done) '1' else '0');
        try writer.writeByte('\t');
        try escapeText(writer, item.text);
        try writer.writeByte('\n');
    }
}

/// Write one formatted list line: `<n>. [ ] text\n` or `<n>. [x] text\n`.
pub fn formatItem(writer: anytype, n: usize, item: Item) !void {
    try writer.print("{d}. [{s}] {s}\n", .{
        n,
        if (item.done) "x" else " ",
        item.text,
    });
}

// ── Tests ─────────────────────────────────────────────────────────────────────

test "empty store round-trips" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(allocator);
    try serialize(&store, buf.writer(allocator));

    var parsed = try parse(allocator, buf.items);
    defer parsed.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 0), parsed.items.items.len);
}

test "add and list" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    try store.add(allocator, "buy milk");
    try store.add(allocator, "walk the dog");

    try std.testing.expectEqual(@as(usize, 2), store.items.items.len);
    try std.testing.expectEqualStrings("buy milk", store.items.items[0].text);
    try std.testing.expect(!store.items.items[0].done);
    try std.testing.expectEqualStrings("walk the dog", store.items.items[1].text);
}

test "markDone in range" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    try store.add(allocator, "task");
    try store.markDone(1);
    try std.testing.expect(store.items.items[0].done);

    // Idempotent: marking again should not error
    try store.markDone(1);
    try std.testing.expect(store.items.items[0].done);
}

test "markDone out of range" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    try store.add(allocator, "only item");
    try std.testing.expectError(error.IndexOutOfRange, store.markDone(0));
    try std.testing.expectError(error.IndexOutOfRange, store.markDone(2));
}

test "serialize/parse round-trip" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    try store.add(allocator, "plain text");
    try store.add(allocator, "has\nnewline");
    try store.add(allocator, "has\ttab");
    try store.add(allocator, "has\\backslash");
    try store.markDone(2);

    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(allocator);
    try serialize(&store, buf.writer(allocator));

    var parsed = try parse(allocator, buf.items);
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 4), parsed.items.items.len);
    try std.testing.expectEqualStrings("plain text", parsed.items.items[0].text);
    try std.testing.expectEqualStrings("has\nnewline", parsed.items.items[1].text);
    try std.testing.expectEqualStrings("has\ttab", parsed.items.items[2].text);
    try std.testing.expectEqualStrings("has\\backslash", parsed.items.items[3].text);
    try std.testing.expect(!parsed.items.items[0].done);
    try std.testing.expect(parsed.items.items[1].done);
    try std.testing.expect(!parsed.items.items[2].done);
    try std.testing.expect(!parsed.items.items[3].done);
}

test "escaping weird text: all special chars together" {
    const allocator = std.testing.allocator;
    var store = Store.init();
    defer store.deinit(allocator);

    const weird = "a\\b\nc\td\\e\n\t\\";
    try store.add(allocator, weird);

    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(allocator);
    try serialize(&store, buf.writer(allocator));

    // Verify no literal newlines inside the single DB line (except trailing)
    const line = std.mem.trimRight(u8, buf.items, "\n");
    try std.testing.expect(std.mem.indexOf(u8, line, "\n") == null);

    var parsed = try parse(allocator, buf.items);
    defer parsed.deinit(allocator);
    try std.testing.expectEqualStrings(weird, parsed.items.items[0].text);
}

test "parse ignores trailing empty line" {
    const allocator = std.testing.allocator;
    const data = "0\thello\n1\tworld\n";
    var parsed = try parse(allocator, data);
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 2), parsed.items.items.len);
    try std.testing.expectEqualStrings("hello", parsed.items.items[0].text);
    try std.testing.expect(!parsed.items.items[0].done);
    try std.testing.expectEqualStrings("world", parsed.items.items[1].text);
    try std.testing.expect(parsed.items.items[1].done);
}

test "parse strips trailing CR (CRLF line endings)" {
    const allocator = std.testing.allocator;
    const data = "0\titem1\r\n1\titem2\r\n";
    var parsed = try parse(allocator, data);
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 2), parsed.items.items.len);
    try std.testing.expectEqualStrings("item1", parsed.items.items[0].text);
    try std.testing.expect(!parsed.items.items[0].done);
    try std.testing.expectEqualStrings("item2", parsed.items.items[1].text);
    try std.testing.expect(parsed.items.items[1].done);
}

test "isValidText accepts normal text and tabs" {
    try std.testing.expect(isValidText("hello world"));
    try std.testing.expect(isValidText(""));
    try std.testing.expect(isValidText("has\ta\ttab"));
    try std.testing.expect(isValidText("has\\backslash"));
}

test "isValidText rejects newlines and carriage returns" {
    try std.testing.expect(!isValidText("has\nnewline"));
    try std.testing.expect(!isValidText("has\rCR"));
    try std.testing.expect(!isValidText("\n"));
    try std.testing.expect(!isValidText("\r\n"));
}

test "parseIndex valid inputs" {
    try std.testing.expectEqual(@as(?usize, 1), parseIndex("1"));
    try std.testing.expectEqual(@as(?usize, 42), parseIndex("42"));
    try std.testing.expectEqual(@as(?usize, 1), parseIndex("01")); // leading zero ok
    try std.testing.expectEqual(@as(?usize, 0), parseIndex("0")); // zero parses (markDone rejects it)
}

test "parseIndex invalid inputs" {
    try std.testing.expectEqual(@as(?usize, null), parseIndex(""));
    try std.testing.expectEqual(@as(?usize, null), parseIndex("+1"));
    try std.testing.expectEqual(@as(?usize, null), parseIndex("-1"));
    try std.testing.expectEqual(@as(?usize, null), parseIndex("1.5"));
    try std.testing.expectEqual(@as(?usize, null), parseIndex("abc"));
    try std.testing.expectEqual(@as(?usize, null), parseIndex(" 1"));
    // Overflow: a number far beyond maxInt(usize) must return null, not crash.
    try std.testing.expectEqual(@as(?usize, null), parseIndex("99999999999999999999999999"));
}
