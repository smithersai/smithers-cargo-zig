#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
revision=bf0dc1736798e17502d6c1eaaf80b99ecd808c6a
base="https://raw.githubusercontent.com/smithersai/smithers/$revision"
cp tests/{compare.zig,compare.mjs,vectors.mjs,manifests.sha256} "$scratch/"
(
  cd "$scratch"
  curl --retry 3 -fsSL "$base/packages/smithers/build/targets/src/Cargo.ts" -o Cargo.ts
  curl --retry 3 -fsSL "$base/packages/smithers/build/targets/src/internal/CargoPlatform.ts" -o CargoPlatform.ts
  sha256sum -c <<'CHECKS'
f47dc1144b46774872eaef10c9351f7b9eef08a791b60d2c5c42a88d7cd48766  Cargo.ts
86662f79c4b638db25fb3df1755e1ca7af0706ff2f054b5e118f0aaf0de2f273  CargoPlatform.ts
CHECKS
  while read -r sum file; do
    mkdir -p "$(dirname "$file")"
    curl --retry 3 -fsSL "$base/$file" -o "$file"
  done < manifests.sha256
  sha256sum -c manifests.sha256
  curl --retry 3 -fsSL https://registry.npmjs.org/smol-toml/-/smol-toml-1.9.1.tgz -o toml.tgz
  test "$(openssl dgst -sha512 -binary toml.tgz | openssl base64 -A)" = j7WyPdf0CJoutMzMoPLF/bVXHtKZIT9Rb4eGeEbWw8X2t5oirjPgpL+OpaENZrILYaXqYwnVH+qgUwVbl+pUJQ==
  mkdir -p node_modules/smol-toml
  tar xzf toml.tgz -C node_modules/smol-toml --strip-components=1
  node compare.mjs
)
zig build --fetch=needed
toml=zig-pkg/smol_toml-0.1.0-2fE1rGHUAAB1UpQUrYSyh96wn3OfpbiMfHKSHvP_4pit
zig test --dep smithers_cargo -Mroot="$scratch/compare.zig" \
  --dep smol_toml -Msmithers_cargo=src/root.zig -Msmol_toml="$toml/src/root.zig"
