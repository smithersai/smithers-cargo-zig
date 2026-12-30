//! Cargo argument and output-path rendering for build targets.
//!
//! Ported from the MIT-licensed Smithers TypeScript cargo rules. Pure rendering:
//! nothing here touches the file system or starts a process. Inputs are assumed
//! to be schema-validated, and attributes a rule does not use are ignored.
//!
//! "Leaky" functions never free intermediate allocations, including on error.
//! Pass an arena and release everything at once.

const std = @import("std");

pub const Text = []const u8;

pub const Rule = enum { fetch, build, @"test", nextest, clippy, fmt, doc, deny };

/// Only `fmt` reads the mode: `write` applies formatting, while `check` and
/// `execute` both render `-- --check`.
pub const Mode = enum { check, write, execute };

pub const Selection = union(enum) {
    workspace,
    /// Package name, passed to `-p`.
    package: Text,
    /// Slash-separated manifest path, passed to `--manifest-path`.
    manifest: Text,
};

/// Attributes of every cargo rule. All strings are borrowed.
pub const Options = struct {
    lib: bool = false,
    all_targets: bool = false,
    bins: []const Text = &.{},
    /// Ignored when `all_features` is set.
    features: []const Text = &.{},
    all_features: bool = false,
    /// Null means `dev`.
    profile: ?Text = null,
    /// Target triple. Null means the host.
    target: ?Text = null,
    locked: bool = false,
    offline: bool = false,
    no_run: bool = false,
    deny_warnings: bool = false,
    /// Toolchain name without the leading `+`. Used by `fmt`.
    toolchain: ?Text = null,
    /// Path of the cargo-deny configuration. Required by `deny`.
    config: ?Text = null,
};

/// Renders the arguments for one cargo command, without the executable.
///
/// The argument order is fixed, so equal declarations produce equal arguments.
/// Returns `error.MissingDenyConfig` for `deny` without a `config`.
///
/// The returned slice is allocated from `a`. Its elements are static strings,
/// strings allocated from `a`, or strings borrowed from `opts` and `selection`,
/// which must outlive the result.
pub fn argsLeaky(
    a: std.mem.Allocator,
    rule: Rule,
    opts: Options,
    selection: Selection,
    mode: Mode,
) ![]const Text {
    var args: Args = .{ .a = a };
    switch (rule) {
        .fetch => {
            // Fetch accepts one manifest or none. It has no `--workspace`.
            try args.add(&.{"fetch"});
            try args.addManifest(selection);
        },
        .build => {
            try args.add(&.{"build"});
            try args.addSelection(selection);
            try args.addTargets(opts);
            try args.addFeatures(opts);
            try args.addProfile(opts);
            if (opts.target) |target| try args.add(&.{ "--target", target });
            try args.addResolution(opts);
        },
        .@"test", .nextest => {
            if (rule == .nextest) {
                try args.add(&.{ "nextest", "run" });
            } else {
                try args.add(&.{"test"});
            }
            try args.addSelection(selection);
            try args.addTargets(opts);
            try args.addFeatures(opts);
            try args.addFlag(opts.no_run, "--no-run");
            try args.addResolution(opts);
        },
        .clippy => {
            try args.add(&.{"clippy"});
            try args.addSelection(selection);
            try args.addTargets(opts);
            try args.addFeatures(opts);
            try args.addResolution(opts);
            // `-D warnings` is a rustc flag, so it must follow the separator.
            if (opts.deny_warnings) try args.add(&.{ "--", "-D", "warnings" });
        },
        .fmt => {
            if (opts.toolchain) |toolchain| {
                try args.add(&.{try std.mem.concat(a, u8, &.{ "+", toolchain })});
            }
            try args.add(&.{"fmt"});
            try args.addManifest(selection);
            try args.add(&.{"--all"});
            if (mode != .write) try args.add(&.{ "--", "--check" });
        },
        .doc => {
            try args.add(&.{"doc"});
            try args.addSelection(selection);
            try args.addFeatures(opts);
            try args.addResolution(opts);
        },
        .deny => {
            const config = opts.config orelse return error.MissingDenyConfig;
            try args.add(&.{ "deny", "--config", config, "check" });
        },
    }
    return args.list.items;
}

/// Returns the workspace-relative path of each binary a build produces, ordered
/// by selection and then by `opts.bins`.
///
/// A manifest selection places outputs under the manifest's directory. Workspace
/// and package selections use the workspace target directory. The result is
/// empty when `selections` or `opts.bins` is empty.
///
/// `windows` describes the host and applies only when `opts.target` is null.
///
/// The returned slice and every path in it are allocated from `a`. Nothing is
/// borrowed from the inputs.
pub fn binariesLeaky(
    a: std.mem.Allocator,
    opts: Options,
    selections: []const Selection,
    windows: bool,
) ![]const Text {
    const directory = profileDirectory(opts.profile orelse "dev");
    const triple = opts.target orelse "";
    const triple_separator: Text = if (opts.target != null) "/" else "";
    const is_windows = if (opts.target) |target| isWindowsTarget(target) else windows;
    const suffix: Text = if (is_windows) ".exe" else "";

    var paths: std.ArrayList(Text) = .empty;
    for (selections) |selection| {
        const parent: Text = switch (selection) {
            .manifest => |path| parentDirectory(path),
            .workspace, .package => "",
        };
        const parent_separator: Text = if (parent.len == 0) "" else "/";
        for (opts.bins) |bin| {
            try paths.append(a, try std.mem.concat(a, u8, &.{
                parent,           parent_separator,
                "target/",        triple,
                triple_separator, directory,
                "/",              bin,
                suffix,
            }));
        }
    }
    return paths.items;
}

/// Argument list builder. Copies slices of arguments, not their bytes.
const Args = struct {
    a: std.mem.Allocator,
    list: std.ArrayList(Text) = .empty,

    fn add(self: *Args, items: []const Text) !void {
        try self.list.appendSlice(self.a, items);
    }

    fn addFlag(self: *Args, enabled: bool, name: Text) !void {
        if (enabled) try self.list.append(self.a, name);
    }

    fn addSelection(self: *Args, selection: Selection) !void {
        switch (selection) {
            .workspace => try self.add(&.{"--workspace"}),
            .package => |name| try self.add(&.{ "-p", name }),
            .manifest => |path| try self.add(&.{ "--manifest-path", path }),
        }
    }

    /// For commands that accept a manifest but no workspace or package flag.
    fn addManifest(self: *Args, selection: Selection) !void {
        switch (selection) {
            .manifest => |path| try self.add(&.{ "--manifest-path", path }),
            .workspace, .package => {},
        }
    }

    fn addTargets(self: *Args, opts: Options) !void {
        try self.addFlag(opts.lib, "--lib");
        try self.addFlag(opts.all_targets, "--all-targets");
        for (opts.bins) |bin| try self.add(&.{ "--bin", bin });
    }

    fn addFeatures(self: *Args, opts: Options) !void {
        if (opts.all_features) return self.add(&.{"--all-features"});
        if (opts.features.len == 0) return;
        try self.add(&.{ "--features", try std.mem.join(self.a, ",", opts.features) });
    }

    fn addProfile(self: *Args, opts: Options) !void {
        const profile = opts.profile orelse return;
        if (std.mem.eql(u8, profile, "dev")) return;
        if (std.mem.eql(u8, profile, "release")) return self.add(&.{"--release"});
        try self.add(&.{ "--profile", profile });
    }

    fn addResolution(self: *Args, opts: Options) !void {
        try self.addFlag(opts.locked, "--locked");
        try self.addFlag(opts.offline, "--offline");
    }
};

/// Maps a cargo profile to its output directory. Custom profiles use their name.
fn profileDirectory(profile: Text) Text {
    if (std.mem.eql(u8, profile, "dev") or std.mem.eql(u8, profile, "test")) return "debug";
    if (std.mem.eql(u8, profile, "bench")) return "release";
    return profile;
}

/// Returns everything before the last `/`, or an empty string without one.
fn parentDirectory(path: Text) Text {
    var end = path.len;
    while (end > 0) {
        end -= 1;
        if (path[end] == '/') return path[0..end];
    }
    return "";
}

/// Matches `/-windows(?:-|$)/`: a whole `windows` component after the first.
fn isWindowsTarget(target: Text) bool {
    const needle = "-windows";
    for (0..target.len) |start| {
        const rest = target[start..];
        if (!std.mem.startsWith(u8, rest, needle)) continue;
        if (rest.len == needle.len or rest[needle.len] == '-') return true;
    }
    return false;
}
