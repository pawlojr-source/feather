#!/bin/bash
# Builds the device library Kwill uses for the iDevice and On-Device install methods:
# jkcoxson/idevice (MIT) with Kwill's pairing function added. Needs a Mac with Rust.
set -euo pipefail

VERSION="v0.1.69"
COMMIT="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"

git clone --quiet --depth 1 --branch "$VERSION" https://github.com/jkcoxson/idevice "$WORK/idevice"
cd "$WORK/idevice"
test "$(git rev-parse HEAD)" = "$COMMIT"
cat "$HERE/kwill_pairing.rs" >> ffi/src/pairable_host.rs

# lets the app choose the pairing code, so it can be shown before opening Settings
python3 - <<'PATCH'
path = "idevice/src/remote_pairing/responder.rs"
text = open(path).read()
for old, new in (
    ("    pub wire_protocol_version: u8,\n",
     "    pub wire_protocol_version: u8,\n    /// Kwill: the code to use instead of a random one\n    pub kwill_code: Option<String>,\n"),
    ("            \"000000\".to_string()\n        } else {",
     "            \"000000\".to_string()\n        } else if let Some(code) = self.host_info.kwill_code.clone() {\n            code\n        } else {"),
):
    assert text.count(old) == 1, old
    text = text.replace(old, new)
if "impl Default for PairableHostInfo" in text:
    head, tail = text.split("impl Default for PairableHostInfo", 1)
    assert tail.count("            wire_protocol_version:") >= 1
    tail = tail.replace("            wire_protocol_version:", "            kwill_code: None,\n            wire_protocol_version:", 1)
    text = head + "impl Default for PairableHostInfo" + tail
open(path, "w").write(text)
PATCH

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
shasum -a 256 "$HERE/out/IDevice.xcframework.zip" | cut -d" " -f1 | tee "$HERE/out/checksum.txt"
