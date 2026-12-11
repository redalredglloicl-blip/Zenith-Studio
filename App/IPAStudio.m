#import "IPAStudio.h"
#import "SDKResources.h"
#import "GitHubRepositories.h"
#import "IPAProEditor.h"
#import "Studio.h"
#import "AI/Background/TFAIBackground.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>

static NSString *IPAProjectsRoot(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *root = [docs stringByAppendingPathComponent:@"IPAProjects"];
    [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}
static NSString *IPATrim(NSString *value) {
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}
static NSDictionary *IPAReadConfig(NSString *projectPath) {
    NSData *data = [NSData dataWithContentsOfFile:[projectPath stringByAppendingPathComponent:@"IPAProject.json"]];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [object isKindOfClass:NSDictionary.class] ? object : @{};
}
static BOOL IPAWriteConfig(NSString *projectPath, NSDictionary *config, NSError **error) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingPrettyPrinted error:error];
    if (!data) return NO;
    return [data writeToFile:[projectPath stringByAppendingPathComponent:@"IPAProject.json"] options:NSDataWritingAtomic error:error];
}
static NSString *IPAConfigString(NSDictionary *config, NSString *key, NSString *fallback) {
    id value = config[key];
    return [value isKindOfClass:NSString.class] && [IPATrim(value) length] ? IPATrim(value) : fallback;
}
static NSArray<NSString *> *IPAListValue(NSString *text) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *part in [text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;"]]) {
        NSString *item = IPATrim(part);
        if (item.length && ![items containsObject:item]) [items addObject:item];
    }
    return items;
}
static BOOL IPAValidBundleID(NSString *bundleID) {
    NSArray *parts = [bundleID componentsSeparatedByString:@"."];
    if (parts.count < 2) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"];
    for (NSString *part in parts) {
        if (!part.length || [part hasPrefix:@"-"] || [part hasSuffix:@"-"]) return NO;
        if ([part rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return NO;
    }
    return YES;
}
static BOOL IPAValidVersion(NSString *version) {
    if (!version.length) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."];
    if ([version rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return NO;
    for (NSString *part in [version componentsSeparatedByString:@"."]) if (!part.length) return NO;
    return YES;
}
static NSString *IPAExecutableName(NSString *displayName) {
    NSMutableString *name = [NSMutableString string];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_ "];
    for (NSUInteger i = 0; i < displayName.length; i++) {
        unichar c = [displayName characterAtIndex:i];
        if ([allowed characterIsMember:c]) [name appendFormat:@"%C", c];
    }
    NSString *result = IPATrim(name);
    return result.length ? result : @"ZenithApp";
}
static void IPAAppendLE16(NSMutableData *data, uint16_t value) { uint8_t b[2] = {value & 0xff, (value >> 8) & 0xff}; [data appendBytes:b length:2]; }
static void IPAAppendLE32(NSMutableData *data, uint32_t value) { uint8_t b[4] = {value & 0xff, (value >> 8) & 0xff, (value >> 16) & 0xff, (value >> 24) & 0xff}; [data appendBytes:b length:4]; }
static uint32_t IPACRC32(NSData *data) {
    static uint32_t table[256]; static BOOL ready = NO;
    if (!ready) { for (uint32_t i = 0; i < 256; i++) { uint32_t c = i; for (int k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320U ^ (c >> 1)) : (c >> 1); table[i] = c; } ready = YES; }
    uint32_t crc = 0xffffffffU; const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) crc = table[(crc ^ bytes[i]) & 0xff] ^ (crc >> 8);
    return crc ^ 0xffffffffU;
}
static BOOL IPAWriteZip(NSString *payloadPath, NSString *zipPath, NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *relativeFiles = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:payloadPath];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        NSString *full = [payloadPath stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) { *errorMessage = @"وُجد رابط رمزي داخل الحزمة، فتوقف التغليف."; return NO; }
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) [relativeFiles addObject:relative];
    }
    [relativeFiles sortUsingSelector:@selector(compare:)];
    NSMutableData *zip = [NSMutableData data];
    NSMutableData *central = [NSMutableData data];
    for (NSString *rel in relativeFiles) {
        NSString *full = [payloadPath stringByAppendingPathComponent:rel];
        NSData *contents = [NSData dataWithContentsOfFile:full];
        if (!contents) { *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف: %@", rel]; return NO; }
        NSString *entryName = [@"Payload" stringByAppendingPathComponent:rel];
        NSData *nameData = [entryName dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        uint32_t permissions = [attrs[NSFilePosixPermissions] unsignedIntValue];
        if (!permissions) permissions = 0644;
        uint32_t external = (0100000U | permissions) << 16;
        uint32_t crc = IPACRC32(contents);
        uint32_t offset = (uint32_t)zip.length;
        IPAAppendLE32(zip, 0x04034b50U); IPAAppendLE16(zip, 20); IPAAppendLE16(zip, 0x0800);
        IPAAppendLE16(zip, 0); IPAAppendLE16(zip, 0); IPAAppendLE16(zip, 0x21);
        IPAAppendLE32(zip, crc); IPAAppendLE32(zip, (uint32_t)contents.length); IPAAppendLE32(zip, (uint32_t)contents.length);
        IPAAppendLE16(zip, (uint16_t)nameData.length); IPAAppendLE16(zip, 0);
        [zip appendData:nameData]; [zip appendData:contents];
        IPAAppendLE32(central, 0x02014b50U); IPAAppendLE16(central, 0x031e); IPAAppendLE16(central, 20);
        IPAAppendLE16(central, 0x0800); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0x21);
        IPAAppendLE32(central, crc); IPAAppendLE32(central, (uint32_t)contents.length); IPAAppendLE32(central, (uint32_t)contents.length);
        IPAAppendLE16(central, (uint16_t)nameData.length); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0);
        IPAAppendLE16(central, 0); IPAAppendLE16(central, 0); IPAAppendLE32(central, external); IPAAppendLE32(central, offset);
        [central appendData:nameData];
    }
    uint32_t centralOffset = (uint32_t)zip.length;
    [zip appendData:central];
    IPAAppendLE32(zip, 0x06054b50U); IPAAppendLE16(zip, 0); IPAAppendLE16(zip, 0);
    IPAAppendLE16(zip, (uint16_t)relativeFiles.count); IPAAppendLE16(zip, (uint16_t)relativeFiles.count);
    IPAAppendLE32(zip, (uint32_t)central.length); IPAAppendLE32(zip, centralOffset); IPAAppendLE16(zip, 0);
    NSError *error = nil;
    if (![zip writeToFile:zipPath options:NSDataWritingAtomic error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    return YES;
}
static NSString *IPATestAppSource(void) {
    return @"#import <UIKit/UIKit.h>\n"
    "@interface ViewController : UIViewController\n@end\n"
    "@implementation ViewController\n"
    "- (void)viewDidLoad { [super viewDidLoad]; self.view.backgroundColor = UIColor.systemBackgroundColor; "
    "UILabel *label = [UILabel new]; label.text = @\"مرحباً من Zenith Studio\"; label.font = [UIFont boldSystemFontOfSize:24]; label.textAlignment = NSTextAlignmentCenter; label.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:label]; "
    "UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom]; [button setTitle:@\"اضغط هنا\" forState:UIControlStateNormal]; button.titleLabel.font = [UIFont systemFontOfSize:20]; button.translatesAutoresizingMaskIntoConstraints = NO; [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside]; [self.view addSubview:button]; "
    "[NSLayoutConstraint activateConstraints:@[ [label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor], [label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-40], [button.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor], [button.topAnchor constraintEqualToAnchor:label.bottomAnchor constant:24] ]]; }\n"
    "- (void)tapped:(UIButton *)sender { [sender setTitle:@\"اشتغل التطبيق بنجاح\" forState:UIControlStateNormal]; }\n@end\n"
    "@interface AppDelegate : UIResponder <UIApplicationDelegate> @property (strong, nonatomic) UIWindow *window; @end\n"
    "@implementation AppDelegate\n"
    "- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options { self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds]; self.window.rootViewController = [ViewController new]; [self.window makeKeyAndVisible]; return YES; }\n@end\n"
    "int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }\n";
}
static BOOL IPACreateProject(NSString *name, BOOL testApp, NSString **createdPath, NSString **errorMessage) {
    NSString *folder = IPAExecutableName(name);
    NSString *path = [IPAProjectsRoot() stringByAppendingPathComponent:folder];
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:path]) { *errorMessage = @"يوجد مشروع IPA بهذا الاسم. اختر اسماً آخر."; return NO; }
    NSError *error = nil;
    if (![fm createDirectoryAtPath:[path stringByAppendingPathComponent:@"Resources"] withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSDictionary *config = @{@"displayName": name, @"bundleID": testApp ? @"com.zenith.testapp" : @"com.example.myapp", @"version": @"1.0", @"build": @"1", @"minimumIOS": @"15.0", @"frameworks": @"", @"libraries": @""};
    if (!IPAWriteConfig(path, config, &error)) { *errorMessage = error.localizedDescription; return NO; }
    NSString *source = testApp ? IPATestAppSource() : @"#import <UIKit/UIKit.h>\nint main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, nil); } }\n";
    if (![source writeToFile:[path stringByAppendingPathComponent:@"main.m"] atomically:YES encoding:NSUTF8StringEncoding error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    *createdPath = path; return YES;
}
typedef void (^IPALogBlock)(NSString *line);
static BOOL IPABuildProject(NSString *projectPath, IPALogBlock log, NSString **outputIPA, NSString **errorMessage) {
    NSDictionary *config = IPAReadConfig(projectPath);
    NSString *displayName = IPAConfigString(config, @"displayName", projectPath.lastPathComponent);
    NSString *bundleID = IPAConfigString(config, @"bundleID", @"");
    NSString *version = IPAConfigString(config, @"version", @"1.0");
    NSString *buildNumber = IPAConfigString(config, @"build", @"1");
    NSString *minimumRaw = IPAConfigString(config, @"minimumIOS", @"15.0"); double minimumValue = minimumRaw.doubleValue; NSString *minimum = (!IPAValidVersion(minimumRaw) || minimumValue < 12.0) ? @"15.0" : (minimumValue > 26.0 ? @"26.0" : minimumRaw); if (![minimum isEqual:minimumRaw]) log([NSString stringWithFormat:@"تم إصلاح الحد الأدنى لإصدار iOS تلقائياً من %@ إلى %@.", minimumRaw, minimum]);
    if (!displayName.length) { *errorMessage = @"اسم التطبيق فارغ."; return NO; }
    if (!IPAValidBundleID(bundleID)) { *errorMessage = @"معرّف الحزمة غير صحيح. مثال: com.example.myapp"; return NO; }
    if (!IPAValidVersion(version) || !IPAValidVersion(buildNumber) || !IPAValidVersion(minimum)) { *errorMessage = @"الإصدار أو رقم البناء أو أقل iOS غير صحيح. استخدم أرقاماً ونقاطاً فقط."; return NO; }
    NSString *executableName = IPAExecutableName(displayName);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *buildDir = [projectPath stringByAppendingPathComponent:@".ipa-build"];
    NSString *outputDir = [projectPath stringByAppendingPathComponent:@"Output"];
    [fm removeItemAtPath:buildDir error:nil];
    NSError *error = nil;
    if (![fm createDirectoryAtPath:buildDir withIntermediateDirectories:YES attributes:nil error:&error] || ![fm createDirectoryAtPath:outputDir withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSString *ipaName = [executableName stringByAppendingPathExtension:@"ipa"];
    NSString *finalIPA = [outputDir stringByAppendingPathComponent:ipaName];
    [fm removeItemAtPath:finalIPA error:nil];
    NSSet *extensions = [NSSet setWithArray:@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"C"]];
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:projectPath];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        if ([relative hasPrefix:@".ipa-build/"] || [relative hasPrefix:@"Output/"] || [relative hasPrefix:@"Resources/"]) continue;
        NSString *full = [projectPath stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        if ([extensions containsObject:full.pathExtension]) [sources addObject:full];
    }
    [sources sortUsingSelector:@selector(compare:)];
    if (!sources.count) { *errorMessage = @"لا توجد ملفات مصدر (.m أو .mm أو .c أو .cpp) في المشروع."; return NO; }
    log([NSString stringWithFormat:@"بدء بناء IPA: %@ (%@)", displayName, bundleID]);
    log([NSString stringWithFormat:@"عدد ملفات المصدر: %lu", (unsigned long)sources.count]);
    NSMutableDictionary *sdkConfig = [config mutableCopy]; sdkConfig[@"deploymentTarget"] = minimum; NSDictionary *sdkSettings = TMCSDKBuildSettings(sdkConfig, NSUserDefaults.standardUserDefaults, &error);
    if (!sdkSettings) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز إعدادات SDK: %@", error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    NSString *sdkVersion = sdkSettings[@"sdkVersion"] ?: @"16.4"; if ([sdkSettings[@"deploymentTarget"] isKindOfClass:NSString.class]) minimum = sdkSettings[@"deploymentTarget"];
    NSString *cacheRoot = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *sdk = TMCPrepareSelectedSDK(NSBundle.mainBundle, cacheRoot, sdkVersion, &error);
    if (!sdk.length) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز SDK %@: %@", sdkVersion, error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    log([NSString stringWithFormat:@"SDK: %@ — أقل iOS: %@ — arm64", sdkVersion, minimum]);
    NSString *headers = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"ClangInclude"];
    NSString *include = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Include"];
    NSString *vendorFrameworks = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"VendorFrameworks"];
    NSMutableArray<NSString *> *objects = [NSMutableArray array];
    for (NSUInteger index = 0; index < sources.count; index++) {
        NSString *source = sources[index];
        NSString *ext = source.pathExtension;
        BOOL cpp = [@[@"mm", @"cpp", @"cc", @"cxx", @"C"] containsObject:ext];
        BOOL objc = [@[@"m", @"mm"] containsObject:ext];
        NSString *object = [buildDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu.o", (unsigned long)index]];
        NSMutableArray *arguments = [@[@"clang", @"-cc1", @"-fdiagnostics-parseable-fixits", @"-triple", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum], @"-emit-obj", @"-target-cpu", @"apple-a7", @"-target-feature", @"+neon", @"-target-feature", @"+fp-armv8", @"-target-abi", @"darwinpcs", @"-fgnuc-version=4.2.1", @"-mrelocation-model", @"pic", @"-pic-level", @"2", @"-fblocks", @"-isysroot", sdk, @"-internal-isystem", headers, @"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include"], @"-I", include, @"-I", projectPath, @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-mframe-pointer=non-leaf", @"-funwind-tables=1"] mutableCopy];
        if ([sdkVersion isEqualToString:@"26.0"]) [arguments addObjectsFromArray:@[@"-DTARGET_OS_IPHONE=1", @"-DTARGET_OS_IOS=1", @"-DTARGET_OS_MAC=1", @"-DTARGET_OS_OSX=0", @"-DTARGET_OS_MACCATALYST=0", @"-F", [sdk stringByAppendingPathComponent:@"System/Library/SubFrameworks"]]];
        [arguments addObjectsFromArray:@[@"-O2"]];
        if (cpp) [arguments addObjectsFromArray:@[@"-x", objc ? @"objective-c++" : @"c++", @"-std=c++17", @"-fcxx-exceptions", @"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include/c++/v1"]]];
        else if (objc) [arguments addObjectsFromArray:@[@"-x", @"objective-c"]];
        else [arguments addObjectsFromArray:@[@"-x", @"c"]];
        if (objc) [arguments addObjectsFromArray:@[@"-fobjc-arc", [NSString stringWithFormat:@"-fobjc-runtime=ios-%@", minimum], @"-fobjc-exceptions", @"-fexceptions"]];
        if (cpp) [arguments addObject:@"-fexceptions"];
        [arguments addObjectsFromArray:@[@"-o", object, source]];
        log([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent]);
        NSString *toolOutput = nil;
        int status = TMCRunCompilerTool(arguments, &toolOutput);
        if (toolOutput.length) log(toolOutput);
        if (status != 0 || ![fm fileExistsAtPath:object]) { *errorMessage = [NSString stringWithFormat:@"فشل تجميع %@. راجع سجل البناء.", source.lastPathComponent]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        [objects addObject:object];
    }
    NSString *payloadDir = [buildDir stringByAppendingPathComponent:@"Payload"];
    NSString *appDir = [payloadDir stringByAppendingPathComponent:[executableName stringByAppendingPathExtension:@"app"]];
    if (![fm createDirectoryAtPath:appDir withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSString *executablePath = [appDir stringByAppendingPathComponent:executableName];
    NSMutableArray *linkArguments = [@[@"ld64.lld", @"-arch", @"arm64", @"-pie", @"-platform_version", @"ios", minimum, sdkVersion, @"-syslibroot", sdk, @"-lSystem", @"-lobjc", @"-lc++", @"-framework", @"Foundation", @"-framework", @"UIKit",@"-framework",@"CoreGraphics",@"-framework",@"QuartzCore",@"-framework",@"CoreFoundation", @"-F", vendorFrameworks, @"-rpath", @"@executable_path/Frameworks"] mutableCopy];
    NSSet *defaultFrameworks=[NSSet setWithArray:@[@"Foundation",@"UIKit",@"CoreGraphics",@"QuartzCore",@"CoreFoundation"]]; for (NSString *framework in IPAListValue(IPAConfigString(config, @"frameworks", @""))) if (![defaultFrameworks containsObject:framework]) [linkArguments addObjectsFromArray:@[@"-framework", framework]];
    for (NSString *library in IPAListValue(IPAConfigString(config, @"libraries", @""))) [linkArguments addObject:[@"-l" stringByAppendingString:library]];
    [linkArguments addObjectsFromArray:objects];
    [linkArguments addObjectsFromArray:@[@"-o", executablePath]];
    log(@"ربط الملف التنفيذي arm64...");
    NSString *linkOutput = nil;
    int linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
    if (linkOutput.length) log(linkOutput);
    if (linkStatus != 0 || ![fm fileExistsAtPath:executablePath]) { *errorMessage = @"فشل ربط الملف التنفيذي. تأكد من وجود main ومن الإطارات والمكتبات. راجع سجل البناء."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:executablePath error:nil];
    NSString *resourcesDir = [projectPath stringByAppendingPathComponent:@"Resources"];
    for (NSString *item in [fm contentsOfDirectoryAtPath:resourcesDir error:nil] ?: @[]) {        if ([item isEqualToString:@"Info.plist"] || [item isEqualToString:executableName]) continue;
        NSString *from = [resourcesDir stringByAppendingPathComponent:item];
        NSDictionary *attrs = [fm attributesOfItemAtPath:from error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) { *errorMessage = @"يوجد رابط رمزي داخل Resources. احذفه ثم أعد البناء."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        if (![fm copyItemAtPath:from toPath:[appDir stringByAppendingPathComponent:item] error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر نسخ المورد %@: %@", item, error.localizedDescription]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    }
    BOOL hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]];
    if (!hasIcon) {
        NSString *icon = [projectPath stringByAppendingPathComponent:@"AppIcon.png"];
        if ([fm fileExistsAtPath:icon]) { [fm copyItemAtPath:icon toPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"] error:nil]; hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]]; }
    }
    NSMutableDictionary *plist = [@{@"CFBundleExecutable": executableName, @"CFBundleIdentifier": bundleID, @"CFBundleName": displayName, @"CFBundleDisplayName": displayName, @"CFBundleShortVersionString": version, @"CFBundleVersion": buildNumber, @"CFBundlePackageType": @"APPL", @"LSRequiresIPhoneOS": @YES, @"CFBundleInfoDictionaryVersion": @"6.0", @"MinimumOSVersion": minimum, @"UIDeviceFamily": @[@1, @2], @"UIRequiredDeviceCapabilities": @[@"arm64"], @"UISupportedInterfaceOrientations": @[@"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"], @"CFBundleDevelopmentRegion": @"ar"} mutableCopy];
    if (hasIcon) plist[@"CFBundleIcons"] = @{@"CFBundlePrimaryIcon": @{@"CFBundleIconFiles": @[@"AppIcon"], @"UIPrerenderedIcon": @NO}};
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!plistData || ![plistData writeToFile:[appDir stringByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة Info.plist: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    log(@"تغليف Payload داخل IPA بدون روابط رمزية...");
    NSString *zipError = nil;
    NSString *temporaryIPA = [buildDir stringByAppendingPathComponent:ipaName];
    if (!IPAWriteZip(payloadDir, temporaryIPA, &zipError)) { *errorMessage = [NSString stringWithFormat:@"فشل تغليف IPA: %@", zipError ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (![fm moveItemAtPath:temporaryIPA toPath:finalIPA error:&error]) { *errorMessage = error.localizedDescription; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    unsigned long long size = [fm attributesOfItemAtPath:finalIPA error:nil][NSFileSize] ? [[fm attributesOfItemAtPath:finalIPA error:nil][NSFileSize] unsignedLongLongValue] : 0;
    log([NSString stringWithFormat:@"اكتمل بناء IPA بنجاح: %@ (%llu بايت)", ipaName, size]);
    *outputIPA = finalIPA; return YES;
}
static NSString *IPABuildLogPath(NSString *projectPath){NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;return [[docs stringByAppendingPathComponent:@"IPABuildLogs"] stringByAppendingPathComponent:[projectPath.lastPathComponent stringByAppendingPathExtension:@"log"]];} static void IPAPersistLog(NSString *projectPath,NSString *line){NSString *path=IPABuildLogPath(projectPath);[NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];NSData *data=[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];if(![NSFileManager.defaultManager fileExistsAtPath:path])[data writeToFile:path atomically:YES];else{NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:path];[handle seekToEndOfFile];[handle writeData:data];[handle closeFile];}} static void IPAShowAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}
@interface IPAFileEditorViewController : UIViewController
@property (nonatomic, copy) NSString *filePath;
@end
@implementation IPAFileEditorViewController { UITextView *_textView; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = self.filePath.lastPathComponent; self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"حفظ" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    _textView = [[UITextView alloc] initWithFrame:self.view.bounds]; _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _textView.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular]; _textView.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    _textView.autocorrectionType = UITextAutocorrectionTypeNo; _textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _textView.text = [NSString stringWithContentsOfFile:self.filePath encoding:NSUTF8StringEncoding error:nil] ?: @"";
    [self.view addSubview:_textView];
}
- (void)save {
    NSError *error = nil;
    if ([_textView.text writeToFile:self.filePath atomically:YES encoding:NSUTF8StringEncoding error:&error]) IPAShowAlert(self, @"تم الحفظ", @"حُفظ الملف بنجاح.");
    else IPAShowAlert(self, @"تعذر الحفظ", error.localizedDescription ?: @"خطأ غير معروف");
}
@end
@interface IPAFileListViewController : UITableViewController
@property (nonatomic, copy) NSString *projectPath;
@end
@implementation IPAFileListViewController { NSArray<NSString *> *_files; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"ملفات المشروع";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addFile)];
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }
- (void)reload {
    NSMutableArray *files = [NSMutableArray array]; NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:self.projectPath]; NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        if ([relative hasPrefix:@".ipa-build"] || [relative hasPrefix:@"Output"]) continue;
        NSDictionary *attrs = [fm attributesOfItemAtPath:[self.projectPath stringByAppendingPathComponent:relative] error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) [files addObject:relative];
    }
    [files sortUsingSelector:@selector(compare:)]; _files = files; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _files.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"file"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"file"];
    cell.textLabel.text = _files[indexPath.row]; cell.textLabel.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *path = [self.projectPath stringByAppendingPathComponent:_files[indexPath.row]];
    if (![NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]) { IPAShowAlert(self, @"ملف ثنائي", @"هذا الملف لا يمكن تحريره كنص."); return; }
    IPAProEditorViewController *editor = [[IPAProEditorViewController alloc] initWithFilePath:path projectPath:self.projectPath];
    [self.navigationController pushViewController:editor animated:YES];
}
- (void)addFile {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"ملف جديد" message:@"مثال: Helper.m أو Helper.cpp أو Resources/data.txt" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"اسم الملف"; field.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = IPATrim(alert.textFields.firstObject.text ?: @"");
        if (!name.length || [name containsString:@".."]) { IPAShowAlert(weakSelf, @"اسم غير صحيح", @"أدخل اسم ملف صحيحاً."); return; }
        NSString *path = [weakSelf.projectPath stringByAppendingPathComponent:name];
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) { IPAShowAlert(weakSelf, @"الملف موجود", @"يوجد ملف بهذا الاسم."); return; }
        [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; [weakSelf reload];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
@interface IPAProjectViewController : UIViewController <UIDocumentPickerDelegate,PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *projectPath;
@end
@implementation IPAProjectViewController {
    UITextField *_nameField; UITextField *_bundleField; UITextField *_versionField; UITextField *_buildField;
    UITextField *_minimumField; UITextField *_frameworksField; UITextField *_librariesField;
    UITextView *_logView; UIButton *_buildButton; UIButton *_shareButton; NSString *_lastIPA; UITextField *_ownerField; UITextField *_repoField; UITextField *_branchField; UITextField *_tokenField; UILabel *_githubStatus; UIImageView *_iconPreview; TFGitHubRepositories *_githubClient; NSString *_backgroundToken;
}
- (UITextField *)fieldWithTitle:(NSString *)title value:(NSString *)value stack:(UIStackView *)stack ltr:(BOOL)ltr {
    UILabel *label = [UILabel new]; label.text = title; label.font = [UIFont boldSystemFontOfSize:15]; [stack addArrangedSubview:label];
    UITextField *field = [UITextField new]; field.text = value; field.borderStyle = UITextBorderStyleRoundedRect;
    field.autocorrectionType = UITextAutocorrectionTypeNo; field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    if (ltr) { field.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; field.textAlignment = NSTextAlignmentLeft; }
    [field.heightAnchor constraintEqualToConstant:44].active = YES; [stack addArrangedSubview:field]; return field;
}
- (void)addSectionHeader:(NSString *)title stack:(UIStackView *)stack { UILabel *label=[UILabel new]; label.text=title; label.font=[UIFont boldSystemFontOfSize:19]; label.textColor=[UIColor systemRedColor]; label.textAlignment=NSTextAlignmentRight; label.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft; [stack addArrangedSubview:label]; }
- (UITextField *)hiddenFieldWithValue:(NSString *)value { UITextField *field=[UITextField new]; field.text=value ?: @""; field.hidden=YES; return field; }
- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action stack:(UIStackView *)stack {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem]; [button setTitle:title forState:UIControlStateNormal];
    button.backgroundColor=[UIColor colorWithRed:0.16 green:0.16 blue:0.16 alpha:1]; button.layer.borderColor=[UIColor systemRedColor].CGColor; button.layer.borderWidth=1.5; button.layer.cornerRadius=12; button.clipsToBounds=YES; [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal]; [button setTitleColor:[UIColor systemGrayColor] forState:UIControlStateDisabled]; button.titleLabel.textAlignment=NSTextAlignmentCenter; button.titleLabel.font = [UIFont boldSystemFontOfSize:17]; [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintEqualToConstant:54].active = YES; [stack addArrangedSubview:button]; return button;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"إعدادات IPA"; self.view.backgroundColor = UIColor.systemBackgroundColor;
    NSDictionary *config = IPAReadConfig(self.projectPath);
    UIScrollView *scroll = [UIScrollView new]; scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboard)]; dismissTap.cancelsTouchesInView = NO; [self.view addGestureRecognizer:dismissTap]; scroll.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new]; stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO; [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor], [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16], [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16], [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16], [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16]]];
    [self addSectionHeader:@"إعدادات المشروع" stack:stack]; _nameField = [self fieldWithTitle:@"اسم التطبيق" value:IPAConfigString(config, @"displayName", self.projectPath.lastPathComponent) stack:stack ltr:NO];
    _bundleField = [self fieldWithTitle:@"معرّف الحزمة (Bundle ID)" value:IPAConfigString(config, @"bundleID", @"com.example.myapp") stack:stack ltr:YES];
    _versionField = [self fieldWithTitle:@"الإصدار" value:IPAConfigString(config, @"version", @"1.0") stack:stack ltr:YES];
    _buildField = [self fieldWithTitle:@"رقم البناء" value:IPAConfigString(config, @"build", @"1") stack:stack ltr:YES];
    _minimumField = [self fieldWithTitle:@"أقل إصدار iOS" value:IPAConfigString(config, @"minimumIOS", @"15.0") stack:stack ltr:YES];
    _frameworksField = [self fieldWithTitle:@"إطارات إضافية (افصل بفاصلة)" value:IPAConfigString(config, @"frameworks", @"") stack:stack ltr:YES];
    _librariesField = [self fieldWithTitle:@"مكتبات إضافية بدون -l (افصل بفاصلة)" value:IPAConfigString(config, @"libraries", @"") stack:stack ltr:YES];
      UILabel *githubLabel = [UILabel new]; githubLabel.text = @"مزامنة GitHub"; githubLabel.font = [UIFont boldSystemFontOfSize:18]; githubLabel.textColor = UIColor.systemRedColor; [stack addArrangedSubview:githubLabel]; _ownerField = [self fieldWithTitle:@"مالك المستودع" value:IPAConfigString(config, @"githubOwner", @"") stack:stack ltr:YES]; _repoField = [self fieldWithTitle:@"اسم المستودع" value:IPAConfigString(config, @"githubRepo", @"") stack:stack ltr:YES]; _branchField = [self fieldWithTitle:@"الفرع" value:IPAConfigString(config, @"githubBranch", @"main") stack:stack ltr:YES]; _tokenField = [self fieldWithTitle:@"رمز الوصول الشخصي" value:@"" stack:stack ltr:YES]; _tokenField.secureTextEntry = YES; _tokenField.placeholder = [TFGitHubRepositories savedIPAToken] ? @"توكن محفوظ في Keychain" : @"الصق التوكن هنا"; UILabel *githubHelp = [UILabel new]; githubHelp.numberOfLines = 0; githubHelp.text = @"يحتاج التوكن صلاحية Contents: Read and write لهذا المستودع. يُحفظ التوكن في Keychain فقط، ولا يُكتب في ملفات المشروع."; [stack addArrangedSubview:githubHelp]; _githubStatus = [UILabel new]; _githubStatus.numberOfLines = 0; _githubStatus.textColor = UIColor.systemRedColor; [stack addArrangedSubview:_githubStatus];      for (UIView *v in @[_ownerField,_repoField,_branchField,_tokenField]) { NSInteger i=[stack.arrangedSubviews indexOfObject:v]; if (i>0) { UIView *lab=stack.arrangedSubviews[i-1]; [stack removeArrangedSubview:lab]; [lab removeFromSuperview]; } [stack removeArrangedSubview:v]; [v removeFromSuperview]; } [self addSectionHeader:@"الحفظ وإصدار iOS" stack:stack]; [self buttonWithTitle:@"حفظ الإعدادات" action:@selector(saveSettings) stack:stack];[self buttonWithTitle:@"اختيار أقل إصدار iOS" action:@selector(chooseMinimum) stack:stack];[self addSectionHeader:@"GitHub" stack:stack]; [self refreshGitHubStatus]; if (_githubStatus) { [stack removeArrangedSubview:_githubStatus]; [_githubStatus removeFromSuperview]; [stack addArrangedSubview:_githubStatus]; } [self buttonWithTitle:@"تسجيل الدخول إلى GitHub" action:@selector(signInGitHub) stack:stack]; [self buttonWithTitle:@"اختيار / تغيير مستودع GitHub" action:@selector(chooseGitHubRepository) stack:stack]; [self buttonWithTitle:@"رفع إلى GitHub" action:@selector(uploadGitHub) stack:stack];[self buttonWithTitle:@"تنزيل التحديث" action:@selector(downloadGitHub) stack:stack];[self buttonWithTitle:@"تسجيل الخروج من GitHub" action:@selector(clearGitHubToken) stack:stack];[self addSectionHeader:@"الذكاء الاصطناعي" stack:stack]; [self buttonWithTitle:@"فتح مساعد الذكاء الاصطناعي" action:@selector(openAI) stack:stack];[self addSectionHeader:@"الأيقونة والملفات" stack:stack]; _iconPreview = [UIImageView new]; _iconPreview.contentMode = UIViewContentModeScaleAspectFit; [_iconPreview.heightAnchor constraintEqualToConstant:96].active = YES; [stack addArrangedSubview:_iconPreview]; [self refreshIconPreview];
    [self buttonWithTitle:@"ملفات المشروع" action:@selector(openFiles) stack:stack];
    [self buttonWithTitle:@"اختيار أيقونة من الاستوديو أو الملفات" action:@selector(chooseIconSource) stack:stack];
    [self addSectionHeader:@"البناء والمشاركة" stack:stack]; _buildButton = [self buttonWithTitle:@"بناء IPA" action:@selector(buildIPA) stack:stack]; _buildButton.backgroundColor=[UIColor systemRedColor]; _buildButton.layer.borderColor=[UIColor whiteColor].CGColor; [_buildButton.heightAnchor constraintEqualToConstant:62].active=YES;
    _shareButton = [self buttonWithTitle:@"مشاركة / تصدير IPA" action:@selector(shareIPA) stack:stack]; _shareButton.alpha=_shareButton.enabled?1:0.45; _shareButton.enabled = NO;
    UILabel *logLabel = [UILabel new]; logLabel.text = @"سجل البناء"; logLabel.font = [UIFont boldSystemFontOfSize:15]; [stack addArrangedSubview:logLabel];
    _logView = [UITextView new]; _logView.editable = NO; _logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    _logView.backgroundColor = UIColor.secondarySystemBackgroundColor; _logView.selectable = YES; _logView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; UILongPressGestureRecognizer *copyLogGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]; [_logView addGestureRecognizer:copyLogGesture]; NSString *savedLog = [NSString stringWithContentsOfFile:IPABuildLogPath(self.projectPath) encoding:NSUTF8StringEncoding error:nil]; if (savedLog.length) _logView.text = savedLog; [_logView.heightAnchor constraintEqualToConstant:260].active = YES; [stack addArrangedSubview:_logView];
}
- (BOOL)saveSettings { NSString *minimumRaw = IPATrim(_minimumField.text); double minimumValue = minimumRaw.doubleValue; NSString *minimumFixed = (!IPAValidVersion(minimumRaw) || minimumValue < 12.0) ? @"15.0" : (minimumValue > 26.0 ? @"26.0" : minimumRaw); if (![minimumFixed isEqual:minimumRaw]) { _minimumField.text = minimumFixed; [self appendLog:[NSString stringWithFormat:@"تم إصلاح الحد الأدنى لإصدار iOS تلقائياً إلى %@. النطاق المدعوم 12.0 إلى 26.0 بحسب SDK المختار.", minimumFixed]]; }
    NSDictionary *config = @{@"displayName": IPATrim(_nameField.text ?: @""), @"bundleID": IPATrim(_bundleField.text ?: @""), @"version": IPATrim(_versionField.text ?: @""), @"build": IPATrim(_buildField.text ?: @""), @"minimumIOS": IPATrim(_minimumField.text ?: @""), @"frameworks": IPATrim(_frameworksField.text ?: @""), @"libraries": IPATrim(_librariesField.text ?: @"")};
    if (![config[@"displayName"] length]) { IPAShowAlert(self, @"اسم التطبيق فارغ", @"أدخل اسماً للتطبيق."); return NO; }
    if (!IPAValidBundleID(config[@"bundleID"])) { IPAShowAlert(self, @"معرّف حزمة غير صحيح", @"استخدم صيغة مثل com.example.myapp"); return NO; }
    if (!IPAValidVersion(config[@"version"]) || !IPAValidVersion(config[@"build"]) || !IPAValidVersion(config[@"minimumIOS"])) { IPAShowAlert(self, @"قيم غير صحيحة", @"الإصدار ورقم البناء وأقل iOS يجب أن تكون أرقاماً ونقاطاً فقط."); return NO; }
    NSError *error = nil;
    NSMutableDictionary *mergedConfig = [IPAReadConfig(self.projectPath) mutableCopy]; [mergedConfig addEntriesFromDictionary:config]; mergedConfig[@"githubOwner"] = IPATrim(_ownerField.text); mergedConfig[@"githubRepo"] = IPATrim(_repoField.text); mergedConfig[@"githubBranch"] = IPATrim(_branchField.text).length ? IPATrim(_branchField.text) : @"main"; if (!IPAWriteConfig(self.projectPath, mergedConfig, &error)) { IPAShowAlert(self, @"تعذر الحفظ", error.localizedDescription ?: @"خطأ غير معروف"); return NO; }
    return YES;
}
- (void)openFiles { IPAFileListViewController *files = [IPAFileListViewController new]; files.projectPath = self.projectPath; [self.navigationController pushViewController:files animated:YES]; }
- (void)importIcon {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
    picker.delegate = self; picker.allowsMultipleSelection = NO; [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject; if (!url) return;
    NSData *iconData = [NSData dataWithContentsOfFile:url.path]; UIImage *iconImage = iconData ? [UIImage imageWithData:iconData] : nil; if (iconImage) { [self saveIconImage:iconImage]; return; } IPAShowAlert(self, @"صورة غير صالحة", @"تعذر قراءة الصورة المختارة. جرّب صورة أخرى."); return; NSString *destination = [self.projectPath stringByAppendingPathComponent:@"AppIcon.png"];
    [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
    NSError *error = nil;
    if ([NSFileManager.defaultManager copyItemAtPath:url.path toPath:destination error:&error]) IPAShowAlert(self, @"تم استيراد الأيقونة", @"ستُنسخ الأيقونة إلى حزمة التطبيق عند البناء.");
    else IPAShowAlert(self, @"تعذر استيراد الأيقونة", error.localizedDescription ?: @"خطأ غير معروف");
}
- (void)appendLog:(NSString *)line { IPAPersistLog(self.projectPath, line);
    dispatch_async(dispatch_get_main_queue(), ^{ self->_logView.text = [self->_logView.text stringByAppendingFormat:@"%@\n", line]; [self->_logView scrollRangeToVisible:NSMakeRange(self->_logView.text.length, 0)]; });
}
- (void)buildIPA {
    if (![self saveSettings]) return;
    if (TMCBuildIsRunning()) { IPAShowAlert(self, @"بناء قيد التشغيل", @"يوجد بناء آخر قيد التشغيل. انتظر حتى ينتهي."); return; }
    _buildButton.enabled = NO; _shareButton.enabled = NO; _logView.text = @""; _lastIPA = nil; [NSFileManager.defaultManager removeItemAtPath:IPABuildLogPath(self.projectPath) error:nil]; TFAIBackgroundSetAudioEnabled(YES); NSString *backgroundToken = TFAIBackgroundBegin(^(NSString *reason) {}); _backgroundToken = backgroundToken; [self appendLog:@"بدأ البناء. سيستمر في الخلفية ما سمح به iOS، ويمكنك مغادرة التطبيق والعودة لرؤية السجل."];
    NSString *projectPath = self.projectPath;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *output = nil; NSString *errorMessage = nil;
        BOOL ok = IPABuildProject(projectPath, ^(NSString *line) { IPAProjectViewController *strongSelf = weakSelf; if (strongSelf) [strongSelf appendLog:line]; else IPAPersistLog(projectPath, line); }, &output, &errorMessage); dispatch_async(dispatch_get_main_queue(), ^{ TFAIBackgroundEnd(backgroundToken, ok); });
        dispatch_async(dispatch_get_main_queue(), ^{
            IPAProjectViewController *strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_buildButton.enabled = YES;
            if (ok) { strongSelf->_lastIPA = output; strongSelf->_shareButton.enabled = YES; _shareButton.alpha=1; IPAShowAlert(weakSelf, @"اكتمل بناء IPA", [NSString stringWithFormat:@"الملف جاهز للمشاركة أو التصدير: %@", output.lastPathComponent]); }
            else { [weakSelf appendLog:[NSString stringWithFormat:@"فشل البناء: %@", errorMessage ?: @"خطأ غير معروف"]]; IPAShowAlert(weakSelf, @"فشل بناء IPA", errorMessage ?: @"خطأ غير معروف"); }
        });
    });
}
- (void)dismissKeyboard { [self.view endEditing:YES]; } - (void)copyLog:(UILongPressGestureRecognizer *)gesture { if (gesture.state != UIGestureRecognizerStateBegan) return; UIPasteboard.generalPasteboard.string = _logView.text ?: @""; [_logView selectAll:nil]; UIMenuController *menu = UIMenuController.sharedMenuController; [menu showMenuFromView:_logView rect:_logView.bounds]; IPAShowAlert(self, @"تم النسخ", @"تم نسخ سجل البناء كاملاً."); } - (void)chooseMinimum { UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"أقل إصدار iOS" message:@"النطاق المدعوم من 12.0 إلى 16.4 مع SDK المدمج، وإلى 26.0 مع SDK 26 القابل للتنزيل. لا يوجد SDK متاح حتى 27.3." preferredStyle:UIAlertControllerStyleActionSheet]; for (NSString *version in @[@"12.0", @"13.0", @"14.0", @"15.0", @"15.5", @"16.0", @"16.4", @"17.0", @"18.0", @"26.0"]) [sheet addAction:[UIAlertAction actionWithTitle:version style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { _minimumField.text = version; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; sheet.popoverPresentationController.sourceView = self.view; [self presentViewController:sheet animated:YES completion:nil]; } - (void)openAI { UIViewController *root = self.view.window.rootViewController ?: self; TMCOpenAIConversation(root, nil, nil); } - (NSString *)githubTokenToUse { NSString *entered = IPATrim(_tokenField.text); if (entered.length) { if (![TFGitHubRepositories saveIPAToken:entered]) { _githubStatus.text = @"تعذر حفظ التوكن في Keychain."; return nil; } _tokenField.text = @""; _tokenField.placeholder = @"توكن محفوظ في Keychain"; return entered; } return [TFGitHubRepositories savedIPAToken]; } - (void)saveGitHubConnection { if (![self saveSettings]) return; NSString *token = [self githubTokenToUse]; _githubStatus.text = token.length ? @"تم حفظ اتصال GitHub. التوكن في Keychain فقط." : @"أدخل رمز الوصول الشخصي. يحتاج صلاحية Contents: Read and write للمستودع."; } - (void)refreshGitHubStatus {
 NSString *token=[TFGitHubRepositories savedIPAToken];
 if (_tokenField && token.length) _tokenField.text=token;
 if (!_githubStatus) return;
 _githubStatus.numberOfLines=0; _githubStatus.textAlignment=NSTextAlignmentRight;
 if (!token.length) { _githubStatus.text=@"غير متصل بـ GitHub. سجّل الدخول لاختيار مستودعك دون إدخال توكن يدويًا."; return; }
 if (_ownerField.text.length && _repoField.text.length) _githubStatus.text=[NSString stringWithFormat:@"متصل بـ GitHub • %@/%@ (%@)",_ownerField.text,_repoField.text,_branchField.text.length?_branchField.text:@"main"] ;
 else _githubStatus.text=@"متصل بـ GitHub • اختر مستودعًا للمزامنة.";
}
- (NSString *)githubOAuthClientID {
 NSString *cid=[[NSBundle mainBundle] objectForInfoDictionaryKey:@"GitHubOAuthClientID"];
 if (!cid.length) cid=[[NSUserDefaults standardUserDefaults] stringForKey:@"ZenithGitHubOAuthClientID"] ;
 return [cid stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}
- (void)signInGitHub {
 NSString *cid=[self githubOAuthClientID];
 if (cid.length) { [self startGitHubDeviceFlowWithClientID:cid]; return; }
 UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"تسجيل الدخول إلى GitHub" message:@"يلزم إعداد لمرة واحدة: أنشئ GitHub OAuth App وفعّل Device Flow، ثم أدخل Client ID فقط هنا. لا تُدخل كلمة مرور أو توكن أو Client Secret. بعدها سيفتح تسجيل الدخول الرسمي في GitHub وتُحفظ الجلسة في Keychain." preferredStyle:UIAlertControllerStyleAlert];
 [alert addTextFieldWithConfigurationHandler:^(UITextField *field){ field.placeholder=@"GitHub OAuth Client ID"; field.autocapitalizationType=UITextAutocapitalizationTypeNone; field.autocorrectionType=UITextAutocorrectionTypeNo; }];
 __weak typeof(self) weakSelf=self;
 [alert addAction:[UIAlertAction actionWithTitle:@"فتح إعدادات OAuth في GitHub" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){ [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://github.com/settings/developers"] options:@{} completionHandler:nil]; }]];
 [alert addAction:[UIAlertAction actionWithTitle:@"حفظ وبدء تسجيل الدخول" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ NSString *value=[alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; if (!value.length) return; [[NSUserDefaults standardUserDefaults] setObject:value forKey:@"ZenithGitHubOAuthClientID"]; [weakSelf startGitHubDeviceFlowWithClientID:value]; }]];
 [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [self presentViewController:alert animated:YES completion:nil];
}
- (void)postGitHubForm:(NSString *)url body:(NSString *)body completion:(void (^)(NSDictionary *,NSError *))completion {
 NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
 request.HTTPMethod=@"POST"; [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
 [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
 request.HTTPBody=[body dataUsingEncoding:NSUTF8StringEncoding];
 [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
  NSDictionary *json=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
  dispatch_async(dispatch_get_main_queue(),^{ completion([json isKindOfClass:[NSDictionary class]]?json:@{},error); });
 }] resume];
}
- (NSString *)formEscape:(NSString *)value { return [value stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: @""; }
- (void)startGitHubDeviceFlowWithClientID:(NSString *)cid {
 __weak typeof(self) weakSelf=self;
 NSString *body=[NSString stringWithFormat:@"client_id=%@&scope=repo",[self formEscape:cid]];
 [self postGitHubForm:@"https://github.com/login/device/code" body:body completion:^(NSDictionary *json,NSError *error){
  NSString *deviceCode=json[@"device_code"]; NSString *userCode=json[@"user_code"] ?: @"";
  NSString *uri=json[@"verification_uri_complete"] ?: json[@"verification_uri"] ?: @"https://github.com/login/device";
  if (!deviceCode.length) { [weakSelf showGitHubMessage:[NSString stringWithFormat:@"تعذر بدء تسجيل الدخول إلى GitHub. تأكد من Client ID وتفعيل Device Flow. %@",json[@"error_description"] ?: error.localizedDescription ?: @""]]; return; }
  UIPasteboard.generalPasteboard.string=userCode;
  [weakSelf showGitHubMessage:[NSString stringWithFormat:@"سيُفتح GitHub لتسجيل الدخول. رمز التحقق: %@ (نُسخ إلى الحافظة). وافق على التطبيق ثم عد إلى Zenith Studio.",userCode]];
  [[UIApplication sharedApplication] openURL:[NSURL URLWithString:uri] options:@{} completionHandler:nil];
  NSTimeInterval interval=[json[@"interval"] doubleValue]; if (interval<5) interval=5;
  NSDate *expires=[NSDate dateWithTimeIntervalSinceNow:[json[@"expires_in"] doubleValue] ?: 900];
  [weakSelf pollGitHubDeviceCode:deviceCode clientID:cid interval:interval expires:expires];
 }];
}
- (void)showGitHubMessage:(NSString *)message {
 UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"GitHub" message:message preferredStyle:UIAlertControllerStyleAlert];
 [alert addAction:[UIAlertAction actionWithTitle:@"حسنًا" style:UIAlertActionStyleDefault handler:nil]];
 UIViewController *presenter=self.presentedViewController ?: self;
 [presenter presentViewController:alert animated:YES completion:nil];
}
- (void)pollGitHubDeviceCode:(NSString *)deviceCode clientID:(NSString *)cid interval:(NSTimeInterval)interval expires:(NSDate *)expires {
 if ([expires timeIntervalSinceNow]<=0) { [self showGitHubMessage:@"انتهت مهلة تسجيل الدخول إلى GitHub. حاول مرة أخرى."]; return; }
 __weak typeof(self) weakSelf=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(interval*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  NSString *body=[NSString stringWithFormat:@"client_id=%@&device_code=%@&grant_type=urn%%3Aietf%%3Aparams%%3Aoauth%%3Agrant-type%%3Adevice_code",[weakSelf formEscape:cid],[weakSelf formEscape:deviceCode]];
  [weakSelf postGitHubForm:@"https://github.com/login/oauth/access_token" body:body completion:^(NSDictionary *json,NSError *error){
   NSString *token=json[@"access_token"];
   if (token.length) { [TFGitHubRepositories saveIPAToken:token]; typeof(self) strongSelf=weakSelf; strongSelf->_tokenField.text=token; [weakSelf refreshGitHubStatus]; [weakSelf chooseGitHubRepository]; return; }
   NSString *err=json[@"error"] ?: @"";
   if ([err isEqualToString:@"authorization_pending"]) [weakSelf pollGitHubDeviceCode:deviceCode clientID:cid interval:interval expires:expires];
   else if ([err isEqualToString:@"slow_down"]) [weakSelf pollGitHubDeviceCode:deviceCode clientID:cid interval:interval+5 expires:expires];
   else [weakSelf showGitHubMessage:[NSString stringWithFormat:@"لم يكتمل تسجيل الدخول إلى GitHub. %@",json[@"error_description"] ?: error.localizedDescription ?: err]];
  }];
 });
}
- (void)chooseGitHubRepository {
 NSString *token=[TFGitHubRepositories savedIPAToken];
 if (!token.length) { [self signInGitHub]; return; }
 __weak typeof(self) weakSelf=self;
 TFGitHubRepositories *repos=[[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"] ;
 [repos listWithToken:token completion:^(NSArray *repositories,NSError *error){
  if (!repositories.count) { [weakSelf showGitHubMessage:[NSString stringWithFormat:@"لم تُجلب مستودعات GitHub. %@",error.localizedDescription ?: @"لا توجد مستودعات متاحة لهذا الحساب."]]; return; }
  UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"اختيار مستودع GitHub" message:@"اختر المستودع الذي ستتم مزامنة مشروع IPA معه. يمكنك تغييره لاحقًا من الزر نفسه." preferredStyle:UIAlertControllerStyleActionSheet];
  for (NSDictionary *repo in repositories) {
   NSString *title=repo[@"full_name"] ?: repo[@"name"] ?: @"GitHub";
   [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
    typeof(self) strongSelf=weakSelf; strongSelf->_ownerField.text=repo[@"owner"][@"login"]; strongSelf->_repoField.text=repo[@"name"];
    NSString *branch=repo[@"default_branch"]; strongSelf->_branchField.text=branch.length?branch:@"main";
    [weakSelf saveSettings]; [weakSelf refreshGitHubStatus];
   }]];
  }
  [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
  sheet.popoverPresentationController.sourceView=weakSelf.view;
  sheet.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(weakSelf.view.bounds),CGRectGetMidY(weakSelf.view.bounds),1,1);
  UIViewController *presenter=weakSelf.presentedViewController ?: weakSelf;
  [presenter presentViewController:sheet animated:YES completion:nil];
 }];
}

- (void)uploadGitHub { if (![self saveSettings]) return; NSString *token = [self githubTokenToUse]; if (!token.length) { _githubStatus.text = @"أدخل رمز الوصول الشخصي أولاً. يحتاج صلاحية Contents: Read and write للمستودع."; return; } _githubClient = [[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"]; _githubStatus.text = @"جارٍ الرفع إلى GitHub…"; __weak IPAProjectViewController *weakSelf = self; [_githubClient uploadIPAProjectAtPath:self.projectPath owner:_ownerField.text repository:_repoField.text branch:_branchField.text token:token progress:^(NSString *message) { { IPAProjectViewController *strongSelf = weakSelf; if (strongSelf) strongSelf->_githubStatus.text = message; } } completion:^(BOOL ok, NSString *message) { IPAProjectViewController *strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_githubStatus.text = message; IPAShowAlert(strongSelf, ok ? @"رفع إلى GitHub" : @"فشل الرفع", message); }]; } - (void)downloadGitHub { UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"تنزيل التحديث" message:@"سيتم استبدال ملفات المشروع المحلية بنسخة GitHub بعد تنزيلها والتحقق منها، مع حفظ نسخة احتياطية في Documents/IPABackups." preferredStyle:UIAlertControllerStyleAlert]; [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; [alert addAction:[UIAlertAction actionWithTitle:@"تنزيل واستبدال" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { [self performDownloadGitHub]; }]]; [self presentViewController:alert animated:YES completion:nil]; } - (void)performDownloadGitHub { if (![self saveSettings]) return; NSString *token = [self githubTokenToUse]; if (!token.length) { _githubStatus.text = @"أدخل رمز الوصول الشخصي أولاً. يحتاج صلاحية Contents: Read and write للمستودع."; return; } _githubClient = [[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"]; _githubStatus.text = @"جارٍ تنزيل التحديث…"; __weak IPAProjectViewController *weakSelf = self; [_githubClient downloadIPAProjectToPath:self.projectPath owner:_ownerField.text repository:_repoField.text branch:_branchField.text token:token progress:^(NSString *message) { { IPAProjectViewController *strongSelf = weakSelf; if (strongSelf) strongSelf->_githubStatus.text = message; } } completion:^(BOOL ok, NSString *message) { IPAProjectViewController *strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_githubStatus.text = message; if (ok) { NSDictionary *config = IPAReadConfig(strongSelf.projectPath); strongSelf->_nameField.text = IPAConfigString(config, @"displayName", strongSelf.projectPath.lastPathComponent); strongSelf->_bundleField.text = IPAConfigString(config, @"bundleID", @""); strongSelf->_versionField.text = IPAConfigString(config, @"version", @"1.0"); strongSelf->_buildField.text = IPAConfigString(config, @"build", @"1"); strongSelf->_minimumField.text = IPAConfigString(config, @"minimumIOS", @"15.0"); strongSelf->_ownerField.text = IPAConfigString(config, @"githubOwner", @""); strongSelf->_repoField.text = IPAConfigString(config, @"githubRepo", @""); strongSelf->_branchField.text = IPAConfigString(config, @"githubBranch", @"main"); [strongSelf refreshIconPreview]; } IPAShowAlert(strongSelf, ok ? @"تنزيل التحديث" : @"فشل التنزيل", message); }]; } - (void)clearGitHubToken { [TFGitHubRepositories clearIPAToken]; _tokenField.text = @""; _tokenField.placeholder = @"الصق التوكن هنا"; _githubStatus.text = @"تم مسح التوكن من Keychain."; } - (void)refreshIconPreview { _iconPreview.image = [UIImage imageWithContentsOfFile:[self.projectPath stringByAppendingPathComponent:@"AppIcon.png"]]; } - (void)chooseIconSource { UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"أيقونة التطبيق" message:@"اختر أي صورة؛ سيتم قصها مربعة وتحويلها داخلياً إلى PNG." preferredStyle:UIAlertControllerStyleActionSheet]; [sheet addAction:[UIAlertAction actionWithTitle:@"الاستوديو" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { PHPickerConfiguration *configuration = [PHPickerConfiguration new]; configuration.filter = [PHPickerFilter imagesFilter]; configuration.selectionLimit = 1; PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration]; picker.delegate = self; [self presentViewController:picker animated:YES completion:nil]; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"الملفات" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self importIcon]; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; sheet.popoverPresentationController.sourceView = self.view; [self presentViewController:sheet animated:YES completion:nil]; } - (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results { [picker dismissViewControllerAnimated:YES completion:nil]; PHPickerResult *result = results.firstObject; if (!result) return; if (![result.itemProvider canLoadObjectOfClass:UIImage.class]) { IPAShowAlert(self, @"صورة غير صالحة", @"تعذر قراءة الصورة المختارة من الاستوديو."); return; } __weak IPAProjectViewController *weakSelf = self; [result.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ IPAProjectViewController *strongSelf = weakSelf; if (!strongSelf) return; if ([object isKindOfClass:UIImage.class]) [strongSelf saveIconImage:(UIImage *)object]; else IPAShowAlert(strongSelf, @"صورة غير صالحة", @"تعذر قراءة الصورة المختارة من الاستوديو."); }); }]; } - (void)saveIconImage:(UIImage *)image { if (!image) return; UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1024, 1024)]; UIImage *square = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) { CGFloat scale = MAX(1024 / image.size.width, 1024 / image.size.height); CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale); [image drawInRect:CGRectMake((1024 - size.width) / 2, (1024 - size.height) / 2, size.width, size.height)]; }]; NSData *data = UIImagePNGRepresentation(square); NSError *error = nil; if (data && [data writeToFile:[self.projectPath stringByAppendingPathComponent:@"AppIcon.png"] options:NSDataWritingAtomic error:&error]) { [self refreshIconPreview]; IPAShowAlert(self, @"الأيقونة", @"تم حفظ الأيقونة بعد قصها مربعة وتحويلها إلى PNG."); } else IPAShowAlert(self, @"تعذر حفظ الأيقونة", error.localizedDescription ?: @"حدث خطأ أثناء حفظ الأيقونة."); } - (void)shareIPA {
    if (!_lastIPA.length || ![NSFileManager.defaultManager fileExistsAtPath:_lastIPA]) { IPAShowAlert(self, @"لا يوجد IPA", @"ابنِ المشروع أولاً ثم شارك الملف الناتج."); return; }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:_lastIPA]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = _shareButton; share.popoverPresentationController.sourceRect = _shareButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}
@end
@interface IPAProjectListViewController : UITableViewController
@end
@implementation IPAProjectListViewController { NSArray<NSString *> *_projects; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"بناء IPA";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(createProject)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"تطبيق تجريبي" style:UIBarButtonItemStylePlain target:self action:@selector(createTestApp)];
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }
- (void)reload {
    NSMutableArray *projects = [NSMutableArray array]; NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:IPAProjectsRoot() error:nil] ?: @[]) {
        NSString *path = [IPAProjectsRoot() stringByAppendingPathComponent:name]; BOOL isDir = NO;
        if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir) [projects addObject:path];
    }
    [projects sortUsingSelector:@selector(compare:)]; _projects = projects; [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return _projects.count ? @"مشاريع IPA" : @"لا توجد مشاريع IPA بعد. أنشئ مشروعاً أو التطبيق التجريبي."; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _projects.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ipa"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ipa"];
    NSString *path = _projects[indexPath.row]; NSDictionary *config = IPAReadConfig(path);
    cell.textLabel.text = IPAConfigString(config, @"displayName", path.lastPathComponent);
    cell.detailTextLabel.text = IPAConfigString(config, @"bundleID", @"");
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    IPAProjectViewController *detail = [IPAProjectViewController new]; detail.projectPath = _projects[indexPath.row];
    [self.navigationController pushViewController:detail animated:YES];
}
- (void)openProjectAtPath:(NSString *)path { IPAProjectViewController *detail = [IPAProjectViewController new]; detail.projectPath = path; [self.navigationController pushViewController:detail animated:YES]; }
- (void)createTestApp {
    NSString *path = nil; NSString *errorMessage = nil;
    if (IPACreateProject(@"ZenithTestApp", YES, &path, &errorMessage)) { [self reload]; [self openProjectAtPath:path]; }
    else {
        NSString *existing = [IPAProjectsRoot() stringByAppendingPathComponent:@"ZenithTestApp"];
        if ([NSFileManager.defaultManager fileExistsAtPath:existing]) [self openProjectAtPath:existing];
        else IPAShowAlert(self, @"تعذر إنشاء التطبيق التجريبي", errorMessage ?: @"خطأ غير معروف");
    }
}
- (void)createProject {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"مشروع IPA جديد" message:@"أدخل اسم التطبيق" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"اسم التطبيق"; }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = IPATrim(alert.textFields.firstObject.text ?: @"");
        if (!name.length) { IPAShowAlert(weakSelf, @"اسم فارغ", @"أدخل اسماً للتطبيق."); return; }
        NSString *path = nil; NSString *errorMessage = nil;
        if (IPACreateProject(name, NO, &path, &errorMessage)) { [weakSelf reload]; [weakSelf openProjectAtPath:path]; }
        else IPAShowAlert(weakSelf, @"تعذر إنشاء المشروع", errorMessage ?: @"خطأ غير معروف");
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
UIViewController *TMCIPAStudioRoot(void) { return [IPAProjectListViewController new]; }
