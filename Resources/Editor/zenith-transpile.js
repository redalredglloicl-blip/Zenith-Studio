(function (root) {
    "use strict";

    function errorAt(file, line, construct) {
        return {
            error: file + ":" + line + ": تعليمة " + construct +
                " غير مدعومة في مجموعة Zenith الحالية."
        };
    }

    function translate(source, language, file, isEntry) {
        file = file || (language === "swift" ? "main.swift" : "main.dart");
        language = String(language || "").toLowerCase();
        if (language !== "swift" && language !== "dart") {
            return { error: file + ": لغة transpiler غير معروفة: " + language };
        }

        var lines = String(source || "").replace(/\r\n?/g, "\n").split("\n");
        var output = [];
        var classDepth = 0;
        var insideClass = false;
        var currentClassName = null;
        var hasDartMain = false;
        var declaredTypes = [];
        lines.forEach(function (line) {
            var declaration = language === "swift"
                ? line.match(/^\s*(?:struct|class)\s+([A-Za-z_]\w*)/)
                : line.match(/^\s*(?:abstract\s+)?class\s+([A-Za-z_]\w*)/);
            if (declaration) declaredTypes.push(declaration[1]);
        });
        var unsupported = [
            [/^\s*(?:switch|guard|defer|protocol|extension|enum)\b/, "switch/guard/protocol/extension/enum"],
            [/^\s*(?:try|catch|throw|async|await)\b/, "try/catch/throw/async/await"],
            [/^\s*if\s+(?:let|var)\b/, "optional-binding if let/if var"],
            [/^\s*@(?:State|Binding|ObservedObject|Environment)\b/, "SwiftUI property wrapper"],
            [/^\s*(?:struct|class)\s+[A-Za-z_]\w*\s*:/, "Swift inheritance or protocol conformance"],
            [/^\s*(?:abstract\s+)?class\s+[A-Za-z_]\w*\s+(?:extends|implements|with)\b/, "Dart class inheritance or mixin"],
            [/^\s*(?:struct|class)\s+[A-Za-z_]\w*</, "generic Swift type"],
            [/^\s*(?:abstract\s+)?class\s+[A-Za-z_]\w*</, "generic Dart type"],
            [/^\s*(?:static\s+)?func\s+[A-Za-z_]\w*</, "generic Swift function"],
            [/^\s*import\s+(?!Foundation\b|UIKit\b|Swift\b|dart:core\b)/, "external module import"]
        ];

        function parameters(text, lang) {
            if (!text.trim()) return "";
            return text.split(",").map(function (parameter) {
                var part = parameter.trim();
                if (lang === "swift") {
                    part = part.replace(/^\s*(?:_|\w+)\s+/, "");
                    part = part.replace(/^([A-Za-z_]\w*)\s*:\s*[^=]+(?:\s*=\s*.*)?$/, "$1");
                } else {
                    part = part.replace(/\b(required|this)\s+/g, "");
                    part = part.replace(/^(?:[A-Za-z_]\w*(?:<[^>]+>)?(?:\?)?\s+)+([A-Za-z_]\w*)$/, "$1");
                }
                return part;
            }).join(", ");
        }

        function interpolation(line) {
            return line.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, function (literal) {
                var converted = literal;
                var changed = false;
                if (language === "swift" && /\\\([^)]*\)/.test(converted)) {
                    converted = converted.replace(/\\\(([^)]+)\)/g, "${$1}");
                    changed = true;
                }
                if (language === "dart" && /\$\{[^}]+\}|\$[A-Za-z_]\w*/.test(converted)) {
                    converted = converted.replace(/\$([A-Za-z_]\w*)/g, "${$1}");
                    changed = true;
                }
                if (changed) return "`" + converted.slice(1, -1).replace(/`/g, "\\`") + "`";
                return literal;
            });
        }

        function swiftMapLiterals(text) {
            var start = /\[\s*(["'][^"'\\]*(?:\\.[^"'\\]*)?["']\s*:)/g;
            var match;
            var result = text;
            while ((match = start.exec(result))) {
                var open = match.index;
                var depth = 1;
                var quote = "";
                var escaped = false;
                var end = -1;
                for (var i = open + 1; i < result.length; i++) {
                    var c = result[i];
                    if (quote) {
                        if (escaped) escaped = false;
                        else if (c === "\\") escaped = true;
                        else if (c === quote) quote = "";
                    } else if (c === "\"" || c === "'") quote = c;
                    else if (c === "[") depth++;
                    else if (c === "]" && --depth === 0) { end = i; break; }
                }
                if (end < 0) return { error: "قاموس غير مكتمل" };
                result = result.slice(0, open) + "{" + result.slice(open + 1, end) + "}" + result.slice(end + 1);
                start.lastIndex = open + 1;
            }
            return result;
        }

        for (var index = 0; index < lines.length; index++) {
            var line = lines[index];
            var visible = line.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, "\"\"");
            if (!/^\s*(?:\/\/|\/\*|\*|\*\/)/.test(visible)) {
                for (var u = 0; u < unsupported.length; u++) {
                    if (unsupported[u][0].test(visible)) return errorAt(file, index + 1, unsupported[u][1]);
                }
                if (language === "swift" && insideClass && /^\s*init(?:\s*\(|\s*\{)/.test(visible)) {
                    return errorAt(file, index + 1, "custom Swift initializer");
                }
                if (language === "dart" && currentClassName &&
                    new RegExp("^\\s*" + currentClassName + "(?:\\.[A-Za-z_]\\w*)?\\s*\\(").test(visible)) {
                    return errorAt(file, index + 1, "custom Dart constructor");
                }
                if (declaredTypes.some(function (name) {
                    return new RegExp("\\b" + name + "\\s*\\(").test(visible);
                }) && !/^\s*(?:struct|class|abstract\s+class)\b/.test(visible)) {
                    return errorAt(file, index + 1, "user-defined type construction");
                }
            }

            if (language === "swift" && /^\s*import\s+(Foundation|UIKit|Swift)\s*$/.test(line)) {
                output.push("");
                continue;
            }
            if (language === "dart" && /^\s*import\s+['"]dart:core['"]\s*;?\s*$/.test(line)) {
                output.push("");
                continue;
            }
            line = line.replace(/^\s*@main\s*$/, "");
            line = line.replace(language === "swift"
                ? /\b(public|private|internal|fileprivate|open|override|final)\s+/g
                : /\b(public|private|protected|static)\s+/g, "");
            line = interpolation(line);

            if (language === "swift") {
                line = line.replace(/([A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*)\s*\{\s*\(([^)]*)\)\s+in\s+([^{}]*)\}/g,
                    function (_, call, args, body) {
                        return call + "((" + parameters(args, "swift") + ") => { " + body.trim() + " })";
                    });
                line = line.replace(/([A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*)\s*\{\s*([A-Za-z_]\w*)\s+in\s+([^{}]*)\}/g,
                    function (_, call, parameter, body) {
                        return call + "((" + parameter + ") => { " + body.trim() + " })";
                    });
                line = line.replace(/\bself\./g, "this.").replace(/\bnil\b/g, "null");
                line = line.replace(/\b(struct|class)\s+([A-Za-z_]\w*)\s*(?::\s*[A-Za-z_]\w*(?:<[^>]+>)?)?\s*\{/,
                    function (_, kind, name) { insideClass = true; currentClassName = name; return "class " + name + " {"; });
                line = line.replace(/^\s*(?:static\s+)?func\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*(?:->\s*[^{}]+)?\s*\{/,
                    function (whole, name, args) {
                        return whole.replace(/func\s+[A-Za-z_]\w*/, (insideClass ? "" : "function ") + name)
                            .replace(/\(([^)]*)\)/, "(" + parameters(args, "swift") + ")")
                            .replace(/->\s*[^{}]+(?=\s*\{)/, "");
                    });
                line = line.replace(/\b(let|var)\s+([A-Za-z_]\w*)\s*:\s*[^=;]+(?=\s*=)/g, "$1 $2");
                line = line.replace(/\b(let|var)\s+([A-Za-z_]\w*)\s*=/g, function (_, kind, name) {
                    if (insideClass) return name + " =";
                    return (kind === "let" ? "const " : "let ") + name + " =";
                });
                line = line.replace(/\bfor\s+([A-Za-z_]\w*)\s+in\s+(\d+)\.\.<\s*([A-Za-z_]\w*|\d+)\s*\{/g,
                    "for (let $1 = $2; $1 < $3; $1++) {");
                line = line.replace(/\bfor\s+([A-Za-z_]\w*)\s+in\s+(\d+)\.\.\.\s*([A-Za-z_]\w*|\d+)\s*\{/g,
                    "for (let $1 = $2; $1 <= $3; $1++) {");
                line = line.replace(/\bfor\s+([A-Za-z_]\w*)\s+in\s+([A-Za-z_]\w*)\s*\{/g,
                    "for (const $1 of $2) {");
                line = line.replace(/\bif\s+([^{]+)\s*\{/g, "if ($1) {");
                line = line.replace(/\bwhile\s+([^{]+)\s*\{/g, "while ($1) {");
                line = line.replace(/\{\s*([A-Za-z_]\w*)\s+in\s+/g, "($1) => { ");
                line = line.replace(/\{\s*\(([^)]*)\)\s+in\s+/g, function (_, args) {
                    return "(" + parameters(args, "swift") + ") => { ";
                });
                line = line.replace(/\{\s*in\s+/g, "() => { ");
            } else {
                line = line.replace(/\b(class|abstract class)\s+([A-Za-z_]\w*)(?:\s+extends\s+[A-Za-z_]\w*)?\s*\{/,
                    function (_, kind, name) { insideClass = true; currentClassName = name; return "class " + name + " {"; });
                line = line.replace(/^\s*(?:void|String|int|double|bool|dynamic|num|List(?:<[^>]+>)?|Map(?:<[^>]+>)?)\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*\{/,
                    function (whole, name, args) {
                        hasDartMain = hasDartMain || name === "main";
                        var indent = whole.match(/^\s*/)[0];
                        return indent + (insideClass ? "" : "function ") + name + "(" + parameters(args, "dart") + ") {";
                    });
                line = line.replace(/^\s*(?:void|String|int|double|bool|dynamic|num)\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*=>\s*(.*?);?\s*$/,
                    function (whole, name, args, expression) {
                        hasDartMain = hasDartMain || name === "main";
                        var indent = whole.match(/^\s*/)[0];
                        return indent + (insideClass ? "" : "function ") + name + "(" + parameters(args, "dart") + ") { return " + expression.replace(/;\s*$/, "") + "; }";
                    });
                line = line.replace(/\b(final|const)\s+([A-Za-z_]\w*)\s*:\s*[^=;]+(?=\s*=)/g, "$1 $2");
                line = line.replace(/\b(final|const)\s+(?:String|int|double|bool|dynamic|num|List(?:<[^>]+>)?|Map(?:<[^>]+>)?|Set(?:<[^>]+>)?)\s+([A-Za-z_]\w*)\s*=/g, "$1 $2 =");
                line = line.replace(/\b(final|const|var)\s+([A-Za-z_]\w*)\s*=/g, function (_, kind, name) {
                    if (insideClass) return name + " =";
                    return (kind === "final" || kind === "const" ? "const " : "let ") + name + " =";
                });
                line = line.replace(/\b(?:String|int|double|bool|dynamic|num|List(?:<[^>]+>)?|Map(?:<[^>]+>)?|Set(?:<[^>]+>)?)\s+([A-Za-z_]\w*)\s*=/g, insideClass ? "$1 =" : "let $1 =");
                line = line.replace(/\bif\s*\(([^)]*)\)/g, "if ($1)");
                line = line.replace(/\bprint\s*\(/g, "Zenith.log(");
                line = line.replace(/\(([^()]*)\)\s*=>/g, function (_, args) {
                    return "(" + parameters(args, "dart") + ") =>";
                });
                line = line.replace(/\bfor\s*\(\s*(var|final|const|String|int|double|bool|dynamic|num)\s+([A-Za-z_]\w*)\s+in\s+([^)]*)\)/g,
                    function (_, kind, name, collection) {
                        return "for (" + (kind === "final" || kind === "const" ? "const " : "let ") + name + " of " + collection + ")";
                    });
            }
            if (language === "swift") line = line.replace(/\bprint\s*\(/g, "Zenith.log(");
            line = line.replace(/\bZenith\.button\(([^,]+),\s*action:\s*/g, "Zenith.button($1, ");
            line = line.replace(/\bZenith\.setLabel\(([^,]+),\s*text:\s*/g, "Zenith.setLabel($1, ");
            if (language === "swift") {
                line = line.replace(/\bZenith\.button\(([^,]+),\s*\{\s*([^{}]*)\s*\}\s*\)/g,
                    function (_, title, body) { return "Zenith.button(" + title + ", function () { " + body + " })"; });
            }
            if (language === "swift") {
                var mapResult = swiftMapLiterals(line);
                if (mapResult.error) return errorAt(file, index + 1, mapResult.error);
                line = mapResult;
            }

            output.push(line);
            var openCount = (line.match(/\{/g) || []).length;
            var closeCount = (line.match(/\}/g) || []).length;
            classDepth += openCount - closeCount;
            if (classDepth <= 0) { classDepth = 0; insideClass = false; currentClassName = null; }
        }

        if (language === "dart" && isEntry !== false && hasDartMain) output.push("", "main();");
        return { code: output.join("\n") };
    }

    root.ZenithTranspile = translate;
    if (typeof module !== "undefined" && module.exports) module.exports = translate;
}(typeof globalThis !== "undefined" ? globalThis : this));
