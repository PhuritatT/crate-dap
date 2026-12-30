#!/bin/sh
# Run from any directory on a Mac with the macOS 26 SDK.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/test-modules coverage
run=$(mktemp -d "$PWD/.build/tests.XXXXXX")
mkdir -p "$run/fixtures" "$run/screens"
cp -X Resources/Crate.icns "$run/"
swiftc -D CRATE_TEST -enable-bare-slash-regex -swift-version 5 \
  -target "$(uname -m)-apple-macosx26.0" -parse-as-library -j 2 \
  -module-cache-path "$PWD/.build/test-modules" -profile-generate -profile-coverage-mapping \
  Sources/Crate/*.swift Tests/CrateTests/*.swift -o "$run/check"
LLVM_PROFILE_FILE="$run/check.profraw" TMPDIR="$run/fixtures/" "$run/check" "$run"
xcrun llvm-profdata merge -sparse "$run/check.profraw" -o "$run/check.profdata"
xcrun llvm-cov export "$run/check" -instr-profile="$run/check.profdata" -format=lcov \
  Sources/Crate/*.swift > "$run/lcov.info"
cp "$run/lcov.info" coverage/lcov.info
xcrun llvm-cov report "$run/check" -instr-profile="$run/check.profdata" Sources/Crate/*.swift
printf 'Test artifacts in %s\n' "$run"
