# JavaScript IPA

This is genuine JavaScriptCore execution in a native arm64 UIKit host. `main.js`
is the entry point; relative `require("./module")` loads packaged `.js` files.
The host provides `Zenith.log`, `alert`, `setTitle`, `label`, `setLabel`,
`button(title, callback)`, `textField`, `getText`, `setText`, `storageSet`, and
`storageGet`. JSON, HTML, CSS, text and asset files are copied into the app
bundle; HTML/CSS are resources and are not interpreted as a web view.
