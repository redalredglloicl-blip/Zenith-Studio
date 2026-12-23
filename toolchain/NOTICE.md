# Toolchain notices — Zenith Studio build 69

Zenith Studio's on-device Swift toolchain (ToolchainKit: an in-process
swift-frontend + lld Mach-O linker, iOS device slice only) ships in build 69
as a **prebuilt binary** (see below); building it from source in GitHub
Actions from the scripts in this directory remains the backup route. This
file records where both routes came from, under what license, and exactly
what we changed.

## Prebuilt route (what build 69 actually ships)

Build 69 does not wait for the from-source CI. `scripts/fetch_toolchain.py`
downloads two pinned assets from **LiveContainerSwift** by **ruri1208**,
release `5.0.0_beta` (<https://github.com/ruri1208/LiveContainerSwift>,
AGPL-3.0; ToolchainKit there derives from Appwright / Blackpaw Studio,
AGPL-3.0 — see Attribution below), verifies each SHA-256 against
`dependencies.lock.json` (`toolchainKit.assets`), extracts **only**:

- `LiveContainerSwift-Toolchain-dylibs/libToolchainKit.dylib`
  → `ToolchainKit.framework/ToolchainKit` (arm64, minOS 17.0, exports
  `otc_frontend` / `otc_link` / `otc_link_can_run_again`), and
- `ResourceDir/clang/**` → `ToolchainKit.framework/ResourceDir/clang/**`,

and assembles `Vendor/ToolchainKit.xcframework` (ios-arm64) from them.
Stripped — never extracted, never shipped: the `Macro/` folder (Apple's
closed macro plugins, incl. `libSwiftUIMacros.dylib`), 
`libclang_rt.ios_dynamic.dylib`, and `ResourceDir/libclang_rt.ios.a`
(provenance unknown, likely Xcode's). No Apple SDK ships either; the user
downloads it in the app with their own Apple ID. Without macro plugins,
`@State` / `@Observable` / `#Preview` / `@Model` are out of scope for
build 69 (templates use `@StateObject`). Corresponding source:
<https://github.com/ruri1208/LiveContainerSwift> and
<https://github.com/blackpaw-studio/appwright>; the in-app copy of this
notice is `Resources/ThirdPartyNotices/LiveContainerSwift-NOTICE.txt`
(Settings → Acknowledgements). ToolchainKit's minOS is 17.0 while Studio
itself supports iOS 15.0: on iOS 15/16 `dlopen` fails, Swift building
reports ToolchainKit unavailable, and the rest of Studio is unaffected.

The rest of this file documents the from-source backup route.

## Attribution

The build scripts, patches and shim in this directory are vendored from
**Appwright** by **Blackpaw Studio**
(<https://github.com/blackpaw-studio/appwright>), commit `b0fcad5`
("chore: SDK index for Xcode 27.3 (27C47) (#22)"):

| Here | Upstream |
|---|---|
| `build-host.sh` | `scripts/build-host.sh` |
| `build-ios.sh` | `scripts/build-ios.sh` |
| `package-toolchain.sh` | `scripts/package-toolchain.sh` |
| `make-resource-dir.sh` | `scripts/make-resource-dir.sh` |
| `patches/*.patch` | `patches/*.patch` (verbatim) |
| `ToolchainShim.h`, `ToolchainShim.cpp` | `host/Toolchain/ToolchainShim.h`, `host/Toolchain/ToolchainShim.cpp` |

Per Appwright's `NOTICE`, source files written by Blackpaw Studio (everything
outside its `vendor/`) are available under **AGPL-3.0-or-later**. No
LiveContainer code (the part that makes Appwright's combined binary
AGPL-3.0-only) is included in these scripts; the prebuilt ToolchainKit
binary that build 69 ships comes from LiveContainerSwift under AGPL-3.0
(see Prebuilt route above). The full AGPL text is in
`LICENSE-AGPL-3.0.txt` in this directory, and every vendored file carries an
AGPL-3.0-or-later header. The CI helper scripts (`ci-*.sh`) and
`toolchain-ci.yml` are Zenith-authored and likewise AGPL-3.0-or-later.

The compiler itself is built from unmodified upstream sources (plus the two
patches above) at the commits Appwright's release toolchain used:

| Repository | Pin | License |
|---|---|---|
| `swiftlang/swift` | `83eb12448e4` (`swift-6.4.2-RELEASE`) | Apache-2.0 |
| `swiftlang/llvm-project` | `fb5f84d903a3` (`swift-6.4.2-RELEASE`) | Apache-2.0 with LLVM Exceptions |
| `swiftlang/swift-corelibs-libdispatch` | `2017c8a` (`swift-6.4.2-RELEASE`) | Apache-2.0 |
| `swiftlang/swift-cmark` (as `cmark/`) | `924936d0` | BSD-2-Clause / MIT parts |
| `swiftlang/swift-syntax` | `050f1a346` | Apache-2.0 |
| `swiftlang/swift-experimental-string-processing` | `7581e7b` | Apache-2.0 |

License texts for Swift, LLVM (which also covers clang, lld and compiler-rt),
cmark-gfm and swift-syntax are in `third-party-licenses/` and are packed into
the published ToolchainKit archive alongside this file.

## Modifications vs upstream

1. **Layout.** Scripts live in `toolchain/` (upstream: `scripts/` + repo
   root). `ROOT` is now the `toolchain/` directory itself; sources are in
   `toolchain/work/src`, build output in `toolchain/work/build`, results in
   `toolchain/work/dist`. `ToolchainShim.*` sits next to the scripts
   (upstream: `host/Toolchain/`). `work/` is gitignored.
2. **Our own compiler-rt (no Xcode runtime redistribution).** Upstream
   `make-resource-dir.sh` copied `libclang_rt.ios.a` and
   `libclang_rt.iossim.a` out of Xcode's toolchain. We do not redistribute
   Xcode's runtime: `build-ios.sh` now enables compiler-rt builtins in the
   iOS LLVM build (`-DLLVM_ENABLE_PROJECTS=clang;lld;compiler-rt`,
   builtins only, iOS platform only, sanitizers/xray/libfuzzer/profile/
   memprof/orc/gwp-asan/crt off), producing our own `libclang_rt.ios.a`
   (Apache-2.0 with LLVM Exceptions). The build fails loudly if that archive
   is not produced, and `make-resource-dir.sh` takes the archive (and the
   clang builtin headers) only from our LLVM build tree, thins it to arm64,
   lzfse-compresses it to `libclang_rt.ios.a.lzfse` (raw `.a` archives in an
   IPA trip third-party signers; the app unpacks it before linking), and
   verifies the lzfse round-trip. There is no fallback to Xcode's copy.
3. **iOS device slice only.** CI builds and packages only the `ios` slice
   (`build-ios.sh ios …`, `package-toolchain.sh ios`); no simulator slice and
   no `libclang_rt.iossim.a` are produced or shipped. (The upstream `iossim`
   code paths remain in the scripts but are unused.)
4. **No Apple SDK, no macro plugins.** Nothing here copies or redistributes
   an Apple SDK or Apple's macro plugins (`@Observable`, `#Preview`, …) or
   the in-process plugin server. On-device builds therefore compile without
   macro-plugin flags; templates must avoid macro-dependent APIs such as
   `@Observable` (e.g. use `@StateObject`/`ObservableObject` instead).
5. **CI hardening (no behaviour change to the toolchain itself).**
   AGPL headers; `JOBS` defaults to the runner core count;
   `-DLLVM_PARALLEL_LINK_JOBS=1` to avoid OOM on small runners; optional
   ccache compiler launcher when `USE_CCACHE=1`; start-time/disk logging;
   `package-toolchain.sh` lists the xcframework contents and slice archs;
   `make-resource-dir.sh` logs raw/compressed sizes and sha256 hashes.
6. **CI plumbing (new files).** `ci-setup.sh` (select Xcode 27, prune other
   Xcodes/simulator runtimes, install cmake/ninja/zstd/ccache),
   `ci-clone-sources.sh` (shallow pinned clones of the six repositories
   above, pin verification, patch application), `ci-pack.sh` (tar.zst +
   sha256 pack/unpack between jobs), `ci-link-objects.sh` (lld link-input
   objects that must travel with the objects-pruned LLVM tree),
   `ci-release.sh` (publish sha256-pinned release assets, splitting any
   asset over GitHub's 2 GiB cap), and `toolchain-ci.yml` (the GitHub
   Actions workflow; the live copy must be created at
   `.github/workflows/toolchain-build69.yml`).

## How CI builds it

`.github/workflows/toolchain-build69.yml` (reference copy:
`toolchain/toolchain-ci.yml`) runs three sequential jobs on a macOS runner
with Xcode 27 selected, each with a 350-minute timeout:

1. **host** — clone sources, `build-host.sh`, pack the whole
   `work/build/host` tree minus object files as `toolchain-host.tar.zst`,
   upload as a workflow artifact and as a release asset.
2. **ios-llvm** — restore the host tree, re-clone sources,
   `build-ios.sh ios llvm` (with compiler-rt) and `build-ios.sh ios cmark`,
   prune disk, pack `work/build/ios/{llvm,cmark}` minus objects plus the lld
   link-input objects, upload as a workflow artifact.
3. **ios-swift** — restore the host tree (tablegens/native tools) and the
   LLVM tree, re-clone sources,
   `build-ios.sh ios swift`, `package-toolchain.sh ios`,
   `make-resource-dir.sh`, then publish `ToolchainKit-ios.tar.zst`,
   `ResourceDir.tar.zst`, `MANIFEST.txt` and `SHA256SUMS.txt` as
   sha256-pinned assets of the `toolchain-build-69` prerelease.

Consumers must verify the sha256 of every downloaded asset before use and
pin the verified hash in the app build.
