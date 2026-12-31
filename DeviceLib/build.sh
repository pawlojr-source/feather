#!/bin/bash
# Builds the device library Quill uses for the iDevice and On-Device install methods:
# jkcoxson/idevice (MIT) with Quill's pairing function added. Needs a Mac with Rust.
set -euo pipefail

VERSION="v0.1.69"
COMMIT="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"

git clone --quiet --depth 1 --branch "$VERSION" https://github.com/jkcoxson/idevice "$WORK/idevice"
cd "$WORK/idevice"
test "$(git rev-parse HEAD)" = "$COMMIT"
cat "$HERE/quill_pairing.rs" >> ffi/src/pairable_host.rs

rustup target add aarch64-apple-ios
cd ffi
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
	IPHONEOS_DEPLOYMENT_TARGET=16.0 \
	cargo build --release --locked --target aarch64-apple-ios --features obfuscate
cd ..

mkdir headers
cp ffi/idevice.h swift/include/module.modulemap headers/
grep -q quill_pairable_host_accept headers/idevice.h
xcodebuild -create-xcframework \
	-library target/aarch64-apple-ios/release/libidevice_ffi.a -headers headers \
	-output IDevice.xcframework

mkdir -p "$HERE/out"
ditto -c -k --sequesterRsrc --keepParent IDevice.xcframework "$HERE/out/IDevice.xcframework.zip"
swift package compute-checksum "$HERE/out/IDevice.xcframework.zip" | tee "$HERE/out/checksum.txt"
