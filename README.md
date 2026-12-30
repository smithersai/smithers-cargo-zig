# Plan Smithers Cargo targets with Zig

Read a Cargo manifest, select a crate by metadata, and preview the arguments
and binary paths for a Smithers build. All three operations run in memory.
Cargo and Rust are optional. The library never starts a command.

## Try a selection

Use Bash, Git, GNU coreutils, sed and **Zig 0.17.1** on Linux. The first build
downloads [smol-toml-zig](https://github.com/smithersai/smol-toml-zig/tree/2233066d0d65b1ade3dc076531462b9bcbedbbbb)
at the revision and package hash in [build.zig.zon](build.zig.zon).
Start in an empty directory.

```bash
git clone https://github.com/smithersai/smithers-cargo-zig.git
cd smithers-cargo-zig
zig build run
```

The [example](examples/inspect.zig) reads [Cargo.toml](examples/Cargo.toml)
at compile time and selects packages whose `ci.enabled` metadata is true.
The output is a JSON array of arguments, starting after the executable name.

```json
["build","-p","lamp","--locked"]
```

Rename the example crate, then opt it out.

```bash
sed -i 's/name = "lamp"/name = "torch"/' examples/Cargo.toml
zig build run
sed -i 's/enabled = true/enabled = false/' examples/Cargo.toml
zig build run
```

The first run prints `["build","-p","torch","--locked"]`. The second prints
`skipped`. Restore just those two edits and check the original plan again.

```bash
sed -i 's/enabled = false/enabled = true/;s/name = "torch"/name = "lamp"/' examples/Cargo.toml
zig build run
git diff --exit-code -- examples/Cargo.toml
```

Expect the `lamp` plan and an empty diff.

## Use the module

Pin a reviewed commit of this repository as a Zig dependency named
`smithers_cargo`. In the consuming project's `build.zig`, give its root module
the same target and optimization level as the dependency.

```zig
const dep = b.dependency("smithers_cargo", .{ .target = target, .optimize = optimize });
root.addImport("smithers_cargo", dep.module("smithers_cargo"));
```

Import `smithers_cargo` as `cargo`. Supply an arena with a lifetime long
enough for the whole plan. Release the arena on success and on errors.

| Operation | What the caller supplies | Result |
|---|---|---|
| `cargo.readLeaky(arena, text)` | One complete Cargo.toml | Optional package name and a typed metadata table. A workspace may have neither. |
| `facts.matches(filter)` | A separate `std.json.Value` object | A nested subset match. Missing keys fail even if the filter asks for null. |
| `cargo.plan.argsLeaky(arena, rule, opts, selection, mode)` | One validated declaration and one workspace, package or manifest selection | Ordered arguments. Keep the strings in `opts` and `selection` alive for borrowed values. |
| `cargo.plan.binariesLeaky(arena, opts, selections, windows)` | Explicit selections, binary names and whether the host is Windows | Predicted paths in selection order, then binary order. An explicit target overrides the host suffix. |

The [planner](src/plan.zig) supports fetch, build, test, nextest, clippy,
fmt, doc and deny. Use `.@"test"` for the Zig keyword. Specify the config
path for deny. Only fmt reads the mode. Both `.check` and `.execute` request
a formatting check. Only `.write` omits the check arguments.

A manifest selection of `apps/cli/Cargo.toml` with binary `lamp` and profile
`bench` predicts `apps/cli/target/release/lamp` on Linux. An empty selections
slice returns no paths. Use `&.{.workspace}` for one workspace selection.

## Compatibility limits

- Match the [pinned TypeScript planner](https://github.com/smithersai/smithers/blob/bf0dc1736798e17502d6c1eaaf80b99ecd808c6a/packages/smithers/build/targets/src/Cargo.ts).
  The caller handles declaration validation, crate discovery, workspace
  inheritance, set operations, filesystem policy and execution. Plan only
  trusted, validated inputs. Paths and flags are preserved literally.
- Read TOML with a parser depth of 34 and exact JavaScript integers.
  Metadata containers may be 32 levels deep. A nested `constructor`,
  `prototype` or `__proto__` key in metadata fails the read. A date in
  `package.name` yields no name. A quoted date remains a string.
- Pass the filter in JavaScript enumeration order, as produced by
  `JSON.stringify`. Insertion order matters for short-circuiting. A comparison
  may visit 10,000 keys across all branches and descend 32 levels. An array
  cannot equal a separately parsed array. A date matches an empty object
  filter but never its spelling as a string. Integers and floats compare as
  JavaScript numbers.
- Bound the input size at the caller. Parsing allocates the whole manifest
  before comparison. The filter budget only bounds comparisons.

## Verify a checkout

```bash
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
bash tests/starter.sh
```

Expect nine tests in each mode and `PASS original, rename, exclusion and restoration`.
The starter uses a temporary copy. It leaves the example in your checkout intact.

For the reference comparison, add Node.js 24.22.2, curl, OpenSSL and tar.
The [script](tests/compare.sh) downloads two TypeScript files, six manifests
and smol-toml 1.9.1, checks the pinned digests and runs only the extracted
planning functions in a temporary directory.

```bash
bash tests/compare.sh
```

Expect `Reference cases 2054 plans, 432 manifest queries` and two passing
comparison tests. These cover the argument arrays, binary paths, accepted
and rejected manifests, names, metadata matches and filter limits. Error
message wording is outside the comparison.

If the first build cannot fetch a package, check access to GitHub and
retry in a fresh checkout with the same hash. An unexpected plan often
means the example is still edited. Check `git diff -- examples/Cargo.toml`.
From this trial checkout, `rm -rf .zig-cache zig-out zig-pkg` removes local
build products and fetched packages.

## Versioning and license

This is the first public revision. There is no earlier version to upgrade.
Record the chosen commit and package hash together. For a future upgrade,
save the old pair, repeat both checks and compare your own plans. Restoring
the old pair rolls back the dependency. There is no persistent state.

[MIT](LICENSE). The planning rules are adapted from Smithers. Its copyright
notice is retained in the license.
