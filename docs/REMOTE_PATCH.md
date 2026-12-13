# Zenith Studio internal patch

Zenith Studio reads this Firebase Realtime Database node on launch and when
the app becomes active again (throttled to five minutes):

`https://spychat-4f8d5-default-rtdb.firebaseio.com/zenithStudio/patch.json`

The check is non-blocking. Studio opens normally while it checks/downloads,
shows a small progress toast, and shows another toast when a new patch is
applied. Offline, missing, or invalid data leaves the cached/bundled data in
place.

## What a patch can change

- Arabic/English translation overrides.
- New-project template files for `objc`, `objcxx`, `c`, `cpp`, `swift`,
  `dart`, and `javascript`. `{{DISPLAY_NAME}}` and `{{PROJECT_TYPE}}` are
  replaced when a project is created.
- Generated-app host assets: `ZenithIPAHost.m`, `ZenithSwiftBridge.h`, and
  `ZenithSwiftBridge.m`. These are data in Studio and are compiled only into
  apps generated afterwards.
- Allowlisted registered defaults: `StudioTheme`, `StudioFont`,
  `StudioSDKVersion`, `StudioDeploymentTarget`, `StudioOptimization`,
  `StudioSymbolPolicy`, and `StudioCxxStandard`. Registered defaults do not
  overwrite a value the user explicitly selected.
- Generated IPA build settings: optimization, additional frameworks/libraries,
  and allowlisted compiler/linker flags.
- Allowlisted generated-app `Info.plist` values such as launch screen,
  orientations, background modes, document sharing, query schemes, transport
  security, and privacy usage descriptions.

## What it cannot change

It cannot replace or patch Zenith Studio's native executable, load a
downloaded dylib/framework, execute downloaded JavaScript inside Studio, or
change already-created projects/apps. Native Studio code fixes still require
a newly built and signed Studio IPA. Generated-app host/template source is
the exception described above: it affects only future generated apps.

## Safe first JSON

Put this object at `zenithStudio/patch` in Firebase. It is intentionally
behavior-neutral except for proving that patch 1 was applied:

```json
{
  "schemaVersion": 1,
  "patchVersion": 1,
  "enabled": true,
  "minBuild": 284,
  "notes": "First internal patch channel test",
  "translations": {
    "ar": {},
    "en": {}
  },
  "templates": {},
  "assets": {},
  "settings": {
    "defaults": {},
    "build": {}
  },
  "generatedPlist": {}
}
```

For every later change, increase `patchVersion`. Changing the JSON while
keeping the same version is ignored. Set `"enabled": false` with a version
greater than or equal to the active patch to restore bundled data. Settings
also has **Internal Patch → Roll Back Patch**; that restores the previous
cached patch (or bundled data) and suppresses the rolled-back version until
a higher version is published.

## Expanded example

```json
{
  "schemaVersion": 1,
  "patchVersion": 2,
  "enabled": true,
  "minBuild": 284,
  "maxBuild": 284,
  "notes": "Example data-only hotfix",
  "translations": {
    "en": {
      "بناء IPA": "Build IPA App"
    },
    "ar": {}
  },
  "templates": {
    "javascript": {
      "Sources/Models/Greeting.js": "function greetingText() { return \"{{DISPLAY_NAME}}\"; }\n"
    }
  },
  "assets": {},
  "settings": {
    "defaults": {
      "StudioOptimization": "release-speed"
    },
    "build": {
      "optimization": "-O2",
      "frameworks": ["JavaScriptCore"],
      "libraries": [],
      "compilerFlags": ["-Wno-unused-parameter"],
      "linkerFlags": ["-dead_strip"]
    }
  },
  "generatedPlist": {
    "UIUserInterfaceStyle": "Automatic",
    "ITSAppUsesNonExemptEncryption": false
  }
}
```

## Firebase rules

The patch node must be readable by the app, but writable only by the project
owner/admin. Do not leave the database publicly writable: templates and host
assets become source in future generated apps. A minimal rule shape is:

```json
{
  "rules": {
    "zenithStudio": {
      "patch": {
        ".read": true,
        ".write": "auth != null && auth.token.admin === true"
      }
    }
  }
}
```

Adjust the write rule to the Firebase project's actual admin claim/account.
No Firebase write is performed by Studio; it only sends an unauthenticated
HTTPS GET to `patch.json`.
