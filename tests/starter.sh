#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R build.zig build.zig.zon src examples "$work/"
# Keep the public example intact while checking edits in an independent tree.
cd "$work"
check() {
  zig build run > result
  printf '%s\n' "$1" | diff -u - result
}
check '["build","-p","lamp","--locked"]'
sed -i 's/name = "lamp"/name = "torch"/' examples/Cargo.toml
check '["build","-p","torch","--locked"]'
sed -i 's/enabled = true/enabled = false/' examples/Cargo.toml
check skipped
sed -i 's/enabled = false/enabled = true/;s/name = "torch"/name = "lamp"/' examples/Cargo.toml
check '["build","-p","lamp","--locked"]'
echo "PASS original, rename, exclusion and restoration"
