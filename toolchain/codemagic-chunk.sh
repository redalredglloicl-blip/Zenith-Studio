#!/usr/bin/env bash
# Copyright (C) 2026 Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# See NOTICE.md in this directory and LICENSE-AGPL-3.0.txt.
#
# Codemagic chunk runner for the build-69 Swift toolchain.
# Codemagic free plan: 250 Mac mini M2 minutes/month, 120-minute cap per
# build. Each stage therefore runs under a hard time budget; if the budget
# expires mid-build, the partial build tree is packed as a Codemagic
# artifact and the SAME workflow is re-run with RESUME_URL pointing at that
# artifact — ninja/build-script resume incrementally from the restored tree.
# Nothing here enables paid minutes: max_build_duration in codemagic.yaml
# is 110 and BUDGET_MIN defaults to 90, leaving setup/clone/pack headroom.
#
# usage: codemagic-chunk.sh host|ios-llvm|ios-swift
# env:   RESUME_URL  artifact URL of this stage's partial tree (optional)
#        HOST_URL    artifact URL of toolchain-host.tar.zst (ios stages)
#        LLVM_URL    artifact URL of toolchain-ios-llvm.tar.zst (swift)
#        LLVM_LINK_URL artifact URL of link-objects archive (swift)
#        BUDGET_MIN  build budget minutes (default 90)
set -uo pipefail
STAGE=${1:?host|ios-llvm|ios-swift}
ROOT=$(cd "$(dirname "$0")" && pwd)
WORK="$ROOT/work"
UP="$WORK/dist-upload"
BUDGET_MIN=${BUDGET_MIN:-90}
export USE_CCACHE=1 CCACHE_MAX_SIZE=2G
mkdir -p "$UP" "$WORK/logs"

fetch() { # url dest
  [ -n "${1:-}" ] || return 0
  echo "fetch: $2"
  curl -fL --retry 3 -o "$2" "$1" || { echo "ERROR: download failed: $2" >&2; exit 1; }
  ls -lh "$2"
}
restore() { # url archive-name
  [ -n "${1:-}" ] || return 0
  fetch "$1" "$UP/$2"
  bash "$ROOT/ci-pack.sh" unpack "$UP/$2" "$WORK"
  rm -f "$UP/$2"
}

bash "$ROOT/ci-setup.sh" || exit 1
bash "$ROOT/ci-clone-sources.sh" || exit 1

case "$STAGE" in
  host)      restore "${RESUME_URL:-}" chunk-host.tar.zst ;;
  ios-llvm)  restore "${HOST_URL:-}" toolchain-host.tar.zst
             restore "${RESUME_URL:-}" chunk-ios-llvm.tar.zst ;;
  ios-swift) restore "${HOST_URL:-}" toolchain-host.tar.zst
             restore "${LLVM_URL:-}" toolchain-ios-llvm.tar.zst
             restore "${LLVM_LINK_URL:-}" toolchain-ios-llvm-link-objects.tar.zst
             restore "${RESUME_URL:-}" chunk-ios-swift.tar.zst ;;
  *) echo "bad stage $STAGE" >&2; exit 2 ;;
esac

run_budgeted() { # logfile command...
  local log=$1; shift
  python3 - "$BUDGET_MIN" "$log" "$@" <<'PY'
import subprocess, sys, time
budget = int(sys.argv[1]) * 60
log = open(sys.argv[2], "ab")
start = time.time()
p = subprocess.Popen(sys.argv[3:], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
try:
    for line in p.stdout:
        sys.stdout.buffer.write(line); log.write(line)
    rc = p.wait(timeout=max(1, budget - (time.time() - start)))
except subprocess.TimeoutExpired:
    p.terminate()
    try: p.wait(timeout=60)
    except subprocess.TimeoutExpired: p.kill(); p.wait()
    print(f"CHUNK BUDGET EXPIRED after {budget}s — packing partial tree")
    sys.exit(124)
print(f"build exit={rc} elapsed={int(time.time()-start)}s")
sys.exit(rc)
PY
}

pack_partial() {
  case "$STAGE" in
    host)      bash "$ROOT/ci-pack.sh" pack "$UP/chunk-host.tar.zst" "$WORK" build/host ;;
    ios-llvm)  bash "$ROOT/ci-pack.sh" pack "$UP/chunk-ios-llvm.tar.zst" "$WORK" build/ios ;;
    ios-swift) bash "$ROOT/ci-pack.sh" pack "$UP/chunk-ios-swift.tar.zst" "$WORK" build/ios/swift ;;
  esac
  echo "CHUNK_INCOMPLETE stage=$STAGE — re-run this workflow with RESUME_URL=<artifact URL above>" \
    | tee "$UP/CHUNK_INCOMPLETE-$STAGE.txt"
}

case "$STAGE" in
  host)
    run_budgeted "$WORK/logs/host.log" bash "$ROOT/build-host.sh"; rc=$?
    [ $rc -eq 124 ] && { pack_partial; exit 0; }
    [ $rc -eq 0 ] || exit $rc
    test -x "$WORK/build/host/llvm-macosx-arm64/bin/llvm-tblgen" || exit 1
    find "$WORK/build/host" -name '*.o' -delete
    rm -rf "$WORK/src"
    bash "$ROOT/ci-pack.sh" pack "$UP/toolchain-host.tar.zst" "$WORK" build/host
    ;;
  ios-llvm)
    run_budgeted "$WORK/logs/ios-llvm.log" bash "$ROOT/build-ios.sh" ios llvm; rc=$?
    [ $rc -eq 124 ] && { pack_partial; exit 0; }
    [ $rc -eq 0 ] || exit $rc
    bash "$ROOT/build-ios.sh" ios cmark || exit 1
    test -n "$(find "$WORK/build/ios/llvm" -name 'libclang_rt.ios.a' -print -quit)" || exit 1
    bash "$ROOT/ci-link-objects.sh" "$WORK/build/ios/llvm" lld "$WORK" \
      "$WORK/logs/lld-link-objects.txt" || exit 1
    bash "$ROOT/ci-pack.sh" pack-list \
      "$UP/toolchain-ios-llvm-link-objects.tar.zst" "$WORK" \
      "$WORK/logs/lld-link-objects.txt" || exit 1
    find "$WORK/build/ios" -name '*.o' -delete
    rm -rf "$WORK/src" "$WORK/build/host"
    bash "$ROOT/ci-pack.sh" pack "$UP/toolchain-ios-llvm.tar.zst" "$WORK" \
      build/ios/llvm build/ios/cmark
    ;;
  ios-swift)
    run_budgeted "$WORK/logs/ios-swift.log" bash "$ROOT/build-ios.sh" ios swift; rc=$?
    [ $rc -eq 124 ] && { pack_partial; exit 0; }
    [ $rc -eq 0 ] || exit $rc
    test -x "$WORK/build/ios/swift/bin/swift-frontend" || exit 1
    bash "$ROOT/package-toolchain.sh" ios || exit 1
    OUT="$WORK/dist/ResourceDir" bash "$ROOT/make-resource-dir.sh" || exit 1
    test -f "$WORK/dist/ResourceDir/libclang_rt.ios.a.lzfse" || exit 1
    cp "$ROOT/NOTICE.md" "$ROOT/LICENSE-AGPL-3.0.txt" "$WORK/dist/"
    cp -R "$ROOT/third-party-licenses" "$WORK/dist/"
    bash "$ROOT/ci-pack.sh" pack "$UP/ToolchainKit-ios.tar.zst" "$WORK/dist" \
      ToolchainKit.xcframework NOTICE.md LICENSE-AGPL-3.0.txt third-party-licenses
    bash "$ROOT/ci-pack.sh" pack "$UP/ResourceDir.tar.zst" "$WORK/dist" \
      ResourceDir NOTICE.md LICENSE-AGPL-3.0.txt third-party-licenses
    (cd "$UP" && shasum -a 256 ToolchainKit-ios.tar.zst ResourceDir.tar.zst \
      > SHA256SUMS.txt && cat SHA256SUMS.txt)
    ;;
esac
ls -lh "$UP"
echo "STAGE COMPLETE: $STAGE"
