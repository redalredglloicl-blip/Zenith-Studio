# IPA language templates and runtime scope

The IPA Studio keeps its existing Objective-C/C/C++ build path and adds two
separate project types. All templates produce `Payload/<App>.app`, an `Info.plist`
and an arm64 executable. User assets are copied recursively from the project
root and `Resources/`; symbolic links are rejected. The generated app remains
unsigned/ad-hoc as before. Non-Swift languages keep the enhanced SDK 16.4
base and stamp; Swift uses the user-downloaded iOS 27.3 SDK (below).

## JavaScript

JavaScript is executed by Apple's system **JavaScriptCore** framework in a
native Objective-C/UIKit arm64 host. It is not a WebView. `main.js` is the
entry point. `require("./file")` loads a relative `.js` file from the app
bundle; the CommonJS module cache and `module.exports` are supported.
`require("./data.json")` parses and returns JSON. Only relative bundle files can
be loaded; CommonJS is supported, not ES-module `import`/`export`. `.js`,
`.mjs`, `.json`, `.html`, `.css`, `.txt`, and image/assets are packaged as
resources. HTML/CSS are copied but not rendered as a web page.

The global `Zenith` bridge provides:

| API | Behavior |
| --- | --- |
| `Zenith.log(value)` | Write a run log to the native console and the in-app run log |
| `Zenith.alert(message)` | Show a native alert |
| `Zenith.setTitle(title)` | Set the navigation title |
| `Zenith.label(text)` | Add a right-to-left native label; return its index |
| `Zenith.setLabel(index, text)` | Update a label |
| `Zenith.button(title, callback)` | Add a native button and call the JS callback on tap |
| `Zenith.textField(placeholder)` | Add a native text field; return its index |
| `Zenith.getText(index)` / `Zenith.setText(index, value)` | Read or set a field |
| `Zenith.storageSet(key, value)` / `Zenith.storageGet(key)` | Store/retrieve strings in `NSUserDefaults` |

JavaScript exceptions are logged and shown in the in-app run log and an Arabic,
red error message. The in-app run log retains the latest 100 lines. JavaScriptCore
is linked as an iOS system framework; it is not copied into the IPA.

Mixed `.m`, `.mm`, `.c`, `.cpp`, `.cc`, and `.cxx` files are compiled and linked
into the host where possible. If one defines a C/Objective-C `main`, that
duplicate entry point is skipped; headers remain available for imports.

## Swift (native, on-device)

Swift projects are compiled by the real in-process Swift frontend
(ToolchainKit: `otc_frontend`/`otc_link`) as one whole module:
`-frontend -c -target arm64-apple-ios<min> -sdk <downloaded SDK>
-resource-dir <bundled> -parse-as-library`, with no macro-plugin flags.
The template is a SwiftUI `@main` app with an `@StateObject` counter.

The Apple iOS SDK is **not shipped** in Zenith Studio. The user downloads
it once from Settings → Build → Swift SDK, signing in with their own
Apple ID in a non-persistent web view; only the `ADCDownloadAuth`
download cookie is read, kept in memory only, and sent only to
`download.developer.apple.com`. The pinned SDK index (Appwright, AGPL;
see `Resources/SwiftSDK/NOTICE.txt`) selects the Xcode .xip byte ranges
holding the iPhoneOS 27.3 SDK; files are SHA-256-verified, staged under
Application Support and swapped in atomically. Pause/resume state is
persisted, so leaving the screen or the app — or force-quitting, after
signing in again — resumes from the saved point. Without the SDK, Swift
project creation explains the step and Swift builds stop with Arabic
guidance; there is no subset/transpile fallback.

Scope, honestly: Swift and SwiftUI with `@StateObject`/`ObservableObject`
work. `@State`, `@Observable`, `#Preview` and `@Model` are not supported
yet because they need compiler macro plugins that are not bundled; a
build using them stops with a clear Arabic message naming the construct.
Exactly one `@main` entry point is required; SwiftUI owns the scene
lifecycle (no fallback SceneDelegate, no forced
`UIApplicationSceneManifest`). Minimum iOS for Swift is validated
explicitly (14.0–27.3, never silently clamped). The generated IPA is
unsigned (the user signs it outside Studio), links selected `-lswift*`
libraries from the downloaded SDK with `-rpath /usr/lib/swift`, and
embeds no libswift dylibs, Apple SDK content, plugins or libclang_rt.

## Project discovery, AI context, and GitHub sync

The IPA file browser walks project files and resources. AI's shared
`TFAIAllowedRelativePath` policy already accepts the added text-source
extensions while excluding sensitive paths/artifacts; UTF-8 reads still reject
binary images. GitHub IPA sync uploads project files/assets and now accepts
Swift, JavaScript, JSON, HTML, CSS, text, and image files when validating
a downloaded project. Existing Objective-C IPA and separate dylib builds are
not routed through these runtimes.
