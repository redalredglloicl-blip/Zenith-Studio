#!/usr/bin/env node
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const parseOAuth = require("../Resources/Editor/zenith-oauth-response.js");
const transpile = require("../Resources/Editor/zenith-transpile.js");

assert.deepEqual(parseOAuth('{"access_token":"secret","token_type":"bearer"}'), {
    access_token: "secret",
    token_type: "bearer"
});
assert.deepEqual(parseOAuth("access_token=form%2Btoken&scope=repo+user"), {
    access_token: "form+token",
    scope: "repo user"
});
for (const error of [
    "authorization_pending",
    "slow_down",
    "expired_token",
    "access_denied",
    "incorrect_client_credentials",
    "device_flow_disabled"
]) {
    assert.equal(parseOAuth(`error=${error}`).error, error);
}

for (const [language, template] of [
    ["swift", "Resources/IPATemplates/Swift/main.swift"],
    ["dart", "Resources/IPATemplates/Dart/main.dart"]
]) {
    const source = fs.readFileSync(path.join(root, template), "utf8");
    const result = transpile(source, language, path.basename(template), true);
    assert.ok(result.code, result.error);
    assert.match(result.code, /Zenith\.button/);
    assert.match(result.code, /Zenith\.setLabel/);
    assert.doesNotThrow(() => new vm.Script(result.code, { filename: template }));
}

const swiftConstructs = transpile([
    "var total: Int = 0",
    "let values = [1, 2, 3]",
    'let counts: [String: Int] = ["one": 1, "two": 2]',
    "for value in values {",
    "    total += value",
    "}",
    "if total > 0 { total += 1 }",
    "while total > 10 { total -= 1 }",
    "let mapped = values.map { value in return value * 2 }",
    "let mappedAgain = values.map { (value: Int) in return value + 1 }",
    'Zenith.button("add", action: { total += 1 })',
    'Zenith.setTitle("Total: \\(total)")',
    "print(total)",
    "class Counter {",
    "    var value: Int = 0",
    "    func increment() {",
    "        self.value += 1",
    "    }",
    "}"
].join("\n"), "swift", "constructs.swift", true);
assert.ok(swiftConstructs.code, swiftConstructs.error);
assert.match(swiftConstructs.code, /for \(const value of values\)/);
assert.match(swiftConstructs.code, /const counts = \{"one": 1, "two": 2\}/);
assert.match(swiftConstructs.code, /\(value\) => \{ return value \* 2 \}/);
assert.match(swiftConstructs.code, /values\.map\(\(value\) => \{ return value \+ 1 \}\)/);
assert.match(swiftConstructs.code, /Zenith\.button\("add", function \(\) \{\s*total \+= 1\s*\}\)/);
assert.match(swiftConstructs.code, /if \(total > 0\s*\)/);
assert.match(swiftConstructs.code, /while \(total > 10\s*\)/);
assert.match(swiftConstructs.code, /this\.value \+= 1/);
assert.match(swiftConstructs.code, /Zenith\.log\(total\)/);
assert.match(swiftConstructs.code, /`Total: \$\{total\}`/);
assert.doesNotThrow(() => new vm.Script(swiftConstructs.code));

const dartConstructs = transpile([
    "final values = [1, 2, 3];",
    'final labels = {"one": 1};',
    "int offset = 1;",
    "final itemValues = [1, 2];",
    "void each() { for (final item in itemValues) { Zenith.log(item); } }",
    "var double = (int value) => value * 2;",
    "int sum(int a, int b) => a + b;",
    "void main() {",
    "  var result = sum(values[0], values[1]);",
    "  Zenith.setTitle('sum: $result');",
    "  print(result);",
    "}",
    "class Counter {",
    "  int value = 0;",
    "  void increment() { value += 1; }",
    "}"
].join("\n"), "dart", "constructs.dart", true);
assert.ok(dartConstructs.code, dartConstructs.error);
assert.match(dartConstructs.code, /function sum\(a, b\)/);
assert.match(dartConstructs.code, /const labels = \{"one": 1\};/);
assert.match(dartConstructs.code, /let offset = 1;/);
assert.match(dartConstructs.code, /for \(const item of itemValues\)/);
assert.match(dartConstructs.code, /let double = \(value\) => value \* 2;/);
assert.match(dartConstructs.code, /`sum: \$\{result\}`/);
assert.match(dartConstructs.code, /main\(\);/);
assert.match(dartConstructs.code, /Zenith\.log\(result\);/);
assert.doesNotThrow(() => new vm.Script(dartConstructs.code));

const unsupported = transpile("let x = 1\nswitch x {\ncase 1: break\n}", "swift", "unsupported.swift", true);
assert.match(unsupported.error, /^unsupported\.swift:2:/);
assert.match(unsupported.error, /غير مدعومة/);
const unsupportedInitializer = transpile([
    "class Counter {",
    "    init() {}",
    "}"
].join("\n"), "swift", "initializer.swift", true);
assert.match(unsupportedInitializer.error, /^initializer\.swift:2:/);
const unsupportedConstructor = transpile([
    "class Counter {",
    "  Counter();",
    "}",
    "var counter = Counter();"
].join("\n"), "dart", "constructor.dart", true);
assert.match(unsupportedConstructor.error, /^constructor\.dart:2:/);

const studio = fs.readFileSync(path.join(root, "App/IPAStudio.m"), "utf8");
const projectStudio = fs.readFileSync(path.join(root, "App/Studio.m"), "utf8");
const sdkResources = fs.readFileSync(path.join(root, "App/SDKResources.m"), "utf8");
const github = fs.readFileSync(path.join(root, "App/GitHubRepositories.m"), "utf8");
const gitService = fs.readFileSync(path.join(root, "App/GitService.m"), "utf8");
const build = fs.readFileSync(path.join(root, "scripts/build.py"), "utf8");
const host = fs.readFileSync(path.join(root, "Resources/IPATemplates/ZenithIPAHost.m"), "utf8");
const editor = fs.readFileSync(path.join(root, "App/IPAProEditor.m"), "utf8");

for (const literal of [
    "https://github.com/login/device/code",
    "https://github.com/login/oauth/access_token",
    "application/json",
    "application/x-www-form-urlencoded",
    "client_id=%@",
    "device_code=%@",
    "scope=repo",
    "grant_type=",
    "urn:ietf:params:oauth:grant-type:device_code",
    "https://api.github.com/user",
    'forHTTPHeaderField:@"Authorization"',
    'forHTTPHeaderField:@"Accept"',
    'forHTTPHeaderField:@"Content-Type"',
    "UIApplicationDidBecomeActiveNotification",
    "ZenithGitHubPendingDeviceFlow",
    "authorization_pending",
    "slow_down",
    "expired_token",
    "access_denied",
    "incorrect_client_credentials",
    "device_flow_disabled",
    "expires_at",
    "next_poll_at",
    "IPAOAuthPositiveDuration",
    "status<200 || status>=300",
    "saveIPAToken:token",
    "savedIPAToken] isEqualToString:token",
    "Ov23liyxpCZhzjWRYrJY"
]) {
    assert.ok(studio.includes(literal), `Missing OAuth requirement: ${literal}`);
}
assert.ok(github.includes("removeObjectForKey:@\"ZenithGitHubPendingDeviceFlow\""));
for (const extension of ["cc", "cxx", "hh", "hpp", "swift", "dart", "js", "mjs", "json", "html", "css", "txt", "png", "jpg", "svg"]) {
    assert.ok(github.includes(`@"${extension}"`), `GitHub IPA sync missing .${extension}`);
}
assert.ok(gitService.includes("kSecAttrService:@\"com.xuegao.tweakforge.git\""));
assert.ok(gitService.includes("kSecAttrAccount:CredentialKey(url)"));
assert.ok(studio.includes('stringForKey:@"ZenithGitHubOAuthClientID"'));
assert.ok(studio.includes('objectForInfoDictionaryKey:@"GitHubOAuthClientID"'));
assert.ok(build.includes("'IPATemplates'"));
assert.ok(build.includes("'Editor'"));
assert.ok(studio.includes('@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift", @"dart"]'));
assert.ok(studio.includes('@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx"'));
assert.ok(studio.includes('@"JavaScriptCore"'));
assert.ok(host.includes("JSON.parse(source)"));
assert.ok(host.includes("__zenithReadModule"));
assert.ok(host.includes("appendRuntimeLog:message isError:YES"));
assert.ok(!host.includes("UIColor.systemRedColor"));
assert.ok(editor.includes('@[@"swift"]') && editor.includes('@[@"dart"]') && editor.includes('@[@"js",@"mjs"]'));
assert.ok(fs.readFileSync(path.join(root, "App/IPAStudio.m"), "utf8").includes('@"objc"'));
assert.ok(studio.includes('if ([projectType isEqual:@"objc"] && languageSources.count)'));
assert.ok(studio.includes('![@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift", @"dart"] containsObject:projectType]'));
assert.ok(studio.includes('@"Payload"'));
assert.ok(studio.includes("IPACopyTree(resourcesDir, appDir"));
assert.ok(studio.includes("NSFilePosixPermissions: @0755"));
assert.ok(studio.includes('@"Info.plist"'));
assert.ok(!studio.includes("client_secret"));

const objcppFixture = fs.readFileSync(path.join(root, "tests/ObjectiveCPlusPlusFixture.mm"), "utf8");
assert.match(objcppFixture, /#import <vector>/);
assert.match(objcppFixture, /#import <algorithm>/);
assert.match(objcppFixture, /std::sort/);
assert.ok(studio.includes('"objective-c++"'));
assert.ok(studio.includes('@"-std=gnu++17"'));
assert.ok(studio.includes('@"-lc++"'));
assert.ok(studio.includes('@"-stdlib=libc++"') || build.includes("libc++"));
assert.ok(studio.includes("IPAAutoDetectFrameworks"));
assert.ok(studio.includes('"CoreGraphics"') && studio.includes('"QuartzCore"') && studio.includes('"SceneKit"') && studio.includes('"Photos"'));
assert.ok(studio.includes("IPASourceUsesIOS26"));
assert.ok(studio.includes('@"sdkVersionExplicit": @YES'));
assert.ok(studio.includes('@{@"objc":@"main.m",@"objcxx":@"main.mm",@"c":@"main.c",@"cpp":@"main.cpp",@"javascript":@"main.js",@"swift":@"main.swift",@"dart":@"main.dart"}'));
assert.ok(studio.includes('IPAConfigString(config,@"sdkVersion",@"26.0")'));
assert.ok(studio.includes('if ([configuredSDK isEqual:@"16.4"]) configuredSDK=@"26.0"'));
assert.ok(projectStudio.includes('@"افتح مشروعاً أولاً"'));
assert.ok(sdkResources.includes('StudioSDKVersionExplicit'));
assert.ok(studio.includes("@available(iOS 26"));
assert.ok(studio.includes("الإطار «%@» غير موجود"));
assert.ok(studio.includes('"sdkField"') || studio.includes("SDK 26.0"));
assert.ok(studio.includes("UIColor.secondarySystemGroupedBackgroundColor"));
assert.ok(studio.includes("field.layer.cornerRadius = 12"));
assert.ok(studio.includes("button.layer.cornerRadius=12"));
assert.ok(studio.includes("UIColor.systemGroupedBackgroundColor"));
assert.ok(studio.includes("settingsButtonPressed"));
assert.ok(studio.includes("NSError *loadError = nil"));
assert.ok(!studio.includes("weakSelf->_"));
assert.ok(!studio.includes("weakSelf->"));
assert.ok(fs.readFileSync(path.join(root, "App/main.m"), "utf8").includes('TMCLog(log,"%s %lu'));
const ipaStudioBuild16 = fs.readFileSync(path.join(root, "App/IPAStudio.m"), "utf8");
assert.ok(!ipaStudioBuild16.includes("IPAProjectViewController *strongSelf"));
assert.ok(!ipaStudioBuild16.includes("__weak IPAProjectViewController"));
assert.ok(ipaStudioBuild16.includes("typeof(weakSelf) strongSelf"));
const mainBuild16 = fs.readFileSync(path.join(root, "App/main.m"), "utf8");
assert.ok(!mainBuild16.includes('TMCLog(log,"اكتُشف') || mainBuild16.indexOf("FILE *log = fopen") < mainBuild16.indexOf('TMCLog(log,"اكتُشف'));

console.log("IPA language/OAuth tests passed.");
