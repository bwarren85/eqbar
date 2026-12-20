#!/bin/sh
# Builds the Rust core as target/aarch64-apple-darwin/release/libeqcore.a and generates its
# Swift bindings into app/EQBar/Generated/ (gitignored): eqcore.swift, eqcoreFFI.h and
# module.modulemap. Xcode runs this from a Run Script build phase; it also runs on its own.
set -eu
cd "$(dirname "$0")/.."

# Xcode's script environment doesn't include rustup's folder.
export PATH="$HOME/.cargo/bin:$PATH"
# Match the app's deployment target, which Xcode passes in, so the linker doesn't warn.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-27.0}"

target=aarch64-apple-darwin
lib="target/$target/release/libeqcore.a"
staging="target/uniffi-swift"
out="app/EQBar/Generated"

# The library and the bindgen tool are built together for the same target, so their
# dependencies are compiled once.
cargo build --release --target "$target" --lib --bin uniffi-bindgen-swift

bindgen="target/$target/release/uniffi-bindgen-swift"
mkdir -p "$staging" "$out"
"$bindgen" "$lib" "$staging" --swift-sources --headers
# eqcore.swift imports the C side as eqcoreFFI.
"$bindgen" "$lib" "$staging" --modulemap --module-name eqcoreFFI --modulemap-filename module.modulemap

# Copy only what changed, so Xcode doesn't recompile the bindings on every build.
for file in eqcore.swift eqcoreFFI.h module.modulemap; do
    if ! cmp -s "$staging/$file" "$out/$file"; then
        cp "$staging/$file" "$out/$file"
        echo "updated $out/$file"
    fi
done
echo "Built $lib"
