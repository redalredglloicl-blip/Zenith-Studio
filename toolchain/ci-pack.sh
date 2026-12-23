#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# Pack/unpack the tar.zst archives that carry build outputs between the
# toolchain CI jobs (and into the GitHub release). Every pack writes a
# sibling .sha256 file and logs size + hash so the release assets can be
# pinned by sha256 downstream.
#
# usage:
#   ci-pack.sh pack      <archive.tar.zst> <base-dir> <path>...
#   ci-pack.sh pack-list <archive.tar.zst> <base-dir> <list-file>
#                        (list-file: one path per line, relative to base-dir;
#                         an empty list produces a valid archive with a marker)
#   ci-pack.sh unpack    <archive.tar.zst> <dest-dir>
set -euo pipefail

cmd=${1:?pack|pack-list|unpack}
case "$cmd" in
  pack)
    archive=$2; base=$3; shift 3
    mkdir -p "$(dirname "$archive")"
    echo "pack: $archive <- $base : $*"
    tar -C "$base" -cf - "$@" | zstd -T0 -3 -f -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
    ;;
  pack-list)
    archive=$2; base=$3; list=$4
    mkdir -p "$(dirname "$archive")"
    if [ -s "$list" ]; then
      echo "pack-list: $archive <- $base ($(wc -l < "$list" | tr -d ' ') files)"
      tar -C "$base" -cf - -T "$list" | zstd -T0 -3 -f -o "$archive.tmp"
    else
      echo "pack-list: $archive (empty list, marker archive)"
      marker=$(mktemp -d)
      echo "no link-input objects" > "$marker/link-objects-empty.txt"
      tar -C "$marker" -cf - link-objects-empty.txt | zstd -T0 -3 -f -o "$archive.tmp"
      rm -rf "$marker"
    fi
    mv "$archive.tmp" "$archive"
    ;;
  unpack)
    archive=$2; dest=$3
    [ -f "$archive" ] || { echo "ERROR: archive not found: $archive" >&2; exit 1; }
    if [ -f "$archive.sha256" ]; then
      echo "unpack: verifying $archive against $archive.sha256"
      (cd "$(dirname "$archive")" && shasum -a 256 -c "$(basename "$archive").sha256")
    fi
    mkdir -p "$dest"
    echo "unpack: $archive -> $dest"
    zstd -d -c "$archive" | tar -xf - -C "$dest"
    du -sh "$dest"/* 2>/dev/null | head -20 || true
    df -h "$dest" | tail -1
    exit 0
    ;;
  *) echo "bad command $cmd" >&2; exit 2 ;;
esac

# Basename only in the .sha256 file, so it verifies wherever the archive
# and its .sha256 sibling are downloaded together.
(cd "$(dirname "$archive")" && shasum -a 256 "$(basename "$archive")" \
  | tee "$(basename "$archive").sha256")
ls -lh "$archive" "$archive.sha256"
