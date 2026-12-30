const std = @import("std");
const cargo = @import("smithers_cargo");
const plan = cargo.plan;
const Text = []const u8;

const Plan = struct {
    rule: plan.Rule,
    mode: plan.Mode,
    options: plan.Options,
    selection: struct {
        _tag: enum { Workspace, Package, Manifest },
        name: ?Text = null,
        path: ?Text = null,
    },
    windows: bool,
    args: []const Text,
    outputs: []const Text,
};

fn compare(expected: []const Text, actual: []const Text) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |want, got| try std.testing.expectEqualStrings(want, got);
}

test "match the argument vectors and binary paths" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try std.json.parseFromSliceLeaky([]Plan, a, @embedFile("plans.json"), .{});
    try std.testing.expectEqual(2054, rows.len);
    for (rows, 0..) |row, i| {
        errdefer std.debug.print("plan {d} ({s})\n", .{ i, @tagName(row.rule) });
        const s = row.selection;
        const selection: plan.Selection = switch (s._tag) {
            .Workspace => .workspace,
            .Package => .{ .package = s.name.? },
            .Manifest => .{ .manifest = s.path.? },
        };
        try compare(row.args, try plan.argsLeaky(a, row.rule, row.options, selection, row.mode));
        try compare(row.outputs, try plan.binariesLeaky(a, row.options, &.{selection}, row.windows));
    }
}

const Outcome = enum { matches, different, rejected, budget, deep };
const Check = struct { src: Text, filter: std.json.Value, outcome: Outcome, name: ?Text };

fn classify(a: std.mem.Allocator, row: Check) !Outcome {
    const facts = cargo.readLeaky(a, row.src) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return .rejected,
    };
    if (row.name) |name| {
        try std.testing.expectEqualStrings(name, facts.name orelse return error.MissingName);
    } else try std.testing.expect(facts.name == null);
    const match = facts.matches(row.filter) catch |err| switch (err) {
        error.TooManyMembers => return .budget,
        error.FilterTooDeep => return .deep,
        else => return err,
    };
    return if (match) .matches else .different;
}

test "match manifest acceptance, package names and selection decisions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try std.json.parseFromSliceLeaky([]Check, a, @embedFile("checks.json"), .{});
    try std.testing.expectEqual(432, rows.len);
    for (rows, 0..) |row, i| {
        errdefer std.debug.print("manifest case {d}\n", .{i});
        try std.testing.expectEqual(row.outcome, try classify(a, row));
    }
}
