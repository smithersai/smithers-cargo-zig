//! Read a Cargo manifest, match its metadata, and plan a Smithers Cargo rule.
//! Every operation is in memory. The caller supplies the manifest and selections.
const std = @import("std");
const toml = @import("smol_toml");
const Text = []const u8;
const Json = std.json.Value;

pub const plan = @import("plan.zig");
pub const max_depth = 32;
pub const max_members = 10_000;

pub const Facts = struct {
    name: ?Text,
    metadata: *const toml.Table,

    /// Compare a separately parsed JSON filter in insertion order. Short-circuit
    /// on the first missing key or mismatch, sharing one budget across branches.
    pub fn matches(self: Facts, filter: Json) !bool {
        if (filter != .object) return error.ExpectedObject;
        var remaining: usize = max_members;
        return subset(self.metadata, filter, 0, &remaining);
    }
};

/// Parse one complete Cargo.toml in the supplied arena. Keep that arena alive
/// through the last read, including reads of nested strings and keys.
/// Missing package fields are normal for virtual workspaces.
pub fn readLeaky(arena: std.mem.Allocator, text: Text) !Facts {
    const doc = try toml.parseLeaky(arena, text, .{ .max_depth = max_depth + 2, .safe_integers = true });
    var name: ?Text = null;
    if (doc.get("package")) |pkg| if (pkg == .table) {
        if (pkg.table.get("name")) |v| {
            if (v == .string) name = v.string;
        }
        if (pkg.table.get("metadata")) |v| if (v == .table) {
            try validate(v, 0);
            return .{ .name = name, .metadata = v.table };
        };
    };
    const empty = try arena.create(toml.Table);
    empty.* = .{};
    return .{ .name = name, .metadata = empty };
}

fn validate(v: toml.Value, depth: usize) !void {
    if (v != .table and v != .array and v != .tables) return;
    if (depth > max_depth) return error.MetadataTooDeep;
    switch (v) {
        .table => |t| {
            var it = t.entries.iterator();
            while (it.next()) |entry| {
                for ([_]Text{ "constructor", "prototype", "__proto__" }) |reserved| {
                    if (std.mem.eql(u8, entry.key_ptr.*, reserved)) return error.ReservedMetadata;
                }
                try validate(entry.value_ptr.*, depth + 1);
            }
        },
        .array, .tables => |items| for (items.items) |item| try validate(item, depth + 1),
        else => unreachable,
    }
}

const MatchError = error{ FilterTooDeep, TooManyMembers, InvalidNumber };

fn subset(t: ?*const toml.Table, filter: Json, depth: usize, remaining: *usize) MatchError!bool {
    var it = filter.object.iterator();
    while (it.next()) |entry| {
        if (remaining.* == 0) return error.TooManyMembers;
        remaining.* -= 1;
        const subject = t orelse return false;
        const value = subject.get(entry.key_ptr.*) orelse return false;
        if (depth == max_depth) return error.FilterTooDeep;
        const query = entry.value_ptr.*;
        const matched = switch (value) {
            .table => |child| query == .object and try subset(child, query, depth + 1, remaining),
            .string => |s| query == .string and std.mem.eql(u8, s, query.string),
            .boolean => |b| query == .bool and b == query.bool,
            .integer => |n| try numeric(@floatFromInt(n), query),
            .float => |n| try numeric(n, query),
            // Dates are objects with no enumerable fields in the reference.
            .date, .datetime, .offset_datetime, .time => query == .object and try subset(null, query, depth + 1, remaining),
            // Separate arrays cannot have reference identity.
            .array, .tables => false,
        };
        if (!matched) return false;
    }
    return true;
}

fn numeric(actual: f64, filter: Json) MatchError!bool {
    const expected: f64 = switch (filter) {
        .float => |n| n,
        .integer => |n| @floatFromInt(n),
        .number_string => |s| std.fmt.parseFloat(f64, s) catch return error.InvalidNumber,
        else => return false,
    };
    return actual == expected;
}

test {
    _ = @import("tests.zig");
}
