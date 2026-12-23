# Zenith IPA templates

The JavaScript and Swift starter projects are stored here and copied into
new IPA projects. JavaScript runs on the system JavaScriptCore framework.
Swift is a real SwiftUI `@main` app with an `@StateObject` counter,
compiled on-device by the in-process Swift frontend against the
user-downloaded iOS SDK (Settings → Build → Swift SDK). `@State`,
`@Observable`, `#Preview` and `@Model` are not supported yet.
See `docs/LANGUAGES.md` in the repository for the full scope.
