(function (root) {
    "use strict";

    // No language is transpiled any more. Swift is compiled by the real
    // in-process Swift frontend; this stub only keeps the resource path
    // stable and refuses honestly instead of faking a language subset.
    function translate(source, language, file) {
        return {
            error: (file || "source") + ": لغة transpiler غير معروفة: " +
                String(language || "").toLowerCase()
        };
    }

    root.ZenithTranspile = translate;
    if (typeof module !== "undefined" && module.exports) module.exports = translate;
}(typeof globalThis !== "undefined" ? globalThis : this));
