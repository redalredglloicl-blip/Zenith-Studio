#!/usr/bin/env bash
# Copyright (C) 2026 Blackpaw Studio (Appwright); modifications Copyright (C) 2026
# Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# Vendored from Appwright (https://github.com/blackpaw-studio/appwright) at commit
# b0fcad5. See NOTICE.md in this directory for attribution and the list of
# modifications, and LICENSE-AGPL-3.0.txt for the full license text.
# Host (macOS arm64) build of LLVM+clang+lld, cmark and swift-frontend
# at swift-6.4.2-RELEASE. Provides tablegens + native tools for the iOS
# cross-build (build-ios.sh). Zenith Studio build 69 runs this in GitHub
# Actions (job "host"); only the iOS device slice is built downstream.
# Layout: this script lives in toolchain/, sources in toolchain/work/src,
# build output in toolchain/work/build/host.
#
# usage: build-host.sh [--dry-run]   (dry run writes notes/host-cmake.txt)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
export SWIFT_BUILD_ROOT="$ROOT/work/build"
# CMake 4 dropped compatibility with cmake_minimum_required < 3.5.
export CMAKE_POLICY_VERSION_MINIMUM=3.5

ARGS=(
  --release --no-assertions
  --build-subdir=host
  --skip-ios --skip-tvos --skip-watchos --skip-xros
  --skip-build-osx --build-swift-dynamic-stdlib=0 --build-swift-static-stdlib=0
  --build-swift-dynamic-sdk-overlay=0
  --build-swift-libexec=0 --build-swift-remote-mirror=0
  --skip-early-swift-driver --skip-early-swiftsyntax
  --skip-build-benchmarks --skip-build-compiler-rt
  --skip-test-swift --no-llvm-include-tests
  --build-lld
  # 6.4.2 refuses to build without Swift-in-Swift (PassManager.cpp #error);
  # build SwiftCompilerSources with Xcode's swiftc.
  --bootstrapping=hosttools
  --llvm-targets-to-build=AArch64
  # --extra-cmake-options is appended below (ccache-aware).
)

# ccache is a pure speed-up for CI re-runs; USE_CCACHE=0 disables it.
EXTRA_CMAKE="-DSWIFT_BUILD_SWIFT_SYNTAX=ON -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF -DSWIFT_BUILD_SOURCEKIT=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_TERMINFO=OFF"
if [ "${USE_CCACHE:-0}" = 1 ] && command -v ccache >/dev/null 2>&1; then
  EXTRA_CMAKE="$EXTRA_CMAKE -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache"
  echo "build-host: ccache enabled ($(ccache --version | head -1))"
fi
ARGS+=("--extra-cmake-options=$EXTRA_CMAKE")

mkdir -p "$ROOT/work/notes"
echo "build-host: start $(date -u +%FT%TZ) cores=$(sysctl -n hw.ncpu 2>/dev/null || echo '?')"
df -h "$ROOT" | tail -1
cd "$ROOT/work/src/swift"
if [ "${1:-}" = --dry-run ]; then
  ./utils/build-script "${ARGS[@]}" --dry-run > "$ROOT/work/notes/host-cmake.txt" 2>&1
  echo "wrote work/notes/host-cmake.txt"
else
  ./utils/build-script "${ARGS[@]}"
fi
