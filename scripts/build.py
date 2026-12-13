#!/usr/bin/env python3
"""Temporary test-branch build: minimal multi-file ZenithTest with Apple clang/ld.

Runs only on branch test/apple-zenithtest via the existing workflow_dispatch
workflow. Produces build/Zenith-Studio-appletest.ipa (the workflow's expected
glob) whose Payload is ZenithTest.app, bundle com.zenith.app, min iOS 15.
Purpose: isolate eSign/profile vs Zenith Studio's embedded LLD multi-object
linking. Not part of Zenith Studio itself; never merge to main.
"""
import argparse
import hashlib
import pathlib
import shutil
import subprocess
import zipfile

parser = argparse.ArgumentParser()
parser.add_argument('--simulator', action='store_true')
parser.add_argument('--sdk-root', type=pathlib.Path)
parser.add_argument('--identity', default='-')
parser.add_argument('--profile', type=pathlib.Path)
parser.add_argument('--share-profile', type=pathlib.Path)
parser.add_argument('--bundle-id', default='com.zenith.studio')
parser.parse_args()

ROOT = pathlib.Path(__file__).resolve().parents[1]
sdk = subprocess.check_output(
    ['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
print('SDK:', sdk)
print(subprocess.check_output(['xcrun', 'clang', '--version'], text=True))

payload = ROOT / 'build' / 'Payload'
if payload.parent.exists():
    shutil.rmtree(payload.parent)
app = payload / 'ZenithTest.app'
app.mkdir(parents=True)

sources = [
    'ZenithTest/main.m',
    'ZenithTest/App/ZTAppDelegate.m',
    'ZenithTest/App/ZTSceneDelegate.m',
    'ZenithTest/ViewControllers/ZTViewController.m',
]
cmd = [
    'xcrun', 'clang',
    '-target', 'arm64-apple-ios15.0',
    '-isysroot', sdk,
    '-fobjc-arc', '-O2',
    '-framework', 'UIKit',
    '-framework', 'Foundation',
    *[str(ROOT / s) for s in sources],
    '-o', str(app / 'ZenithTest'),
]
print('+', ' '.join(cmd))
subprocess.check_call(cmd)
shutil.copy(ROOT / 'ZenithTest' / 'Info.plist', app / 'Info.plist')
(app / 'PkgInfo').write_bytes(b'APPL????')
(app / 'ZenithTest').chmod(0o755)

for tool in (['file', str(app / 'ZenithTest')],
             ['xcrun', 'otool', '-L', str(app / 'ZenithTest')],
             ['xcrun', 'otool', '-l', str(app / 'ZenithTest')]):
    print(subprocess.check_output(tool, text=True))

ipa = ROOT / 'build' / 'Zenith-Studio-appletest.ipa'
with zipfile.ZipFile(ipa, 'w', zipfile.ZIP_DEFLATED) as z:
    for path in sorted(payload.rglob('*')):
        if path.is_file():
            info = zipfile.ZipInfo(str(path.relative_to(ROOT / 'build')))
            info.external_attr = (0o100755 if path.name == 'ZenithTest'
                                  else 0o100644) << 16
            z.writestr(info, path.read_bytes())
data = ipa.read_bytes()
print(f'ZenithTest Apple IPA size={len(data)} '
      f'sha256={hashlib.sha256(data).hexdigest()}')
