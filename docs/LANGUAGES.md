# IPA language templates and runtime scope

The IPA Studio keeps its existing Objective-C/C/C++ build path and adds three
separate project types. All templates produce `Payload/<App>.app`, an `Info.plist`
and an arm64 executable. User assets are copied recursively from the project
root and `Resources/`; symbolic links are rejected. The generated app remains
unsigned/ad-hoc as before, and the selected SDK/minimum-iOS behavior is unchanged.
No third-party runtime or native compiler was added.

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

## Swift (Zenith subset)

The ordinary Swift template is **not native Swift compilation**. With the
current app it is transpiled at build time to JavaScript and runs in the same
JavaScriptCore host as the JavaScript template. This is not `swiftc`, SwiftUI,
Swift Package Manager, or a claim that macOS/Linux Swift toolchains can run in
the iOS sandbox.

If a future app bundle supplies an executable, arm64 iPhoneOS
`Toolchains/Swift/usr/bin/swift-frontend`, iPhoneOS Swift modules, and regular
Swift runtime dylibs at `Toolchains/Swift/usr/lib/swift/iphoneos`, IPA Studio
prefers that native path. It imports the supplied Zenith Objective-C bridge,
compiles Swift to an arm64 object, links mixed native sources and Swift runtime
libraries, and embeds those runtime dylibs. A host-platform frontend, missing
modules, or missing runtime does not qualify; the build uses the transpiler
instead and reports that choice in Arabic.

The transpiler supports a deliberately small syntax subset: `let`/`var`,
simple initialized typed declarations, top-level and class/struct methods
without custom constructors, functions, explicit-return single-parameter
closures, and simple no-argument `Zenith.button` callbacks; `if`/`else`,
`for` over named arrays and numeric-literal ranges, `while`, arrays, simple
string-keyed dictionaries, string interpolation, and `print`. Basic source imports from Foundation/UIKit are stripped. The `Zenith` calls
used by the template mirror the JavaScript bridge. Unsupported
constructs (including SwiftUI property wrappers, `switch`, optional-binding
`if let`, protocols, extensions, enums, async/await, and package imports) stop
the build with the source file and line. Do not treat this subset as general
Swift compatibility. Swift `struct` is represented by a JavaScript class; value
semantics, initializers, inheritance, and protocol conformance are not preserved
or supported. Refer to instance fields explicitly with `self.field` (Swift) or
`this.field` (Dart).

## Dart (Zenith subset)

Dart is likewise transpiled to JavaScriptCore. It is **not Flutter**, `pub`,
Dart AOT, or a Flutter-engine bundle. The subset includes `var`/`final`/`const`,
simple initialized typed declarations, functions and class methods without
custom constructors, expression-bodied functions and arrow closures, `if`/`else`,
JavaScript-style `for`/`while` and typed/final `for-in`, arrays/maps, string
interpolation, and `print`. `main()` is called after loading. The template uses
the same `Zenith` UI API. Flutter widgets, packages, async syntax, and other
unsupported constructs are not silently accepted as a supported native app;
unsupported constructs stop the build with their source location.

## Project discovery, AI context, and GitHub sync

The IPA file browser walks project files and resources. AI's shared
`TFAIAllowedRelativePath` policy already accepts the added text-source
extensions while excluding sensitive paths/artifacts; UTF-8 reads still reject
binary images. GitHub IPA sync uploads project files/assets and now accepts
Swift, Dart, JavaScript, JSON, HTML, CSS, text, and image files when validating
a downloaded project. Existing Objective-C IPA and separate dylib builds are
not routed through these runtimes.
