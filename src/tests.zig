const std = @import("std");
const cargo = @import("root.zig");
const plan = cargo.plan;
const t = std.testing;
const Text = []const u8;
const Json = std.json.Value;
const Allocator = std.mem.Allocator;

fn filter(a: Allocator, text: Text) !Json {
    return std.json.parseFromSliceLeaky(Json, a, text, .{});
}

test "non-table package and metadata values yield empty facts" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Text{ "", "package=true", "package.name=2026-01-02", "package.metadata=[]", "[[package.metadata]]\nconstructor=1" }) |text| {
        const facts = try cargo.readLeaky(a, text);
        try t.expect(facts.name == null);
        try t.expect(try facts.matches(try filter(a, "{}")));
        try t.expect(!try facts.matches(try filter(a, "{\"toString\":null}")));
        try t.expectError(error.ExpectedObject, facts.matches(.null));
    }
}

test "validate nested metadata without banning unrelated keys" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Text{ "x.__proto__=0", "x=[{constructor=3}]", "x.prototype=false" }) |line| {
        try t.expectError(error.ReservedMetadata, cargo.readLeaky(a, try std.mem.concat(a, u8, &.{ "[package.metadata]\n", line })));
    }
    const ok = try cargo.readLeaky(a, "other.constructor=3\npackage.name='2026-01-02'");
    try t.expectEqualStrings("2026-01-02", ok.name.?);
    try t.expectError(error.UnsafeInteger, cargo.readLeaky(a, "outside=9007199254740992"));
    try t.expectError(error.DuplicateKey, cargo.readLeaky(a, "a=1\na=2"));
}

test "subset comparison preserves TOML types and separate array identity" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const facts = try cargo.readLeaky(a,
        \\[package.metadata]
        \\ci.enabled=true
        \\ci.channel="λ"
        \\value=-0.0
        \\count=7
        \\tags=["a"]
        \\day=2026-01-02
        \\[[package.metadata.crates]]
        \\name="app"
    );
    for ([_]Text{
        \\{"ci":{"enabled":true,"channel":"λ"},"count":7.0,"value":0}
        ,
        \\{"day":{}}
        ,
        \\{"ci":{}}
    }) |query| try t.expect(try facts.matches(try filter(a, query)));
    for ([_]Text{
        \\{"tags":["a"]}
        ,
        \\{"crates":{}}
        ,
        \\{"day":{"year":2026}}
        ,
        \\{"day":"2026-01-02"}
        ,
        \\{"count":"7"}
        ,
        \\{"ci":{"channel":"Λ"}}
        ,
        \\{"count":{}}
    }) |query| try t.expect(!try facts.matches(try filter(a, query)));
    var large = Json{ .object = .empty };
    try large.object.put(a, "count", .{ .number_string = "7.0e0" });
    try t.expect(try facts.matches(large));
    try large.object.put(a, "count", .{ .number_string = "invalid" });
    try t.expectError(error.InvalidNumber, facts.matches(large));
}

fn times32(comptime text: Text) [32 * text.len]u8 {
    var out: [32 * text.len]u8 = undefined;
    for (0..32) |i| @memcpy(out[i * text.len ..][0..text.len], text);
    return out;
}

test "a scalar at depth 33 is readable but the filter must stop at 32" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const key = "package.metadata." ++ times32("p.");
    const facts = try cargo.readLeaky(a, key ++ "v=1");
    const open = times32("{\"p\":");
    const close = times32("}");
    try t.expect(try facts.matches(try filter(a, open ++ "{}" ++ close)));
    try t.expectError(error.FilterTooDeep, facts.matches(try filter(a, open ++ "{\"v\":1}" ++ close)));
    try t.expectError(error.MetadataTooDeep, cargo.readLeaky(a, key ++ "p.v=1"));
}

test "comparison limit spans sibling tables, respects early exit and resets per call" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lines: std.ArrayList(u8) = .empty;
    var all = Json{ .object = .empty };
    for (0..100) |i| {
        const group = try std.fmt.allocPrint(a, "group{d}", .{i});
        try lines.print(a, "[package.metadata.{s}]\n", .{group});
        var children = Json{ .object = .empty };
        for (0..99) |j| {
            const key = try std.fmt.allocPrint(a, "k{d}", .{j});
            try lines.print(a, "{s}=true\n", .{key});
            try children.object.put(a, key, .{ .bool = true });
        }
        try all.object.put(a, group, children);
    }
    const facts = try cargo.readLeaky(a, lines.items);
    try t.expect(try facts.matches(all));
    try all.object.put(a, "missing", .null);
    try t.expectError(error.TooManyMembers, facts.matches(all));
    try all.object.put(a, "group0", .null);
    try t.expect(!try facts.matches(all));
}

fn equalText(expected: []const Text, actual: []const Text) !void {
    try t.expectEqual(expected.len, actual.len);
    for (expected, actual) |want, got| try t.expectEqualStrings(want, got);
}

test "each Cargo command observes its own ordering and selection rules" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const manifest: plan.Selection = .{ .manifest = "core/Cargo.toml" };
    const pkg: plan.Selection = .{ .package = "core" };
    const args = plan.argsLeaky;
    try equalText(&.{"fetch"}, try args(a, .fetch, .{}, .workspace, .execute));
    try equalText(&.{ "fetch", "--manifest-path", "core/Cargo.toml" }, try args(a, .fetch, .{}, manifest, .execute));
    try equalText(&.{ "build", "-p", "core", "--lib", "--bin", "a", "--bin", "a", "--features", "x,y", "--release", "--target", "wasm32-wasi", "--locked", "--offline" }, try args(a, .build, .{
        .lib = true,
        .bins = &.{ "a", "a" },
        .features = &.{ "x", "y" },
        .profile = "release",
        .target = "wasm32-wasi",
        .locked = true,
        .offline = true,
    }, pkg, .execute));
    try equalText(&.{ "build", "--workspace", "--profile", "fast" }, try args(a, .build, .{ .profile = "fast" }, .workspace, .execute));
    try equalText(&.{ "build", "--workspace" }, try args(a, .build, .{ .profile = "dev" }, .workspace, .execute));
    try equalText(&.{ "test", "--workspace", "--no-run", "--locked" }, try args(a, .@"test", .{ .no_run = true, .locked = true }, .workspace, .execute));
    try equalText(&.{ "nextest", "run", "--manifest-path", "core/Cargo.toml" }, try args(a, .nextest, .{}, manifest, .execute));
    try equalText(&.{ "clippy", "--workspace", "--all-targets", "--offline", "--", "-D", "warnings" }, try args(a, .clippy, .{ .all_targets = true, .offline = true, .deny_warnings = true }, .workspace, .execute));
    try equalText(&.{ "+stable", "fmt", "--all", "--", "--check" }, try args(a, .fmt, .{ .toolchain = "stable" }, pkg, .check));
    try equalText(&.{ "fmt", "--manifest-path", "core/Cargo.toml", "--all" }, try args(a, .fmt, .{}, manifest, .write));
    try equalText(&.{ "doc", "--workspace", "--all-features" }, try args(a, .doc, .{ .all_features = true, .features = &.{"unused"} }, .workspace, .execute));
    try equalText(&.{ "deny", "--config", "rules.toml", "check" }, try args(a, .deny, .{ .config = "rules.toml" }, .workspace, .execute));
    try t.expectError(error.MissingDenyConfig, args(a, .deny, .{}, .workspace, .execute));
}

test "binary paths preserve selection order and a target overrides the host" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const selections = [_]plan.Selection{ .workspace, .{ .manifest = "app/Cargo.toml" }, .{ .manifest = "Cargo.toml" } };
    const bins = plan.binariesLeaky;
    const opts: plan.Options = .{ .bins = &.{"lamp"}, .profile = "bench" };
    try equalText(&.{ "target/release/lamp.exe", "app/target/release/lamp.exe", "target/release/lamp.exe" }, try bins(a, opts, &selections, true));
    try equalText(&.{}, try bins(a, opts, &.{}, false));
    try equalText(&.{"target/lib-windows-gnu/debug/lamp.exe"}, try bins(a, .{ .bins = opts.bins, .target = "lib-windows-gnu" }, &.{.workspace}, false));
    try equalText(&.{"target/lib-windowsx/fast/lamp"}, try bins(a, .{ .bins = opts.bins, .profile = "fast", .target = "lib-windowsx" }, &.{.workspace}, true));
}

fn allocationCase(backing: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(backing);
    defer arena.deinit();
    const a = arena.allocator();
    const facts = try cargo.readLeaky(a, "package.name='runner'\npackage.metadata.ci.fast=true");
    const opts: plan.Options = .{ .features = &.{ "x", "y" }, .bins = &.{facts.name.?} };
    _ = try plan.argsLeaky(a, .build, opts, .workspace, .execute);
    _ = try plan.binariesLeaky(a, opts, &.{.workspace}, false);
}

test "partial plans can always be released on allocation failure" {
    try t.checkAllAllocationFailures(t.allocator, allocationCase, .{});
}
