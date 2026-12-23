#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# Publish files as assets of the toolchain GitHub release (created as a
# prerelease on first use), each with its .sha256 sibling so consumers can
# pin by hash. GitHub release assets are capped at 2 GiB per file, so an
# oversized archive is split into <file>.part-* chunks (reassemble with
# `cat <file>.part-* > <file>`, then verify against <file>.sha256).
#
# usage: ci-release.sh <tag> <file>...
# env: GH_TOKEN (required, contents: write)
set -euo pipefail
tag=${1:?tag}; shift
[ "$#" -gt 0 ] || { echo "ERROR: no files to publish" >&2; exit 2; }
[ -n "${GH_TOKEN:-}" ] || { echo "ERROR: GH_TOKEN is not set" >&2; exit 1; }

if ! gh release view "$tag" >/dev/null 2>&1; then
  echo "creating prerelease $tag"
  gh release create "$tag" --prerelease \
    --title "Zenith Studio toolchain (build 69)" \
    --notes "On-device Swift toolchain for Zenith Studio build 69: ToolchainKit.xcframework (ios slice only) + ResourceDir, built in GitHub Actions from pinned swift-6.4.2-RELEASE-era sources with the patches in toolchain/patches. Contains our own compiler-rt libclang_rt.ios.a (lzfse-compressed). Contains NO Apple SDK, NO Apple macro plugins and NO Xcode libclang_rt. Blackpaw/Appwright-derived parts are AGPL-3.0-or-later; see toolchain/NOTICE.md in the repository and the NOTICE.md inside the archives. Verify every asset against its .sha256 file before use."
fi

upload=()
for f in "$@"; do
  [ -f "$f" ] || { echo "ERROR: file not found: $f" >&2; exit 1; }
  # Basename only, so the .sha256 verifies wherever the asset is downloaded.
  [ -f "$f.sha256" ] || (cd "$(dirname "$f")" && shasum -a 256 "$(basename "$f")" > "$(basename "$f").sha256")
  size=$(stat -f %z "$f")
  echo "asset: $f ($size bytes) $(cat "$f.sha256")"
  if [ "$size" -gt 1900000000 ]; then
    echo "  over the 2 GiB release-asset cap: splitting into 1800m parts"
    rm -f "$f".part-*
    split -b 1800m "$f" "$f.part-"
    for part in "$f".part-*; do
      (cd "$(dirname "$part")" && shasum -a 256 "$(basename "$part")" > "$(basename "$part").sha256")
      upload+=("$part" "$part.sha256")
    done
    upload+=("$f.sha256")
  else
    upload+=("$f" "$f.sha256")
  fi
done

echo "uploading ${#upload[@]} files to release $tag"
gh release upload "$tag" "${upload[@]}" --clobber
gh release view "$tag" --json assets \
  --jq '.assets[] | "\(.name) \(.size) bytes \(.url)"'
