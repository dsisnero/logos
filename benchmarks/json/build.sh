#!/usr/bin/env bash
# Run from the repo root. Use the exact token declaration from the pinned Rust example.
set -euo pipefail
work="$PWD/temp/json-qualification"
mkdir -p "$work/benchmarks/rust/src"
ln -sfn "$PWD/logos_rust" "$work/logos_rust"
cp benchmarks/rust/{Cargo.toml,Cargo.lock} "$work/benchmarks/rust/"
sed -n '/^\/\* ANCHOR: tokens \*\//,/^\/\* ANCHOR_END: tokens \*\//p' logos_rust/examples/json.rs > "$work/benchmarks/rust/src/main.rs"
cat benchmarks/json/driver.rs >> "$work/benchmarks/rust/src/main.rs"
CARGO_TARGET_DIR="$work/target" cargo build --locked --release --manifest-path "$work/benchmarks/rust/Cargo.toml"
crystal eval 'require "./examples/lexers/json"; Token.write_prebuild_manifest(STDOUT, resolve_priorities: true)' > "$work/manifest.json"
crystal run src/logos_codegen.cr -- --manifest "$work/manifest.json" --out temp/generated_json_lexer.cr
crystal build --release benchmarks/json/lexer.cr -o "$work/crystal"
python3 benchmarks/json/verify.py "$work/crystal" "$work/target/release/logos-rust-baseline"
