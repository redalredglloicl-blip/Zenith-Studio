# Swift IPA (Zenith subset)

This project uses a documented build-time Swift subset transpiled to the
JavaScriptCore host. It is not compiled by native `swiftc` unless a future
iOS-compatible `Toolchains/Swift` bundle with `swift-frontend`, iPhoneOS
modules, and runtime libraries is installed. SwiftUI, packages, concurrency,
property wrappers, and unsupported syntax fail the build with a source
location. See `docs/LANGUAGES.md`.
