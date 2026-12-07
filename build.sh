#!/bin/bash
# Builds docs/tinybrowser.swf from upstream tinybrowser.
#
# Needs: rustup, git, curl, Node.js (for Binaryen from npm), and about 6 GB of
# RAM. The first build takes 15-30 minutes; later ones a few.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BUILD=${BUILD:-$HERE/build}
UPSTREAM=https://github.com/tinybrowser-dev/tinybrowser
COMMIT=f4ff4d372fbe23d220b77bce01843185e9efcc6f
WASI_SDK_VERSION=24
mkdir -p "$BUILD"

# 1. Upstream tinybrowser at the pinned commit, plus the Flash patch.
if [ ! -d "$BUILD/tinybrowser/.git" ]; then
  git clone "$UPSTREAM" "$BUILD/tinybrowser"
  git -C "$BUILD/tinybrowser" checkout "$COMMIT"
  for m in third_party/rquickjs third_party/blitz third_party/html5ever; do
    git -C "$BUILD/tinybrowser" submodule update --init --recursive --depth 1 "$m"
  done
  git -C "$BUILD/tinybrowser" apply "$HERE/patches/tinybrowser-flash.patch"
fi

# 2. wasi-sdk (C compiler for QuickJS, which is linked in but never started).
if [ ! -d "$BUILD/wasi-sdk" ]; then
  curl -fL "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-$WASI_SDK_VERSION/wasi-sdk-$WASI_SDK_VERSION.0-x86_64-linux.tar.gz" \
    | tar xz -C "$BUILD"
  mv "$BUILD/wasi-sdk-$WASI_SDK_VERSION.0-x86_64-linux" "$BUILD/wasi-sdk"
fi

# 3. The engine as a wasm32-wasip1 core module with the flat Flash API.
TOOLCHAIN=$(sed -n 's/^channel = "\(.*\)"/\1/p' "$BUILD/tinybrowser/rust-toolchain.toml")
rustup toolchain install "$TOOLCHAIN" --profile minimal --component rust-src
rustup target add wasm32-wasip1 --toolchain "$TOOLCHAIN"
(cd "$BUILD/tinybrowser" && WASI_SDK="$BUILD/wasi-sdk" RUSTFLAGS="-C target-cpu=mvp" \
  cargo "+$TOOLCHAIN" build -p tinybrowser-wasm --features flash --target wasm32-wasip1 --release)

# 4. Asyncify (Binaryen), so a tick can stop when its time slice is up and carry
#    on next frame (tbhost.yield_now; see flash.rs), then lower 64-bit integers away.
if [ ! -x "$BUILD/node_modules/.bin/wasm-opt" ]; then
  (cd "$BUILD" && npm install --no-save binaryen@132)
fi
FEATURES="--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-reference-types --enable-multivalue --enable-bulk-memory-opt"
"$BUILD/node_modules/.bin/wasm-opt" "$BUILD/tinybrowser/target/wasm32-wasip1/release/tinybrowser_wasm.wasm" \
  $FEATURES --asyncify --pass-arg=asyncify-imports@tbhost.yield_now -O2 -o "$BUILD/tinybrowser-async.wasm"
WASM_OPT="$BUILD/node_modules/.bin/wasm-opt" "$HERE/tools/lower.sh" \
  "$BUILD/tinybrowser-async.wasm" "$BUILD/tinybrowser32.wasm"

# 5. wasm -> SWF.
cargo build --release --manifest-path "$HERE/wasm2swf/Cargo.toml"
"$HERE/wasm2swf/target/release/wasm2swf" "$BUILD/tinybrowser32.wasm" "$HERE/docs/tinybrowser.swf"
echo "Built $HERE/docs/tinybrowser.swf"
