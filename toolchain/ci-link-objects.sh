#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# List the .o inputs of a ninja target's final link command, as paths
# relative to a work root. The ios-llvm CI job packs its build tree minus
# objects to keep the artifact small, but package-toolchain.sh (ios-swift
# job) merges the lld link inputs, so those few .o files must travel along.
#
# usage: ci-link-objects.sh <build-dir> <target> <work-root> <output-list>
set -euo pipefail
build_dir=$1 target=$2 work_root=$3 out=$4
mkdir -p "$(dirname "$out")"
: > "$out"
(cd "$build_dir" && ninja -t commands "$target" | tail -1 | tr ' ' '\n' \
  | grep -E '\.o$' || true) | while read -r p; do
  case "$p" in
    /*) abs=$p ;;
    *)  abs="$build_dir/$p" ;;
  esac
  case "$abs" in
    "$work_root"/*) echo "${abs#"$work_root"/}" >> "$out" ;;
    *) echo "WARNING: link object outside work root, skipped: $abs" >&2 ;;
  esac
done
sort -u "$out" -o "$out"
echo "link objects for $target: $(wc -l < "$out" | tr -d ' ')"
cat "$out"
# Every listed object must exist now, or the later packaging job would fail.
while read -r rel; do
  [ -f "$work_root/$rel" ] || { echo "ERROR: link object missing: $work_root/$rel" >&2; exit 1; }
done < "$out"
