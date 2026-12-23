#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# Shallow-clone the six pinned Swift/LLVM source repositories into
# toolchain/work/src and apply the vendored patches. Pins are the exact
# commits Appwright's release toolchain was built from (swift-6.4.2-RELEASE
# era); every clone is verified against its pin and the script fails loudly
# on any mismatch, so CI can never silently build different sources.
#
# Primary route: depth-1 clone of the release/snapshot tag, then verify HEAD
# starts with the pinned short SHA. Fallback (tag moved or missing): resolve
# the pin to a full SHA via the GitHub API and depth-1 fetch that commit.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
SRC="$ROOT/work/src"
mkdir -p "$SRC"
export GIT_LFS_SKIP_SMUDGE=1
export GIT_TERMINAL_PROMPT=0

# name | github owner/repo | pinned short SHA | tag
REPOS=(
  "swift|swiftlang/swift|83eb12448e4|swift-6.4.2-RELEASE"
  "llvm-project|swiftlang/llvm-project|fb5f84d903a3|swift-6.4.2-RELEASE"
  "swift-corelibs-libdispatch|swiftlang/swift-corelibs-libdispatch|2017c8a|swift-6.4.2-RELEASE"
  "cmark|swiftlang/swift-cmark|924936d0|swift-6.4.x-DEVELOPMENT-SNAPSHOT-2026-09-15-a"
  "swift-syntax|swiftlang/swift-syntax|050f1a346|swift-6.4.x-DEVELOPMENT-SNAPSHOT-2026-11-19-a"
  "swift-experimental-string-processing|swiftlang/swift-experimental-string-processing|7581e7b|swift-6.4.x-DEVELOPMENT-SNAPSHOT-2026-10-23-a"
)

verify_pin() {
  local dest=$1 pin=$2 head
  head=$(git -C "$dest" rev-parse HEAD)
  case "$head" in
    "$pin"*) echo "  HEAD $head matches pin $pin"; return 0 ;;
    *) echo "  HEAD $head does NOT match pin $pin" >&2; return 1 ;;
  esac
}

clone_one() {
  local name=$1 slug=$2 pin=$3 tag=$4
  local dest="$SRC/$name" url="https://github.com/$slug.git"
  echo "== clone $name ($slug) pin=$pin tag=$tag"
  rm -rf "$dest"
  if git clone --depth 1 --single-branch --branch "$tag" "$url" "$dest" \
     && verify_pin "$dest" "$pin"; then
    return 0
  fi
  echo "  tag route failed or pin mismatch; falling back to pinned-commit fetch" >&2
  rm -rf "$dest"
  local auth=()
  [ -n "${GH_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GH_TOKEN")
  local full
  full=$(curl -fsSL "${auth[@]}" -H "Accept: application/vnd.github+json" \
           "https://api.github.com/repos/$slug/commits/$pin" \
         | python3 -c 'import json,sys; print(json.load(sys.stdin)["sha"])')
  case "$full" in
    "$pin"*) echo "  resolved pin $pin -> $full" ;;
    *) echo "ERROR: API resolved $pin to $full, which does not match the pin" >&2; return 1 ;;
  esac
  git init --quiet "$dest"
  git -C "$dest" remote add origin "$url"
  git -C "$dest" fetch --depth 1 origin "$full"
  git -C "$dest" checkout --quiet --detach FETCH_HEAD
  verify_pin "$dest" "$pin"
}

start=$(date +%s)
for entry in "${REPOS[@]}"; do
  IFS='|' read -r name slug pin tag <<< "$entry"
  clone_one "$name" "$slug" "$pin" "$tag"
done
echo "clones done in $(( $(date +%s) - start ))s"
du -sh "$SRC"/* 
df -h "$ROOT" | tail -1

echo "== applying patches"
git -C "$SRC/swift" apply --stat "$ROOT/patches/swift-0001-compiler-swiftsyntax-static-option.patch"
git -C "$SRC/swift" apply "$ROOT/patches/swift-0001-compiler-swiftsyntax-static-option.patch"
git -C "$SRC/llvm-project" apply --stat "$ROOT/patches/llvm-0001-lld-macho-remove-platform-killswitch.patch"
git -C "$SRC/llvm-project" apply "$ROOT/patches/llvm-0001-lld-macho-remove-platform-killswitch.patch"
git -C "$SRC/swift" diff --stat
git -C "$SRC/llvm-project" diff --stat
echo "== sources ready in $SRC"
