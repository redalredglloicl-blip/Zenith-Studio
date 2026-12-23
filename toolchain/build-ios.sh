#!/usr/bin/env bash
# Copyright (C) 2026 Blackpaw Studio (Appwright); modifications Copyright (C) 2026
# Zenith Studio contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# Vendored from Appwright (https://github.com/blackpaw-studio/appwright) at commit
# b0fcad5. See NOTICE.md in this directory for attribution and the list of
# modifications, and LICENSE-AGPL-3.0.txt for the full license text.
# Cross-build LLVM+clang+lld+compiler-rt, cmark and swift-frontend as static
# libraries + executables for arm64 iOS (device), reusing the host build's
# tablegens/native tools. Zenith Studio build 69 builds the ios slice only
# (the iossim variant is retained from upstream but unused in CI).
# compiler-rt builtins are enabled in the LLVM build so we produce our own
# libclang_rt.ios.a (Apache-2.0 with LLVM Exceptions) instead of
# redistributing Xcode's runtime. No Apple SDK or macro plugins are copied
# anywhere by this script.
# Layout: this script lives in toolchain/, sources in toolchain/work/src,
# build output in toolchain/work/build/<variant>.
#
# usage: build-ios.sh <iossim|ios> [llvm|cmark|swift|all] [configure|build|all]
set -euo pipefail

VARIANT=${1:?iossim|ios}
WHAT=${2:-all}
PHASE=${3:-all}
ROOT=$(cd "$(dirname "$0")" && pwd)
SRC="$ROOT/work/src"
HOST="$ROOT/work/build/host"
OUT="$ROOT/work/build/$VARIANT"
MIN_OS=17.0
# CI runners have few cores and little RAM: default to the core count.
JOBS="-j${JOBS_N:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
export CMAKE_POLICY_VERSION_MINIMUM=3.5

case "$VARIANT" in
  iossim) SYSROOT=iphonesimulator; TRIPLE=arm64-apple-ios$MIN_OS-simulator; SWIFT_SDK=IOS_SIMULATOR ;;
  ios)    SYSROOT=iphoneos;        TRIPLE=arm64-apple-ios$MIN_OS;           SWIFT_SDK=IOS ;;
  *) echo "bad variant $VARIANT" >&2; exit 2 ;;
esac

HOST_LLVM_BIN="$HOST/llvm-macosx-arm64/bin"
HOST_SWIFT_BIN="$HOST/swift-macosx-arm64/bin"
TC_BIN="$(dirname "$(xcrun -f clang)")"

COMMON=(
  -G Ninja
  -DCMAKE_MAKE_PROGRAM="$(command -v ninja)"
  -DCMAKE_C_COMPILER="$TC_BIN/clang" -DCMAKE_CXX_COMPILER="$TC_BIN/clang++"
  # LLVM's own cmake/platforms/iOS.cmake and Swift's CMake gate Apple-linker
  # logic on CMAKE_SYSTEM_NAME=Darwin (CMake's "iOS" makes LLVM pass ELF
  # flags like -Wl,--gc-sections). So: Darwin + iOS sysroot + explicit
  # -target; explicit SYSTEM_NAME also turns on CMAKE_CROSSCOMPILING.
  -DCMAKE_SYSTEM_NAME=Darwin
  -DCMAKE_OSX_SYSROOT="$(xcrun --show-sdk-path --sdk $SYSROOT)"
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_OSX_DEPLOYMENT_TARGET=
  -DCMAKE_BUILD_TYPE=Release
  -DBUILD_SHARED_LIBS=OFF
  "-DCMAKE_C_FLAGS=-target $TRIPLE -Wno-unknown-warning-option -fno-stack-protector"
  "-DCMAKE_CXX_FLAGS=-target $TRIPLE -Wno-unknown-warning-option -fno-stack-protector"
  "-DCMAKE_ASM_FLAGS=-target $TRIPLE"
  -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
  "-DCMAKE_IGNORE_PATH=/usr/lib;/usr/local/lib;/lib;/opt/homebrew/lib"
  -DPKG_CONFIG_EXECUTABLE=/usr/bin/false
)

if [ "${USE_CCACHE:-0}" = 1 ] && command -v ccache >/dev/null 2>&1; then
  COMMON+=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
  echo "build-ios: ccache enabled ($(ccache --version | head -1))"
fi

LLVM_ARGS=(
  -S "$SRC/llvm-project/llvm" -B "$OUT/llvm"
  "-DLLVM_ENABLE_PROJECTS=clang;lld;compiler-rt"
  -DLLVM_ENABLE_RUNTIMES=
  # Our own compiler-rt builtins for iOS (libclang_rt.ios.a). Everything
  # except builtins is off; only the iOS platform is enabled so the
  # cross-compile flags in COMMON cannot leak into a macOS/simulator build.
  -DCOMPILER_RT_BUILD_BUILTINS=ON
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF
  -DCOMPILER_RT_BUILD_LIBFUZZER=OFF -DCOMPILER_RT_BUILD_PROFILE=OFF
  -DCOMPILER_RT_BUILD_MEMPROF=OFF -DCOMPILER_RT_BUILD_ORC=OFF
  -DCOMPILER_RT_BUILD_GWP_ASAN=OFF -DCOMPILER_RT_BUILD_CRT=OFF
  -DCOMPILER_RT_ENABLE_IOS=ON -DCOMPILER_RT_ENABLE_OSX=OFF
  -DCOMPILER_RT_ENABLE_TVOS=OFF -DCOMPILER_RT_ENABLE_WATCHOS=OFF
  -DCOMPILER_RT_ENABLE_XROS=OFF
  # One link at a time: parallel links of lld/swift-frontend OOM small runners.
  -DLLVM_PARALLEL_LINK_JOBS=1
  -DLLVM_TARGETS_TO_BUILD=AArch64 -DLLVM_TARGET_ARCH=AArch64
  -DLLVM_HOST_TRIPLE=$TRIPLE -DLLVM_DEFAULT_TARGET_TRIPLE=$TRIPLE
  -DLLVM_NATIVE_TOOL_DIR="$HOST_LLVM_BIN"
  -DLLVM_TABLEGEN="$HOST_LLVM_BIN/llvm-tblgen"
  -DCLANG_TABLEGEN="$HOST_LLVM_BIN/clang-tblgen"
  -DLLVM_ENABLE_ASSERTIONS=OFF
  # CLANG_BUILD_TOOLS=ON only so the `clang` target exists (swift's
  # libSwiftScan add_dependencies on it); we never build it.
  -DLLVM_BUILD_TOOLS=OFF -DCLANG_BUILD_TOOLS=ON
  -DLLVM_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF -DLLVM_INCLUDE_UTILS=OFF
  -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF
  -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBPFM=OFF
  -DLLVM_ENABLE_PLUGINS=OFF -DLLVM_ENABLE_MODULES=OFF
  -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF
  -DLLVM_TOOL_SWIFT_BUILD=OFF
)

CMARK_ARGS=(
  -S "$SRC/cmark" -B "$OUT/cmark"
  -DCMARK_THREADING=ON -DCMARK_TESTS=OFF -DCMARK_SHARED=OFF -DBUILD_TESTING=OFF
)

SWIFT_ARGS=(
  -S "$SRC/swift" -B "$OUT/swift"
  -DLLVM_DIR="$OUT/llvm/lib/cmake/llvm"
  -DClang_DIR="$OUT/llvm/lib/cmake/clang"
  -DSWIFT_PATH_TO_CMARK_SOURCE="$SRC/cmark"
  -DSWIFT_PATH_TO_CMARK_BUILD="$OUT/cmark"
  -DSWIFT_PATH_TO_LIBDISPATCH_SOURCE="$SRC/swift-corelibs-libdispatch"
  -DSWIFT_PATH_TO_STRING_PROCESSING_SOURCE="$SRC/swift-experimental-string-processing"
  -DSWIFT_PATH_TO_SWIFT_SYNTAX_SOURCE="$SRC/swift-syntax"
  -DSWIFT_HOST_VARIANT=$SYSROOT
  -DSWIFT_HOST_VARIANT_SDK=$SWIFT_SDK
  -DSWIFT_HOST_VARIANT_ARCH=arm64
  -DSWIFT_HOST_TRIPLE=$TRIPLE
  -DSWIFT_SDKS=$SWIFT_SDK
  -DSWIFT_DARWIN_DEPLOYMENT_VERSION_IOS=$MIN_OS
  -DSWIFT_INCLUDE_TOOLS=ON
  -DSWIFT_BUILD_STDLIB=OFF -DSWIFT_BUILD_SDK_OVERLAY=OFF
  -DSWIFT_BUILD_DYNAMIC_STDLIB=OFF -DSWIFT_BUILD_STATIC_STDLIB=OFF
  -DSWIFT_BUILD_DYNAMIC_SDK_OVERLAY=OFF -DSWIFT_BUILD_STATIC_SDK_OVERLAY=OFF
  -DSWIFT_BUILD_SOURCEKIT=OFF -DSWIFT_BUILD_REMOTE_MIRROR=OFF
  -DSWIFT_BUILD_LIBEXEC=OFF -DSWIFT_BUILD_EXAMPLES=OFF
  -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF
  # Swift-in-Swift is mandatory in 6.4.2 and swift-syntax is required to
  # even parse the macro declarations in Swift.swiftinterface; both are
  # compiled by Xcode's swiftc for the iOS target (HOSTTOOLS), swift-syntax
  # as static libs (patches/swift-0001).
  -DSWIFT_ENABLE_SWIFT_IN_SWIFT=ON -DBOOTSTRAPPING_MODE=HOSTTOOLS
  -DCMAKE_Swift_COMPILER="$TC_BIN/swiftc" -DCMAKE_Swift_COMPILER_TARGET=$TRIPLE
  -DSWIFT_BUILD_SWIFT_SYNTAX=ON -DSWIFT_COMPILER_SWIFTSYNTAX_SHARED=OFF
  -DSWIFT_ENABLE_EXPERIMENTAL_STRING_PROCESSING=ON
  -DSWIFT_ENABLE_EXPERIMENTAL_CONCURRENCY=ON
  -DSWIFT_ENABLE_EXPERIMENTAL_DISTRIBUTED=ON
  -DSWIFT_ENABLE_EXPERIMENTAL_OBSERVATION=ON
  -DSWIFT_ENABLE_EXPERIMENTAL_CXX_INTEROP=ON
  -DSWIFT_ENABLE_DISPATCH=ON
  -DLLVM_ENABLE_ASSERTIONS=OFF
  -DSWIFT_NATIVE_LLVM_TOOLS_PATH="$HOST_LLVM_BIN"
  -DLLVM_TABLEGEN="$HOST_LLVM_BIN/llvm-tblgen" -DCLANG_TABLEGEN="$HOST_LLVM_BIN/clang-tblgen"
  -DSWIFT_NATIVE_CLANG_TOOLS_PATH="$HOST_LLVM_BIN"
  -DSWIFT_NATIVE_SWIFT_TOOLS_PATH="$HOST_SWIFT_BIN"
  -DSWIFT_LIPO="$TC_BIN/lipo"
  -DLLVM_PARALLEL_LINK_JOBS=1
)

configure() { cmake "${COMMON[@]}" "$@"; }

run() {
  local name=$1; shift
  if [ "$PHASE" != build ]; then
    configure "$@"
  fi
  if [ "$PHASE" != configure ]; then
    case $name in
      # Every static lib (Swift links a subset), clang's builtin headers, and
      # the lld executable, whose link proves the static lld/LLVM lib set.
      llvm)  ninja -C "$OUT/llvm" $JOBS clang-resource-headers lld \
               $(ninja -C "$OUT/llvm" -t targets all | awk -F: '/^lib\/lib[A-Za-z0-9_]+\.a:/{print $1}' | sort -u)
             # Build our compiler-rt builtins. The exact ninja target name
             # varies by LLVM version (clang_rt.ios, builtins, compiler-rt),
             # so discover it, then fail loudly if no libclang_rt.ios.a came
             # out: make-resource-dir.sh must never fall back to Xcode's copy.
             RT_TARGETS=$(ninja -C "$OUT/llvm" -t targets all |
               awk -F: '/^(clang_rt\.ios[^:]*|builtins|compiler-rt):/{print $1}' | sort -u)
             echo "compiler-rt targets: ${RT_TARGETS:-<none>}"
             if [ -n "$RT_TARGETS" ]; then
               # shellcheck disable=SC2086
               ninja -C "$OUT/llvm" $JOBS $RT_TARGETS
             fi
             echo "libclang_rt archives produced:"
             find "$OUT/llvm" -name 'libclang_rt*.a' -print
             if [ -z "$(find "$OUT/llvm" -name 'libclang_rt.ios.a' -print -quit)" ]; then
               echo "ERROR: compiler-rt did not produce libclang_rt.ios.a under $OUT/llvm" >&2
               echo "compiler-rt-ish ninja targets were:" >&2
               ninja -C "$OUT/llvm" -t targets all | grep -iE 'clang_rt|builtins|compiler-rt' >&2 || true
               exit 1
             fi ;;
      cmark) ninja -C "$OUT/cmark" $JOBS ;;
      swift) ninja -C "$OUT/swift" $JOBS swift-frontend ;;
    esac
  fi
}

echo "build-ios: variant=$VARIANT what=$WHAT phase=$PHASE jobs=$JOBS start $(date -u +%FT%TZ)"
df -h "$ROOT" | tail -1
mkdir -p "$OUT"
case $WHAT in
  llvm)  run llvm "${LLVM_ARGS[@]}" ;;
  cmark) run cmark "${CMARK_ARGS[@]}" ;;
  swift) run swift "${SWIFT_ARGS[@]}" ;;
  all)   run llvm "${LLVM_ARGS[@]}"; run cmark "${CMARK_ARGS[@]}"; run swift "${SWIFT_ARGS[@]}" ;;
  *) echo "bad target $WHAT" >&2; exit 2 ;;
esac
