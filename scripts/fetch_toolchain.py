#!/usr/bin/env python3
"""Install the pinned, SDK-free Dylix toolchain. No external scripts are run."""
import argparse, hashlib, json, mmap, os, pathlib, plistlib, shutil, stat, tarfile, tempfile, urllib.request, zipfile
ROOT = pathlib.Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--archive', type=pathlib.Path, help='Use a previously downloaded release asset')
args = p.parse_args()
lock = json.loads((ROOT / 'dependencies.lock.json').read_text())
asset = lock['asset']
with tempfile.TemporaryDirectory(prefix='dylix-toolchain-') as tmp:
    tmp = pathlib.Path(tmp)
    archive = args.archive or tmp / 'toolchain.tar.gz'
    if args.archive is None:
        print('Downloading:', asset['url'])
        with urllib.request.urlopen(asset['url'], timeout=120) as response, archive.open('wb') as out:
            shutil.copyfileobj(response, out)
    digest = hashlib.sha256()
    with archive.open('rb') as data:
        for chunk in iter(lambda: data.read(1024 * 1024), b''):
            digest.update(chunk)
    if digest.hexdigest() != asset['sha256']:
        raise SystemExit('Toolchain SHA-256 mismatch; nothing installed')
    stage = tmp / 'unpacked'
    with tarfile.open(archive, 'r:gz') as tar:
        for member in tar.getmembers():
            path = pathlib.PurePosixPath(member.name)
            if path.is_absolute() or '..' in path.parts or not path.parts or path.parts[0] not in {'Vendor', 'LICENSES'} or not (member.isdir() or member.isfile()):
                raise SystemExit('Unexpected archive entry: ' + member.name)
        tar.extractall(stage)
    for relative, expected in lock['files'].items():
        path = stage / relative
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise SystemExit('Extracted dependency failed validation: ' + relative)
    dest = ROOT / 'Vendor'
    dest.mkdir(exist_ok=True)
    for framework in sorted((stage / 'Vendor').glob('*.xcframework')):
        target = dest / framework.name
        if target.exists():
            expected = {k: v for k, v in lock['files'].items() if k.startswith('Vendor/' + framework.name + '/')}
            if not all((ROOT / k).is_file() and hashlib.sha256((ROOT / k).read_bytes()).hexdigest() == v for k, v in expected.items()):
                raise SystemExit('Existing dependency differs; move it aside before retrying: ' + str(target))
            print('Verified existing:', framework.name)
        else:
            shutil.move(str(framework), str(target))
            print('Installed:', framework.name)
print('Done. Provide Apple SDK paths separately; see docs/BUILDING.md.')

# ToolchainKit (build 69 Swift): in-process swift-frontend + lld
# (otc_frontend/otc_link) with a bundled ResourceDir. Prebuilt route:
# the pinned LiveContainerSwift 5.0.0_beta release assets (AGPL-3.0,
# Appwright/Blackpaw-derived; see toolchain/NOTICE.md). Only whitelisted
# parts are extracted:
#   * LiveContainerSwift-Toolchain-dylibs/libToolchainKit.dylib
#     -> ToolchainKit.framework/ToolchainKit
#   * ResourceDir/clang/** -> ToolchainKit.framework/ResourceDir/clang/**
# The Macro/ folder (Apple's closed macro plugins), every libclang_rt*
# and any Apple SDK are stripped: never extracted, never shipped. The
# SDK is downloaded by the user in the app. Any pin/hash/structure
# problem fails loudly instead of silently shipping without Swift.
toolchain_kit = lock.get('toolchainKit', {})
assets = toolchain_kit.get('assets', [])
if len(assets) != 2 or any(
        not a.get('url', '').startswith('https://')
        or len(a.get('sha256', '')) != 64
        or any(c not in '0123456789abcdef' for c in a['sha256'])
        for a in assets):
    raise SystemExit(
        'ToolchainKit assets are not pinned (dependencies.lock.json '
        'toolchainKit.assets needs two https URLs with SHA-256 pins). '
        'Refusing to continue without Swift.')
by_name = {a['name']: a for a in assets}
if set(by_name) != {'LiveContainerSwift-Toolchain-dylibs.zip', 'ResourceDir.zip'}:
    raise SystemExit('Unexpected ToolchainKit asset set: ' + ', '.join(sorted(by_name)))


def _forbidden(relative):
    parts = [part.lower() for part in relative.parts]
    name = parts[-1] if parts else ''
    return ('macro' in parts or name.startswith('libclang_rt')
            or 'plugin' in name or name.endswith('.sdk'))


def _valid_toolchainkit(bundle):
    """True only for a complete, clean, previously assembled xcframework."""
    framework = bundle / 'ios-arm64' / 'ToolchainKit.framework'
    binary = framework / 'ToolchainKit'
    include = framework / 'ResourceDir' / 'clang' / 'include'
    if not binary.is_file() or not include.is_dir() or not any(include.rglob('*')):
        return False
    try:
        info = plistlib.loads((bundle / 'Info.plist').read_bytes())
        library = next(x for x in info['AvailableLibraries']
                       if x['LibraryIdentifier'] == 'ios-arm64')
        if (library['LibraryPath'] != 'ToolchainKit.framework'
                or library['SupportedPlatform'] != 'ios'
                or 'arm64' not in library['SupportedArchitectures']):
            return False
        framework_info = plistlib.loads((framework / 'Info.plist').read_bytes())
        if framework_info.get('CFBundleExecutable') != 'ToolchainKit':
            return False
    except Exception:
        return False
    if any(_forbidden(path.relative_to(bundle)) for path in bundle.rglob('*')):
        return False
    with binary.open('rb') as data:
        if data.read(4) not in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe'):
            return False
        with mmap.mmap(data.fileno(), 0, access=mmap.ACCESS_READ) as image:
            return all(image.find(symbol) >= 0 for symbol in
                       (b'otc_frontend', b'otc_link', b'otc_link_can_run_again'))


dest = ROOT / 'Vendor' / 'ToolchainKit.xcframework'
if dest.exists():
    if _valid_toolchainkit(dest):
        print('Verified existing: ToolchainKit.xcframework')
    else:
        raise SystemExit('Existing ToolchainKit.xcframework is incomplete or '
                         'contains forbidden parts; move it aside before '
                         'retrying: ' + str(dest))
else:
    with tempfile.TemporaryDirectory(prefix='toolchainkit-') as tmp:
        tmp = pathlib.Path(tmp)
        archives = {}
        for asset in assets:
            archive = tmp / asset['name']
            print('Downloading:', asset['url'])
            with urllib.request.urlopen(asset['url'], timeout=300) as response, archive.open('wb') as out:
                shutil.copyfileobj(response, out)
            if 'bytes' in asset and archive.stat().st_size != asset['bytes']:
                raise SystemExit('ToolchainKit asset size mismatch: ' + asset['name'])
            digest = hashlib.sha256()
            with archive.open('rb') as data:
                for chunk in iter(lambda: data.read(1024 * 1024), b''):
                    digest.update(chunk)
            if digest.hexdigest() != asset['sha256']:
                raise SystemExit('ToolchainKit SHA-256 mismatch: ' + asset['name']
                                 + '; nothing installed')
            archives[asset['name']] = archive
        stage = tmp / 'ToolchainKit.xcframework'
        framework = stage / 'ios-arm64' / 'ToolchainKit.framework'
        (framework / 'ResourceDir' / 'clang').mkdir(parents=True)
        # Whitelist extraction only; everything else in the zips (Macro/,
        # libclang_rt*, ...) is skipped unread and never lands on disk.
        extracted = 0
        with zipfile.ZipFile(archives['LiveContainerSwift-Toolchain-dylibs.zip']) as zf:
            member = 'LiveContainerSwift-Toolchain-dylibs/libToolchainKit.dylib'
            infos = [i for i in zf.infolist() if i.filename == member]
            if len(infos) != 1 or stat.S_ISLNK(infos[0].external_attr >> 16):
                raise SystemExit('ToolchainKit dylib missing or not a regular '
                                 'file in the pinned archive; nothing installed')
            with zf.open(infos[0]) as src, (framework / 'ToolchainKit').open('wb') as out:
                shutil.copyfileobj(src, out)
            extracted += 1
        os.chmod(framework / 'ToolchainKit', 0o755)
        with zipfile.ZipFile(archives['ResourceDir.zip']) as zf:
            for info in zf.infolist():
                path = pathlib.PurePosixPath(info.filename)
                if (path.is_absolute() or '..' in path.parts
                        or path.parts[:2] != ('ResourceDir', 'clang')
                        or _forbidden(path)
                        or stat.S_ISLNK(info.external_attr >> 16)):
                    continue
                target = framework / 'ResourceDir' / pathlib.Path(*path.parts[1:])
                if info.is_dir():
                    target.mkdir(parents=True, exist_ok=True)
                else:
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with zf.open(info) as src, target.open('wb') as out:
                        shutil.copyfileobj(src, out)
                    extracted += 1
        (framework / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleExecutable': 'ToolchainKit',
            'CFBundleIdentifier': 'com.zenith.studio.ToolchainKit',
            'CFBundleName': 'ToolchainKit',
            'CFBundlePackageType': 'FMWK',
            'CFBundleShortVersionString': '5.0.0',
            'CFBundleVersion': '1',
            'CFBundleInfoDictionaryVersion': '6.0',
            'CFBundleSupportedPlatforms': ['iPhoneOS'],
            'MinimumOSVersion': '17.0',
            'UIDeviceFamily': [1, 2],
        }))
        (stage / 'Info.plist').write_bytes(plistlib.dumps({
            'AvailableLibraries': [{
                'LibraryIdentifier': 'ios-arm64',
                'LibraryPath': 'ToolchainKit.framework',
                'SupportedArchitectures': ['arm64'],
                'SupportedPlatform': 'ios',
            }],
            'CFBundlePackageType': 'XFWK',
            'XCFrameworkFormatVersion': '1.0',
        }))
        if not _valid_toolchainkit(stage):
            raise SystemExit('Assembled ToolchainKit.xcframework failed '
                             'validation; nothing installed')
        dest.parent.mkdir(exist_ok=True)
        shutil.move(str(stage), str(dest))
        print('Installed: ToolchainKit.xcframework (%d files extracted; '
              'Macro/ and libclang_rt* stripped)' % extracted)
