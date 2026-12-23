#!/usr/bin/env bash
# Copyright (C) 2026 Blackpaw Studio (Appwright); modifications Copyright (C) 2026
# Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# Vendored from Appwright (https://github.com/blackpaw-studio/appwright) at commit
# b0fcad5. See NOTICE.md in this directory for attribution and the list of
# modifications, and LICENSE-AGPL-3.0.txt for the full license text.
#
# Assemble work/dist/resource-dir, the clang resource directory Zenith Studio
# ships for on-device Swift builds:
#   clang/include              clang's builtin headers from OUR iOS LLVM build
#                              (build-ios.sh ios llvm, clang-resource-headers)
#   libclang_rt.ios.a.lzfse    OUR compiler-rt builtins archive
#                              (libclang_rt.ios.a, Apache-2.0 with LLVM
#                              Exceptions, built by build-ios.sh ios llvm),
#                              thinned to arm64 and lzfse-compressed.
#
# Zenith modification vs upstream: upstream copied libclang_rt.ios.a and
# libclang_rt.iossim.a out of Xcode's toolchain. We never redistribute Xcode's
# runtime (or any Apple SDK / macro plugin): the archive here is the one our
# own compiler-rt build produced, iOS device slice only, and this script
# fails loudly if that archive is missing instead of falling back to Xcode.
# The raw .a is shipped lzfse-compressed only: a raw ar archive in an IPA
# trips third-party signers that treat every file as Mach-O; the app unpacks
# it to Caches before the first link (same approach as upstream).
#
# usage: make-resource-dir.sh
# env: OUT (default work/dist/resource-dir), LLVM_BUILD (default work/build/ios/llvm)
# Warning: OUT is deleted (rm -rf) and recreated on every run, so point it only
# at a directory this script owns.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-"$ROOT/work/dist/resource-dir"}
LLVM_BUILD=${LLVM_BUILD:-"$ROOT/work/build/ios/llvm"}

command -v compression_tool >/dev/null 2>&1 || {
  echo "ERROR: compression_tool not found (needed for lzfse packing)" >&2; exit 1; }
command -v lipo >/dev/null 2>&1 || {
  echo "ERROR: lipo not found" >&2; exit 1; }

# The headers sit under lib/clang/<major>/include in our LLVM build.
HEADERS=$(ls -d "$LLVM_BUILD"/lib/clang/*/include 2>/dev/null | head -1 || true)
[ -n "$HEADERS" ] || {
  echo "ERROR: no clang headers in $LLVM_BUILD (run build-ios.sh ios llvm)" >&2
  find "$LLVM_BUILD" -maxdepth 4 -type d -name include 2>/dev/null >&2 || true
  exit 1; }
MAJOR=$(basename "$(dirname "$HEADERS")")

# Our compiler-rt archive: prefer the canonical darwin location, otherwise
# search the LLVM build tree. Never look inside Xcode's toolchain.
RT_LIB="$LLVM_BUILD/lib/clang/$MAJOR/lib/darwin/libclang_rt.ios.a"
if [ ! -f "$RT_LIB" ]; then
  RT_LIB=$(find "$LLVM_BUILD" -name 'libclang_rt.ios.a' -print -quit)
fi
[ -n "$RT_LIB" ] && [ -f "$RT_LIB" ] || {
  echo "ERROR: our libclang_rt.ios.a not found under $LLVM_BUILD" >&2
  echo "libclang_rt archives present:" >&2
  find "$LLVM_BUILD" -name 'libclang_rt*.a' -print >&2 || true
  echo "compiler-rt must be enabled in build-ios.sh ios llvm; refusing to use Xcode's copy." >&2
  exit 1; }
echo "resource-dir: clang $MAJOR headers=$HEADERS"
echo "resource-dir: compiler-rt=$RT_LIB ($(stat -f %z "$RT_LIB") bytes, archs: $(lipo -archs "$RT_LIB"))"
lipo -archs "$RT_LIB" | tr ' ' '\n' | grep -qx arm64 || {
  echo "ERROR: $RT_LIB has no arm64 slice" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT/clang"
rsync -a "$HEADERS/" "$OUT/clang/include/"

# Thin to arm64 (the guest only ever links arm64; a fat archive also trips
# signers that sniff CAFEBABE), then lzfse-compress. Verify the round-trip.
TMP_RAW=$(mktemp -t libclang_rt.ios.XXXXXX.a)
TMP_RT=$(mktemp -t libclang_rt.ios.roundtrip.XXXXXX.a)
trap 'rm -f "$TMP_RAW" "$TMP_RT"' EXIT
if [ "$(lipo -archs "$RT_LIB" | wc -w | tr -d ' ')" = 1 ]; then
  cp "$RT_LIB" "$TMP_RAW"
else
  lipo -thin arm64 "$RT_LIB" -output "$TMP_RAW"
fi
echo "resource-dir: libclang_rt.ios.a raw $(stat -f %z "$TMP_RAW") bytes sha256 $(shasum -a 256 "$TMP_RAW" | awk '{print $1}')"
compression_tool -encode -a lzfse -i "$TMP_RAW" -o "$OUT/libclang_rt.ios.a.lzfse"
compression_tool -decode -a lzfse -i "$OUT/libclang_rt.ios.a.lzfse" -o "$TMP_RT"
cmp "$TMP_RAW" "$TMP_RT" || {
  echo "ERROR: lzfse round-trip mismatch for libclang_rt.ios.a" >&2; exit 1; }
echo "resource-dir: libclang_rt.ios.a.lzfse $(stat -f %z "$OUT/libclang_rt.ios.a.lzfse") bytes sha256 $(shasum -a 256 "$OUT/libclang_rt.ios.a.lzfse" | awk '{print $1}')"

echo "resource-dir: $(ls "$OUT/clang/include" | wc -l | tr -d ' ') headers, clang $MAJOR -> $OUT"
find "$OUT" -type f | sort | head -20
du -sh "$OUT"
