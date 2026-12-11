(function (root) {
    "use strict";
    function decodeFormValue(value) {
        try { return decodeURIComponent(String(value).replace(/\+/g, " ")); }
        catch (_) { return String(value); }
    }
    function parse(body) {
        if (typeof body !== "string" || !body.length) return {};
        try {
            var json = JSON.parse(body);
            if (json && typeof json === "object" && !Array.isArray(json)) return json;
        } catch (_) {}
        var result = {};
        body.split("&").forEach(function (pair) {
            if (!pair) return;
            var separator = pair.indexOf("=");
            var key = separator < 0 ? pair : pair.slice(0, separator);
            var value = separator < 0 ? "" : pair.slice(separator + 1);
            key = decodeFormValue(key);
            if (key) result[key] = decodeFormValue(value);
        });
        return result;
    }
    root.ZenithParseOAuthResponse = parse;
    if (typeof module !== "undefined" && module.exports) module.exports = parse;
}(typeof globalThis !== "undefined" ? globalThis : this));
