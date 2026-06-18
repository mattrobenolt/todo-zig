const std = @import("std");
const todo = @import("todo.zig");

pub fn main() !void {
    var gpa: std.heap.GeneralPurposeAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    var stderr_buf: [512]u8 = undefined;
    var stderr_w = std.fs.File.stderr().writer(&stderr_buf);

    if (args.len < 2) {
        try stderr_w.interface.print("usage: todo <add|list|done> [args]\n", .{});
        try stderr_w.interface.flush();
        std.process.exit(1);
    }

    const db_path: []const u8 = std.posix.getenv("TODO_DB") orelse "./todo.db";

    var store = readStore(allocator, db_path) catch |err| switch (err) {
        error.FileNotFound => todo.Store.init(),
        else => {
            try stderr_w.interface.print(
                "error: cannot read '{s}': {s}\n",
                .{ db_path, @errorName(err) },
            );
            try stderr_w.interface.flush();
            std.process.exit(1);
        },
    };
    defer store.deinit(allocator);

    const cmd = args[1];

    if (std.mem.eql(u8, cmd, "add")) {
        if (args.len != 3) {
            try stderr_w.interface.print("usage: todo add \"<text>\"\n", .{});
            try stderr_w.interface.flush();
            std.process.exit(1);
        }
        if (!todo.isValidText(args[2])) {
            try stderr_w.interface.print("error: text may not contain newlines or carriage returns\n", .{});
            try stderr_w.interface.flush();
            std.process.exit(1);
        }
        try store.add(allocator, args[2]);
        writeStore(allocator, &store, db_path) catch |err| {
            stderr_w.interface.print(
                "error: cannot write '{s}': {s}\n",
                .{ db_path, @errorName(err) },
            ) catch {};
            stderr_w.interface.flush() catch {};
            std.process.exit(1);
        };
    } else if (std.mem.eql(u8, cmd, "list")) {
        if (args.len != 2) {
            try stderr_w.interface.print("usage: todo list\n", .{});
            try stderr_w.interface.flush();
            std.process.exit(1);
        }
        var stdout_buf: [4096]u8 = undefined;
        var stdout_w = std.fs.File.stdout().writer(&stdout_buf);
        for (store.items.items, 0..) |item, i| {
            try todo.formatItem(&stdout_w.interface, i + 1, item);
        }
        try stdout_w.interface.flush();
    } else if (std.mem.eql(u8, cmd, "done")) {
        if (args.len != 3) {
            try stderr_w.interface.print("usage: todo done <n>\n", .{});
            try stderr_w.interface.flush();
            std.process.exit(1);
        }
        const n = todo.parseIndex(args[2]) orelse {
            try stderr_w.interface.print("error: '{s}' is not a valid number\n", .{args[2]});
            try stderr_w.interface.flush();
            std.process.exit(1);
        };
        store.markDone(n) catch {
            try stderr_w.interface.print(
                "error: index {d} out of range (have {d} item(s))\n",
                .{ n, store.items.items.len },
            );
            try stderr_w.interface.flush();
            std.process.exit(1);
        };
        writeStore(allocator, &store, db_path) catch |err| {
            stderr_w.interface.print(
                "error: cannot write '{s}': {s}\n",
                .{ db_path, @errorName(err) },
            ) catch {};
            stderr_w.interface.flush() catch {};
            std.process.exit(1);
        };
    } else {
        try stderr_w.interface.print("error: unknown command '{s}'\n", .{cmd});
        try stderr_w.interface.print("usage: todo <add|list|done> [args]\n", .{});
        try stderr_w.interface.flush();
        std.process.exit(1);
    }
}

fn readStore(allocator: std.mem.Allocator, db_path: []const u8) !todo.Store {
    const contents = try std.fs.cwd().readFileAlloc(allocator, db_path, 10 * 1024 * 1024);
    defer allocator.free(contents);
    return todo.parse(allocator, contents);
}

fn writeStore(allocator: std.mem.Allocator, store: *const todo.Store, db_path: []const u8) !void {
    const dir_path = std.fs.path.dirname(db_path) orelse ".";
    const base_name = std.fs.path.basename(db_path);

    const pid = std.Thread.getCurrentId();
    const tmp_name = try std.fmt.allocPrint(allocator, ".{s}.{d}.tmp", .{ base_name, pid });
    defer allocator.free(tmp_name);

    var dir = try std.fs.cwd().openDir(dir_path, .{});
    defer dir.close();

    const file = try dir.createFile(tmp_name, .{});
    errdefer dir.deleteFile(tmp_name) catch {};
    {
        defer file.close();
        var buf: [4096]u8 = undefined;
        var w = file.writer(&buf);
        try todo.serialize(store, &w.interface);
        try w.interface.flush();
    }

    try dir.rename(tmp_name, base_name);
}
