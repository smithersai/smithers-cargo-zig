const std = @import("std");
const cargo = @import("smithers_cargo");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const facts = try cargo.readLeaky(arena, @embedFile("Cargo.toml"));
    const name = facts.name orelse return error.MissingPackageName;
    const filter = try std.json.parseFromSliceLeaky(std.json.Value, arena, "{\"ci\":{\"enabled\":true}}", .{});
    const out = std.Io.File.stdout();
    if (!try facts.matches(filter)) {
        try out.writeStreamingAll(init.io, "skipped\n");
        return;
    }
    const argv = try cargo.plan.argsLeaky(arena, .build, .{ .locked = true }, .{ .package = name }, .execute);
    try out.writeStreamingAll(init.io, try std.json.Stringify.valueAlloc(arena, argv, .{}));
    try out.writeStreamingAll(init.io, "\n");
}
