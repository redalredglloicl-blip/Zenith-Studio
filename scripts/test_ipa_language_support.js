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

// Swift template on disk: real SwiftUI @main + @StateObject counter,
// synced with IPATemplateFiles in App/IPAStudio.m. No subset/transpile.
const swiftApp = fs.readFileSync(
    path.join(root, "Resources/IPATemplates/Swift/Sources/ZenithApp.swift"), "utf8");
const swiftContent = fs.readFileSync(
    path.join(root, "Resources/IPATemplates/Swift/Sources/ContentView.swift"), "utf8");
const swiftCounter = fs.readFileSync(
    path.join(root, "Resources/IPATemplates/Swift/Sources/Models/Counter.swift"), "utf8");
assert.match(swiftApp, /@main/);
assert.match(swiftApp, /struct ZenithApp: App/);
assert.match(swiftContent, /@StateObject/);
assert.match(swiftCounter, /ObservableObject/);
assert.ok(!fs.existsSync(path.join(root, "Resources/IPATemplates/Dart")),
    "Dart template must stay deleted");
assert.ok(!fs.existsSync(path.join(root, "Resources/IPATemplates/ZenithSwiftBridge.h")));
assert.ok(!fs.existsSync(path.join(root, "Resources/IPATemplates/ZenithSwiftBridge.m")));
// The transpiler stub refuses instead of faking a Swift subset.
assert.match(transpile("let x = 1", "swift", "x.swift", true).error, /غير معروفة/);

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
for (const extension of ["cc", "cxx", "hh", "hpp", "swift", "js", "mjs", "json", "html", "css", "txt", "png", "jpg", "svg"]) {
    assert.ok(github.includes(`@"${extension}"`), `GitHub IPA sync missing .${extension}`);
}
assert.ok(gitService.includes("kSecAttrService:@\"com.xuegao.tweakforge.git\""));
assert.ok(gitService.includes("kSecAttrAccount:CredentialKey(url)"));
assert.ok(studio.includes('stringForKey:@"ZenithGitHubOAuthClientID"'));
assert.ok(studio.includes('objectForInfoDictionaryKey:@"GitHubOAuthClientID"'));
assert.ok(build.includes("'IPATemplates'"));
assert.ok(build.includes("'Editor'"));
assert.ok(studio.includes('@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift"]'));
assert.ok(studio.includes('@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx"'));
assert.ok(studio.includes('@"JavaScriptCore"'));
assert.ok(host.includes("JSON.parse(source)"));
assert.ok(host.includes("__zenithReadModule"));
assert.ok(host.includes("appendRuntimeLog:message isError:YES"));
assert.ok(!host.includes("UIColor.systemRedColor"));
assert.ok(editor.includes('@[@"swift"]') && editor.includes('@[@"js",@"mjs"]'));
assert.ok(fs.readFileSync(path.join(root, "App/IPAStudio.m"), "utf8").includes('@"objc"'));
assert.ok(studio.includes('else if ([projectType isEqual:@"objc"] && languageSources.count)'));
assert.ok(studio.includes('![@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift"] containsObject:projectType]'));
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
// Non-Swift keeps the enhanced SDK 16.4 base/stamp; Swift is native
// (in-process frontend, downloaded SDK, no subset/transpile/bridge).
assert.ok(studio.includes('sdkConfig[@"sdkVersion"] = @"16.4"'));
assert.ok(studio.includes('ZSRunSwiftFrontend'));
assert.ok(studio.includes('ZSRunSwiftLinker'));
assert.ok(studio.includes('@"-parse-as-library"'));
assert.ok(studio.includes('@"-resource-dir"'));
assert.ok(studio.includes('usr/lib/swift'));
assert.ok(studio.includes('@"-rpath", @"/usr/lib/swift"'));
assert.ok(studio.includes('@StateObject'));
assert.ok(!studio.includes('ZenithSwiftBridge'));
assert.ok(!studio.includes('IPATranspileSource'));
assert.ok(!studio.includes('Zenith.run()'));
assert.ok(!studio.includes('Toolchains/Swift'));
assert.ok(build.includes("'ToolchainKit'"));
assert.ok(build.includes("toolchainKit', {}).get('assets'"));
// ToolchainKit pin landed: two pinned LiveContainerSwift prebuilt assets.
const lock = JSON.parse(fs.readFileSync(path.join(root, "dependencies.lock.json"), "utf8"));
assert.equal(lock.toolchainKit.assets.length, 2);
for (const asset of lock.toolchainKit.assets) {
  assert.ok(asset.url.startsWith("https://github.com/ruri1208/LiveContainerSwift/"));
  assert.match(asset.sha256, /^[0-9a-f]{64}$/);
}
assert.ok(build.includes("'SwiftSDK'"));
assert.ok(projectStudio.includes('@"افتح مشروعاً أولاً"'));
assert.ok(projectStudio.includes('StudioSDKVersionExplicit'));
assert.ok(studio.includes("UIColor.secondarySystemGroupedBackgroundColor"));
assert.ok(studio.includes("field.layer.cornerRadius = 12"));
assert.ok(studio.includes("button.layer.cornerRadius=12"));
assert.ok(studio.includes("UIColor.systemGroupedBackgroundColor"));
assert.ok(studio.includes("settingsButtonPressed"));
assert.ok(studio.includes("NSError *hostError = nil"));
assert.ok(!studio.includes("weakSelf->_"));
assert.ok(!studio.includes("weakSelf->"));
assert.ok(fs.readFileSync(path.join(root, "App/main.m"), "utf8").includes('TMCLog(log,"%s %lu'));
const ipaStudioBuild16 = fs.readFileSync(path.join(root, "App/IPAStudio.m"), "utf8");
assert.ok(!ipaStudioBuild16.includes("IPAProjectViewController *strongSelf"));
assert.ok(ipaStudioBuild16.includes("__weak IPAProjectViewController *weakSelf"));
assert.ok(ipaStudioBuild16.includes("typeof(weakSelf) strongSelf"));
const mainBuild16 = fs.readFileSync(path.join(root, "App/main.m"), "utf8");
assert.ok(!mainBuild16.includes('TMCLog(log,"اكتُشف') || mainBuild16.indexOf("FILE *log = fopen") < mainBuild16.indexOf('TMCLog(log,"اكتُشف'));

console.log("IPA language/OAuth tests passed.");
