# Changes

## 0.1.0

- Read package names and typed metadata from a Cargo manifest with
  [smol-toml-zig](https://github.com/smithersai/smol-toml-zig).
- Compare nested JSON metadata filters and limit depth and key visits.
- Plan eight Smithers Cargo rules and predict binary paths with explicit
  host and target information.

This first version leaves validation, discovery and command execution with
the caller. See the [example and compatibility notes](README.md).
