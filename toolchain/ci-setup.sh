#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# CI runner preparation for the build-69 toolchain jobs: select Xcode 27,
# prune disk (other Xcodes + simulator runtimes are tens of GB and the
# Swift/LLVM sources + build trees need the room), install missing build
# tools, and log the machine so failures are diagnosable from the log alone.
# Fails loudly if no Xcode 27 is present: building with an older Xcode would
# silently produce a toolchain mismatched with the iOS 27 SDK on device.
set -euo pipefail

echo "== ci-setup: start $(date -u +%FT%TZ)"
sw_vers || true
echo "cores=$(sysctl -n hw.ncpu) mem_bytes=$(sysctl -n hw.memsize)"
df -h / | tail -1
ls -d /Applications/Xcode*.app 2>/dev/null || echo "no /Applications/Xcode*.app found"

XCODE=$(ls -d /Applications/Xcode_27*.app 2>/dev/null | sort -V | tail -1 || true)
if [ -z "$XCODE" ]; then
  echo "ERROR: no Xcode 27 found under /Applications (need Xcode_27*.app)." >&2
  echo "Installed Xcodes:" >&2
  ls -d /Applications/Xcode*.app >&2 2>/dev/null || echo "  <none>" >&2
  echo "Refusing to build the toolchain with a mismatched Xcode." >&2
  exit 1
fi
echo "selected Xcode: $XCODE"
xcode-select 2>/dev/null || sudo xcode-select -s "$XCODE/Contents/Developer"
export DEVELOPER_DIR="$XCODE/Contents/Developer"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
fi
xcodebuild -version
echo "iphoneos SDK: $(xcrun --sdk iphoneos --show-sdk-version) at $(xcrun --sdk iphoneos --show-sdk-path)"
xcrun clang --version | head -1
xcrun swiftc --version | head -2

echo "== ci-setup: pruning disk (other Xcodes, simulator runtimes)"
for app in /Applications/Xcode*.app; do
  [ -e "$app" ] || continue
  if [ "$app" != "$XCODE" ]; then
    echo "deleting $app"
    sudo rm -rf "$app"
  fi
done
xcrun simctl shutdown all >/dev/null 2>&1 || true
sudo rm -rf /Library/Developer/CoreSimulator/Profiles/Runtimes/* \
            /Library/Developer/CoreSimulator/Caches/* \
            "$HOME/Library/Developer/CoreSimulator"/* 2>/dev/null || true
df -h / | tail -1

echo "== ci-setup: build tools"
missing=()
for tool in cmake ninja zstd ccache; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "installing via brew: ${missing[*]}"
  brew install --quiet "${missing[@]}"
fi
for tool in cmake ninja zstd ccache python3 rsync compression_tool lipo libtool; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "$tool: $(command -v "$tool")"
  else
    echo "ERROR: required tool missing: $tool" >&2
    exit 1
  fi
done
cmake --version | head -1
ninja --version
zstd --version
ccache --version | head -1
command -v gh >/dev/null 2>&1 && gh --version | head -1 || echo "gh: not present (ok on Codemagic)"
python3 --version

if [ "${USE_CCACHE:-0}" = 1 ]; then
  ccache --max-size="${CCACHE_MAX_SIZE:-5G}"
  ccache --set-config=compression=true
  ccache -z >/dev/null
  ccache -s | head -20 || true
fi

echo "== ci-setup: done $(date -u +%FT%TZ)"
df -h / | tail -1
