#!/usr/bin/env python3
"""Count Chinese and likely-untranslated English strings in user-facing UI sources."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]

ALLOWLIST = {
    "Foundation", "UIKit", "SwiftUI", "Swift", "Dart", "JavaScript", "Objective-C",
    "CoreGraphics", "QuartzCore", "SceneKit", "Photos", "PhotosUI", "AVFoundation",
    "CoreLocation", "MapKit", "CoreData", "WebKit", "JavaScriptCore", "Metal",
    "MetalKit", "SpriteKit", "GameKit", "StoreKit", "UserNotifications",
    "CoreBluetooth", "CoreMotion", "Accelerate", "CoreImage", "CoreText",
    "ImageIO", "Security", "SystemConfiguration", "Network", "Combine",
    "GitHub", "Git", "Gitee", "IPA", "SDK", "Clang", "LLD", "dylib", "deb",
    "iOS", "macOS", "Linux", "Linux", "API", "URL", "HTTP", "HTTPS",
    "JSON", "UTF-8", "PNG", "JPEG", "Dart", "C++", "ObjC", "NSObject",
    "Keychain", "Contents", "Read and write", "Zenith", "Dylix",
}

EXCLUDED = {
    "Vendor", "ThirdPartyNotices", "licenses", "monaco", "highlight.js",
}

SUFFIXES = {".m", ".mm", ".swift", ".js", ".html", ".plist"}


def git_files():
    out = subprocess.check_output(
        ["git", "-C", str(ROOT), "ls-files", "--cached", "--others", "--exclude-standard"],
        text=True,
    )
    return [line for line in out.splitlines() if line]


def likely_ui_file(path):
    if any(part in EXCLUDED for part in PurePosixPath(path).parts):
        return False
    return PurePosixPath(path).suffix in SUFFIXES and (
        path.startswith("App/")
        or path.startswith("Resources/Editor/")
        or path.startswith("Resources/RemoteWeb/")
        or path.startswith("LiveActivityExtension/")
        or path.startswith("Resources/IPATemplates/")
    )


def string_literals(text):
    # Objective-C/C strings, Swift strings, JS/HTML text are handled as broad literals/text.
    literals = re.findall(r'@"([^"\n]*)"|["\']([^"\'\n]*)["\']|>([^<>{}\n]{3,})<', text)
    return [next((v for v in item if v), "") for item in literals]


def scan():
    chinese = []
    english = []
    for rel in git_files():
        if not likely_ui_file(rel):
            continue
        path = ROOT / rel
        if not path.is_file():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for literal in string_literals(text):
            value = literal.strip()
            if not value:
                continue
            chinese_count = len(re.findall(r"[\u3400-\u4dbf\u4e00-\u9fff]", value))
            if chinese_count:
                chinese.append((rel, value, chinese_count))
            words = re.findall(r"\b[A-Za-z][A-Za-z0-9 /.+&_-]{2,}\b", value)
            if words:
                for word in words:
                    cleaned = word.strip()
                    if cleaned in ALLOWLIST or cleaned.lower() in {"the", "and", "with", "from", "for"}:
                        continue
                    english.append((rel, cleaned))
    return {
        "chinese_characters": sum(row[2] for row in chinese),
        "chinese_strings": len(chinese),
        "likely_english_strings": len(english),
        "chinese_examples": [{"file": r[0], "text": r[1]} for r in chinese[:30]],
        "english_examples": [{"file": r[0], "text": r[1]} for r in english[:30]],
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    result = scan()
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(f"Chinese characters: {result['chinese_characters']}")
        print(f"Chinese UI strings: {result['chinese_strings']}")
        print(f"Likely untranslated English UI strings: {result['likely_english_strings']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
