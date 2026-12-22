#import "IPAStudio.h"
#import "ArchiveImport.h"
#import "SDKResources.h"
#import "GitHubRepositories.h"
#import "IPAProEditor.h"
#import "Studio.h"
#import "StudioLanguage.h"
#import "ZSCertificate.h"
#import "ZSSigner.h"
#import "ZSPreview.h"
#import "ZSInstall.h"
#import "RemotePatch.h"
#import "Build/ZSBuildBackground.h"
#import <PhotosUI/PhotosUI.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <CommonCrypto/CommonDigest.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>

extern char **environ;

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
// Generated apps get standard permission purpose strings automatically.
// Without e.g. NSCameraUsageDescription iOS kills the app at the first
// camera request, and a project Info.plist is not copied into the bundle,
// so the defaults must live here. A project may override any of these (or
// add other Info.plist keys) through an optional "infoPlist" dictionary in
// IPAProject.json; Firebase generatedPlistOverrides still apply on top.
static NSDictionary<NSString *,NSString *> *IPADefaultUsageDescriptions(void) {
    return @{
        @"NSCameraUsageDescription": @"يستخدم التطبيق الكاميرا لعرض أو التقاط الصور داخل التطبيق.",
        @"NSMicrophoneUsageDescription": @"يستخدم التطبيق الميكروفون لتسجيل الصوت داخل التطبيق.",
        @"NSPhotoLibraryUsageDescription": @"يستخدم التطبيق مكتبة الصور لاختيار الصور داخل التطبيق.",
        @"NSPhotoLibraryAddUsageDescription": @"يستخدم التطبيق مكتبة الصور لحفظ الصور داخل التطبيق.",
        @"NSLocationWhenInUseUsageDescription": @"يستخدم التطبيق موقعك أثناء الاستخدام لعرض محتوى قريب منك.",
        @"NSLocationAlwaysAndWhenInUseUsageDescription": @"يستخدم التطبيق موقعك لعرض محتوى قريب منك.",
        @"NSContactsUsageDescription": @"يستخدم التطبيق جهات الاتصال داخل التطبيق.",
        @"NSCalendarsUsageDescription": @"يستخدم التطبيق التقويم داخل التطبيق.",
        @"NSCalendarsFullAccessUsageDescription": @"يستخدم التطبيق التقويم داخل التطبيق.",
        @"NSRemindersUsageDescription": @"يستخدم التطبيق التذكيرات داخل التطبيق.",
        @"NSRemindersFullAccessUsageDescription": @"يستخدم التطبيق التذكيرات داخل التطبيق.",
        @"NSBluetoothAlwaysUsageDescription": @"يستخدم التطبيق البلوتوث للاتصال بالأجهزة القريبة.",
        @"NSBluetoothPeripheralUsageDescription": @"يستخدم التطبيق البلوتوث للاتصال بالأجهزة القريبة.",
        @"NSUserTrackingUsageDescription": @"يستخدم التطبيق معرف الإعلانات لتحسين التجربة داخل التطبيق.",
        @"NSFaceIDUsageDescription": @"يستخدم التطبيق بصمة الوجه للتحقق من هويتك داخل التطبيق.",
        @"NSSpeechRecognitionUsageDescription": @"يستخدم التطبيق التعرف على الكلام لتحويل صوتك إلى نص.",
        @"NSMotionUsageDescription": @"يستخدم التطبيق حساسات الحركة داخل التطبيق.",
        @"NSLocalNetworkUsageDescription": @"يستخدم التطبيق الشبكة المحلية للاتصال بالأجهزة القريبة.",
        @"NSAppleMusicUsageDescription": @"يستخدم التطبيق مكتبة الموسيقى داخل التطبيق.",
        @"NSHealthShareUsageDescription": @"يستخدم التطبيق بيانات الصحة داخل التطبيق.",
        @"NSHealthUpdateUsageDescription": @"يستخدم التطبيق بيانات الصحة داخل التطبيق.",
        @"NSHomeKitUsageDescription": @"يستخدم التطبيق HomeKit للتحكم بأجهزة المنزل.",
    };
}
static BOOL IPAIsPlistValue(id value) {
    if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) return YES;
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) if (!IPAIsPlistValue(item)) return NO;
        return YES;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        for (id key in (NSDictionary *)value)
            if (![key isKindOfClass:NSString.class] || !IPAIsPlistValue(((NSDictionary *)value)[key])) return NO;
        return YES;
    }
    return NO;
}
static BOOL IPAIsNativeSourceExtension(NSString *extension) {
    return [@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"cp", @"c++"] containsObject:extension.lowercaseString];
}
static NSString *IPATemplatePath(NSString *language, NSString *file) {
    return [[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"IPATemplates"] stringByAppendingPathComponent:[language stringByAppendingPathComponent:file]];
}
static BOOL IPASwiftFrontendTargetsIPhoneOS(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (data.length < sizeof(struct mach_header_64)) return NO;
    const uint8_t *bytes = data.bytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 || header.filetype != MH_EXECUTE) return NO;
    NSUInteger offset = sizeof(header);
    BOOL targetsIOS = NO;
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) return NO;
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) return NO;
        if (command.cmd == LC_BUILD_VERSION && command.cmdsize >= sizeof(struct build_version_command)) {
            struct build_version_command build;
            memcpy(&build, bytes + offset, sizeof(build));
            targetsIOS = build.platform == PLATFORM_IOS;
        } else if (command.cmd == LC_VERSION_MIN_IPHONEOS) {
            targetsIOS = YES;
        }
        offset += command.cmdsize;
    }
    return targetsIOS;
}
static NSString *IPASwiftFrontendPath(void) {
    NSString *path=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Toolchains/Swift/usr/bin/swift-frontend"];
    NSString *modules=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Toolchains/Swift/usr/lib/swift/iphoneos"];
    NSString *core=[modules stringByAppendingPathComponent:@"libswiftCore.dylib"];
    NSString *swiftModule=[modules stringByAppendingPathComponent:@"Swift.swiftmodule/arm64-apple-ios.swiftmodule"];
    NSString *swiftInterface=[modules stringByAppendingPathComponent:@"Swift.swiftmodule/arm64-apple-ios.swiftinterface"];
    NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:core error:nil];
    BOOL hasModules=[NSFileManager.defaultManager fileExistsAtPath:swiftModule] || [NSFileManager.defaultManager fileExistsAtPath:swiftInterface];
    return [NSFileManager.defaultManager isExecutableFileAtPath:path] &&
        IPASwiftFrontendTargetsIPhoneOS(path) &&
        hasModules &&
        [attributes[NSFileType] isEqualToString:NSFileTypeRegular] ? path : nil;
}
static NSString *IPASwiftRuntimePath(void) {
    return [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Toolchains/Swift/usr/lib/swift/iphoneos"];
}
static int IPARunBundledTool(NSString *executable, NSArray<NSString *> *arguments, NSString **output) {
    int pipeFD[2];
    if (pipe(pipeFD)!=0) { if(output)*output=[NSString stringWithFormat:@"تعذر إنشاء قناة سجل Swift: %d",errno]; return 127; }
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions,pipeFD[1],STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions,pipeFD[1],STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions,pipeFD[0]);
    posix_spawn_file_actions_addclose(&actions,pipeFD[1]);
    NSMutableArray<NSString *> *argvStrings=[NSMutableArray arrayWithObject:executable];
    [argvStrings addObjectsFromArray:arguments];
    char **argv=calloc(argvStrings.count+1,sizeof(char *));
    for(NSUInteger i=0;i<argvStrings.count;i++)argv[i]=(char *)argvStrings[i].UTF8String;
    pid_t pid=0;
    int spawnError=posix_spawn(&pid,executable.fileSystemRepresentation,&actions,NULL,argv,environ);
    posix_spawn_file_actions_destroy(&actions);
    free(argv);
    close(pipeFD[1]);
    if(spawnError!=0){close(pipeFD[0]);if(output)*output=[NSString stringWithFormat:@"تعذر تشغيل swift-frontend: %d",spawnError];return 127;}
    NSMutableData *captured=[NSMutableData data];
    uint8_t buffer[8192];
    ssize_t count=0;
    while((count=read(pipeFD[0],buffer,sizeof(buffer)))>0){if(captured.length<4*1024*1024)[captured appendBytes:buffer length:MIN((NSUInteger)count,4*1024*1024-captured.length)];}
    close(pipeFD[0]);
    int status=0;
    while(waitpid(pid,&status,0)<0&&errno==EINTR){}
    if(output)*output=[[NSString alloc]initWithData:captured encoding:NSUTF8StringEncoding]?:@"تعذر فك ترميز سجل swift-frontend.";
    return WIFEXITED(status)?WEXITSTATUS(status):128;
}
static NSString *IPATranspileSource(NSString *source, NSString *language, NSString *file, BOOL entryPoint, NSString **errorMessage) {
    NSString *transpilerPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Editor/zenith-transpile.js"];
    NSError *readError = nil;
    NSString *transpiler = [NSString stringWithContentsOfFile:transpilerPath encoding:NSUTF8StringEncoding error:&readError];
    if (!transpiler) {
        *errorMessage = [NSString stringWithFormat:@"تعذر تحميل مترجم Zenith: %@", readError.localizedDescription ?: @"ملف المترجم غير موجود."];
        return nil;
    }
    JSContext *context = [JSContext new];
    __block NSString *runtimeError = nil;
    context.exceptionHandler = ^(JSContext *context, JSValue *exception) { runtimeError = exception.toString ?: @"خطأ JavaScript غير معروف"; };
    [context evaluateScript:transpiler withSourceURL:[NSURL fileURLWithPath:transpilerPath]];
    JSValue *result = [context[@"ZenithTranspile"] callWithArguments:@[source, language, file, @(entryPoint)]];
    JSValue *transpileError = result[@"error"];
    NSString *message = transpileError.isUndefined || transpileError.isNull ? @"" : transpileError.toString;
    if (runtimeError.length || !result || message.length) {
        *errorMessage = message.length ? message : [NSString stringWithFormat:@"%@: تعذر تحويل المصدر: %@", file, runtimeError ?: @"خطأ غير معروف"];
        return nil;
    }
    NSString *code = result[@"code"].toString;
    if (!code) {
        *errorMessage = [NSString stringWithFormat:@"%@: لم ينتج المترجم JavaScript صالحاً.", file];
        return nil;
    }
    JSContext *syntaxContext=[JSContext new];
    __block NSString *syntaxError=nil;
    __block NSUInteger syntaxLine=0;
    syntaxContext.exceptionHandler=^(__unused JSContext *context,JSValue *exception){
        syntaxError=exception.toString ?: @"خطأ صياغة غير معروف";
        JSValue *line=exception[@"line"];
        if (!line.isUndefined && !line.isNull) syntaxLine=line.toUInt32;
    };
    JSValue *compiled=[syntaxContext[@"Function"] constructWithArguments:@[code]];
    if (syntaxError.length || !compiled || compiled.isUndefined) {
        NSString *location=syntaxLine?[NSString stringWithFormat:@"%@:%lu",file,(unsigned long)syntaxLine]:file;
        *errorMessage=[NSString stringWithFormat:@"%@: تعذر تحقق JavaScript بعد التحويل: %@",location,syntaxError ?: @"تعليمة غير صالحة."];
        return nil;
    }
    return code;
}
static BOOL IPACopyTree(NSString *sourceRoot, NSString *destinationRoot, BOOL projectRoot, NSString *executableName, NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:sourceRoot];
    NSString *relative = nil;
    NSSet *sourceExtensions = [NSSet setWithArray:@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"h", @"hh", @"hpp", @"swift", @"dart"]];
    while ((relative = [enumerator nextObject])) {
        NSString *first = relative.pathComponents.firstObject.lowercaseString;
        if (projectRoot && (([@[@"output", @".ipa-build", @".git", @"resources", @"keyboard"] containsObject:first] || [relative.pathComponents.firstObject isEqual:@"لوحة مفاتيح"]) || [first hasPrefix:@"."])) {
            [enumerator skipDescendants];
            continue;
        }
        NSString *full = [sourceRoot stringByAppendingPathComponent:relative];
        NSDictionary *attributes = [fm attributesOfItemAtPath:full error:nil];
        if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            *errorMessage = [NSString stringWithFormat:@"المورد %@ رابط رمزي؛ لا تُقبل الروابط داخل IPA.", relative];
            return NO;
        }
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSString *name = relative.lastPathComponent;
        NSString *extension = relative.pathExtension.lowercaseString;
        if ([name isEqual:@"Info.plist"] || [name isEqual:executableName]) continue;
        if (projectRoot && ([@[@"IPAProject.json", @"README.md"] containsObject:name] || [sourceExtensions containsObject:extension])) continue;
        NSString *destinationRelative = projectRoot ? relative : relative;
        NSString *destination = [destinationRoot stringByAppendingPathComponent:destinationRelative];
        if ([fm fileExistsAtPath:destination]) {
            *errorMessage = [NSString stringWithFormat:@"يتكرر المورد %@ في المشروع وResources.", relative];
            return NO;
        }
        NSError *error = nil;
        if (![fm createDirectoryAtPath:destination.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![fm copyItemAtPath:full toPath:destination error:&error]) {
            *errorMessage = [NSString stringWithFormat:@"تعذر نسخ المورد %@: %@", relative, error.localizedDescription ?: @"خطأ غير معروف"];
            return NO;
        }
    }
    return YES;
}
static NSArray<NSString *> *IPAListValue(NSString *text) {
    NSMutableArray *items = [NSMutableArray array];
    NSString *normalized = [text stringByReplacingOccurrencesOfString:@"-framework" withString:@" "];
    normalized = [normalized stringByReplacingOccurrencesOfString:@"-l" withString:@" "];
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@",; \t\r\n"];
    NSArray *parts = [normalized componentsSeparatedByCharactersInSet:separators];
    for (NSString *part in parts) {
        NSString *item = IPATrim(part);
        item = [item stringByReplacingOccurrencesOfString:@".framework" withString:@""];
        if (item.length && ![items containsObject:item]) [items addObject:item];
    }
    return items;
}
static NSSet<NSString *> *IPAFrameworkNames(void) {
    return [NSSet setWithArray:@[
        @"UIKit",@"Foundation",@"AVFoundation",@"CoreLocation",@"MapKit",@"CoreData",@"WebKit",
        @"JavaScriptCore",@"Metal",@"MetalKit",@"SpriteKit",@"GameKit",@"StoreKit",
        @"UserNotifications",@"CoreBluetooth",@"CoreMotion",@"Accelerate",@"CoreGraphics",
        @"CoreImage",@"CoreText",@"QuartzCore",@"SceneKit",@"Photos",@"PhotosUI",
        @"ImageIO",@"Security",@"SystemConfiguration",@"Network",@"Combine",@"SwiftUI",
        @"CoreFoundation",@"AuthenticationServices",@"UniformTypeIdentifiers",@"CryptoKit",
        @"CoreVideo",@"CoreMedia",@"CoreML",@"ReplayKit",@"Contacts",@"EventKit",
        @"HomeKit",@"HealthKit",@"LocalAuthentication",@"MessageUI",@"SafariServices",
        @"Social",@"iAd",@"CloudKit",@"MediaPlayer",@"MobileCoreServices",@"QuickLook",
        @"AppTrackingTransparency",@"AdServices",@"WidgetKit",@"ActivityKit",
        @"Vision",@"VisionKit",@"NaturalLanguage",@"Speech",@"Translation",@"AppIntents",@"TipKit",
        @"Charts",@"RealityKit",@"ARKit",@"CoreHaptics",@"PencilKit",@"PDFKit",@"PassKit",
        @"NearbyInteraction",@"MultipeerConnectivity",@"NetworkExtension",@"CallKit",@"PushKit",
        @"Intents",@"IntentsUI",@"CoreSpotlight",@"BackgroundTasks",@"LinkPresentation",@"MusicKit",
        @"ShazamKit",@"WeatherKit",@"DeviceCheck",@"CryptoTokenKit",@"ExternalAccessory",
        @"GameController",@"MetalPerformanceShaders",@"MetalPerformanceShadersGraph",@"CoreNFC",
        @"AVKit",@"AVRouting",@"CarPlay",@"ContactsUI",@"EventKitUI",@"FileProvider",@"FileProviderUI",
        @"HealthKitUI",@"HomeKit",@"IOSurface",@"MediaAccessibility",@"MediaSetup",@"MetricKit",
        @"ModelIO",@"Motion",@"Network",@"OSLog",@"OpenGLES",@"Phase",@"PhotosUI",@"ProximityReader",
        @"QuickLookThumbnailing",@"RoomPlan",@"SafetyKit",@"ScreenTime",@"SensitiveContentAnalysis",
        @"SensorKit",@"SharedWithYou",@"SoundAnalysis",@"Spatial",@"StoreKit",@"Symbols",
        @"SystemExtensions",@"ThreadNetwork",@"UserNotificationsUI",@"VideoToolbox",@"Vision",
        @"WebKit",@"AccessorySetupKit",@"AlarmKit",@"FinanceKit",@"FoundationModels",@"GenerativeModels",
        @"IdentityDocumentServices",@"ImageCaptureCore",@"PermissionKit",@"RealityFoundation",
        @"RealityKit",@"SpeechAnalyzer",@"VisualIntelligence",@"WiFiAware",@"CoreAudioKit",
        @"CoreBluetooth",@"CoreLocation",@"CoreML",@"CreateML",@"DeviceDiscoveryExtension",
        @"DockKit",@"DriverKit",@"ExtensionKit",@"FamilyControls",@"GameSave",@"GroupActivities",
        @"HIDDriverKit",@"Hypervisor",@"ManagedSettings",@"ManagedSettingsUI",@"MapKit",
        @"MediaExtension",@"Messages",@"NotificationCenter",@"ObjectCapture",@"PCSC",@"PushToTalk",
        @"SafetyKitUI",@"SharedWithYouCore",@"SingleSignOn",@"SoftwareUpdate",@"ThreadNetwork",
        @"TVMLKit",@"USBDriverKit",@"WatchConnectivity",@"WidgetKit"
    ]];
}
static NSString *IPANormalizeFrameworkName(NSString *value) {
    NSString *name = IPATrim(value);
    if ([name hasPrefix:@"-framework"]) name = [name substringFromIndex:[@"-framework" length]];
    name = IPATrim(name);
    name = [name stringByReplacingOccurrencesOfString:@".framework" withString:@""];
    name = [name stringByReplacingOccurrencesOfString:@"/" withString:@""];
    return name;
}
static BOOL IPAFrameworkKnownSDKValue(NSString *value) {
    NSString *lower = value.lowercaseString;
    return [lower containsString:@"26.0"] || [lower containsString:@"ios 26"] ||
           [lower containsString:@"ios26"] || [lower containsString:@"sdk26"];
}
static NSArray<NSString *> *IPAAutoDetectFrameworks(NSArray<NSString *> *sources) {
    NSMutableOrderedSet *detected = [NSMutableOrderedSet orderedSet];
    NSDictionary *symbolFrameworks = @{
        @"CGContext":@"CoreGraphics", @"CGRect":@"CoreGraphics", @"CALayer":@"QuartzCore",
        @"SCN":@"SceneKit", @"PHAsset":@"Photos", @"UNNotification":@"UserNotifications",
        @"CLLocation":@"CoreLocation", @"MKMap":@"MapKit", @"NSManaged":@"CoreData",
        @"AVAudio":@"AVFoundation", @"AVPlayer":@"AVFoundation", @"WKWebView":@"WebKit",
        @"JSContext":@"JavaScriptCore", @"MTL":@"Metal", @"MTK":@"MetalKit",
        @"SKSprite":@"SpriteKit", @"GK":@"GameKit", @"SKPayment":@"StoreKit",
        @"CBCentral":@"CoreBluetooth", @"CMMotion":@"CoreMotion", @"Accelerate":@"Accelerate",
        @"CIImage":@"CoreImage", @"CTFont":@"CoreText", @"CGImage":@"ImageIO",
        @"Sec":@"Security", @"SCNetwork":@"SystemConfiguration", @"NWPath":@"Network",
        @"SwiftUI":@"SwiftUI", @"VN":@"Vision", @"NL":@"NaturalLanguage", @"SFSpeech":@"Speech",
        @"TranslationSession":@"Translation", @"AppIntent":@"AppIntents", @"Tip":@"TipKit",
        @"AR":@"ARKit", @"CHHaptic":@"CoreHaptics", @"PK":@"PassKit", @"NISession":@"NearbyInteraction",
        @"MCSession":@"MultipeerConnectivity", @"NE":@"NetworkExtension", @"CX":@"CallKit",
        @"BGTask":@"BackgroundTasks", @"CSSearchable":@"CoreSpotlight", @"LPLink":@"LinkPresentation",
        @"MusicCatalog":@"MusicKit", @"SHSession":@"ShazamKit", @"WeatherService":@"WeatherKit",
        @"NFC":@"CoreNFC", @"PDF":@"PDFKit", @"PKCanvas":@"PencilKit", @"GCController":@"GameController",
        @"LanguageModelSession":@"FoundationModels", @"SystemLanguageModel":@"FoundationModels"
    };
    NSSet *known = IPAFrameworkNames();
    for (NSString *source in sources) {
        NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSRegularExpression *imports = [NSRegularExpression regularExpressionWithPattern:@"(?:#import\\s*<([^>/]+)(?:/[^>]*)?>|@import\\s+([A-Za-z0-9_]+))" options:0 error:nil];
        [imports enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            NSString *name=nil;
            for (NSUInteger i=1;i<=2;i++){NSRange r=[match rangeAtIndex:i];if(r.location!=NSNotFound){name=[text substringWithRange:r];break;}}
            name=IPANormalizeFrameworkName(name);
            if([known containsObject:name])[detected addObject:name];
        }];
        NSRegularExpression *includeImports = [NSRegularExpression regularExpressionWithPattern:@"(?:#include\\s*<([^>/]+)(?:/[^>]*)?>)" options:0 error:nil];
        [includeImports enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            NSString *name=[[text substringWithRange:[match rangeAtIndex:1]] componentsSeparatedByString:@"/"].firstObject;
            name=IPANormalizeFrameworkName(name);
            if([known containsObject:name])[detected addObject:name];
        }];
        for (NSString *symbol in symbolFrameworks) if ([text containsString:symbol]) [detected addObject:symbolFrameworks[symbol]];
    }
    return detected.array;
}
static NSString *IPAFormEncode(NSString *value) {
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*"];
    NSString *encoded = [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    return [encoded stringByReplacingOccurrencesOfString:@"%20" withString:@"+"];
}
static BOOL IPAOAuthPositiveDuration(id value, NSTimeInterval *duration) {
    double parsed=0;
    if ([value isKindOfClass:NSNumber.class]) parsed=[value doubleValue];
    else if ([value isKindOfClass:NSString.class]) {
        NSScanner *scanner=[NSScanner scannerWithString:value];
        if (![scanner scanDouble:&parsed] || !scanner.isAtEnd) return NO;
    } else return NO;
    if (!isfinite(parsed) || parsed<=0) return NO;
    *duration=parsed;
    return YES;
}
static NSDictionary *IPAParseOAuthResponse(NSData *data) {
    if (!data.length) return @{};
    NSString *body=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *path=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Editor/zenith-oauth-response.js"];
    NSString *source=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!body || !source) { NSLog(@"GitHub OAuth response parser or UTF-8 body is unavailable."); return nil; }
    JSContext *context=[JSContext new];
    __block NSString *exception=nil;
    context.exceptionHandler=^(__unused JSContext *ctx,JSValue *error){ exception=error.toString; };
    [context evaluateScript:source withSourceURL:[NSURL fileURLWithPath:path]];
    NSDictionary *result=[[context[@"ZenithParseOAuthResponse"] callWithArguments:@[body]] toDictionary];
    if (exception.length || ![result isKindOfClass:NSDictionary.class]) { NSLog(@"GitHub OAuth response parsing failed: %@",exception ?: @"invalid response"); return nil; }
    return result;
}
static NSString *IPAOAuthArabicError(NSString *code, NSInteger status) {
    NSDictionary *messages = @{
        @"authorization_pending": @"لم توافق على تسجيل الدخول بعد. سنواصل التحقق.",
        @"slow_down": @"طلب GitHub إبطاء التحقق؛ ستزداد فترة الانتظار خمس ثوانٍ.",
        @"expired_token": @"انتهت صلاحية رمز الجهاز. ابدأ تسجيل الدخول من جديد.",
        @"access_denied": @"رفضت إذن تطبيق Zenith على GitHub.",
        @"incorrect_client_credentials": @"Client ID غير صحيح. تحقّق من إعداد OAuth App.",
        @"device_flow_disabled": @"تدفق Device Flow غير مفعّل في إعدادات OAuth App على GitHub."
    };
    NSString *message = messages[code];
    if (message.length) return message;
    if (status == 401) return @"رفض GitHub بيانات OAuth. تحقّق من Client ID ثم ابدأ من جديد.";
    if (status == 403) return @"رفض GitHub الطلب أو انتهت صلاحية حدّ الطلبات. أعد المحاولة لاحقاً.";
    if (status >= 400) return [NSString stringWithFormat:@"أعاد GitHub خطأ HTTP %ld أثناء تسجيل الدخول.", (long)status];
    return @"تعذر الاتصال بـ GitHub. تحقق من الشبكة ثم ابدأ تسجيل الدخول من جديد.";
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


static BOOL IPAWriteCodeResources(NSString *appDir, NSString *executableName, NSString **errorMessage) {
    // A signer such as eSign/zsign rewrites this file, but the unsigned IPA
    // must still look like a complete Xcode app bundle. ZenithApp.ipa only
    // contained Info.plist and the executable: no PkgInfo and no
    // _CodeSignature/CodeResources. Some signer/install paths reject that
    // incomplete bundle before the app process starts, which matches the
    // observed instant crash with no app crash report.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    NSMutableDictionary *files2 = [NSMutableDictionary dictionary];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:appDir];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        if ([relative isEqualToString:executableName] ||
            [relative isEqualToString:@"Info.plist"] ||
            [relative isEqualToString:@"PkgInfo"] ||
            [relative isEqualToString:@"embedded.mobileprovision"] ||
            [relative hasPrefix:@"_CodeSignature/"]) continue;
        NSString *full = [appDir stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSData *data = [NSData dataWithContentsOfFile:full];
        if (!data) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف أثناء إنشاء CodeResources: %@", relative];
            return NO;
        }
        unsigned char sha1[CC_SHA1_DIGEST_LENGTH];
        unsigned char sha256[CC_SHA256_DIGEST_LENGTH];
        CC_SHA1(data.bytes, (CC_LONG)data.length, sha1);
        CC_SHA256(data.bytes, (CC_LONG)data.length, sha256);
        BOOL optional = [relative.pathExtension.lowercaseString isEqualToString:@"lproj"] ||
                        [relative rangeOfString:@".lproj/"].location != NSNotFound;
        if (optional) {
            files[relative] = @{@"hash": [NSData dataWithBytes:sha1 length:sizeof(sha1)], @"optional": @YES};
            files2[relative] = @{@"hash2": [NSData dataWithBytes:sha256 length:sizeof(sha256)], @"optional": @YES};
        } else {
            files[relative] = [NSData dataWithBytes:sha1 length:sizeof(sha1)];
            files2[relative] = @{@"hash2": [NSData dataWithBytes:sha256 length:sizeof(sha256)]};
        }
    }
    NSDictionary *rules = @{
        @"^.*": @YES,
        @"^.*\\.lproj/": @{@"optional": @YES, @"weight": @1000},
        @"^.*\\.lproj/locversion.plist$": @{@"omit": @YES, @"weight": @1100},
        @"^Base\\.lproj/": @{@"weight": @1010},
        @"^version\\.plist$": @YES
    };
    NSDictionary *rules2 = @{
        @".*": @YES,
        @".*\\.dSYM($|/)": @{@"weight": @11},
        @"^(.*/)?\\.DS_Store$": @{@"omit": @YES, @"weight": @2000},
        @"^.*\\.lproj/": @{@"optional": @YES, @"weight": @1000},
        @"^.*\\.lproj/locversion.plist$": @{@"omit": @YES, @"weight": @1100},
        @"^Base\\.lproj/": @{@"weight": @1010},
        @"^Info\\.plist$": @{@"omit": @YES, @"weight": @20},
        @"^PkgInfo$": @{@"omit": @YES, @"weight": @20},
        @"^embedded\\.mobileprovision$": @{@"weight": @20},
        @"^version\\.plist$": @YES
    };
    NSDictionary *codeResources = @{@"files": files, @"files2": files2, @"rules": rules, @"rules2": rules2};
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:codeResources
                                                               format:NSPropertyListBinaryFormat_v1_0
                                                              options:0
                                                                error:&error];
    NSString *signatureDir = [appDir stringByAppendingPathComponent:@"_CodeSignature"];
    if (!data ||
        ![fm createDirectoryAtPath:signatureDir withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![data writeToFile:[signatureDir stringByAppendingPathComponent:@"CodeResources"] options:NSDataWritingAtomic error:&error]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر إنشاء _CodeSignature/CodeResources: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    return YES;
}

static BOOL IPAWriteTemplateFiles(NSString *root, NSDictionary<NSString *,NSString *> *files, NSString **errorMessage){for(NSString *relative in files){NSString *path=[root stringByAppendingPathComponent:relative];NSError *error=nil;if(![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error]||![files[relative] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]){if(errorMessage)*errorMessage=error.localizedDescription;return NO;}}return YES;}

static NSString *IPADetectSceneDelegateClass(NSString *projectPath, NSArray<NSString *> *sources, BOOL *sceneAware) {
    // Only classes implemented by files that will actually be compiled may be
    // named in UIApplicationSceneManifest. Scanning every project file is
    // unsafe after template exclusion: an imported project can leave the
    // template Sources/SceneDelegate.h on disk while its .m is excluded, so
    // the old scan wrote UISceneDelegateClassName=SceneDelegate even though
    // no SceneDelegate class existed in the generated executable. UIKit then
    // terminated the app during scene connection.
    NSMutableSet<NSString *> *implementedClasses = [NSMutableSet set];
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    NSMutableSet<NSString *> *seenFiles = [NSMutableSet set];
    NSRegularExpression *implementationRegex = [NSRegularExpression regularExpressionWithPattern:@"@implementation\\s+([A-Za-z_]\\w*)" options:0 error:nil];
    NSRegularExpression *importRegex = [NSRegularExpression regularExpressionWithPattern:@"#(?:import|include)\\s+\"([^\"]+)\"" options:0 error:nil];

    for (NSString *source in sources) {
        NSString *standardizedSource = source.stringByStandardizingPath;
        if (![seenFiles containsObject:standardizedSource]) {
            [seenFiles addObject:standardizedSource];
            [files addObject:standardizedSource];
        }
        NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
        for (NSTextCheckingResult *match in [implementationRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            if (match.numberOfRanges > 1) [implementedClasses addObject:[text substringWithRange:[match rangeAtIndex:1]]];
        }
        // Headers belonging to a compiled implementation, plus quoted imports
        // resolved from that implementation. Excluded template headers are
        // deliberately not discovered by walking the whole project.
        NSMutableArray<NSString *> *headerCandidates = [NSMutableArray array];
        for (NSString *extension in @[@"h", @"hh", @"hpp"]) {
            [headerCandidates addObject:[[source stringByDeletingPathExtension] stringByAppendingPathExtension:extension]];
        }
        for (NSTextCheckingResult *match in [importRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            if (match.numberOfRanges < 2) continue;
            NSString *importPath = [text substringWithRange:[match rangeAtIndex:1]];
            [headerCandidates addObject:[[source.stringByDeletingLastPathComponent stringByAppendingPathComponent:importPath] stringByStandardizingPath]];
            [headerCandidates addObject:[[projectPath stringByAppendingPathComponent:importPath] stringByStandardizingPath]];
        }
        for (NSString *candidate in headerCandidates) {
            NSString *standardizedCandidate = candidate.stringByStandardizingPath;
            if ([seenFiles containsObject:standardizedCandidate]) continue;
            if (![NSFileManager.defaultManager fileExistsAtPath:standardizedCandidate]) continue;
            [seenFiles addObject:standardizedCandidate];
            [files addObject:standardizedCandidate];
        }
    }

    NSRegularExpression *objcRegex = [NSRegularExpression regularExpressionWithPattern:@"@interface\\s+([A-Za-z_]\\w*)\\s*:[^;{]*?UIWindowSceneDelegate" options:NSRegularExpressionDotMatchesLineSeparators error:nil];
    NSRegularExpression *swiftRegex = [NSRegularExpression regularExpressionWithPattern:@"class\\s+([A-Za-z_]\\w*)\\s*:[^{]*?UIWindowSceneDelegate" options:NSRegularExpressionDotMatchesLineSeparators error:nil];
    BOOL aware = NO;
    for (NSString *file in files) {
        NSString *text = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil];
        if (!text.length) continue;
        if ([text containsString:@"configurationForConnectingSceneSession"] || [text containsString:@"UIWindowSceneDelegate"]) aware = YES;
        for (NSRegularExpression *regex in @[objcRegex, swiftRegex]) {
            for (NSTextCheckingResult *match in [regex matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
                if (match.numberOfRanges < 2) continue;
                NSString *candidate = [text substringWithRange:[match rangeAtIndex:1]];
                if ([implementedClasses containsObject:candidate]) {
                    if (sceneAware) *sceneAware = YES;
                    return candidate;
                }
            }
        }
    }

    // A delegate interface may live in a header that is not imported by name
    // from its implementation. Accept an implemented class only when its own
    // implementation segment handles scene connection.
    for (NSString *source in sources) {
        NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSArray<NSTextCheckingResult *> *matches = [implementationRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)];
        for (NSUInteger index = 0; index < matches.count; index++) {
            NSTextCheckingResult *match = matches[index];
            if (match.numberOfRanges < 2) continue;
            NSUInteger segmentStart = match.range.location;
            NSUInteger segmentEnd = index + 1 < matches.count ? matches[index + 1].range.location : text.length;
            NSString *segment = [text substringWithRange:NSMakeRange(segmentStart, segmentEnd - segmentStart)];
            if ([segment containsString:@"willConnectToSession"] && [segment containsString:@"UIWindowScene"]) {
                if (sceneAware) *sceneAware = YES;
                return [text substringWithRange:[match rangeAtIndex:1]];
            }
        }
    }
    if (sceneAware) *sceneAware = aware;
    return nil;
}
static uint32_t IPAReadBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
// The embedded LLD 14 accepts -fixup_chains but silently emits legacy
// LC_DYLD_INFO_ONLY opcode streams. An identical ZenithTest built with
// Apple ld (LC_DYLD_CHAINED_FIXUPS, DYLD_CHAINED_PTR_64_OFFSET) opens on
// the device, while every Studio/LLD-built app is killed at launch after
// signing, so convert the legacy rebase/bind/weak/lazy opcode streams to
// chained fixups in place before reserving signature space. The chained
// blob reuses the legacy dyld-info region of __LINKEDIT (the export trie
// after it is kept and re-pointed with LC_DYLD_EXPORTS_TRIE), pointer
// slots are rewritten as dyld_chained_ptr_64_bind/rebase values, and the
// 48-byte LC_DYLD_INFO_ONLY becomes LC_DYLD_CHAINED_FIXUPS +
// LC_DYLD_EXPORTS_TRIE (16 bytes each), shifting later load commands up.
static BOOL IPAReadULEB(const uint8_t *bytes, NSUInteger length, NSUInteger *cursor, uint64_t *value) {
    uint64_t result = 0;
    unsigned shift = 0;
    while (*cursor < length) {
        uint8_t byte = bytes[(*cursor)++];
        if (shift < 64) result |= (uint64_t)(byte & 0x7f) << shift;
        if (!(byte & 0x80)) { *value = result; return YES; }
        shift += 7;
        if (shift > 70) return NO;
    }
    return NO;
}
static BOOL IPAReadSLEB(const uint8_t *bytes, NSUInteger length, NSUInteger *cursor, int64_t *value) {
    uint64_t result = 0;
    unsigned shift = 0;
    while (*cursor < length) {
        uint8_t byte = bytes[(*cursor)++];
        if (shift < 64) result |= (uint64_t)(byte & 0x7f) << shift;
        shift += 7;
        if (!(byte & 0x80)) {
            if (shift < 64 && (byte & 0x40)) result |= (~0ULL << shift);
            *value = (int64_t)result;
            return YES;
        }
        if (shift > 70) return NO;
    }
    return NO;
}
static void IPAWriteLE16(uint8_t *p, uint16_t v) { p[0] = v & 0xff; p[1] = (v >> 8) & 0xff; }
static void IPAWriteLE32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (v >> (8 * i)) & 0xff; }
static void IPAWriteLE64(uint8_t *p, uint64_t v) { for (int i = 0; i < 8; i++) p[i] = (v >> (8 * i)) & 0xff; }
static uint64_t IPAReadLE64(const uint8_t *p) { uint64_t v = 0; for (int i = 7; i >= 0; i--) v = (v << 8) | p[i]; return v; }

static BOOL IPAConvertLegacyFixupsToChained(NSString *path, NSString **errorMessage) {
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:path];
    if (data.length < sizeof(struct mach_header_64)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ناقص أو غير صالح.";
        return NO;
    }
    uint8_t *bytes = data.mutableBytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    // Preview builds link the project as MH_DYLIB; the chained-fixups
    // conversion (DYLD_CHAINED_PTR_64_OFFSET) and signature-space
    // reservation are filetype-agnostic, so accept both explicitly.
    // arm64 + magic are still verified; anything else is rejected.
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 ||
        (header.filetype != MH_EXECUTE && header.filetype != MH_DYLIB)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ليس تطبيق arm64 صالحاً.";
        return NO;
    }
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    NSUInteger dyldCommandOffset = NSNotFound;
    struct dyld_info_command dyldInfo = {0};
    BOOL hasChained = NO;
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        if (command.cmd == LC_SEGMENT_64 && command.cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 segment;
            memcpy(&segment, bytes + offset, sizeof(segment));
            char name[17] = {0};
            memcpy(name, segment.segname, 16);
            [segments addObject:@{@"name": @(name), @"vmaddr": @(segment.vmaddr),
                                  @"vmsize": @(segment.vmsize), @"fileoff": @(segment.fileoff),
                                  @"filesize": @(segment.filesize)}];
        } else if (command.cmd == LC_DYLD_INFO_ONLY && command.cmdsize >= sizeof(struct dyld_info_command)) {
            dyldCommandOffset = offset;
            memcpy(&dyldInfo, bytes + offset, sizeof(dyldInfo));
        } else if (command.cmd == LC_DYLD_CHAINED_FIXUPS) {
            hasChained = YES;
        }
        offset += command.cmdsize;
    }
    if (hasChained) return YES;
    if (dyldCommandOffset == NSNotFound || !segments.count) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج بلا معلومات إصلاح dyld، فلن يفتح بعد التوقيع.";
        return NO;
    }
    // Collect fixups: seg, segOffset, kind (0 rebase, 1 bind), lib, symbol,
    // addend, weak. A bind wins over a rebase at the same slot (lazy-bind
    // GOT slots also carry a rebase to their stub helper).
    NSMutableDictionary<NSString *, NSMutableDictionary *> *fixupBySlot = [NSMutableDictionary dictionary];
    void (^addFixup)(uint64_t, uint64_t, BOOL, int64_t, NSString *, int64_t, BOOL) =
        ^(uint64_t seg, uint64_t segOffset, BOOL bind, int64_t lib, NSString *symbol, int64_t addend, BOOL weak) {
        NSString *key = [NSString stringWithFormat:@"%llu:%llu", seg, segOffset];
        NSMutableDictionary *existing = fixupBySlot[key];
        if (existing && [existing[@"bind"] boolValue] && !bind) return;
        fixupBySlot[key] = [@{@"seg": @(seg), @"offset": @(segOffset), @"bind": @(bind),
                               @"lib": @(lib), @"symbol": symbol ?: @"",
                               @"addend": @(addend), @"weak": @(weak)} mutableCopy];
    };
    // Rebase opcodes.
    {
        NSUInteger cursor = dyldInfo.rebase_off;
        NSUInteger end = cursor + dyldInfo.rebase_size;
        uint64_t seg = 0, segOffset = 0;
        if (end > data.length) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
        while (cursor < end) {
            uint8_t byte = bytes[cursor++];
            uint8_t opcode = byte & 0xf0, imm = byte & 0x0f;
            uint64_t value = 0, count = 0, skip = 0;
            if (opcode == 0x00) break;
            else if (opcode == 0x10) { if (imm != 1) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } }
            else if (opcode == 0x20) { seg = imm; if (!IPAReadULEB(bytes, end, &cursor, &segOffset)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } }
            else if (opcode == 0x30) { if (!IPAReadULEB(bytes, end, &cursor, &value)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } segOffset += value; }
            else if (opcode == 0x40) segOffset += (uint64_t)imm * 8;
            else if (opcode == 0x50) { for (uint8_t i = 0; i < imm; i++) { addFixup(seg, segOffset, NO, 0, nil, 0, NO); segOffset += 8; } }
            else if (opcode == 0x60) {
                if (!IPAReadULEB(bytes, end, &cursor, &count)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                for (uint64_t i = 0; i < count; i++) { addFixup(seg, segOffset, NO, 0, nil, 0, NO); segOffset += 8; }
            } else if (opcode == 0x70) {
                if (!IPAReadULEB(bytes, end, &cursor, &value)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                addFixup(seg, segOffset, NO, 0, nil, 0, NO); segOffset += value + 8;
            } else if (opcode == 0x80) {
                if (!IPAReadULEB(bytes, end, &cursor, &count) || !IPAReadULEB(bytes, end, &cursor, &skip)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                for (uint64_t i = 0; i < count; i++) { addFixup(seg, segOffset, NO, 0, nil, 0, NO); segOffset += skip + 8; }
            } else { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
        }
    }
    // Bind / weak-bind / lazy-bind opcodes (lazy becomes a normal bind).
    struct { uint32_t off, size; BOOL weak, lazy; } bindStreams[3] = {
        {dyldInfo.bind_off, dyldInfo.bind_size, NO, NO},
        {dyldInfo.weak_bind_off, dyldInfo.weak_bind_size, YES, NO},
        {dyldInfo.lazy_bind_off, dyldInfo.lazy_bind_size, NO, YES},
    };
    for (int stream = 0; stream < 3; stream++) {
        if (!bindStreams[stream].size) continue;
        NSUInteger cursor = bindStreams[stream].off;
        NSUInteger end = cursor + bindStreams[stream].size;
        if (end > data.length) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
        uint64_t seg = 0, segOffset = 0;
        int64_t lib = 0, addend = 0;
        NSString *symbol = nil;
        while (cursor < end) {
            uint8_t byte = bytes[cursor++];
            uint8_t opcode = byte & 0xf0, imm = byte & 0x0f;
            uint64_t value = 0, count = 0, skip = 0;
            if (opcode == 0x00) { if (bindStreams[stream].lazy) continue; break; }
            else if (opcode == 0x10) lib = imm;
            else if (opcode == 0x20) { if (!IPAReadULEB(bytes, end, &cursor, &value)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } lib = (int64_t)value; }
            else if (opcode == 0x30) lib = imm > 7 ? (int64_t)imm - 16 : imm;
            else if (opcode == 0x40) {
                NSUInteger start = cursor;
                while (cursor < end && bytes[cursor]) cursor++;
                if (cursor >= end) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                symbol = [[NSString alloc] initWithBytes:bytes + start length:cursor - start encoding:NSUTF8StringEncoding];
                cursor++;
                if (!symbol) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
            }
            else if (opcode == 0x50) { if (imm != 1) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } }
            else if (opcode == 0x60) { if (!IPAReadSLEB(bytes, end, &cursor, &addend)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } }
            else if (opcode == 0x70) { seg = imm; if (!IPAReadULEB(bytes, end, &cursor, &segOffset)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } }
            else if (opcode == 0x80) { if (!IPAReadULEB(bytes, end, &cursor, &value)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } segOffset = segOffset + value; }
            else if (opcode == 0x90) { addFixup(seg, segOffset, YES, lib, symbol, addend, bindStreams[stream].weak); segOffset += 8; }
            else if (opcode == 0xa0) {
                if (!IPAReadULEB(bytes, end, &cursor, &value)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                addFixup(seg, segOffset, YES, lib, symbol, addend, bindStreams[stream].weak);
                segOffset = segOffset + value + 8;
            }
            else if (opcode == 0xb0) { addFixup(seg, segOffset, YES, lib, symbol, addend, bindStreams[stream].weak); segOffset += (uint64_t)imm * 8 + 8; }
            else if (opcode == 0xc0) {
                if (!IPAReadULEB(bytes, end, &cursor, &count) || !IPAReadULEB(bytes, end, &cursor, &skip)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                for (uint64_t i = 0; i < count; i++) { addFixup(seg, segOffset, YES, lib, symbol, addend, bindStreams[stream].weak); segOffset += skip + 8; }
            }
            else { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; } // threaded binds are not emitted by LLD
        }
    }
    {
        NSArray<NSMutableDictionary *> *fixups = [fixupBySlot.allValues sortedArrayUsingComparator:
            ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                NSComparisonResult bySeg = [a[@"seg"] compare:b[@"seg"]];
                return bySeg != NSOrderedSame ? bySeg : [a[@"offset"] compare:b[@"offset"]];
            }];
        uint64_t baseVMAddr = 0;
        for (NSDictionary *segment in segments)
            if ([segment[@"name"] isEqualToString:@"__TEXT"]) baseVMAddr = [segment[@"vmaddr"] unsignedLongLongValue];
        // Dedupe imports; addends outside 0..255 go in the import record
        // (DYLD_CHAINED_IMPORT_ADDEND), the rest inline in the pointer.
        NSMutableArray<NSDictionary *> *imports = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSNumber *> *importIndex = [NSMutableDictionary dictionary];
        BOOL needsOutlineAddend = NO;
        for (NSMutableDictionary *fixup in fixups) {
            uint64_t seg = [fixup[@"seg"] unsignedLongLongValue];
            uint64_t segOffset = [fixup[@"offset"] unsignedLongLongValue];
            if (seg >= segments.count) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
            NSDictionary *segment = segments[seg];
            if ([segment[@"name"] isEqualToString:@"__PAGEZERO"] ||
                [segment[@"name"] isEqualToString:@"__TEXT"] ||
                [segment[@"name"] isEqualToString:@"__LINKEDIT"] ||
                segOffset % 4 != 0 ||
                segOffset > [segment[@"filesize"] unsignedLongLongValue] ||
                [segment[@"filesize"] unsignedLongLongValue] - segOffset < 8) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
            if (![fixup[@"bind"] boolValue]) continue;
            int64_t addend = [fixup[@"addend"] longLongValue];
            int64_t outline = (addend < 0 || addend > 255) ? addend : 0;
            if (outline < INT32_MIN || outline > INT32_MAX) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
            if (outline) needsOutlineAddend = YES;
            NSString *key = [NSString stringWithFormat:@"%lld|%@|%d|%lld",
                             [fixup[@"lib"] longLongValue], fixup[@"symbol"],
                             [fixup[@"weak"] boolValue], outline];
            NSNumber *index = importIndex[key];
            if (!index) {
                index = @(imports.count);
                importIndex[key] = index;
                [imports addObject:@{@"lib": fixup[@"lib"], @"symbol": fixup[@"symbol"],
                                     @"weak": fixup[@"weak"], @"outline": @(outline)}];
            }
            fixup[@"ordinal"] = index;
            fixup[@"inlineAddend"] = @((addend >= 0 && addend <= 255) ? addend : 0);
        }
        if (imports.count > 0xffffff) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
        // Lay out the chained-fixups blob.
        const uint32_t pageSize = 0x4000;
        NSMutableDictionary<NSNumber *, NSMutableArray *> *fixupsBySegment = [NSMutableDictionary dictionary];
        for (NSMutableDictionary *fixup in fixups) {
            NSMutableArray *list = fixupsBySegment[fixup[@"seg"]];
            if (!list) fixupsBySegment[fixup[@"seg"]] = list = [NSMutableArray array];
            [list addObject:fixup];
        }
        uint32_t startsOffset = 32;
        uint32_t cursor = startsOffset + 4 + 4 * (uint32_t)segments.count;
        NSMutableDictionary<NSNumber *, NSDictionary *> *segmentStarts = [NSMutableDictionary dictionary];
        for (NSNumber *segKey in [fixupsBySegment.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            uint64_t vmsize = [segments[segKey.unsignedLongLongValue][@"vmsize"] unsignedLongLongValue];
            uint32_t pages = (uint32_t)((vmsize + pageSize - 1) / pageSize);
            uint32_t size = (22 + 2 * pages + 3) & ~3U;
            segmentStarts[segKey] = @{@"offset": @(cursor), @"size": @(size), @"pages": @(pages)};
            cursor += size;
        }
        uint32_t importsOffset = cursor;
        uint32_t importSize = needsOutlineAddend ? 8 : 4;
        cursor += importSize * (uint32_t)imports.count;
        uint32_t symbolsOffset = cursor;
        NSMutableData *symbols = [NSMutableData dataWithBytes:"\0" length:1];
        NSMutableDictionary<NSString *, NSNumber *> *symbolOffsets = [NSMutableDictionary dictionary];
        for (NSDictionary *import in imports) {
            if (symbolOffsets[import[@"symbol"]]) continue;
            symbolOffsets[import[@"symbol"]] = @(symbols.length);
            [symbols appendData:[import[@"symbol"] dataUsingEncoding:NSUTF8StringEncoding]];
            [symbols appendBytes:"\0" length:1];
        }
        cursor += (uint32_t)symbols.length;
        uint32_t blobSize = cursor;
        // The blob must fit in the legacy dyld-info region; the export
        // trie after it stays where it is.
        uint32_t regionStart = dyldInfo.rebase_off;
        uint32_t regionEnd = regionStart;
        uint32_t streamEnds[3] = {dyldInfo.bind_off + dyldInfo.bind_size,
                                  dyldInfo.weak_bind_off + dyldInfo.weak_bind_size,
                                  dyldInfo.lazy_bind_off + dyldInfo.lazy_bind_size};
        for (int i = 0; i < 3; i++) if (streamEnds[i] > regionEnd) regionEnd = streamEnds[i];
        if (!regionStart || regionEnd > data.length || blobSize > regionEnd - regionStart ||
            (dyldInfo.export_off && dyldInfo.export_off < regionStart + blobSize)) {
            if (errorMessage) *errorMessage = @"تعذر تحويل إصلاحات dyld إلى chained fixups: لا توجد مساحة كافية داخل الملف التنفيذي.";
            return NO;
        }
        NSMutableData *blob = [NSMutableData dataWithLength:blobSize];
        uint8_t *blobBytes = blob.mutableBytes;
        IPAWriteLE32(blobBytes + 0, 0); // fixups_version
        IPAWriteLE32(blobBytes + 4, startsOffset);
        IPAWriteLE32(blobBytes + 8, importsOffset);
        IPAWriteLE32(blobBytes + 12, symbolsOffset);
        IPAWriteLE32(blobBytes + 16, (uint32_t)imports.count);
        IPAWriteLE32(blobBytes + 20, needsOutlineAddend ? 2 : 1);
        IPAWriteLE32(blobBytes + 24, 0); // symbols_format
        IPAWriteLE32(blobBytes + startsOffset, (uint32_t)segments.count);
        for (NSNumber *segKey in segmentStarts) {
            NSDictionary *start = segmentStarts[segKey];
            uint32_t startOffset = [start[@"offset"] unsignedIntValue];
            uint32_t pages = [start[@"pages"] unsignedIntValue];
            IPAWriteLE32(blobBytes + startsOffset + 4 + 4 * segKey.unsignedIntValue, startOffset - startsOffset);
            IPAWriteLE32(blobBytes + startOffset, [start[@"size"] unsignedIntValue]);
            IPAWriteLE16(blobBytes + startOffset + 4, pageSize);
            IPAWriteLE16(blobBytes + startOffset + 6, 6); // DYLD_CHAINED_PTR_64_OFFSET
            IPAWriteLE64(blobBytes + startOffset + 8,
                         [segments[segKey.unsignedLongLongValue][@"fileoff"] unsignedLongLongValue]);
            IPAWriteLE32(blobBytes + startOffset + 16, 0); // max_valid_pointer
            IPAWriteLE16(blobBytes + startOffset + 20, pages);
            for (uint32_t page = 0; page < pages; page++)
                IPAWriteLE16(blobBytes + startOffset + 22 + 2 * page, 0xffff);
            NSMutableSet<NSNumber *> *seenPages = [NSMutableSet set];
            for (NSDictionary *fixup in fixupsBySegment[segKey]) {
                uint64_t segOffset = [fixup[@"offset"] unsignedLongLongValue];
                NSNumber *page = @(segOffset / pageSize);
                if ([seenPages containsObject:page]) continue;
                [seenPages addObject:page];
                IPAWriteLE16(blobBytes + startOffset + 22 + 2 * page.unsignedIntValue,
                             (uint16_t)(segOffset % pageSize));
            }
        }
        for (NSUInteger i = 0; i < imports.count; i++) {
            NSDictionary *import = imports[i];
            uint32_t record = ((uint32_t)([import[@"lib"] longLongValue] & 0xff)) |
                              ([import[@"weak"] boolValue] ? 1U << 8 : 0) |
                              ([symbolOffsets[import[@"symbol"]] unsignedIntValue] << 9);
            IPAWriteLE32(blobBytes + importsOffset + i * importSize, record);
            if (needsOutlineAddend)
                IPAWriteLE32(blobBytes + importsOffset + i * importSize + 4,
                             (uint32_t)[import[@"outline"] longLongValue]);
        }
        memcpy(blobBytes + symbolsOffset, symbols.bytes, symbols.length);
        // Rewrite pointer slots as chained values.
        for (NSNumber *segKey in fixupsBySegment) {
            NSArray *list = fixupsBySegment[segKey];
            uint64_t segmentFileOff = [segments[segKey.unsignedLongLongValue][@"fileoff"] unsignedLongLongValue];
            for (NSUInteger i = 0; i < list.count; i++) {
                NSDictionary *fixup = list[i];
                uint64_t segOffset = [fixup[@"offset"] unsignedLongLongValue];
                uint64_t next = 0;
                if (i + 1 < list.count) {
                    uint64_t nextOffset = [list[i + 1][@"offset"] unsignedLongLongValue];
                    if (nextOffset / pageSize == segOffset / pageSize) next = (nextOffset - segOffset) / 4;
                }
                if (next > 0xfff) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                uint8_t *slot = bytes + segmentFileOff + segOffset;
                uint64_t value;
                if ([fixup[@"bind"] boolValue]) {
                    value = [fixup[@"ordinal"] unsignedLongLongValue] |
                            ([fixup[@"inlineAddend"] unsignedLongLongValue] << 24) |
                            (next << 51) | (1ULL << 63);
                } else {
                    // C++ typeinfo name pointers (offset +8 in __ZTI...)
                    // intentionally carry the top byte set under the
                    // Itanium ABI (e.g. 0x800000010002cdf5). That byte is
                    // not corruption: chained fixups store it in the
                    // high8 field (bits 36-43) and dyld restores it, and
                    // libc++abi relies on it when comparing type names,
                    // so preserve it instead of rejecting or dropping it.
                    uint64_t target = IPAReadLE64(slot);
                    uint64_t high8 = target >> 56;
                    uint64_t vmaddr = target & 0x00FFFFFFFFFFFFFFULL;
                    if (vmaddr < baseVMAddr || vmaddr - baseVMAddr >= (1ULL << 36)) { if (errorMessage) *errorMessage = @"معلومات إصلاح dyld في الملف التنفيذي الناتج غير مدعومة أو تالفة، فلا يمكن تحويلها إلى chained fixups بأمان."; return NO; }
                    value = (vmaddr - baseVMAddr) | (high8 << 36) | (next << 51);
                }
                IPAWriteLE64(slot, value);
            }
        }
        memset(bytes + regionStart, 0, regionEnd - regionStart);
        memcpy(bytes + regionStart, blobBytes, blobSize);
        // Replace LC_DYLD_INFO_ONLY (48 bytes) with the two 16-byte
        // linkedit commands and shift the remaining load commands up.
        struct linkedit_data_command chained = {LC_DYLD_CHAINED_FIXUPS, 16, regionStart, blobSize};
        struct linkedit_data_command exports = {LC_DYLD_EXPORTS_TRIE, 16, dyldInfo.export_off, dyldInfo.export_size};
        NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
        memcpy(bytes + dyldCommandOffset, &chained, sizeof(chained));
        memcpy(bytes + dyldCommandOffset + 16, &exports, sizeof(exports));
        memmove(bytes + dyldCommandOffset + 32, bytes + dyldCommandOffset + 48,
                commandsEnd - (dyldCommandOffset + 48));
        memset(bytes + commandsEnd - 16, 0, 16);
        header.ncmds += 1;
        header.sizeofcmds -= 16;
        memcpy(bytes, &header, sizeof(header));
        NSError *error = nil;
        if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر كتابة chained fixups في الملف التنفيذي: %@", error.localizedDescription ?: @"خطأ غير معروف"];
            return NO;
        }
        return YES;
    }
}
// The embedded LLD 14 ad-hoc signature is a bare 704-byte SuperBlob with a
// single CodeDirectory slot and zero padding: no requirements, no XML/DER
// entitlements, no CMS placeholder and no room for a signer to grow it.
// Xcode reserves tens of kilobytes after the SuperBlob so codesign/eSign can
// write the real signature (entitlements + CMS) in place. A signer that
// cannot expand the Mach-O itself either fails or produces a signature iOS
// rejects at launch (instant crash, no app crash report), which is exactly
// what happened to generated apps. Reserve the same room here: extend
// LC_CODE_SIGNATURE and __LINKEDIT with zero padding after the SuperBlob
// (its length and the CodeDirectory codeLimit stay unchanged), then refresh
// the ad-hoc page hashes because the load commands in page 0 changed.
static BOOL IPAReserveCodeSignatureSpace(NSString *path, NSString **errorMessage) {
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:path];
    if (data.length < sizeof(struct mach_header_64)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ناقص أو غير صالح.";
        return NO;
    }
    uint8_t *bytes = data.mutableBytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    // Preview builds link the project as MH_DYLIB; the chained-fixups
    // conversion (DYLD_CHAINED_PTR_64_OFFSET) and signature-space
    // reservation are filetype-agnostic, so accept both explicitly.
    // arm64 + magic are still verified; anything else is rejected.
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 ||
        (header.filetype != MH_EXECUTE && header.filetype != MH_DYLIB)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ليس تطبيق arm64 صالحاً.";
        return NO;
    }
    NSUInteger signatureCommandOffset = NSNotFound;
    NSUInteger linkeditCommandOffset = NSNotFound;
    struct linkedit_data_command signature = {0};
    struct segment_command_64 linkedit = {0};
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        if (command.cmd == LC_CODE_SIGNATURE && command.cmdsize >= sizeof(struct linkedit_data_command)) {
            signatureCommandOffset = offset;
            memcpy(&signature, bytes + offset, sizeof(signature));
        } else if (command.cmd == LC_SEGMENT_64 && command.cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 segment;
            memcpy(&segment, bytes + offset, sizeof(segment));
            if (strncmp(segment.segname, "__LINKEDIT", sizeof(segment.segname)) == 0) {
                linkeditCommandOffset = offset;
                linkedit = segment;
            }
        }
        offset += command.cmdsize;
    }
    if (signatureCommandOffset == NSNotFound || linkeditCommandOffset == NSNotFound) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج بلا موضع توقيع LC_CODE_SIGNATURE أو مقطع __LINKEDIT.";
        return NO;
    }
    const uint32_t desiredSignatureSize = 65536;
    if (signature.datasize >= desiredSignatureSize) return YES;
    // Only grow when the signature is the last thing in the file and
    // __LINKEDIT ends at EOF, so no other data has to move.
    if (signature.dataoff == 0 || signature.dataoff > data.length ||
        signature.datasize > data.length - signature.dataoff ||
        (uint64_t)signature.dataoff + signature.datasize != data.length ||
        linkedit.fileoff > data.length ||
        linkedit.filesize > data.length - linkedit.fileoff ||
        linkedit.fileoff + linkedit.filesize != data.length) {
        if (errorMessage) *errorMessage = @"موضع التوقيع في الملف التنفيذي الناتج ليس في نهاية الملف، فلا يمكن حجز مساحة توقيع بأمان.";
        return NO;
    }
    uint32_t padding = desiredSignatureSize - signature.datasize;
    [data increaseLengthBy:padding];
    bytes = data.mutableBytes;
    struct linkedit_data_command updatedSignature = signature;
    updatedSignature.datasize = desiredSignatureSize;
    memcpy(bytes + signatureCommandOffset, &updatedSignature, sizeof(updatedSignature));
    struct segment_command_64 updatedLinkedit = linkedit;
    updatedLinkedit.filesize += padding;
    uint64_t alignedVMSize = (updatedLinkedit.filesize + 0x3fffULL) & ~0x3fffULL;
    if (alignedVMSize > updatedLinkedit.vmsize) updatedLinkedit.vmsize = alignedVMSize;
    memcpy(bytes + linkeditCommandOffset, &updatedLinkedit, sizeof(updatedLinkedit));
    // Refresh the ad-hoc CodeDirectory page hashes (SHA-256) so the
    // placeholder signature stays valid after editing page 0. The signer
    // rewrites the whole signature anyway, but a valid placeholder keeps
    // every intermediate check honest.
    uint8_t *superBlob = bytes + signature.dataoff;
    if (signature.datasize >= 12 && IPAReadBE32(superBlob) == 0xfade0cc0U) {
        uint32_t slotCount = IPAReadBE32(superBlob + 8);
        if (slotCount <= 64 && 12 + (uint64_t)slotCount * 8 <= signature.datasize) {
            for (uint32_t slot = 0; slot < slotCount; slot++) {
                uint8_t *entry = superBlob + 12 + slot * 8;
                if (IPAReadBE32(entry) != 0) continue; // CSSLOT_CODEDIRECTORY
                uint32_t codeDirectoryOffset = IPAReadBE32(entry + 4);
                if (codeDirectoryOffset > signature.datasize ||
                    signature.datasize - codeDirectoryOffset < 44) break;
                uint8_t *codeDirectory = superBlob + codeDirectoryOffset;
                if (IPAReadBE32(codeDirectory) != 0xfade0c02U) break;
                uint32_t codeDirectoryLength = IPAReadBE32(codeDirectory + 4);
                uint32_t hashOffset = IPAReadBE32(codeDirectory + 16);
                uint32_t codeSlots = IPAReadBE32(codeDirectory + 28);
                uint32_t codeLimit = IPAReadBE32(codeDirectory + 32);
                uint8_t hashSize = codeDirectory[36];
                uint8_t hashType = codeDirectory[37];
                uint8_t pageSizeLog = codeDirectory[39];
                if (hashType != 2 || hashSize != CC_SHA256_DIGEST_LENGTH ||
                    pageSizeLog < 12 || pageSizeLog > 16 ||
                    codeLimit != signature.dataoff ||
                    codeDirectoryLength > signature.datasize - codeDirectoryOffset ||
                    hashOffset > codeDirectoryLength ||
                    (uint64_t)codeSlots * hashSize > codeDirectoryLength - hashOffset) break;
                uint32_t pageSize = 1U << pageSizeLog;
                for (uint32_t page = 0; page < codeSlots; page++) {
                    uint64_t start = (uint64_t)page * pageSize;
                    if (start >= codeLimit) break;
                    uint32_t length = (uint32_t)MIN((uint64_t)pageSize, codeLimit - start);
                    CC_SHA256(bytes + start, length,
                              codeDirectory + hashOffset + (uint64_t)page * hashSize);
                }
                break;
            }
        }
    }
    NSError *error = nil;
    if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر حجز مساحة توقيع في الملف التنفيذي: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    return YES;
}

static uint32_t IPAEncodeMachOVersion(NSString *version) {
    NSArray<NSString *> *parts = [version componentsSeparatedByString:@"."];
    uint32_t major = parts.count > 0 ? (uint32_t)parts[0].integerValue : 0;
    uint32_t minor = parts.count > 1 ? (uint32_t)parts[1].integerValue : 0;
    uint32_t patch = parts.count > 2 ? (uint32_t)parts[2].integerValue : 0;
    return (major << 16) | ((minor & 0xff) << 8) | (patch & 0xff);
}

// Zenith enhanced SDK: generated apps keep the explicit SDK 16.4 stamp
// (LC_BUILD_VERSION.sdk and DTSDKName=iphoneos16.4) exactly like the
// device-verified Yy.ipa. No SDK 26 stamp is applied after linking;
// Liquid Glass / iOS 26 symbols are used only through injected
// declarations, dynamic lookup and runtime availability fallback.
static BOOL IPAValidateGeneratedExecutable(NSString *path, NSString *expectedSDKVersion, NSString *expectedMinimum, NSString **errorMessage) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (data.length < sizeof(struct mach_header_64)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ناقص أو غير صالح.";
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 || header.filetype != MH_EXECUTE || !(header.flags & MH_PIE)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ليس تطبيق arm64 صالحاً.";
        return NO;
    }
    BOOL hasMain = NO;
    BOOL hasCodeSignature = NO;
    BOOL targetsIOS = NO;
    BOOL hasChainedFixups = NO;
    BOOL hasLegacyFixups = NO;
    uint32_t minimumOS = 0;
    uint32_t linkedSDK = 0;
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) {
            if (errorMessage) *errorMessage = @"أوامر تحميل الملف التنفيذي الناتج تالفة.";
            return NO;
        }
        if (command.cmd == LC_MAIN) {
            hasMain = YES;
        } else if (command.cmd == LC_CODE_SIGNATURE && command.cmdsize >= sizeof(struct linkedit_data_command)) {
            struct linkedit_data_command signature;
            memcpy(&signature, bytes + offset, sizeof(signature));
            // Require reserved room for the real signature (entitlements +
            // DER + CMS), not just LLD's bare 704-byte ad-hoc SuperBlob.
            hasCodeSignature = signature.datasize >= 32768 &&
                signature.dataoff <= data.length &&
                signature.datasize <= data.length - signature.dataoff &&
                (uint64_t)signature.dataoff + signature.datasize == data.length;
        } else if (command.cmd == LC_BUILD_VERSION && command.cmdsize >= sizeof(struct build_version_command)) {
            struct build_version_command build;
            memcpy(&build, bytes + offset, sizeof(build));
            targetsIOS = build.platform == PLATFORM_IOS;
            minimumOS = build.minos;
            linkedSDK = build.sdk;
        } else if (command.cmd == LC_VERSION_MIN_IPHONEOS) {
            targetsIOS = YES;
            if (command.cmdsize >= sizeof(struct version_min_command)) {
                struct version_min_command version;
                memcpy(&version, bytes + offset, sizeof(version));
                minimumOS = version.version;
            }
        } else if (command.cmd == LC_DYLD_CHAINED_FIXUPS) {
            hasChainedFixups = YES;
        } else if (command.cmd == LC_DYLD_INFO_ONLY) {
            hasLegacyFixups = YES;
        }
        offset += command.cmdsize;
    }
    if (!hasMain || !targetsIOS) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج لا يحتوي نقطة دخول iOS صالحة.";
        return NO;
    }
    if (minimumOS != IPAEncodeMachOVersion(expectedMinimum) ||
        linkedSDK != IPAEncodeMachOVersion(expectedSDKVersion)) {
        if (errorMessage) *errorMessage = @"إصدار SDK أو أقل iOS في الملف التنفيذي لا يطابق إعدادات المشروع.";
        return NO;
    }
    // Chained fixups are the format Apple ld emits for iOS 14+ and the
    // one verified to open after signing; legacy LC_DYLD_INFO_ONLY output
    // from the embedded LLD 14 is killed at launch on modern iOS.
    if ((minimumOS >> 16) >= 14 && (!hasChainedFixups || hasLegacyFixups)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج لا يحتوي chained fixups، فلن يفتح بعد التوقيع على iOS الحديث.";
        return NO;
    }
    if (!hasCodeSignature) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج بلا موضع توقيع LC_CODE_SIGNATURE، فلن يقبله الموقّع بصورة موثوقة.";
        return NO;
    }
    return YES;
}
static NSString *IPAFallbackSceneDelegateSource(NSString *className) {
    return [NSString stringWithFormat:@"#import <UIKit/UIKit.h>\n@interface %@ : UIResponder <UIWindowSceneDelegate>\n@property(nonatomic,strong) UIWindow *window;\n@end\n@implementation %@\n- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {\n    if (![scene isKindOfClass:UIWindowScene.class]) return;\n    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];\n    id appDelegate = UIApplication.sharedApplication.delegate;\n    UIWindow *legacyWindow = [appDelegate respondsToSelector:@selector(window)] ? [appDelegate window] : nil;\n    UIViewController *root = legacyWindow.rootViewController;\n    if (!root) { root = [UIViewController new]; root.view.backgroundColor = UIColor.systemBackgroundColor; }\n    self.window.rootViewController = root;\n    if ([appDelegate respondsToSelector:@selector(setWindow:)]) [appDelegate setWindow:self.window];\n    [self.window makeKeyAndVisible];\n}\n- (void)sceneDidBecomeActive:(UIScene *)scene { [self.window makeKeyAndVisible]; }\n@end\n", className, className];
}
// MARK: - Keyboard app extension (PlugIns/<Name>.appex)
//
// A keyboard is a separate app extension inside the host app:
//   Payload/<Host>.app/PlugIns/<Keyboard>.appex/<Keyboard>
// Sources live in the project's top-level Keyboard/ folder and are compiled
// and linked separately from the host (entry point _NSExtensionMain, no
// main()). The extension bundle ID is always "<host bundle ID>.keyboard",
// so signing consumes one extra App ID; the UI and the build log warn
// about that before the user signs.
static NSDictionary<NSString *,NSString *> *IPAKeyboardTemplateFiles(void) {
    NSString *header = [@[
        @"#import <UIKit/UIKit.h>",
        @"",
        @"// الكلاس الرئيسي للوحة المفاتيح. يجب أن يرث من UIInputViewController،",
        @"// واسمه هو ما يُكتب في NSExtensionPrincipalClass داخل Info.plist.",
        @"@interface KeyboardViewController : UIInputViewController",
        @"@end",
        @""
    ] componentsJoinedByString:@"\n"];
    NSString *implementation = [@[
        @"#import \"KeyboardViewController.h\"",
        @"",
        @"@interface KeyboardViewController ()",
        @"@property(nonatomic) BOOL arabic;",
        @"@end",
        @"",
        @"@implementation KeyboardViewController",
        @"",
        @"- (void)viewDidLoad {",
        @"    [super viewDidLoad];",
        @"    self.arabic = YES;",
        @"    [self.view.heightAnchor constraintEqualToConstant:270].active = YES;",
        @"    [self rebuildKeyboard];",
        @"}",
        @"",
        @"- (UIButton *)keyButtonWithTitle:(NSString *)title action:(SEL)action {",
        @"    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];",
        @"    [button setTitle:title forState:UIControlStateNormal];",
        @"    [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];",
        @"    button.backgroundColor = UIColor.secondarySystemBackgroundColor;",
        @"    button.layer.cornerRadius = 6;",
        @"    button.titleLabel.font = [UIFont systemFontOfSize:19];",
        @"    button.titleLabel.adjustsFontSizeToFitWidth = YES;",
        @"    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];",
        @"    return button;",
        @"}",
        @"",
        @"- (UIStackView *)rowWithButtons:(NSArray<UIButton *> *)buttons {",
        @"    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:buttons];",
        @"    row.axis = UILayoutConstraintAxisHorizontal;",
        @"    row.spacing = 6;",
        @"    row.distribution = UIStackViewDistributionFillEqually;",
        @"    return row;",
        @"}",
        @"",
        @"- (void)rebuildKeyboard {",
        @"    for (UIView *subview in [self.view.subviews copy]) [subview removeFromSuperview];",
        @"    NSArray<NSString *> *letterRows = self.arabic",
        @"        ? @[@\"ض ص ث ق ف غ ع ه خ ح ج\", @\"ش س ي ب ل ا ت ن م ك ة\", @\"ء ظ ط ذ د ز ر و ى\"]",
        @"        : @[@\"q w e r t y u i o p\", @\"a s d f g h j k l\", @\"z x c v b n m\"];",
        @"    NSMutableArray<UIStackView *> *rows = [NSMutableArray array];",
        @"    for (NSUInteger rowIndex = 0; rowIndex < letterRows.count; rowIndex++) {",
        @"        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];",
        @"        for (NSString *letter in [letterRows[rowIndex] componentsSeparatedByString:@\" \"])",
        @"            [buttons addObject:[self keyButtonWithTitle:letter action:@selector(insertKey:)]];",
        @"        if (rowIndex == 2)",
        @"            [buttons addObject:[self keyButtonWithTitle:@\"⌫\" action:@selector(deleteBackward)]];",
        @"        UIStackView *row = [self rowWithButtons:buttons];",
        @"        if (self.arabic) row.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;",
        @"        [rows addObject:row];",
        @"    }",
        @"    NSMutableArray<UIButton *> *bottom = [NSMutableArray array];",
        @"    if (self.needsInputModeSwitchKey)",
        @"        [bottom addObject:[self keyButtonWithTitle:@\"🌐\" action:@selector(nextKeyboard)]];",
        @"    [bottom addObject:[self keyButtonWithTitle:self.arabic ? @\"EN\" : @\"عربي\" action:@selector(toggleLanguage)]];",
        @"    UIButton *space = [self keyButtonWithTitle:self.arabic ? @\"مسافة\" : @\"space\" action:@selector(insertSpace)];",
        @"    [space setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];",
        @"    [bottom addObject:space];",
        @"    [bottom addObject:[self keyButtonWithTitle:self.arabic ? @\"إدخال\" : @\"return\" action:@selector(insertReturn)]];",
        @"    UIStackView *bottomRow = [[UIStackView alloc] initWithArrangedSubviews:bottom];",
        @"    bottomRow.axis = UILayoutConstraintAxisHorizontal;",
        @"    bottomRow.spacing = 6;",
        @"    bottomRow.distribution = UIStackViewDistributionFill;",
        @"    [rows addObject:bottomRow];",
        @"    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:rows];",
        @"    stack.axis = UILayoutConstraintAxisVertical;",
        @"    stack.spacing = 6;",
        @"    stack.distribution = UIStackViewDistributionFillEqually;",
        @"    stack.translatesAutoresizingMaskIntoConstraints = NO;",
        @"    [self.view addSubview:stack];",
        @"    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;",
        @"    [NSLayoutConstraint activateConstraints:@[",
        @"        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],",
        @"        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:6],",
        @"        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-6],",
        @"        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-6]]];",
        @"}",
        @"",
        @"- (void)insertKey:(UIButton *)button { [self.textDocumentProxy insertText:button.currentTitle ?: @\"\"]; }",
        @"- (void)insertSpace { [self.textDocumentProxy insertText:@\" \"]; }",
        @"- (void)insertReturn { [self.textDocumentProxy insertText:@\"\\n\"]; }",
        @"- (void)deleteBackward { [self.textDocumentProxy deleteBackward]; }",
        @"- (void)nextKeyboard { [self advanceToNextInputMode]; }",
        @"- (void)toggleLanguage { self.arabic = !self.arabic; [self rebuildKeyboard]; }",
        @"",
        @"@end",
        @""
    ] componentsJoinedByString:@"\n"];
    NSString *readme = [@[
        @"# لوحة المفاتيح",
        @"",
        @"- شيفرة الامتداد في هذا المجلد `Keyboard/`، وتُبنى منفصلة عن التطبيق المضيف.",
        @"- الكلاس الرئيسي يجب أن يرث من `UIInputViewController` (انظر `KeyboardViewController`).",
        @"- لا تضع دالة `main` هنا؛ نقطة دخول الامتداد هي `_NSExtensionMain`.",
        @"- الموارد (صور، JSON...) ضعها في `Keyboard/Resources/` وستُنسخ داخل الامتداد.",
        @"- معرّف حزمة الامتداد هو معرّف التطبيق مضافاً إليه `.keyboard`،",
        @"  فيستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع.",
        @"- بعد التثبيت فعّلها من: الإعدادات > عام > لوحة المفاتيح > لوحات المفاتيح > إضافة لوحة مفاتيح جديدة.",
        @""
    ] componentsJoinedByString:@"\n"];
    return @{@"Keyboard/KeyboardViewController.h": header,
             @"Keyboard/KeyboardViewController.m": implementation,
             @"Keyboard/README.md": readme};
}
// The keyboard folder is Keyboard/; the Arabic name is accepted too because
// the file browser used to display Keyboard translated as لوحة مفاتيح, so a
// user may have created the folder under that literal name.
static NSString *IPAKeyboardDirectoryName(NSString *projectPath) {
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:[projectPath stringByAppendingPathComponent:@"Keyboard"] isDirectory:&isDir] && isDir) return @"Keyboard";
    isDir = NO;
    if ([fm fileExistsAtPath:[projectPath stringByAppendingPathComponent:@"لوحة مفاتيح"] isDirectory:&isDir] && isDir) return @"لوحة مفاتيح";
    return @"Keyboard";
}
static BOOL IPAIsKeyboardFolderName(NSString *name) {
    return [name.lowercaseString isEqual:@"keyboard"] || [name isEqual:@"لوحة مفاتيح"];
}
// Writes the default keyboard sources only when Keyboard/ has no native
// source yet, so a user's own keyboard code is never overwritten or mixed
// with the template class.
static BOOL IPAEnsureKeyboardTemplate(NSString *projectPath, NSString **errorMessage) {
    NSString *keyboardDir = [projectPath stringByAppendingPathComponent:IPAKeyboardDirectoryName(projectPath)];
    NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:keyboardDir];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject]))
        if (IPAIsNativeSourceExtension(relative.pathExtension.lowercaseString)) return YES;
    NSString *dirName = IPAKeyboardDirectoryName(projectPath);
    if ([dirName isEqual:@"Keyboard"]) return IPAWriteTemplateFiles(projectPath, IPAKeyboardTemplateFiles(), errorMessage);
    // Keep the template inside the existing Arabic-named folder instead of
    // creating a second Keyboard/ folder beside it.
    NSMutableDictionary<NSString *,NSString *> *files = [NSMutableDictionary dictionary];
    NSDictionary<NSString *,NSString *> *template = IPAKeyboardTemplateFiles();
    for (NSString *path in template)
        files[[dirName stringByAppendingString:[path substringFromIndex:[@"Keyboard" length]]]] = template[path];
    return IPAWriteTemplateFiles(projectPath, files, errorMessage);
}
// Keyboard creation is by programming only: a Keyboard/ folder containing
// native sources is the switch. No project-settings toggle exists.
static BOOL IPAHasKeyboardSources(NSString *projectPath) {
    NSString *keyboardDir = [projectPath stringByAppendingPathComponent:IPAKeyboardDirectoryName(projectPath)];
    NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:keyboardDir];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject]))
        if (IPAIsNativeSourceExtension(relative.pathExtension)) return YES;
    return NO;
}
static NSString *IPAKeyboardHostViewControllerSource(void) {
    return [@[
        @"#import \"ViewController.h\"",
        @"",
        @"@implementation ViewController",
        @"",
        @"- (void)viewDidLoad {",
        @"    [super viewDidLoad];",
        @"    self.view.backgroundColor = UIColor.systemBackgroundColor;",
        @"    UILabel *label = [UILabel new];",
        @"    label.numberOfLines = 0;",
        @"    label.textAlignment = NSTextAlignmentCenter;",
        @"    label.text = @\"فعّل لوحة المفاتيح من:\\nالإعدادات > عام > لوحة المفاتيح > لوحات المفاتيح > إضافة لوحة مفاتيح جديدة\\nثم جرّبها في حقل النص بالأسفل.\";",
        @"    label.translatesAutoresizingMaskIntoConstraints = NO;",
        @"    UITextField *field = [UITextField new];",
        @"    field.placeholder = @\"جرّب لوحة المفاتيح هنا\";",
        @"    field.borderStyle = UITextBorderStyleRoundedRect;",
        @"    field.translatesAutoresizingMaskIntoConstraints = NO;",
        @"    [self.view addSubview:label];",
        @"    [self.view addSubview:field];",
        @"    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;",
        @"    [NSLayoutConstraint activateConstraints:@[",
        @"        [label.topAnchor constraintEqualToAnchor:safe.topAnchor constant:32],",
        @"        [label.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],",
        @"        [label.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],",
        @"        [field.topAnchor constraintEqualToAnchor:label.bottomAnchor constant:24],",
        @"        [field.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],",
        @"        [field.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],",
        @"        [field.heightAnchor constraintEqualToConstant:48]]];",
        @"}",
        @"",
        @"@end",
        @""
    ] componentsJoinedByString:@"\n"];
}
// Compiles Keyboard/ sources, links them as an app extension, embeds the
// result at PlugIns/<Name>.appex inside the already-built host app and
// seals the nested bundle (ad-hoc signature from the linker plus its own
// _CodeSignature/CodeResources) before the caller seals the host, matching
// the inside-out order a real signer uses.
static BOOL IPABuildKeyboardExtension(NSString *projectPath, NSString *buildDir, NSString *appDir,
                                      NSString *sdk, NSString *headers, NSString *include,
                                      NSString *vendorFrameworks, NSString *glassHeader,
                                      NSString *minimum, NSString *sdkVersion,
                                      NSString *version, NSString *buildNumber,
                                      NSString *hostBundleID, NSString *displayName,
                                      NSDictionary *config,
                                      void (^log)(NSString *), void (^progress)(NSString *, double),
                                      NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *keyboardDir = [projectPath stringByAppendingPathComponent:IPAKeyboardDirectoryName(projectPath)];
    NSString *templateError = nil;
    if (!IPAEnsureKeyboardTemplate(projectPath, &templateError)) {
        *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز ملفات لوحة المفاتيح في مجلد Keyboard: %@", templateError ?: @"خطأ غير معروف"];
        return NO;
    }
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    NSMutableArray<NSString *> *textFiles = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:keyboardDir];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        NSString *full = [keyboardDir stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            *errorMessage = [NSString stringWithFormat:@"الملف %@ داخل Keyboard رابط رمزي؛ لا تُقبل الروابط داخل الامتداد.", relative];
            return NO;
        }
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSString *extension = relative.pathExtension.lowercaseString;
        if (IPAIsNativeSourceExtension(extension)) { [sources addObject:full]; [textFiles addObject:full]; }
        else if ([@[@"h", @"hh", @"hpp"] containsObject:extension]) [textFiles addObject:full];
    }
    [sources sortUsingSelector:@selector(compare:)];
    if (!sources.count) {
        *errorMessage = @"لوحة المفاتيح مفعّلة لكن لا توجد ملفات مصدر (.m أو .mm أو .c أو .cpp) في مجلد Keyboard.";
        return NO;
    }
    // Principal class: an implemented UIInputViewController subclass.
    NSRegularExpression *interfaceRegex = [NSRegularExpression regularExpressionWithPattern:@"@interface\\s+([A-Za-z_]\\w*)\\s*:\\s*UIInputViewController\\b" options:0 error:nil];
    NSRegularExpression *implementationRegex = [NSRegularExpression regularExpressionWithPattern:@"@implementation\\s+([A-Za-z_]\\w*)" options:0 error:nil];
    NSRegularExpression *mainRegex = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\(" options:0 error:nil];
    NSMutableSet<NSString *> *implemented = [NSMutableSet set];
    for (NSString *source in sources) {
        NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
        if ([mainRegex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) {
            *errorMessage = [NSString stringWithFormat:@"ملف لوحة المفاتيح %@ يحتوي دالة main؛ احذفها، فنقطة دخول الامتداد هي _NSExtensionMain.", source.lastPathComponent];
            return NO;
        }
        for (NSTextCheckingResult *match in [implementationRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)])
            if (match.numberOfRanges > 1) [implemented addObject:[text substringWithRange:[match rangeAtIndex:1]]];
    }
    NSString *principalClass = nil;
    NSString *declaredOnly = nil;
    for (NSString *file in textFiles) {
        NSString *text = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] ?: @"";
        for (NSTextCheckingResult *match in [interfaceRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            if (match.numberOfRanges < 2) continue;
            NSString *candidate = [text substringWithRange:[match rangeAtIndex:1]];
            if ([implemented containsObject:candidate]) { principalClass = candidate; break; }
            if (!declaredOnly) declaredOnly = candidate;
        }
        if (principalClass) break;
    }
    if (!principalClass) {
        *errorMessage = declaredOnly
            ? [NSString stringWithFormat:@"كلاس لوحة المفاتيح %@ معلن لكنه غير منفّذ (@implementation) في ملفات Keyboard.", declaredOnly]
            : @"لم يُعثر على كلاس يرث من UIInputViewController في مجلد Keyboard. أضف كلاساً رئيسياً للوحة المفاتيح هناك.";
        return NO;
    }
    NSString *keyboardName = IPAConfigString(config, @"keyboardName", displayName);
    NSString *executableName = IPAExecutableName(keyboardName);
    NSString *bundleID = [hostBundleID stringByAppendingString:@".keyboard"];
    if (!IPAValidBundleID(bundleID)) {
        *errorMessage = [NSString stringWithFormat:@"معرّف حزمة لوحة المفاتيح غير صحيح: %@", bundleID];
        return NO;
    }
    BOOL requestsOpenAccess = [config[@"keyboardRequestsOpenAccess"] boolValue];
    NSString *primaryLanguage = IPAConfigString(config, @"keyboardPrimaryLanguage", @"ar");
    if ([primaryLanguage rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-"].invertedSet].location != NSNotFound)
        primaryLanguage = @"ar";
    log([NSString stringWithFormat:@"بناء امتداد لوحة المفاتيح: %@ (%@) — الكلاس الرئيسي: %@", keyboardName, bundleID, principalClass]);
    log(@"تنبيه: لوحة المفاتيح تستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع، لأن حزمتها منفصلة عن التطبيق المضيف.");
    // Compile with the same toolchain arguments as the host.
    NSMutableArray<NSString *> *objects = [NSMutableArray array];
    for (NSUInteger index = 0; index < sources.count; index++) {
        NSString *source = sources[index];
        NSString *ext = source.pathExtension.lowercaseString;
        BOOL cpp = [@[@"mm", @"cpp", @"cc", @"cxx", @"cp", @"c++"] containsObject:ext];
        BOOL objc = [@[@"m", @"mm"] containsObject:ext];
        NSString *object = [buildDir stringByAppendingPathComponent:[NSString stringWithFormat:@"keyboard-%lu.o", (unsigned long)index]];
        NSMutableArray *arguments = [@[@"clang", @"-cc1", @"-ferror-limit", @"20", @"-fdiagnostics-parseable-fixits", @"-triple", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum], @"-emit-obj", @"-target-cpu", @"apple-a7", @"-target-feature", @"+neon", @"-target-feature", @"+fp-armv8", @"-target-abi", @"darwinpcs", @"-fgnuc-version=4.2.1", @"-mrelocation-model", @"pic", @"-pic-level", @"2", @"-fblocks", @"-isysroot", sdk, @"-internal-isystem", headers] mutableCopy];
        if (cpp) [arguments addObjectsFromArray:@[@"-stdlib=libc++", @"-std=gnu++17", @"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include/c++/v1"]]];
        [arguments addObjectsFromArray:@[@"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include"], @"-I", include, @"-I", projectPath, @"-I", keyboardDir, @"-I", source.stringByDeletingLastPathComponent, @"-I", [projectPath stringByAppendingPathComponent:@"Sources"], @"-I", [projectPath stringByAppendingPathComponent:@"App"], @"-I", [projectPath stringByAppendingPathComponent:@"include"], @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-mframe-pointer=non-leaf", @"-funwind-tables=1"]];
        [arguments addObjectsFromArray:@[@"-include", glassHeader]];
        if (!cpp) [arguments addObject:@"-std=gnu17"];
        [arguments addObject:[ZSRemotePatch buildSettings][@"optimization"] ?: @"-O2"];
        [arguments addObjectsFromArray:[ZSRemotePatch buildSettings][@"compilerFlags"] ?: @[]];
        if (cpp) [arguments addObjectsFromArray:@[@"-x", objc ? @"objective-c++" : @"c++", @"-fcxx-exceptions"]];
        else if (objc) [arguments addObjectsFromArray:@[@"-x", @"objective-c"]];
        else [arguments addObjectsFromArray:@[@"-x", @"c"]];
        if (objc) [arguments addObjectsFromArray:@[@"-fobjc-arc", [NSString stringWithFormat:@"-fobjc-runtime=ios-%@", minimum], @"-fobjc-exceptions", @"-fexceptions"]];
        if (cpp) [arguments addObject:@"-fexceptions"];
        [arguments addObjectsFromArray:@[@"-o", object, source]];
        log([NSString stringWithFormat:@"تجميع لوحة المفاتيح %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent]);
        if (progress) progress([NSString stringWithFormat:@"تجميع لوحة المفاتيح %lu/%lu", (unsigned long)(index + 1), (unsigned long)sources.count], 0.90 + 0.03 * ((double)index / MAX(1, (double)sources.count)));
        NSString *toolOutput = nil;
        int status = TMCRunCompilerTool(arguments, &toolOutput);
        if (toolOutput.length) log(toolOutput);
        if (status != 0 || ![fm fileExistsAtPath:object]) {
            *errorMessage = [NSString stringWithFormat:@"فشل تجميع ملف لوحة المفاتيح %@. راجع سجل البناء.", source.lastPathComponent];
            return NO;
        }
        [objects addObject:object];
    }
    // Link as an app extension: _NSExtensionMain entry, ad-hoc signed by
    // the linker under the extension bundle ID (output file name), exactly
    // like the host placeholder signature.
    NSString *appexDir = [[appDir stringByAppendingPathComponent:@"PlugIns"] stringByAppendingPathComponent:[executableName stringByAppendingPathExtension:@"appex"]];
    NSError *error = nil;
    if ([fm fileExistsAtPath:appexDir]) {
        *errorMessage = [NSString stringWithFormat:@"يوجد مسبقاً PlugIns/%@.appex داخل موارد المشروع؛ احذفه حتى تُبنى لوحة المفاتيح من مجلد Keyboard.", executableName];
        return NO;
    }
    if (![fm createDirectoryAtPath:appexDir withIntermediateDirectories:YES attributes:nil error:&error]) {
        *errorMessage = [NSString stringWithFormat:@"تعذر إنشاء مجلد PlugIns للوحة المفاتيح: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    NSString *linkedPath = [buildDir stringByAppendingPathComponent:bundleID];
    [fm removeItemAtPath:linkedPath error:nil];
    NSMutableArray *linkArguments = [@[@"ld64.lld", @"-arch", @"arm64", @"-execute", @"-pie", @"-adhoc_codesign", @"-application_extension", @"-e", @"_NSExtensionMain", @"-headerpad", @"0x1000", @"-platform_version", @"ios", minimum, sdkVersion, @"-syslibroot", sdk, @"-L", [sdk stringByAppendingPathComponent:@"usr/lib"], @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-lSystem", @"-lobjc", @"-lc++", @"-framework", @"Foundation", @"-framework", @"UIKit", @"-framework", @"CoreGraphics", @"-framework", @"QuartzCore", @"-framework", @"CoreFoundation", @"-F", vendorFrameworks, @"-rpath", @"@executable_path/Frameworks", @"-rpath", @"@executable_path/../../Frameworks"] mutableCopy];
    NSArray<NSString *> *minimumParts = [minimum componentsSeparatedByString:@"."];
    NSInteger minimumMajor = minimumParts.count ? minimumParts[0].integerValue : 0;
    NSInteger minimumMinor = minimumParts.count > 1 ? minimumParts[1].integerValue : 0;
    if (minimumMajor > 13 || (minimumMajor == 13 && minimumMinor >= 4)) [linkArguments addObject:@"-fixup_chains"];
    NSSet *defaultFrameworks = [NSSet setWithArray:@[@"Foundation", @"UIKit", @"CoreGraphics", @"QuartzCore", @"CoreFoundation"]];
    NSSet *weakFrameworks = [NSSet setWithArray:@[@"ActivityKit", @"WidgetKit", @"Translation", @"AppIntents", @"TipKit", @"Charts", @"VisionKit", @"MusicKit", @"ShazamKit", @"WeatherKit", @"FoundationModels", @"AlarmKit", @"AccessorySetupKit", @"FinanceKit"]];
    for (NSString *framework in IPAAutoDetectFrameworks(sources)) {
        if ([defaultFrameworks containsObject:framework]) continue;
        BOOL exists = [fm fileExistsAtPath:[[sdk stringByAppendingPathComponent:@"System/Library/Frameworks"] stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) exists = [fm fileExistsAtPath:[vendorFrameworks stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) {
            log([NSString stringWithFormat:@"إطار لوحة المفاتيح الحديث %@ سيُحل وقت التشغيل على iOS الأحدث.", framework]);
            continue;
        }
        [linkArguments addObjectsFromArray:@[[weakFrameworks containsObject:framework] ? @"-weak_framework" : @"-framework", framework]];
    }
    [linkArguments addObjectsFromArray:objects];
    [linkArguments addObjectsFromArray:@[@"-o", linkedPath]];
    log(@"ربط امتداد لوحة المفاتيح arm64...");
    if (progress) progress(@"ربط لوحة المفاتيح", 0.93);
    NSString *linkOutput = nil;
    int linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
    if (linkOutput.length) log(linkOutput);
    if (linkStatus != 0 || ![fm fileExistsAtPath:linkedPath]) {
        log(@"إعادة ربط لوحة المفاتيح مع حل رموز iOS 26 الجديدة وقت التشغيل...");
        [linkArguments insertObjects:@[@"-undefined", @"dynamic_lookup"] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
        linkOutput = nil;
        linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
        if (linkOutput.length) log(linkOutput);
    }
    if (linkStatus != 0 || ![fm fileExistsAtPath:linkedPath]) {
        *errorMessage = @"فشل ربط امتداد لوحة المفاتيح. تأكد من الكلاس الرئيسي ومن الإطارات المستخدمة في Keyboard. راجع سجل البناء.";
        return NO;
    }
    NSString *executablePath = [appexDir stringByAppendingPathComponent:executableName];
    [fm removeItemAtPath:executablePath error:nil];
    if (![fm moveItemAtPath:linkedPath toPath:executablePath error:&error]) {
        *errorMessage = [NSString stringWithFormat:@"تعذر وضع ملف لوحة المفاتيح التنفيذي داخل PlugIns: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    NSString *executableError = nil;
    if (minimumMajor >= 14 && !IPAConvertLegacyFixupsToChained(executablePath, &executableError)) {
        *errorMessage = [NSString stringWithFormat:@"لوحة المفاتيح: %@", executableError ?: @"تعذر تحويل إصلاحات dyld."];
        return NO;
    }
    if (!IPAReserveCodeSignatureSpace(executablePath, &executableError)) {
        *errorMessage = [NSString stringWithFormat:@"لوحة المفاتيح: %@", executableError ?: @"تعذر حجز مساحة التوقيع."];
        return NO;
    }
    if (!IPAValidateGeneratedExecutable(executablePath, sdkVersion, minimum, &executableError)) {
        *errorMessage = [NSString stringWithFormat:@"لوحة المفاتيح: %@", executableError ?: @"الملف التنفيذي غير صالح."];
        return NO;
    }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:executablePath error:nil];
    // Extension resources: non-source files under Keyboard/, with the
    // Keyboard/Resources/ prefix flattened into the .appex root.
    enumerator = [fm enumeratorAtPath:keyboardDir];
    while ((relative = [enumerator nextObject])) {
        NSString *full = [keyboardDir stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSString *extension = relative.pathExtension.lowercaseString;
        NSString *name = relative.lastPathComponent;
        if (IPAIsNativeSourceExtension(extension) || [@[@"h", @"hh", @"hpp", @"md"] containsObject:extension] ||
            [@[@"Info.plist", @"PkgInfo", @"IPAProject.json", @".DS_Store"] containsObject:name] ||
            [name isEqual:executableName]) continue;
        NSString *destinationRelative = [relative hasPrefix:@"Resources/"] ? [relative substringFromIndex:[@"Resources/" length]] : relative;
        NSString *destination = [appexDir stringByAppendingPathComponent:destinationRelative];
        if ([fm fileExistsAtPath:destination]) {
            *errorMessage = [NSString stringWithFormat:@"يتكرر مورد لوحة المفاتيح %@ داخل الامتداد.", relative];
            return NO;
        }
        if (![fm createDirectoryAtPath:destination.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![fm copyItemAtPath:full toPath:destination error:&error]) {
            *errorMessage = [NSString stringWithFormat:@"تعذر نسخ مورد لوحة المفاتيح %@: %@", relative, error.localizedDescription ?: @"خطأ غير معروف"];
            return NO;
        }
    }
    BOOL rightToLeft = [@[@"ar", @"he", @"fa", @"ur"] containsObject:[primaryLanguage componentsSeparatedByString:@"-"].firstObject.lowercaseString];
    NSDictionary *plist = @{
        @"CFBundleExecutable": executableName,
        @"CFBundleIdentifier": bundleID,
        @"CFBundleName": keyboardName,
        @"CFBundleDisplayName": keyboardName,
        @"CFBundleShortVersionString": version,
        @"CFBundleVersion": buildNumber,
        @"CFBundlePackageType": @"XPC!",
        @"CFBundleSignature": @"????",
        @"CFBundleInfoDictionaryVersion": @"6.0",
        @"CFBundleDevelopmentRegion": primaryLanguage,
        @"CFBundleSupportedPlatforms": @[@"iPhoneOS"],
        @"MinimumOSVersion": minimum,
        @"UIDeviceFamily": @[@1, @2],
        @"UIRequiredDeviceCapabilities": @[@"arm64"],
        @"DTPlatformName": @"iphoneos",
        @"DTPlatformVersion": sdkVersion,
        @"DTSDKName": [@"iphoneos" stringByAppendingString:sdkVersion],
        @"NSExtension": @{
            @"NSExtensionPointIdentifier": @"com.apple.keyboard-service",
            @"NSExtensionPrincipalClass": principalClass,
            @"NSExtensionAttributes": @{
                @"PrimaryLanguage": primaryLanguage,
                @"RequestsOpenAccess": @(requestsOpenAccess),
                @"IsASCIICapable": @([primaryLanguage.lowercaseString hasPrefix:@"en"]),
                @"PrefersRightToLeft": @(rightToLeft)
            }
        }
    };
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!plistData || ![plistData writeToFile:[appexDir stringByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&error]) {
        *errorMessage = [NSString stringWithFormat:@"تعذر كتابة Info.plist للوحة المفاتيح: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    if (![@"XPC!????" writeToFile:[appexDir stringByAppendingPathComponent:@"PkgInfo"] atomically:YES encoding:NSASCIIStringEncoding error:&error]) {
        *errorMessage = [NSString stringWithFormat:@"تعذر كتابة PkgInfo للوحة المفاتيح: %@", error.localizedDescription ?: @"خطأ غير معروف"];
        return NO;
    }
    // Seal the nested extension before the host bundle is sealed.
    NSString *codeResourcesError = nil;
    if (!IPAWriteCodeResources(appexDir, executableName, &codeResourcesError)) {
        *errorMessage = [NSString stringWithFormat:@"لوحة المفاتيح: %@", codeResourcesError ?: @"تعذر إنشاء CodeResources."];
        return NO;
    }
    log([NSString stringWithFormat:@"اكتمل امتداد لوحة المفاتيح: PlugIns/%@.appex (الوصول الكامل: %@)", executableName, requestsOpenAccess ? @"مطلوب" : @"غير مطلوب"]);
    if (progress) progress(@"اكتملت لوحة المفاتيح", 0.94);
    return YES;
}

static NSDictionary<NSString *,NSString *> *IPATemplateFiles(NSString *type, NSString *displayName){NSMutableDictionary *files=[NSMutableDictionary dictionary];files[@"README.md"]=[NSString stringWithFormat:@"# %@\n\nمشروع IPA بلغة %@ منظم مثل مشاريع GitHub.\n\n- `Sources/` شيفرة التطبيق\n- `Sources/Models/` النماذج\n- `Resources/` الموارد\n- `IPAProject.json` إعدادات المشروع\n- `infoPlist` داخل IPAProject.json (اختياري): مفاتيح Info.plist مخصصة، مثل نص إذن الكاميرا NSCameraUsageDescription. أذونات الكاميرا والمايك والصور والموقع وغيرها تُضاف تلقائياً بنصوص عربية.\n",displayName,type];files[@"Resources/README.txt"]=@"ضع هنا الصور والملفات التي يحتاجها التطبيق.\n";

if([type isEqualToString:@"objc"]||[type isEqualToString:@"objcxx"]){BOOL xx=[type isEqualToString:@"objcxx"];NSString *ext=xx?@"mm":@"m";files[@"Sources/AppDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface AppDelegate : UIResponder <UIApplicationDelegate>\n@end\n";files[@"Sources/SceneDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>\n@property(nonatomic,strong) UIWindow *window;\n@end\n";files[[@"Sources/SceneDelegate." stringByAppendingString:ext]]=@"#import \"SceneDelegate.h\"\n#import \"ViewController.h\"\n@implementation SceneDelegate\n- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions{if(![scene isKindOfClass:UIWindowScene.class])return;self.window=[[UIWindow alloc]initWithWindowScene:(UIWindowScene *)scene];self.window.rootViewController=[ViewController new];[self.window makeKeyAndVisible];}\n@end\n";files[[@"Sources/AppDelegate." stringByAppendingString:ext]]=@"#import \"AppDelegate.h\"\n#import \"SceneDelegate.h\"\n@implementation AppDelegate\n- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options{return YES;}\n- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options{UISceneConfiguration *configuration=[[UISceneConfiguration alloc]initWithName:@\"Default Configuration\" sessionRole:connectingSceneSession.role];configuration.delegateClass=SceneDelegate.class;return configuration;}\n@end\n";files[@"Sources/ViewController.h"]=@"#import <UIKit/UIKit.h>\n@interface ViewController : UIViewController\n@end\n";files[@"Sources/Models/Greeting.h"]=@"#import <Foundation/Foundation.h>\n@interface Greeting : NSObject\n+ (NSString *)text;\n@end\n";

files[[@"Sources/ViewController." stringByAppendingString:ext]]=@"#import \"ViewController.h\"\n#import \"Models/Greeting.h\"\n@implementation ViewController\n- (void)viewDidLoad{[super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;UILabel *label=[UILabel new];label.text=[Greeting text];label.textAlignment=NSTextAlignmentCenter;label.numberOfLines=0;label.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:label];[NSLayoutConstraint activateConstraints:@[[label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],[label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],[label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],[label.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24]]];}\n@end\n";files[[@"Sources/Models/Greeting." stringByAppendingString:ext]]=xx?@"#import \"Greeting.h\"\n#include <algorithm>\n#include <string>\n#include <vector>\n@implementation Greeting\n+ (NSString *)text{std::vector<std::string> words={\"Zenith\",\"Studio\"};std::sort(words.begin(),words.end());return [NSString stringWithUTF8String:(words[0]+\" \"+words[1]).c_str()];}\n@end\n":@"#import \"Greeting.h\"\n@implementation Greeting\n+ (NSString *)text{return @\"Zenith Studio\";}\n@end\n";files[[@"Sources/main." stringByAppendingString:ext]]=@"#import <UIKit/UIKit.h>\n#import \"AppDelegate.h\"\nint main(int argc,char *argv[]){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(AppDelegate.class));}}\n";}

else if([type isEqualToString:@"c"]||[type isEqualToString:@"cpp"]){BOOL cpp=[type isEqualToString:@"cpp"];files[@"Sources/AppDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface AppDelegate : UIResponder <UIApplicationDelegate>\n@end\n";files[@"Sources/SceneDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>\n@property(nonatomic,strong) UIWindow *window;\n@end\n";files[@"Sources/SceneDelegate.mm"]=@"#import \"SceneDelegate.h\"\n#import \"ViewController.h\"\n@implementation SceneDelegate\n- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions{if(![scene isKindOfClass:UIWindowScene.class])return;self.window=[[UIWindow alloc]initWithWindowScene:(UIWindowScene *)scene];self.window.rootViewController=[ViewController new];[self.window makeKeyAndVisible];}\n@end\n";files[@"Sources/AppDelegate.mm"]=@"#import \"AppDelegate.h\"\n#import \"SceneDelegate.h\"\n@implementation AppDelegate\n- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options{return YES;}\n- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options{UISceneConfiguration *configuration=[[UISceneConfiguration alloc]initWithName:@\"Default Configuration\" sessionRole:connectingSceneSession.role];configuration.delegateClass=SceneDelegate.class;return configuration;}\n@end\n";files[@"Sources/ViewController.h"]=@"#import <UIKit/UIKit.h>\n@interface ViewController : UIViewController\n@end\n";files[@"Sources/ViewController.mm"]=[NSString stringWithFormat:@"#import \"ViewController.h\"\n#import \"Models/Greeting.%@\"\n@implementation ViewController\n- (void)viewDidLoad{[super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;UILabel *label=[UILabel new];label.text=[NSString stringWithUTF8String:ZenithGreetingText()];label.textAlignment=NSTextAlignmentCenter;label.numberOfLines=0;label.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:label];[NSLayoutConstraint activateConstraints:@[[label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],[label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]]];}\n@end\n",cpp?@"hpp":@"h"];files[@"Sources/main.mm"]=@"#import <UIKit/UIKit.h>\n#import \"AppDelegate.h\"\nint main(int argc,char *argv[]){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(AppDelegate.class));}}\n";

if(cpp){files[@"Sources/Models/Greeting.hpp"]=@"#pragma once\n#ifdef __cplusplus\nextern \"C\" {\n#endif\nconst char *ZenithGreetingText(void);\n#ifdef __cplusplus\n}\n#endif\n";files[@"Sources/main.cpp"]=@"#include \"Models/Greeting.hpp\"\n#include <algorithm>\n#include <string>\n#include <vector>\nconst char *ZenithGreetingText(void){static std::string text;std::vector<std::string> words={\"Zenith\",\"Studio\"};std::sort(words.begin(),words.end());text=words[0]+\" \"+words[1];return text.c_str();}\n";}else{files[@"Sources/Models/Greeting.h"]=@"#pragma once\nconst char *ZenithGreetingText(void);\n";files[@"Sources/main.c"]=@"#include \"Models/Greeting.h\"\nconst char *ZenithGreetingText(void){return \"Zenith Studio\";}\n";}}

else if([type isEqualToString:@"swift"]){files[@"Sources/Models/Greeting.swift"]=@"func greetingText() -> String { return \"Zenith Studio\" }\n";files[@"Sources/main.swift"]=@"// Zenith Swift subset, transpiled to JavaScriptCore; this is not native swiftc.\nvar count: Int = 0\nlet countLabel = Zenith.label(greetingText())\nfunc increment() { count += 1; Zenith.setLabel(countLabel, text: \"العدد: \(count)\") }\nZenith.setTitle(\"Zenith - Swift\")\nZenith.button(\"زيادة العدد\", action: increment)\n";}
else if([type isEqualToString:@"dart"]){files[@"Sources/Models/Greeting.dart"]=@"String greetingText() { return \"Zenith Studio\"; }\n";files[@"Sources/main.dart"]=@"// Zenith Dart subset, transpiled to JavaScriptCore; this is not Flutter/pub/AOT.\nvar count = 0;\nfinal countLabel = Zenith.label(greetingText());\nvoid increment() { count += 1; Zenith.setLabel(countLabel, \"العدد: $count\"); }\nvoid main() { Zenith.setTitle(\"Zenith - Dart\"); Zenith.button(\"زيادة العدد\", increment); }\n";}
else if([type isEqualToString:@"javascript"]){files[@"Sources/Models/Greeting.js"]=@"function greetingText() { return \"Zenith Studio\"; }\n";files[@"Sources/main.js"]=@"// JavaScriptCore app. See LANGUAGES.md for the native Zenith bridge.\nZenith.setTitle(\"Zenith\");\nvar count = 0;\nvar countLabel = Zenith.label(greetingText());\nZenith.button(\"زيادة العدد\", function () { count += 1; Zenith.setLabel(countLabel, \"العدد: \" + count); });\n";}
[files addEntriesFromDictionary:[ZSRemotePatch templateFilesForType:type displayName:displayName]];
return files;}


static BOOL IPAFileContainsObjC(NSString *path){NSString *t=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];for(NSString *k in @[@"@interface",@"@implementation",@"@protocol",@"@end",@"@property",@"@autoreleasepool",@"IBOutlet",@"IBAction",@"#import <"])if([t containsString:k])return YES;return NO;}
static BOOL IPAFileContainsCxx(NSString *path){NSString *t=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];for(NSString *k in @[@"std::",@"namespace ",@"template<",@"template <",@"#include <vector>",@"#include <string>",@"#include <algorithm>",@"#include <memory>",@"#include <iostream>"])if([t containsString:k])return YES;return NO;}
static NSString *IPADisplayLogTail(NSString *text){NSUInteger cap=120000;if(text.length<=cap)return text?:@"";NSString *tail=[text substringFromIndex:text.length-cap];NSRange nl=[tail rangeOfString:@"\n"];if(nl.location!=NSNotFound)tail=[tail substringFromIndex:nl.location+1];return [@"… تم اختصار بداية السجل للعرض فقط؛ السجل الكامل محفوظ ويمكن تصديره.\n" stringByAppendingString:tail];}
static BOOL IPACreateProject(NSString *name, NSString *projectType, BOOL keyboardEnabled, NSString **createdPath, NSString **errorMessage) {
    NSString *folder = IPAExecutableName(name);
    NSString *path = [IPAProjectsRoot() stringByAppendingPathComponent:folder];
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:path]) { *errorMessage = @"يوجد مشروع IPA بهذا الاسم. اختر اسماً آخر."; return NO; }
    NSError *error = nil;
    if (![fm createDirectoryAtPath:[path stringByAppendingPathComponent:@"Resources"] withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSDictionary *config = @{@"displayName": name, @"bundleID": @"com.example.myapp", @"version": @"1.0", @"build": @"1", @"minimumIOS": @"15.0", @"sdkVersion": @"16.4", @"frameworks": @"", @"libraries": @"", @"projectType": projectType ?: @"objc", @"keyboardName": name, @"keyboardRequestsOpenAccess": @NO, @"keyboardPrimaryLanguage": @"ar"};
    if (!IPAWriteConfig(path, config, &error)) { *errorMessage = error.localizedDescription; return NO; }
    if(!IPATemplateFiles(projectType,name).count){*errorMessage=@"نوع مشروع غير مدعوم.";return NO;} if(!IPAWriteTemplateFiles(path,IPATemplateFiles(projectType,name),errorMessage))return NO; if(keyboardEnabled){ if(!IPAEnsureKeyboardTemplate(path,errorMessage))return NO; if(!IPAWriteTemplateFiles(path,@{@"Sources/ViewController.m":IPAKeyboardHostViewControllerSource()},errorMessage))return NO; } *createdPath = path; return YES;
}

// Preview entry point compiled into the preview dylib. It instantiates
// the project's own delegates/root view controller so the preview shows
// the project's real UI inside Studio's preview window.
static NSString *IPAPreviewEntrySource(NSArray<NSString *> *sources, NSString *sceneDelegateClass) {
    NSString *appDelegateClass = nil;
    NSRegularExpression *appRegex = [NSRegularExpression
        regularExpressionWithPattern:@"@interface\\s+([A-Za-z_]\\w*)\\s*:[^;{]*UIApplicationDelegate"
                             options:0 error:nil];
    for (NSString *source in sources) {
        NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSTextCheckingResult *match = [appRegex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (match) { appDelegateClass = [text substringWithRange:[match rangeAtIndex:1]]; break; }
    }
    return [NSString stringWithFormat:
        @"#import <UIKit/UIKit.h>\n"
        @"static id ZSPreviewRetainedDelegate;\n"
        @"static UIWindow *ZSPreviewRetainedWindow;\n"
        @"UIViewController *ZSPreviewCreateRootViewController(UIWindowScene *scene) {\n"
        @"    Class sceneClass = NSClassFromString(@\"%@\");\n"
        @"    if (sceneClass && scene) {\n"
        @"        id delegate = [sceneClass new];\n"
        @"        ZSPreviewRetainedDelegate = delegate;\n"
        @"        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];\n"
        @"        ZSPreviewRetainedWindow = window;\n"
        @"        if ([delegate respondsToSelector:@selector(setWindow:)]) [delegate setWindow:window];\n"
        @"        if ([delegate respondsToSelector:@selector(scene:willConnectToSession:options:)])\n"
        @"            [delegate scene:scene willConnectToSession:nil options:nil];\n"
        @"        if (window.rootViewController) return window.rootViewController;\n"
        @"        if ([delegate respondsToSelector:@selector(window)]) {\n"
        @"            UIWindow *delegateWindow = [delegate window];\n"
        @"            if (delegateWindow.rootViewController) return delegateWindow.rootViewController;\n"
        @"        }\n"
        @"    }\n"
        @"    Class appClass = NSClassFromString(@\"%@\");\n"
        @"    if (appClass) {\n"
        @"        id delegate = [appClass new];\n"
        @"        ZSPreviewRetainedDelegate = delegate;\n"
        @"        if ([delegate respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)])\n"
        @"            [delegate application:UIApplication.sharedApplication didFinishLaunchingWithOptions:@{}];\n"
        @"        if ([delegate respondsToSelector:@selector(window)]) {\n"
        @"            UIWindow *window = [delegate window];\n"
        @"            ZSPreviewRetainedWindow = window;\n"
        @"            if (window.rootViewController) return window.rootViewController;\n"
        @"        }\n"
        @"    }\n"
        @"    for (NSString *name in @[@\"ViewController\", @\"MainViewController\", @\"RootViewController\", @\"HomeViewController\"]) {\n"
        @"        Class cls = NSClassFromString(name);\n"
        @"        if (cls && [cls isSubclassOfClass:UIViewController.class]) return [cls new];\n"
        @"    }\n"
        @"    return nil;\n"
        @"}\n",
        sceneDelegateClass ?: @"", appDelegateClass ?: @""];
}

typedef void (^IPALogBlock)(NSString *line);
typedef void (^IPAProgressBlock)(NSString *stage, double fraction);
static BOOL IPABuildProjectMode(NSString *projectPath, IPALogBlock log, IPAProgressBlock progress, NSString **outputIPA, NSString **errorMessage, NSInteger mode) {
    if (progress) progress(@"تجهيز ملفات المشروع", 0.02);
    NSDictionary *config = IPAReadConfig(projectPath);
    NSString *projectType = IPAConfigString(config, @"projectType", @"objc");
    if ([@[@"swift",@"dart"] containsObject:projectType]) { *errorMessage = @"هذه اللغة البرمجية غير مدعومة بشكل كامل في الوقت الحالي."; return NO; }
    if (![@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift", @"dart"] containsObject:projectType]) { *errorMessage = [NSString stringWithFormat:@"نوع مشروع IPA غير معروف: %@.", projectType]; return NO; }
    BOOL nativeSwiftToolchain = [projectType isEqual:@"swift"] && IPASwiftFrontendPath()!=nil;
    BOOL usesJavaScriptCoreHost = [@[@"javascript", @"dart"] containsObject:projectType] || ([projectType isEqual:@"swift"] && !nativeSwiftToolchain);
    BOOL keyboardEnabled = mode != 1 && IPAHasKeyboardSources(projectPath);
    if (mode == 1 && usesJavaScriptCoreHost) { *errorMessage = @"المعاينة غير مدعومة لمشاريع JavaScript وSwift وDart حالياً. ابنِ IPA ووقّعه وثبّته للتجربة."; return NO; }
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
    if (keyboardEnabled && !usesJavaScriptCoreHost && [@[@"objc", @"objcxx", @"c", @"cpp"] containsObject:projectType]) {
        // A keyboard-only project (e.g. an imported Keyboard/ folder with no
        // host app sources) used to fail with "no source files" because the
        // host scan excludes Keyboard/. Generate the standard host app so
        // programming the keyboard alone is enough to build.
        BOOL hasHostSource = NO;
        NSDirectoryEnumerator *hostEn = [fm enumeratorAtPath:projectPath];
        NSString *hostRel = nil;
        while ((hostRel = [hostEn nextObject])) {
            NSArray<NSString *> *parts = hostRel.pathComponents;
            if ([parts containsObject:@".ipa-build"] || [parts containsObject:@"Output"] || [parts containsObject:@".git"] || IPAIsKeyboardFolderName(parts.firstObject)) { [hostEn skipDescendants]; continue; }
            if (IPAIsNativeSourceExtension(hostRel.pathExtension.lowercaseString)) { hasHostSource = YES; break; }
        }
        if (!hasHostSource) {
            NSMutableDictionary<NSString *,NSString *> *hostFiles = [NSMutableDictionary dictionary];
            NSDictionary<NSString *,NSString *> *template = IPATemplateFiles(@"objc", displayName);
            for (NSString *relative in template)
                if ([relative hasPrefix:@"Sources/"]) hostFiles[relative] = template[relative];
            hostFiles[@"Sources/ViewController.m"] = IPAKeyboardHostViewControllerSource();
            NSString *hostError = nil;
            if (!IPAWriteTemplateFiles(projectPath, hostFiles, &hostError)) { *errorMessage = hostError ?: @"تعذر إنشاء التطبيق المضيف للوحة المفاتيح."; return NO; }
            log(@"لا توجد شيفرة تطبيق مضيف؛ أُنشئ مضيف قياسي تلقائياً لبناء لوحة المفاتيح.");
        }
    }
    NSString *buildDir = [projectPath stringByAppendingPathComponent:@".ipa-build"];
    NSString *outputDir = [projectPath stringByAppendingPathComponent:@"Output"];
    [fm removeItemAtPath:buildDir error:nil];
    NSError *error = nil;
    if (![fm createDirectoryAtPath:buildDir withIntermediateDirectories:YES attributes:nil error:&error] || ![fm createDirectoryAtPath:outputDir withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSString *ipaName = mode == 2 ? [[executableName stringByAppendingString:@"-signed"] stringByAppendingPathExtension:@"ipa"] : [executableName stringByAppendingPathExtension:@"ipa"];
    NSString *finalIPA = [outputDir stringByAppendingPathComponent:ipaName];
    [fm removeItemAtPath:finalIPA error:nil];
    NSSet *extensions = [NSSet setWithArray:@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"cp", @"c++", @"swift", @"dart", @"js", @"mjs", @"json", @"html", @"css", @"txt", @"png", @"jpg", @"jpeg", @"gif", @"webp", @"svg"]];
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    NSMutableArray<NSString *> *languageSources = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:projectPath];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        NSArray<NSString *> *relativeParts = relative.pathComponents; if ([relativeParts containsObject:@".ipa-build"] || [relativeParts containsObject:@"Output"] || [relativeParts containsObject:@".git"] || IPAIsKeyboardFolderName(relativeParts.firstObject)) { [enumerator skipDescendants]; continue; }
        NSString *full = [projectPath stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSString *extension = full.pathExtension.lowercaseString;
        if (![extensions containsObject:extension]) continue;
        if (IPAIsNativeSourceExtension(extension)) {
            if (usesJavaScriptCoreHost || nativeSwiftToolchain) {
                NSString *contents = [NSString stringWithContentsOfFile:full encoding:NSUTF8StringEncoding error:nil] ?: @"";
                NSRegularExpression *mainPattern = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\(" options:0 error:nil];
                if ([mainPattern firstMatchInString:contents options:0 range:NSMakeRange(0, contents.length)]) {
                    log([NSString stringWithFormat:@"تخطي نقطة الدخول الأصلية %@؛ يستخدم هذا القالب مضيف JavaScriptCore الخاص به.", relative]);
                    continue;
                }
            }
            [sources addObject:full];
        } else if ([extension isEqual:@"swift"] || [extension isEqual:@"dart"]) {
            [languageSources addObject:full];
        }
    }
    [sources sortUsingSelector:@selector(compare:)];
    [languageSources sortUsingSelector:@selector(compare:)];
    if (!usesJavaScriptCoreHost && !nativeSwiftToolchain) {
        // Importing a complete project into a newly-created template project
        // leaves the template entry point and delegates beside the imported
        // ones. Duplicate main/AppDelegate/SceneDelegate symbols can make the
        // resulting app fail before its own UI ever appears, so prefer the
        // imported project and exclude only the untouched template sources.
        NSRegularExpression *mainPattern = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\(" options:0 error:nil];
        NSMutableArray<NSString *> *templateMains = [NSMutableArray array];
        NSMutableArray<NSString *> *importedMains = [NSMutableArray array];
        NSString *projectPrefix = [projectPath stringByAppendingString:@"/"];
        for (NSString *source in sources) {
            NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
            if (![mainPattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) continue;
            NSString *relative = [source hasPrefix:projectPrefix] ? [source substringFromIndex:projectPrefix.length] : source.lastPathComponent;
            if ([relative hasPrefix:@"Sources/main."]) [templateMains addObject:source];
            else [importedMains addObject:source];
        }
        if (importedMains.count > 1) {
            *errorMessage = @"يوجد أكثر من ملف يحتوي نقطة دخول main في المشروع المستورد. احذف النسخ الزائدة ثم ابنِ من جديد.";
            return NO;
        }
        if (templateMains.count && importedMains.count) {
            NSSet<NSString *> *templateNames = [NSSet setWithArray:@[@"main", @"AppDelegate", @"SceneDelegate", @"ViewController", @"Greeting"]];
            NSMutableArray<NSString *> *keptSources = [NSMutableArray array];
            for (NSString *source in sources) {
                NSString *relative = [source hasPrefix:projectPrefix] ? [source substringFromIndex:projectPrefix.length] : source.lastPathComponent;
                NSArray<NSString *> *components = relative.pathComponents;
                BOOL isTemplateSource = [templateNames containsObject:source.lastPathComponent.stringByDeletingPathExtension] &&
                    ((components.count == 2 && [components.firstObject isEqual:@"Sources"]) ||
                     (components.count == 3 && [components[0] isEqual:@"Sources"] && [components[1] isEqual:@"Models"]));
                if (!isTemplateSource) [keptSources addObject:source];
            }
            sources = keptSources;
            log(@"تم استبعاد ملفات قالب البداية لأن المشروع المستورد يحتوي نقطة دخول main خاصة به.");
        }
    }
    if (mode == 1) {
        NSRegularExpression *mainPattern = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\(" options:0 error:nil];
        NSMutableArray<NSString *> *previewSources = [NSMutableArray array];
        for (NSString *source in sources) {
            NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil] ?: @"";
            if ([mainPattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) continue;
            [previewSources addObject:source];
        }
        sources = previewSources;
    }
    if (!usesJavaScriptCoreHost && !nativeSwiftToolchain && !sources.count) { *errorMessage = @"لا توجد ملفات مصدر (.m أو .mm أو .c أو .cpp) في المشروع."; return NO; }
    if (usesJavaScriptCoreHost && ![projectType isEqual:@"javascript"] && languageSources.count == 0) {
        *errorMessage = [NSString stringWithFormat:@"لا توجد ملفات .%@ في مشروع %@.", projectType, projectType];
        return NO;
    }
    for (NSString *source in languageSources) {
        if (![source.pathExtension isEqual:projectType]) {
            *errorMessage = [NSString stringWithFormat:@"لا يمكن خلط ملفات Swift وDart في مشروع واحد: %@.", source.lastPathComponent];
            return NO;
        }
    }
    if ([projectType isEqual:@"swift"] && ![languageSources containsObject:[projectPath stringByAppendingPathComponent:@"main.swift"]] && ![[languageSources valueForKey:@"lastPathComponent"] containsObject:@"main.swift"]) { *errorMessage = @"نقطة الدخول main.swift غير موجودة."; return NO; }
    NSString *nativeSwiftSourcePath=nil;
    if (usesJavaScriptCoreHost) {
        NSString *hostTemplate = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"IPATemplates/ZenithIPAHost.m"];
        NSError *hostError = nil;
        NSString *hostSource = [ZSRemotePatch assetNamed:@"ZenithIPAHost.m"] ?: [NSString stringWithContentsOfFile:hostTemplate encoding:NSUTF8StringEncoding error:&hostError];
        if (!hostSource) { *errorMessage = [NSString stringWithFormat:@"تعذر تحميل مضيف JavaScriptCore: %@", hostError.localizedDescription ?: @"الملف غير موجود."]; return NO; }
        NSString *hostPath = [buildDir stringByAppendingPathComponent:@"ZenithIPAHost.m"];
        if (![hostSource writeToFile:hostPath atomically:YES encoding:NSUTF8StringEncoding error:&hostError]) { *errorMessage = hostError.localizedDescription; return NO; }
        [sources addObject:hostPath];
        NSString *javascript = nil;
        if ([projectType isEqual:@"javascript"]) {
            NSString *entry = [projectPath stringByAppendingPathComponent:@"main.js"];
            if (![fm fileExistsAtPath:entry]) { NSDirectoryEnumerator *jsEn=[fm enumeratorAtPath:projectPath]; NSString *jsRel; while((jsRel=[jsEn nextObject])){if([jsRel.lastPathComponent isEqual:@"main.js"]){entry=[projectPath stringByAppendingPathComponent:jsRel];break;}} }
            javascript = [NSString stringWithContentsOfFile:entry encoding:NSUTF8StringEncoding error:&hostError];
            if (!javascript) { *errorMessage = [NSString stringWithFormat:@"تعذر قراءة نقطة الدخول main.js: %@", hostError.localizedDescription ?: @"الملف غير موجود."]; return NO; }
        } else {
            NSString *entryName = [@"main" stringByAppendingPathExtension:projectType];
            NSString *entryPath = [projectPath stringByAppendingPathComponent:entryName];
            if (![fm fileExistsAtPath:entryPath]) { for (NSString *cand in languageSources) if ([cand.lastPathComponent isEqual:entryName]) { entryPath = cand; break; } }
            if (![fm fileExistsAtPath:entryPath]) { *errorMessage = [NSString stringWithFormat:@"نقطة الدخول %@ غير موجودة.", entryName]; return NO; }
            if ([projectType isEqual:@"swift"]) log(@"لا توجد أداة swift-frontend تنفيذية لـ arm64/iPhoneOS مع الوحدات ومكتبات Swift المناسبة؛ سيُستخدم مسار مجموعة Zenith المحدودة المحوّلة إلى JavaScriptCore، وليس swiftc الأصلي.");
            NSMutableString *combined = [NSMutableString new];
            [languageSources sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                BOOL aEntry = [a.lastPathComponent isEqual:entryName], bEntry = [b.lastPathComponent isEqual:entryName];
                if (aEntry != bEntry) return aEntry ? NSOrderedAscending : NSOrderedDescending;
                return [a compare:b];
            }];
            for (NSString *sourcePath in languageSources) {
                NSString *sourceText = [NSString stringWithContentsOfFile:sourcePath encoding:NSUTF8StringEncoding error:&hostError];
                if (!sourceText) { *errorMessage = [NSString stringWithFormat:@"تعذر قراءة %@: %@", sourcePath.lastPathComponent, hostError.localizedDescription ?: @"ترميز الملف ليس UTF-8."]; return NO; }
                NSString *translated = IPATranspileSource(sourceText, projectType, sourcePath.lastPathComponent, [sourcePath.lastPathComponent isEqual:entryName], errorMessage);
                if (!translated) return NO;
                [combined appendFormat:@"\n// %@", sourcePath.lastPathComponent];
                [combined appendString:@"\n"];
                [combined appendString:translated];
                [combined appendString:@"\n"];
            }
            javascript = combined;
        }
        NSString *generatedEntry = [buildDir stringByAppendingPathComponent:@"main.js"];
        if (![javascript writeToFile:generatedEntry atomically:YES encoding:NSUTF8StringEncoding error:&hostError]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة JavaScript الناتج: %@", hostError.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    } else if (nativeSwiftToolchain) {
        NSString *templateRoot=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"IPATemplates"];
        NSString *headerTemplate=[templateRoot stringByAppendingPathComponent:@"ZenithSwiftBridge.h"];
        NSString *implementationTemplate=[templateRoot stringByAppendingPathComponent:@"ZenithSwiftBridge.m"];
        NSError *loadError = nil;
        NSString *header=[ZSRemotePatch assetNamed:@"ZenithSwiftBridge.h"] ?: [NSString stringWithContentsOfFile:headerTemplate encoding:NSUTF8StringEncoding error:&loadError];
        NSString *implementation=[ZSRemotePatch assetNamed:@"ZenithSwiftBridge.m"] ?: [NSString stringWithContentsOfFile:implementationTemplate encoding:NSUTF8StringEncoding error:&loadError];
        if (!header || !implementation) { *errorMessage=@"عُثر على Swift toolchain لكن ملفات مضيف Zenith Swift الأصلية غير موجودة."; return NO; }
        NSString *headerPath=[buildDir stringByAppendingPathComponent:@"ZenithSwiftBridge.h"];
        NSString *bridgePath=[buildDir stringByAppendingPathComponent:@"ZenithSwiftBridge.m"];
        if (![header writeToFile:headerPath atomically:YES encoding:NSUTF8StringEncoding error:&loadError] || ![implementation writeToFile:bridgePath atomically:YES encoding:NSUTF8StringEncoding error:&loadError]) { *errorMessage=loadError.localizedDescription; return NO; }
        [sources addObject:bridgePath];
        NSMutableString *swiftSource=[NSMutableString new];
        for (NSString *sourcePath in languageSources) {
            loadError=nil;
            NSString *text=[NSString stringWithContentsOfFile:sourcePath encoding:NSUTF8StringEncoding error:&loadError];
            if (!text) { *errorMessage=[NSString stringWithFormat:@"تعذر قراءة %@: %@",sourcePath.lastPathComponent,loadError.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
            [swiftSource appendFormat:@"\n// %@\n%@\n",sourcePath.lastPathComponent,text];
        }
        [swiftSource appendString:@"\nZenith.run()\n"];
        nativeSwiftSourcePath=[buildDir stringByAppendingPathComponent:@"ZenithNativeMain.swift"];
        if (![swiftSource writeToFile:nativeSwiftSourcePath atomically:YES encoding:NSUTF8StringEncoding error:&loadError]) { *errorMessage=loadError.localizedDescription; return NO; }
        log(@"تم العثور على swift-frontend وملفات iPhoneOS Swift؛ سيُستخدم التجميع الأصلي arm64 مع جسر Zenith ومكتبات Swift المضمّنة.");
    } else if ([projectType isEqual:@"objc"] && languageSources.count) {
        log(@"تم العثور على ملفات Swift/Dart لكن مشروع Objective-C لا يشغّلها؛ اختر قالب اللغة المناسب.");
    }
    BOOL sceneAware = NO;
    NSString *sceneDelegateClass = IPADetectSceneDelegateClass(projectPath, sources, &sceneAware);
    if (!sceneDelegateClass.length) {
        sceneDelegateClass = @"ZenithSceneDelegate";
        for (NSString *source in sources) {
            NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil];
            if ([text containsString:sceneDelegateClass]) { sceneDelegateClass = @"ZenithStudioFallbackSceneDelegate"; break; }
        }
        NSString *sceneSupportPath = [buildDir stringByAppendingPathComponent:@"ZenithSceneSupport.m"];
        NSError *sceneError = nil;
        if (![IPAFallbackSceneDelegateSource(sceneDelegateClass) writeToFile:sceneSupportPath atomically:YES encoding:NSUTF8StringEncoding error:&sceneError]) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز دعم المشهد: %@", sceneError.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
        [sources addObject:sceneSupportPath];
        log(sceneAware ? @"أُضيف SceneDelegate احتياطي لأن المشروع يستخدم المشاهد دون كلاس منفّذ قابل للكشف." : @"أُضيف دعم Scene lifecycle تلقائياً لأن المشروع لا يحتوي SceneDelegate.");
    }
    if (mode == 1) {
        NSString *entryPath = [buildDir stringByAppendingPathComponent:@"ZSPreviewEntry.m"];
        NSError *entryError = nil;
        if (![IPAPreviewEntrySource(sources, sceneDelegateClass) writeToFile:entryPath atomically:YES encoding:NSUTF8StringEncoding error:&entryError]) {
            *errorMessage = entryError.localizedDescription ?: @"تعذر تجهيز نقطة دخول المعاينة.";
            return NO;
        }
        [sources addObject:entryPath];
        log(@"بناء معاينة: تجميع كود المشروع كمكتبة وتوقيعه بالشهادة المستوردة.");
    }
    log([NSString stringWithFormat:@"بدء بناء IPA: %@ (%@)", displayName, bundleID]);
    if (keyboardEnabled) log([NSString stringWithFormat:@"وُجدت شيفرة لوحة مفاتيح في مجلد Keyboard: %@.keyboard — تنبيه: يستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع.", bundleID]);
    log([NSString stringWithFormat:@"SceneDelegate داخل التطبيق: %@", sceneDelegateClass]);
    log([NSString stringWithFormat:@"عدد ملفات المصدر: %lu", (unsigned long)sources.count]); if (progress) progress(@"تجهيز SDK", 0.08);
    NSMutableArray *manualFrameworks = [NSMutableArray array];
    NSMutableArray *manualLibraries = [NSMutableArray array];
    for (NSString *entry in IPAListValue(IPAConfigString(config, @"frameworks", @""))) {
        NSString *framework = IPANormalizeFrameworkName(entry);
        if (!framework.length) continue;
        if (IPAFrameworkKnownSDKValue(framework)) {
            *errorMessage = [NSString stringWithFormat:@"القيمة «%@» وضعت في إطارات المشروع؛ احذف رقم SDK؛ الأساس الوحيد SDK Zenith المطوّر 16.4.", framework];
            return NO;
        }
        if (![IPAFrameworkNames() containsObject:framework]) {
            *errorMessage = [NSString stringWithFormat:@"اسم الإطار غير معروف: %@.", framework];
            return NO;
        }
        if (![manualFrameworks containsObject:framework]) [manualFrameworks addObject:framework];
    }
    for (NSString *entry in IPAListValue(IPAConfigString(config, @"libraries", @""))) {
        NSString *library = IPANormalizeFrameworkName(entry);
        if (IPAFrameworkKnownSDKValue(library)) {
            *errorMessage = [NSString stringWithFormat:@"القيمة «%@» وضعت في مكتبات المشروع؛ احذف رقم SDK؛ الأساس الوحيد SDK Zenith المطوّر 16.4.", library];
            return NO;
        }
        if ([IPAFrameworkNames() containsObject:library]) {
            if (![manualFrameworks containsObject:library]) [manualFrameworks addObject:library];
            log([NSString stringWithFormat:@"تصحيح تلقائي: تم نقل الإطار %@ من المكتبات إلى الإطارات.", library]);
            continue;
        }
        if (![manualLibraries containsObject:library]) [manualLibraries addObject:library];
    }
    NSDictionary *remoteBuild = [ZSRemotePatch buildSettings];
    for (NSString *framework in remoteBuild[@"frameworks"] ?: @[])
        if ([IPAFrameworkNames() containsObject:framework] && ![manualFrameworks containsObject:framework])
            [manualFrameworks addObject:framework];
    for (NSString *library in remoteBuild[@"libraries"] ?: @[])
        if (![manualLibraries containsObject:library]) [manualLibraries addObject:library];
    NSMutableArray *detectedFrameworks = [IPAAutoDetectFrameworks(sources) mutableCopy];
    if (detectedFrameworks.count) {
        log([NSString stringWithFormat:@"الإطارات المكتشفة تلقائياً من المصدر: %@.", [detectedFrameworks componentsJoinedByString:@", "]]);
    }
    NSMutableDictionary *sdkConfig = [config mutableCopy]; sdkConfig[@"deploymentTarget"] = minimum; sdkConfig[@"sdkVersion"] = @"16.4";
    // Sole base: Zenith enhanced SDK 16.4 with iOS 26 essentials.
    // Compilation/linking use only embedded 16.4 and the recorded SDK
    // stamp stays 16.4; Glass declarations are injected and iOS 26 symbols
    // resolve by dynamic lookup with runtime fallback only.
    NSDictionary *sdkSettings = TMCSDKBuildSettings(sdkConfig, NSUserDefaults.standardUserDefaults, &error);
    if (!sdkSettings) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز إعدادات SDK: %@", error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    NSString *sdkVersion = @"16.4"; // explicit stamp, like working Yy.ipa
    if ([sdkSettings[@"deploymentTarget"] isKindOfClass:NSString.class]) minimum = sdkSettings[@"deploymentTarget"];
    NSString *toolchainSDKVersion = @"16.4";
    NSString *cacheRoot = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (progress) progress(@"تجهيز SDK", 0.12); NSString *sdk = TMCPrepareSelectedSDK(NSBundle.mainBundle, cacheRoot, toolchainSDKVersion, &error);
    if (!sdk.length) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز SDK %@: %@", toolchainSDKVersion, error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    NSString *linkSDK = sdk;
log([NSString stringWithFormat:@"SDK Zenith المطوّر 16.4 مع أساسيات iOS 26 — أقل iOS: %@ — arm64.", minimum]);
    NSFileManager *sdkFileManager = NSFileManager.defaultManager;
    NSMutableArray *allFrameworks = [NSMutableArray array];
    for (NSString *framework in [detectedFrameworks arrayByAddingObjectsFromArray:manualFrameworks]) {
        if (![allFrameworks containsObject:framework]) [allFrameworks addObject:framework];
        BOOL exists = [sdkFileManager fileExistsAtPath:[[sdk stringByAppendingPathComponent:@"System/Library/Frameworks"] stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) exists = [sdkFileManager fileExistsAtPath:[[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"VendorFrameworks"] stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) {
            // Modern framework absent from enhanced 16.4 stubs: do not fail.
            // Its symbols resolve at runtime via dynamic lookup on newer iOS.
            [allFrameworks removeObject:framework];
            log([NSString stringWithFormat:@"الإطار الحديث %@ سيُحل وقت التشغيل على iOS الأحدث.", framework]);
        }
    }
    if (manualFrameworks.count) log([NSString stringWithFormat:@"الإطارات اليدوية: %@.", [manualFrameworks componentsJoinedByString:@", "]]);
    NSString *headers = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"ClangInclude"];
    NSString *include = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Include"];
    NSString *vendorFrameworks = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"VendorFrameworks"];
    NSString *glassHeader = [buildDir stringByAppendingPathComponent:@"ZenithGlass.h"];
    { NSError *glassError = nil;
      if (!TMCWriteEnhancedSDKHeader(glassHeader, &glassError)) { *errorMessage = glassError.localizedDescription; [fm removeItemAtPath:finalIPA error:nil]; return NO; } }
    NSMutableArray<NSString *> *objects = [NSMutableArray array];
    for (NSUInteger index = 0; index < sources.count; index++) {
        NSString *source = sources[index];
        NSString *ext = source.pathExtension.lowercaseString;
        BOOL cpp = [@[@"mm", @"cpp", @"cc", @"cxx", @"cp", @"c++"] containsObject:ext];
        BOOL objc = [@[@"m", @"mm"] containsObject:ext];
        NSString *object = [buildDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu.o", (unsigned long)index]];
        NSMutableArray *arguments = [@[@"clang", @"-cc1", @"-ferror-limit", @"20", @"-fdiagnostics-parseable-fixits", @"-triple", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum], @"-emit-obj", @"-target-cpu", @"apple-a7", @"-target-feature", @"+neon", @"-target-feature", @"+fp-armv8", @"-target-abi", @"darwinpcs", @"-fgnuc-version=4.2.1", @"-mrelocation-model", @"pic", @"-pic-level", @"2", @"-fblocks", @"-isysroot", sdk, @"-internal-isystem", headers] mutableCopy];
        if (cpp) [arguments addObjectsFromArray:@[@"-stdlib=libc++", @"-std=gnu++17", @"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include/c++/v1"]]];
        [arguments addObjectsFromArray:@[@"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include"], @"-I", include, @"-I", projectPath, @"-I", source.stringByDeletingLastPathComponent, @"-I", [projectPath stringByAppendingPathComponent:@"Sources"], @"-I", [projectPath stringByAppendingPathComponent:@"App"], @"-I", [projectPath stringByAppendingPathComponent:@"include"], @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-mframe-pointer=non-leaf", @"-funwind-tables=1"]];
        if (nativeSwiftToolchain) [arguments addObjectsFromArray:@[@"-I", buildDir]];
        [arguments addObjectsFromArray:@[@"-include", glassHeader]]; if (!cpp) [arguments addObject:@"-std=gnu17"];
        [arguments addObject:[ZSRemotePatch buildSettings][@"optimization"] ?: @"-O2"];
        [arguments addObjectsFromArray:[ZSRemotePatch buildSettings][@"compilerFlags"] ?: @[]];
        if (cpp) [arguments addObjectsFromArray:@[@"-x", objc ? @"objective-c++" : @"c++", @"-fcxx-exceptions"]];
        else if (objc) [arguments addObjectsFromArray:@[@"-x", @"objective-c"]];
        else [arguments addObjectsFromArray:@[@"-x", @"c"]];
        if (objc) [arguments addObjectsFromArray:@[@"-fobjc-arc", [NSString stringWithFormat:@"-fobjc-runtime=ios-%@", minimum], @"-fobjc-exceptions", @"-fexceptions"]];
        if (cpp) [arguments addObject:@"-fexceptions"];
        [arguments addObjectsFromArray:@[@"-o", object, source]];
        log([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent]); if (progress) progress([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent], 0.15 + 0.65 * ((double)index / MAX(1,(double)sources.count)));
        NSString *toolOutput = nil;
        int status = TMCRunCompilerTool(arguments, &toolOutput);
        if (toolOutput.length) log(toolOutput);
        if (status != 0 || ![fm fileExistsAtPath:object]) { *errorMessage = [NSString stringWithFormat:@"فشل تجميع %@. راجع سجل البناء.", source.lastPathComponent]; [fm removeItemAtPath:finalIPA error:nil]; return NO; } if (progress) progress([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent], 0.15 + 0.65 * ((double)(index + 1) / MAX(1,(double)sources.count)));
        [objects addObject:object];
    }
    if (nativeSwiftToolchain) {
        NSString *swiftObject=[buildDir stringByAppendingPathComponent:@"swift-main.o"];
        NSString *swiftRoot=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Toolchains/Swift/usr/lib/swift"];
        NSString *bridgeHeader=[buildDir stringByAppendingPathComponent:@"ZenithSwiftBridge.h"];
        NSString *frontend=IPASwiftFrontendPath();
        NSArray *swiftArguments=@[@"-target",[NSString stringWithFormat:@"arm64-apple-ios%@",minimum],@"-sdk",sdk,@"-resource-dir",swiftRoot,@"-module-cache-path",[buildDir stringByAppendingPathComponent:@"swift-module-cache"],@"-import-objc-header",bridgeHeader,@"-emit-object",nativeSwiftSourcePath,@"-o",swiftObject];
        log(@"تجميع Swift الأصلي arm64 عبر الأداة المضمّنة..."); if (progress) progress(@"تجميع Swift", 0.80);
        NSString *swiftOutput=nil;
        int swiftStatus=IPARunBundledTool(frontend,swiftArguments,&swiftOutput);
        if (swiftOutput.length) log(swiftOutput);
        if (swiftStatus!=0 || ![fm fileExistsAtPath:swiftObject]) { *errorMessage=@"فشل swift-frontend في ترجمة Swift الأصلي. راجع سجل البناء وإصدار iPhoneOS Swift modules."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        [objects addObject:swiftObject];
    }
    NSString *payloadDir = [buildDir stringByAppendingPathComponent:@"Payload"];
    NSString *appDir = [payloadDir stringByAppendingPathComponent:[executableName stringByAppendingPathExtension:@"app"]];
    if (![fm createDirectoryAtPath:appDir withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    if (nativeSwiftToolchain) {
        NSString *runtime=IPASwiftRuntimePath();
        NSString *frameworks=[appDir stringByAppendingPathComponent:@"Frameworks"];
        if (![fm createDirectoryAtPath:frameworks withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage=error.localizedDescription; return NO; }
        NSUInteger copied=0;
        for (NSString *library in [fm contentsOfDirectoryAtPath:runtime error:&error] ?: @[]) {
            if (![library.pathExtension.lowercaseString isEqual:@"dylib"]) continue;
            NSString *full=[runtime stringByAppendingPathComponent:library];
            NSDictionary *attributes=[fm attributesOfItemAtPath:full error:&error];
            if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) { *errorMessage=[NSString stringWithFormat:@"مكتبة Swift %@ رابط رمزي؛ لا يمكن تضمينها في IPA.",library]; return NO; }
            if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
            if (![fm copyItemAtPath:full toPath:[frameworks stringByAppendingPathComponent:library] error:&error]) { *errorMessage=[NSString stringWithFormat:@"تعذر تضمين مكتبة Swift %@: %@",library,error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
            copied++;
        }
        if (!copied) { *errorMessage=@"لم توجد مكتبات Swift الديناميكية القابلة للتضمين."; return NO; }
    }
    NSString *executablePath = [appDir stringByAppendingPathComponent:executableName];
    // LLD uses the output file name as the ad-hoc CodeDirectory identifier.
    // Link under the bundle ID first, then move it to CFBundleExecutable, so
    // the placeholder signature identifier matches CFBundleIdentifier like
    // an Xcode-built app instead of being only the display/executable name.
    NSString *linkedExecutablePath = [buildDir stringByAppendingPathComponent:bundleID];
    [fm removeItemAtPath:linkedExecutablePath error:nil];
    NSMutableArray *linkArguments = [@[@"ld64.lld", @"-arch", @"arm64", @"-adhoc_codesign", @"-headerpad", @"0x4000", @"-platform_version", @"ios", minimum, toolchainSDKVersion, @"-syslibroot", linkSDK, @"-L", [linkSDK stringByAppendingPathComponent:@"usr/lib"], @"-F", [linkSDK stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-lSystem", @"-lobjc", @"-lc++", @"-framework", @"Foundation", @"-framework", @"UIKit",@"-framework",@"CoreGraphics",@"-framework",@"QuartzCore",@"-framework",@"CoreFoundation", @"-F", vendorFrameworks, @"-rpath", @"@executable_path/Frameworks"] mutableCopy];
    // Apple ld emits chained fixups for modern iOS. The embedded LLD 14
    // accepts -fixup_chains but does not implement it (verified in the
    // generated IPA: still LC_DYLD_INFO_ONLY, and such apps are killed at
    // launch after signing while an Apple-ld build opens), so keep the
    // flag for a future linker and convert the legacy opcode streams to
    // chained fixups after linking (IPAConvertLegacyFixupsToChained).
    if (mode == 1) [linkArguments insertObjects:@[@"-dylib", @"-install_name", @"@rpath/ZSPreview.dylib"] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(3, 3)]];
    else [linkArguments insertObjects:@[@"-execute", @"-pie"] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(3, 2)]];
    NSArray<NSString *> *minimumParts = [minimum componentsSeparatedByString:@"."];
    NSInteger minimumMajor = minimumParts.count ? minimumParts[0].integerValue : 0;
    NSInteger minimumMinor = minimumParts.count > 1 ? minimumParts[1].integerValue : 0;
    if (minimumMajor > 13 || (minimumMajor == 13 && minimumMinor >= 4)) [linkArguments addObject:@"-fixup_chains"];
    if (usesJavaScriptCoreHost) [linkArguments addObjectsFromArray:@[@"-framework", @"JavaScriptCore"]];
    if (nativeSwiftToolchain) {
        NSString *runtime=IPASwiftRuntimePath();
        [linkArguments addObjectsFromArray:@[@"-L",runtime,@"-lswiftCore"]];
        for (NSString *library in [fm contentsOfDirectoryAtPath:runtime error:nil] ?: @[]) {
            if (![library hasPrefix:@"libswift"] || ![library.pathExtension.lowercaseString isEqual:@"dylib"]) continue;
            NSString *full=[runtime stringByAppendingPathComponent:library];
            NSDictionary *attributes=[fm attributesOfItemAtPath:full error:nil];
            if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
            NSString *name=[library substringFromIndex:3].stringByDeletingPathExtension;
            if (![name isEqual:@"swiftCore"]) [linkArguments addObject:[@"-l" stringByAppendingString:name]];
        }
    }
    NSSet *defaultFrameworks=[NSSet setWithArray:@[@"Foundation",@"UIKit",@"CoreGraphics",@"QuartzCore",@"CoreFoundation"]];
    NSSet *weakFrameworks=[NSSet setWithArray:@[@"ActivityKit",@"WidgetKit",@"Translation",@"AppIntents",@"TipKit",@"Charts",@"VisionKit",@"MusicKit",@"ShazamKit",@"WeatherKit",@"FoundationModels",@"AlarmKit",@"AccessorySetupKit",@"FinanceKit"]];
    for (NSString *framework in allFrameworks) if (![defaultFrameworks containsObject:framework]) [linkArguments addObjectsFromArray:@[[weakFrameworks containsObject:framework]?@"-weak_framework":@"-framework", framework]];
    for (NSString *library in manualLibraries) [linkArguments addObject:[@"-l" stringByAppendingString:library]];
    [linkArguments addObjectsFromArray:[ZSRemotePatch buildSettings][@"linkerFlags"] ?: @[]];
    [linkArguments addObjectsFromArray:objects];
    [linkArguments addObjectsFromArray:@[@"-o", linkedExecutablePath]];
    log(@"ربط الملف التنفيذي arm64..."); if (progress) progress(@"ربط الملف التنفيذي", 0.85);
    NSString *linkOutput = nil;
    int linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
    if (linkOutput.length) log(linkOutput);
    if ((linkStatus != 0 || ![fm fileExistsAtPath:linkedExecutablePath])  ) {
        // Symbols introduced in iOS 26 (e.g. UIGlassEffect) are absent from
        // the enhanced 16.4 stubs; resolve only those at runtime from the
        // already-loaded system frameworks (dynamic lookup).
        log(@"إعادة الربط مع حل رموز iOS 26 الجديدة وقت التشغيل...");
        [linkArguments insertObjects:@[@"-undefined", @"dynamic_lookup"] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
        linkOutput = nil;
        linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
        if (linkOutput.length) log(linkOutput);
    }
    if (linkStatus != 0 || ![fm fileExistsAtPath:linkedExecutablePath]) { *errorMessage = @"فشل ربط الملف التنفيذي. تأكد من وجود main ومن الإطارات والمكتبات. راجع سجل البناء."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    [fm removeItemAtPath:executablePath error:nil];
    if (![fm moveItemAtPath:linkedExecutablePath toPath:executablePath error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر وضع الملف التنفيذي داخل الحزمة: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    NSString *executableError = nil;
    if (minimumMajor >= 14) {
        if (!IPAConvertLegacyFixupsToChained(executablePath, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        log(@"تم تحويل إصلاحات dyld إلى chained fixups مثل بناء Apple.");
    }
    log(@"ختم SDK التطبيق 16.4 صريح مثل النسخة الشغالة، وGlass بالبحث الديناميكي وقت التشغيل.");
    if (!IPAReserveCodeSignatureSpace(executablePath, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    log(@"تم حجز مساحة توقيع كاملة داخل الملف التنفيذي حتى يكتب الموقّع الاستحقاقات والتوقيع الحقيقي.");
    if (mode == 1) {
        NSString *previewOutput = [outputDir stringByAppendingPathComponent:@"ZSPreview.dylib"];
        [fm removeItemAtPath:previewOutput error:nil];
        if (![fm copyItemAtPath:executablePath toPath:previewOutput error:&error]) { *errorMessage = error.localizedDescription; return NO; }
        [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:previewOutput error:nil];
        log(@"اكتمل بناء مكتبة المعاينة.");
        *outputIPA = previewOutput;
        return YES;
    }
    if (!IPAValidateGeneratedExecutable(executablePath, sdkVersion, minimum, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:executablePath error:nil];
    NSString *resourcesDir = [projectPath stringByAppendingPathComponent:@"Resources"];
    if (!IPACopyTree(resourcesDir, appDir, NO, executableName, errorMessage) || !IPACopyTree(projectPath, appDir, YES, executableName, errorMessage)) { [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (usesJavaScriptCoreHost && ![projectType isEqual:@"javascript"]) {
        NSString *generatedEntry = [buildDir stringByAppendingPathComponent:@"main.js"];
        NSString *appEntry = [appDir stringByAppendingPathComponent:@"main.js"];
        if ([fm fileExistsAtPath:appEntry]) { *errorMessage = @"يوجد main.js في موارد مشروع Swift/Dart؛ احذفه لتجنب استبدال نقطة الدخول."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        if (![fm copyItemAtPath:generatedEntry toPath:appEntry error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر نسخ نقطة دخول JavaScript: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    }
    BOOL hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]];
    if (!hasIcon) {
        NSString *icon = [projectPath stringByAppendingPathComponent:@"AppIcon.png"];
        if ([fm fileExistsAtPath:icon]) { [fm copyItemAtPath:icon toPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"] error:nil]; hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]]; }
    }
    NSMutableDictionary *plist = [@{@"CFBundleExecutable": executableName, @"CFBundleIdentifier": bundleID, @"CFBundleName": displayName, @"CFBundleDisplayName": displayName, @"CFBundleShortVersionString": version, @"CFBundleVersion": buildNumber, @"CFBundlePackageType": @"APPL", @"CFBundleSignature": @"????", @"LSRequiresIPhoneOS": @YES, @"CFBundleInfoDictionaryVersion": @"6.0", @"MinimumOSVersion": minimum, @"UIDeviceFamily": @[@1, @2], @"UIRequiredDeviceCapabilities": @[@"arm64"], @"UISupportedInterfaceOrientations": @[@"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"], @"CFBundleDevelopmentRegion": @"ar", @"CFBundleLocalizations": @[@"ar", @"en"], @"CFBundleSupportedPlatforms": @[@"iPhoneOS"], @"DTPlatformName": @"iphoneos", @"DTPlatformVersion": sdkVersion, @"DTSDKName": [@"iphoneos" stringByAppendingString:sdkVersion], @"UIApplicationSupportsIndirectInputEvents": @YES} mutableCopy];
    if (!sceneDelegateClass.length) { *errorMessage = @"تعذر تحديد SceneDelegate منفّذ داخل التطبيق."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    NSMutableDictionary *sceneConfiguration = [@{@"UISceneConfigurationName": @"Default Configuration", @"UISceneClassName": @"UIWindowScene", @"UISceneDelegateClassName": sceneDelegateClass} mutableCopy];
    plist[@"UIApplicationSceneManifest"] = @{@"UIApplicationSupportsMultipleScenes": @NO, @"UISceneConfigurations": @{@"UIWindowSceneSessionRoleApplication": @[sceneConfiguration]}};
    plist[@"UILaunchScreen"] = @{};
    if (hasIcon) plist[@"CFBundleIcons"] = @{@"CFBundlePrimaryIcon": @{@"CFBundleIconFiles": @[@"AppIcon"], @"UIPrerenderedIcon": @NO}};
    [plist addEntriesFromDictionary:IPADefaultUsageDescriptions()];
    id customPlist = config[@"infoPlist"];
    if ([customPlist isKindOfClass:NSDictionary.class]) {
        for (id key in (NSDictionary *)customPlist) {
            id value = ((NSDictionary *)customPlist)[key];
            if ([key isKindOfClass:NSString.class] && IPAIsPlistValue(value)) plist[key] = value;
            else log([NSString stringWithFormat:@"تجاهل مفتاح infoPlist غير صالح: %@", key]);
        }
    }
    [plist addEntriesFromDictionary:[ZSRemotePatch generatedPlistOverrides]];
    plist[@"CFBundleExecutable"] = executableName;
    plist[@"CFBundleIdentifier"] = bundleID;
    plist[@"CFBundlePackageType"] = @"APPL";
    plist[@"MinimumOSVersion"] = minimum;
    plist[@"DTPlatformName"] = @"iphoneos";
    plist[@"DTPlatformVersion"] = sdkVersion;
    plist[@"DTSDKName"] = [@"iphoneos" stringByAppendingString:sdkVersion];
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!plistData || ![plistData writeToFile:[appDir stringByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة Info.plist: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (![@"APPL????" writeToFile:[appDir stringByAppendingPathComponent:@"PkgInfo"] atomically:YES encoding:NSASCIIStringEncoding error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة PkgInfo: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (keyboardEnabled) {
        NSString *keyboardError = nil;
        if (!IPABuildKeyboardExtension(projectPath, buildDir, appDir, sdk, headers, include, vendorFrameworks, glassHeader, minimum, sdkVersion, version, buildNumber, bundleID, displayName, config, log, progress, &keyboardError)) { *errorMessage = keyboardError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    }
    NSString *codeResourcesError = nil;
    if (!IPAWriteCodeResources(appDir, executableName, &codeResourcesError)) { *errorMessage = codeResourcesError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (mode == 2) {
        if (progress) progress(@"توقيع التطبيق", 0.93);
        log(@"توقيع التطبيق داخل الستوديو بالشهادة المستوردة...");
        NSError *signError = nil;
        if (![ZSSigner signAppBundleAtPath:appDir error:&signError]) {
            *errorMessage = signError.localizedDescription ?: @"تعذر توقيع التطبيق بالشهادة المستوردة.";
            [fm removeItemAtPath:finalIPA error:nil];
            return NO;
        }
        log(@"اكتمل التوقيع داخل الستوديو.");
    }
    if (progress) progress(@"تغليف IPA", 0.95); log(@"تغليف Payload داخل IPA بدون روابط رمزية...");
    NSString *zipError = nil;
    NSString *temporaryIPA = [buildDir stringByAppendingPathComponent:ipaName];
    if (!IPAWriteZip(payloadDir, temporaryIPA, &zipError)) { *errorMessage = [NSString stringWithFormat:@"فشل تغليف IPA: %@", zipError ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (![fm moveItemAtPath:temporaryIPA toPath:finalIPA error:&error]) { *errorMessage = error.localizedDescription; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    unsigned long long size = [fm attributesOfItemAtPath:finalIPA error:nil][NSFileSize] ? [[fm attributesOfItemAtPath:finalIPA error:nil][NSFileSize] unsignedLongLongValue] : 0;
    log([NSString stringWithFormat:@"اكتمل بناء IPA بنجاح: %@ (%llu بايت)", ipaName, size]);
    *outputIPA = finalIPA; return YES;
}
static BOOL IPABuildProject(NSString *projectPath, IPALogBlock log, IPAProgressBlock progress, NSString **outputIPA, NSString **errorMessage) {
    return IPABuildProjectMode(projectPath, log, progress, outputIPA, errorMessage, 0);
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
@interface IPAImageViewController : UIViewController <UIScrollViewDelegate>
@property (nonatomic, copy) NSString *filePath;
@end
@implementation IPAImageViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.filePath.lastPathComponent;
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIImage *image = [UIImage imageWithContentsOfFile:self.filePath];
    UIScrollView *scroll = [UIScrollView new];
    scroll.delegate = self;
    scroll.minimumZoomScale = 1.0;
    scroll.maximumZoomScale = 6.0;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.tag = 1;
    imageView.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:imageView];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [imageView.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [imageView.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [imageView.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [imageView.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [imageView.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [imageView.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor]]];
    if (!image) IPAShowAlert(self, @"صورة غير صالحة", @"تعذر قراءة هذه الصورة.");
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return [scrollView viewWithTag:1]; }
@end
@interface IPAFileListViewController : UITableViewController <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
{ NSArray<NSString *> *_files; BOOL _selectionMode; NSMutableSet<NSString *> *_selectedNames; UIBarButtonItem *_addButton; }
@property (nonatomic, copy) NSString *projectPath;
@property(nonatomic, copy) NSString *currentFolder;
@end
@implementation IPAFileListViewController

- (NSString *)currentDirectoryPath{return self.currentFolder.length?[self.projectPath stringByAppendingPathComponent:self.currentFolder]:self.projectPath;}
- (NSString *)pathForEntry:(NSString *)name{return [[self currentDirectoryPath] stringByAppendingPathComponent:name];}
- (BOOL)validEntryName:(NSString *)name{return name.length&&![name containsString:@"/"]&&![name isEqualToString:@"."]&&![name isEqualToString:@".."]&&[name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\:*?<>|"]].location==NSNotFound&&![name containsString:[NSString stringWithFormat:@"%c",34]];}
- (void)createEntryFolder:(BOOL)folder{UIAlertController *alert=[UIAlertController alertControllerWithTitle:folder?@"إنشاء مجلد":@"إنشاء ملف" message:@"اكتب الاسم داخل المجلد الحالي." preferredStyle:UIAlertControllerStyleAlert];[alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=folder?@"Sources":@"ViewController.m";field.autocapitalizationType=UITextAutocapitalizationTypeNone;}];__weak typeof(self) weakSelf=self;[alert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){NSString *name=[alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(![weakSelf validEntryName:name]){IPAShowAlert(weakSelf,@"اسم غير صالح",@"استخدم اسماً واحداً بلا / أو رموز ممنوعة.");return;}NSString *path=[weakSelf pathForEntry:name];if([NSFileManager.defaultManager fileExistsAtPath:path]){IPAShowAlert(weakSelf,@"موجود مسبقاً",@"يوجد ملف أو مجلد بهذا الاسم.");return;}NSError *error=nil;BOOL ok=folder?[NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:&error]:[@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];if(!ok)IPAShowAlert(weakSelf,@"تعذر الإنشاء",error.localizedDescription?:@"");[weakSelf reload];}]];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:alert animated:YES completion:nil];}
- (void)createFile{ [self createEntryFolder:NO]; }
- (void)createFolder{ [self createEntryFolder:YES]; }
- (void)importFile{UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeItem,UTTypeImage] asCopy:YES];picker.delegate=self;picker.allowsMultipleSelection=YES;[self presentViewController:picker animated:YES completion:nil];}
- (BOOL)isImageFileName:(NSString *)name{return [@[@"png",@"jpg",@"jpeg",@"gif",@"webp",@"heic",@"heif",@"bmp",@"tiff",@"tif"] containsObject:name.pathExtension.lowercaseString];}
- (void)importImage{PHPickerConfiguration *configuration=[PHPickerConfiguration new];configuration.filter=[PHPickerFilter imagesFilter];configuration.selectionLimit=0;PHPickerViewController *picker=[[PHPickerViewController alloc]initWithConfiguration:configuration];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results{
    [picker dismissViewControllerAnimated:YES completion:nil];
    if(!results.count)return;
    dispatch_group_t group=dispatch_group_create();
    NSMutableArray<NSString *> *messages=[NSMutableArray array];
    for(PHPickerResult *result in results){
        NSString *type=result.itemProvider.registeredTypeIdentifiers.firstObject;
        if(!type)continue;
        dispatch_group_enter(group);
        [result.itemProvider loadDataRepresentationForTypeIdentifier:type completionHandler:^(NSData *data,NSError *error){
            dispatch_async(dispatch_get_main_queue(),^{
                NSString *extension=[UTType typeWithIdentifier:type].preferredFilenameExtension?:@"png";
                NSString *base=@"Image";NSString *name=[base stringByAppendingPathExtension:extension];NSUInteger suffix=2;
                while([NSFileManager.defaultManager fileExistsAtPath:[self pathForEntry:name]])name=[[NSString stringWithFormat:@"%@-%lu",base,(unsigned long)suffix++] stringByAppendingPathExtension:extension];
                NSError *writeError=nil;
                if(!data||![data writeToFile:[self pathForEntry:name] options:NSDataWritingAtomic error:&writeError])
                    [messages addObject:[NSString stringWithFormat:@"تعذر استيراد الصورة: %@",writeError.localizedDescription?:error.localizedDescription?:@"خطأ غير معروف"]];
                dispatch_group_leave(group);
            });
        }];
    }
    dispatch_group_notify(group,dispatch_get_main_queue(),^{[self reload];if(messages.count)IPAShowAlert(self,@"الاستيراد",[messages componentsJoinedByString:@"\n"]);});
}
- (BOOL)isArchiveFileName:(NSString *)name {
    NSString *lower = name.lowercaseString;
    for (NSString *suffix in @[@".zip", @".7z", @".rar", @".tar", @".tgz", @".tbz", @".tbz2", @".txz", @".cpio", @".deb", @".ipa", @".jar", @".war", @".ear", @".apk", @".xar", @".cab", @".lha", @".lzh", @".gz", @".bz2", @".xz", @".lzma", @".z"])
        if ([lower hasSuffix:suffix]) return YES;
    return NO;
}
- (void)removeImportedArchiveCopy:(NSURL *)url {
    // The picker was opened with asCopy:YES, so this deletes only the
    // temporary copy handed to the app, never the user's original file.
    NSString *path = url.path.stringByStandardizingPath;
    NSString *temporary = NSTemporaryDirectory().stringByStandardizingPath;
    if ([path hasPrefix:[temporary stringByAppendingString:@"/"]] || [path containsString:@"/Documents/Inbox/"])
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
}
- (void)copyImportedFile:(NSURL *)url messages:(NSMutableArray<NSString *> *)messages {
    NSString *name = url.lastPathComponent;
    NSString *dest = [self pathForEntry:name];
    if ([NSFileManager.defaultManager fileExistsAtPath:dest] &&
        !(!self.currentFolder.length && [name isEqual:@"IPAProject.json"] &&
          [NSFileManager.defaultManager removeItemAtPath:dest error:nil])) {
        [messages addObject:[NSString stringWithFormat:@"%@ موجود في المجلد الحالي.", name]];
        return;
    }
    NSError *error = nil;
    if (![NSFileManager.defaultManager copyItemAtURL:url toURL:[NSURL fileURLWithPath:dest] error:&error])
        [messages addObject:[NSString stringWithFormat:@"تعذر استيراد %@: %@", name, error.localizedDescription ?: @"خطأ غير معروف"]];
}
- (void)collectExtractedConflictsFrom:(NSString *)source into:(NSString *)destination relative:(NSString *)relative conflicts:(NSMutableArray<NSString *> *)conflicts {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:source error:nil] ?: @[]) {
        NSString *childRelative = relative.length ? [relative stringByAppendingPathComponent:name] : name;
        NSString *childSource = [source stringByAppendingPathComponent:name];
        NSString *childDestination = [destination stringByAppendingPathComponent:name];
        NSDictionary *sourceAttributes = [fm attributesOfItemAtPath:childSource error:nil];
        BOOL sourceIsDirectory = [sourceAttributes[NSFileType] isEqualToString:NSFileTypeDirectory];
        if (![self validEntryName:name] || [sourceAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
            (!relative.length && !self.currentFolder.length && [@[@".ipa-build", @"Output"] containsObject:name])) {
            [conflicts addObject:childRelative];
            continue;
        }
        BOOL destinationIsDirectory = NO;
        if ([fm fileExistsAtPath:childDestination isDirectory:&destinationIsDirectory]) {
            if (sourceIsDirectory && destinationIsDirectory)
                [self collectExtractedConflictsFrom:childSource into:childDestination relative:childRelative conflicts:conflicts];
            else if (!relative.length && !self.currentFolder.length && [name isEqual:@"IPAProject.json"] && !sourceIsDirectory && !destinationIsDirectory) {
                // An imported project archive replaces the settings file.
            } else
                [conflicts addObject:childRelative];
        }
    }
}
- (BOOL)mergeExtractedFrom:(NSString *)source into:(NSString *)destination error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *names = [fm contentsOfDirectoryAtPath:source error:error];
    if (!names) return NO;
    for (NSString *name in names) {
        NSString *childSource = [source stringByAppendingPathComponent:name];
        NSString *childDestination = [destination stringByAppendingPathComponent:name];
        BOOL sourceIsDirectory = NO, destinationIsDirectory = NO;
        [fm fileExistsAtPath:childSource isDirectory:&sourceIsDirectory];
        BOOL destinationExists = [fm fileExistsAtPath:childDestination isDirectory:&destinationIsDirectory];
        if (sourceIsDirectory && destinationExists && destinationIsDirectory) {
            if (![self mergeExtractedFrom:childSource into:childDestination error:error]) return NO;
        } else if (destinationExists && [name isEqual:@"IPAProject.json"] && !sourceIsDirectory && !destinationIsDirectory &&
                   ![fm removeItemAtPath:childDestination error:error]) {
            return NO;
        } else if (![fm moveItemAtPath:childSource toPath:childDestination error:error]) {
            return NO;
        }
    }
    return YES;
}
- (void)extractImportedArchive:(NSURL *)url password:(NSString *)password attempts:(NSUInteger)attempts messages:(NSMutableArray<NSString *> *)messages completion:(void (^)(void))completion {
    NSString *destination = [self currentDirectoryPath];
    NSString *staging = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"IPAImport-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    BOOL isDeb = [url.lastPathComponent.lowercaseString hasSuffix:@".deb"];
    __weak typeof(self) weakSelf = self;
    __strong typeof(self) retainedSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __strong typeof(weakSelf) strongSelf = retainedSelf;
        NSError *error = nil;
        BOOL ok = isDeb ? TMCExtractDebPackage(url, [NSURL fileURLWithPath:staging], nil, nil, &error)
                        : TMCExtractArchive(url, [NSURL fileURLWithPath:staging], password, nil, nil, &error);
        NSString *failure = nil;
        if (ok && ![NSFileManager.defaultManager contentsOfDirectoryAtPath:staging error:nil].count) {
            ok = NO;
            failure = @"الملف المضغوط فارغ.";
        }
        if (ok) {
            NSMutableArray<NSString *> *conflicts = [NSMutableArray array];
            [strongSelf collectExtractedConflictsFrom:staging into:destination relative:@"" conflicts:conflicts];
            if (conflicts.count) {
                ok = NO;
                NSArray<NSString *> *shown = [conflicts subarrayWithRange:NSMakeRange(0, MIN(conflicts.count, (NSUInteger)5))];
                failure = [NSString stringWithFormat:@"لم يُفك ضغط %@ لأن هذه العناصر موجودة أو غير صالحة: %@", url.lastPathComponent, [shown componentsJoinedByString:@"، "]];
            } else if (![strongSelf mergeExtractedFrom:staging into:destination error:&error]) {
                ok = NO;
            }
        }
        [NSFileManager.defaultManager removeItemAtPath:staging error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!strongSelf) return;
            if (ok) {
                // Keep only the extracted contents; the archive copy is deleted.
                [strongSelf removeImportedArchiveCopy:url];
                [strongSelf reload];
                completion();
                return;
            }
            if (error.code == TMCArchivePassword && attempts < 3) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"كلمة مرور الملف المضغوط" message:url.lastPathComponent preferredStyle:UIAlertControllerStyleAlert];
                [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.secureTextEntry = YES; field.placeholder = @"كلمة المرور"; }];
                [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) { completion(); }]];
                [alert addAction:[UIAlertAction actionWithTitle:@"فك الضغط" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                    [strongSelf extractImportedArchive:url password:alert.textFields.firstObject.text attempts:attempts + 1 messages:messages completion:completion];
                }]];
                [strongSelf presentViewController:alert animated:YES completion:nil];
                return;
            }
            [messages addObject:failure ?: [NSString stringWithFormat:@"تعذر فك ضغط %@: %@", url.lastPathComponent, error.localizedDescription ?: @"خطأ غير معروف"]];
            completion();
        });
    });
}
- (void)processImportedURLs:(NSArray<NSURL *> *)urls index:(NSUInteger)index messages:(NSMutableArray<NSString *> *)messages {
    if (index >= urls.count) {
        [self reload];
        if (messages.count) IPAShowAlert(self, @"الاستيراد", [messages componentsJoinedByString:@"\n"]);
        return;
    }
    NSURL *url = urls[index];
    __weak typeof(self) weakSelf = self;
    void (^next)(void) = ^{ [weakSelf processImportedURLs:urls index:index + 1 messages:messages]; };
    if (![self validEntryName:url.lastPathComponent]) {
        [messages addObject:[NSString stringWithFormat:@"اسم غير صالح: %@", url.lastPathComponent ?: @""]];
        next();
        return;
    }
    if (![self isArchiveFileName:url.lastPathComponent]) {
        [self copyImportedFile:url messages:messages];
        next();
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"هل تريد فك ضغط الملف؟" message:url.lastPathComponent preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"نعم" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [weakSelf extractImportedArchive:url password:nil attempts:0 messages:messages completion:next];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"لا" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        [weakSelf copyImportedFile:url messages:messages];
        next();
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self processImportedURLs:urls index:0 messages:[NSMutableArray array]];
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"ملفات المشروع";
    UIMenu *menu=[UIMenu menuWithTitle:@"" children:@[[UIAction actionWithTitle:@"إنشاء ملف" image:[UIImage systemImageNamed:@"doc.badge.plus"] identifier:nil handler:^(__kindof UIAction *action){[self createFile];}],[UIAction actionWithTitle:@"إنشاء مجلد" image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(__kindof UIAction *action){[self createFolder];}],[UIAction actionWithTitle:@"استيراد" image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil handler:^(__kindof UIAction *action){[self importFile];}],[UIAction actionWithTitle:@"استيراد صورة" image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(__kindof UIAction *action){[self importImage];}]]];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAdd menu:menu];self.navigationItem.rightBarButtonItem.accessibilityLabel=@"إنشاء ملف أو مجلد أو استيراد";if(self.currentFolder.length)self.title=self.currentFolder.lastPathComponent;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    _selectedNames = [NSMutableSet set];
    _addButton = self.navigationItem.rightBarButtonItem;
    [self updateSelectionActions];
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self updateSelectionActions]; [self reload]; }
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (_selectionMode) [self.navigationController setToolbarHidden:YES animated:animated];
}
- (void)updateSelectionActions {
    UIBarButtonItem *select = [[UIBarButtonItem alloc] initWithTitle:_selectionMode ? @"إلغاء" : @"تحديد متعدد"
                                                               style:UIBarButtonItemStylePlain
                                                              target:self action:@selector(toggleSelectionMode)];
    if (_selectionMode) {
        self.navigationItem.rightBarButtonItems = @[select];
        UIBarButtonItem *all = [[UIBarButtonItem alloc] initWithTitle:@"تحديد الكل" style:UIBarButtonItemStylePlain
                                                               target:self action:@selector(selectAllEntries)];
        all.enabled = _files.count > 0;
        UIBarButtonItem *deleteAll = [[UIBarButtonItem alloc] initWithTitle:@"حذف الكل" style:UIBarButtonItemStylePlain
                                                                     target:self action:@selector(confirmDeleteAllEntries)];
        deleteAll.enabled = _files.count > 0;
        deleteAll.tintColor = UIColor.secondaryLabelColor;
        UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        UIBarButtonItem *remove = [[UIBarButtonItem alloc]
            initWithTitle:[NSString stringWithFormat:@"حذف (%lu)", (unsigned long)_selectedNames.count]
                    style:UIBarButtonItemStylePlain target:self action:@selector(confirmDeleteSelectedEntries)];
        remove.enabled = _selectedNames.count > 0;
        remove.tintColor = UIColor.secondaryLabelColor;
        self.toolbarItems = @[all, space, deleteAll, space, remove];
    } else {
        self.navigationItem.rightBarButtonItems = _addButton ? @[select, _addButton] : @[select];
        self.toolbarItems = @[];
    }
    [self.navigationController setToolbarHidden:!_selectionMode animated:YES];
}
- (void)toggleSelectionMode {
    _selectionMode = !_selectionMode;
    [_selectedNames removeAllObjects];
    [self updateSelectionActions];
    [self.tableView reloadData];
}
- (void)selectAllEntries {
    [_selectedNames addObjectsFromArray:_files ?: @[]];
    [self updateSelectionActions];
    [self.tableView reloadData];
}
- (void)deleteEntriesNamed:(NSArray<NSString *> *)names {
    NSMutableArray<NSString *> *failed = [NSMutableArray array];
    for (NSString *name in names) {
        NSError *error = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:[self pathForEntry:name] error:&error])
            [failed addObject:name];
    }
    _selectionMode = NO;
    [_selectedNames removeAllObjects];
    [self updateSelectionActions];
    [self reload];
    if (failed.count)
        IPAShowAlert(self, @"تعذر حذف بعض العناصر", [failed componentsJoinedByString:@"\n"]);
}
- (void)confirmDeleteSelectedEntries {
    if (!_selectionMode || !_selectedNames.count) return;
    NSArray<NSString *> *names = _selectedNames.allObjects;
    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:@"حذف العناصر المحددة؟"
                         message:[NSString stringWithFormat:@"سيُحذف %lu عنصراً نهائياً.", (unsigned long)names.count]
                  preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirmation addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive
                                                    handler:^(__unused UIAlertAction *action) {
        [weakSelf deleteEntriesNamed:names];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}
- (void)confirmDeleteAllEntries {
    if (!_files.count) return;
    NSArray<NSString *> *names = _files;
    UIAlertController *confirmation = [UIAlertController
        alertControllerWithTitle:@"حذف كل العناصر؟"
                         message:[NSString stringWithFormat:@"سيُحذف كل ما في هذا المجلد (%lu عنصراً) نهائياً.", (unsigned long)names.count]
                  preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirmation addAction:[UIAlertAction actionWithTitle:@"حذف الكل" style:UIAlertActionStyleDestructive
                                                    handler:^(__unused UIAlertAction *action) {
        [weakSelf deleteEntriesNamed:names];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}
- (void)reload {NSFileManager *fm=NSFileManager.defaultManager;NSArray<NSString *> *names=[fm contentsOfDirectoryAtPath:[self currentDirectoryPath] error:nil]?:@[];NSMutableArray *folders=[NSMutableArray array];NSMutableArray *files=[NSMutableArray array];for(NSString *name in names){if([name hasPrefix:@".ipa-build"]||[name hasPrefix:@"Output"])continue;BOOL isDir=NO;[fm fileExistsAtPath:[self pathForEntry:name] isDirectory:&isDir];[(isDir?folders:files) addObject:name];}[folders sortUsingSelector:@selector(localizedStandardCompare:)];[files sortUsingSelector:@selector(localizedStandardCompare:)];_files=[folders arrayByAddingObjectsFromArray:files];[_selectedNames intersectSet:[NSSet setWithArray:_files]];if(_selectionMode)[self updateSelectionActions];[self.tableView reloadData];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _files.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"file"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"file"];
    cell.textLabel.text = _files[indexPath.row]; cell.textLabel.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    cell.accessoryType = _selectionMode
        ? ([_selectedNames containsObject:_files[indexPath.row]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone)
        : UITableViewCellAccessoryDisclosureIndicator;
    cell.imageView.image = [self isImageFileName:_files[indexPath.row]] ? [UIImage imageWithContentsOfFile:[self pathForEntry:_files[indexPath.row]]] : nil;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_selectionMode) {
        NSString *selected = _files[indexPath.row];
        if ([_selectedNames containsObject:selected]) [_selectedNames removeObject:selected];
        else [_selectedNames addObject:selected];
        [self updateSelectionActions];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    NSString *name=_files[indexPath.row];NSString *path=[self pathForEntry:name];BOOL isDir=NO;[NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir];if(isDir){IPAFileListViewController *next=[IPAFileListViewController new];next.projectPath=self.projectPath;next.currentFolder=self.currentFolder.length?[self.currentFolder stringByAppendingPathComponent:name]:name;[self.navigationController pushViewController:next animated:YES];return;}
    if ([self isImageFileName:name]) { IPAImageViewController *viewer=[IPAImageViewController new]; viewer.filePath=path; [self.navigationController pushViewController:viewer animated:YES]; return; }
    if (![NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]) { IPAShowAlert(self, @"ملف ثنائي", @"هذا الملف لا يمكن تحريره كنص."); return; }
    IPAProEditorViewController *editor = [[IPAProEditorViewController alloc] initWithFilePath:path projectPath:self.projectPath];
    [self.navigationController pushViewController:editor animated:YES];
}
- (void)confirmDeleteFileAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row >= _files.count) return;
    NSString *relative = _files[indexPath.row];
    NSString *path = [self pathForEntry:relative];
    UIAlertController *confirmation = [UIAlertController alertControllerWithTitle:@"حذف الملف؟" message:[NSString stringWithFormat:@"سيُحذف الملف «%@» نهائياً.", relative] preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [confirmation addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSError *error = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:path error:&error]) {
            IPAShowAlert(self, @"تعذر حذف الملف", error.localizedDescription ?: @"حدث خطأ أثناء حذف الملف.");
            return;
        }
        [self reload];
    }]];
    [self presentViewController:confirmation animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_selectionMode) return nil;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"حذف" handler:^(__unused UIContextualAction *action, __unused UIView *view, void (^completion)(BOOL)) {
        completion(YES);
        [self confirmDeleteFileAtIndexPath:indexPath];
    }];
    remove.backgroundColor = UIColor.secondaryLabelColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point {
    if (_selectionMode || indexPath.row >= _files.count) return nil;
    NSString *relative = _files[indexPath.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *open = [UIAction actionWithTitle:@"فتح" image:[UIImage systemImageNamed:@"doc.text"] identifier:nil handler:^(__unused UIAction *action) {
            [self tableView:tableView didSelectRowAtIndexPath:indexPath];
        }];
        UIAction *share = [UIAction actionWithTitle:@"مشاركة" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__unused UIAction *action) {
            NSURL *url = [NSURL fileURLWithPath:[self pathForEntry:relative]];
            UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
            activity.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
            [self presentViewController:activity animated:YES completion:nil];
        }];
        UIAction *rename = [UIAction actionWithTitle:@"إعادة تسمية" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__unused UIAction *action) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"إعادة تسمية الملف" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = relative.lastPathComponent; field.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; }];
            [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *confirm) {
                NSString *name = IPATrim(alert.textFields.firstObject.text ?: @"");
                NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"].invertedSet;
                if (!name.length || [name isEqual:@"."] || [name isEqual:@".."] || [name rangeOfCharacterFromSet:invalid].location != NSNotFound) {
                    IPAShowAlert(self, @"اسم غير صالح", @"استخدم اسماً واحداً للملف من دون مسارات أو محارف خاصة.");
                    return;
                }
                NSString *destination = [self pathForEntry:name];
                NSString *source = [self pathForEntry:relative];
                if ([NSFileManager.defaultManager fileExistsAtPath:destination]) { IPAShowAlert(self, @"الملف موجود", @"اختر اسماً غير مستخدم."); return; }
                NSError *error = nil;
                if (![NSFileManager.defaultManager moveItemAtPath:source toPath:destination error:&error]) IPAShowAlert(self, @"تعذرت إعادة التسمية", error.localizedDescription ?: @"حدث خطأ أثناء إعادة التسمية.");
                else [self reload];
            }]];
            [self presentViewController:alert animated:YES completion:nil];
        }];
        UIAction *remove = [UIAction actionWithTitle:@"حذف الملف" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__unused UIAction *action) {
            [self confirmDeleteFileAtIndexPath:indexPath];
        }];
        return [UIMenu menuWithTitle:relative children:@[open, share, rename, remove]];
    }];
}
- (void)addFile {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"ملف جديد" message:@"المصادر: .m/.mm/.c/.cpp/.swift/.dart/.js/.mjs؛ والموارد: .json/.html/.css/.txt والصور داخل Resources/." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"اسم الملف"; field.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *name = IPATrim(alert.textFields.firstObject.text ?: @"");
        if (!name.length || [name containsString:@".."]) { IPAShowAlert(strongSelf, @"اسم غير صحيح", @"أدخل اسم ملف صحيحاً."); return; }
        NSString *path = [strongSelf.projectPath stringByAppendingPathComponent:name];
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) { IPAShowAlert(strongSelf, @"الملف موجود", @"يوجد ملف بهذا الاسم."); return; }
        [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; [strongSelf reload];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

@interface IPARepositoryPickerViewController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *repositories;
@property (nonatomic, copy) void (^selectionHandler)(NSDictionary *repository);
@property (nonatomic, copy) NSString *query;
- (instancetype)initWithRepositories:(NSArray<NSDictionary *> *)repositories selectionHandler:(void (^)(NSDictionary *))selectionHandler;
@end
@implementation IPARepositoryPickerViewController
- (instancetype)initWithRepositories:(NSArray<NSDictionary *> *)repositories selectionHandler:(void (^)(NSDictionary *))selectionHandler {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _repositories = [repositories copy] ?: @[];
        _selectionHandler = [selectionHandler copy];
        _query = @"";
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"اختيار مستودع GitHub";
    self.view.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"إغلاق" style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"ابحث عن مستودع";
    search.searchBar.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    if (!_repositories.count) {
        UILabel *empty = [UILabel new];
        empty.text = @"لا توجد مستودعات متاحة لهذا الحساب.";
        empty.textColor = UIColor.secondaryLabelColor;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        self.tableView.backgroundView = empty;
    }
}
- (void)close { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
- (NSArray<NSDictionary *> *)visibleRepositories {
    if (!_query.length) return _repositories;
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *repo, NSDictionary *bindings) {
        NSString *name = [repo[@"full_name"] isKindOfClass:NSString.class] ? repo[@"full_name"] : @"";
        return [name rangeOfString:self.query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location != NSNotFound;
    }];
    return [_repositories filteredArrayUsingPredicate:predicate];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.query = searchController.searchBar.text ?: @"";
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self visibleRepositories].count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"repository"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"repository"];
    NSDictionary *repo = [self visibleRepositories][indexPath.row];
    cell.textLabel.text = [repo[@"full_name"] isKindOfClass:NSString.class] ? repo[@"full_name"] : @"مستودع GitHub";
    cell.textLabel.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    cell.detailTextLabel.text = [repo[@"private"] boolValue] ? @"خاص" : @"عام";
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *repo = [self visibleRepositories][indexPath.row];
    void (^selectionHandler)(NSDictionary *) = self.selectionHandler;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{
        if (selectionHandler) selectionHandler(repo);
    }];
}
@end

@interface IPAProjectViewController : UIViewController <ASWebAuthenticationPresentationContextProviding,UIDocumentPickerDelegate,PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *projectPath;
@property (nonatomic, copy) NSString *pendingGitHubAction;
@property(nonatomic) BOOL gitHubOnly;
- (void)chooseGitHubRepository;
- (void)uploadGitHub;
- (void)downloadGitHub;
@end
@implementation IPAProjectViewController {
    UITextField *_nameField; UITextField *_bundleField; UITextField *_versionField; UITextField *_buildField;
    UITextField *_minimumField; UITextField *_frameworksField; UITextField *_librariesField;
    UITextView *_logView; ZSBuildProgressView *_buildProgress; UIButton *_buildButton; UIButton *_shareButton; UIButton *_previewButton; UIButton *_signButton; NSString *_lastIPA; UITextField *_ownerField; UITextField *_repoField; UITextField *_branchField; UITextField *_tokenField; UILabel *_githubStatus; UIImageView *_iconPreview; TFGitHubRepositories *_githubClient; NSString *_backgroundToken; BOOL _githubAuthRecovery; NSString *_githubResumeAction; NSString *_githubResumeOwner; NSString *_githubResumeRepo; NSString *_githubResumeBranch; NSMutableString *_logBuffer; BOOL _logFlushScheduled; NSString *_githubDeviceCode; NSString *_githubUserCode; BOOL _githubPolling; NSUInteger _githubPollGeneration; BOOL _githubPollInFlight; ASWebAuthenticationSession *_githubAuthSession; id _githubActiveObserver;
}
- (UITextField *)fieldWithTitle:(NSString *)title value:(NSString *)value stack:(UIStackView *)stack ltr:(BOOL)ltr {
    UILabel *label = [UILabel new]; label.text = title; label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; label.textColor = UIColor.labelColor; [stack addArrangedSubview:label];
    UITextField *field = [UITextField new]; field.text = value; field.borderStyle = UITextBorderStyleNone;
    field.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    field.layer.cornerRadius = 12; field.layer.borderWidth = 0.5; field.layer.borderColor = UIColor.separatorColor.CGColor; field.clipsToBounds = YES;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.textColor = UIColor.labelColor;
    UIView *leftPadding=[UIView new]; leftPadding.frame=CGRectMake(0,0,12,44); field.leftView=leftPadding; field.leftViewMode=UITextFieldViewModeAlways;
    UIView *rightPadding=[UIView new]; rightPadding.frame=CGRectMake(0,0,12,44); field.rightView=rightPadding; field.rightViewMode=UITextFieldViewModeAlways;
    field.autocorrectionType = UITextAutocorrectionTypeNo; field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    if (ltr) { field.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight; field.textAlignment = NSTextAlignmentLeft; } else { field.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft; field.textAlignment = NSTextAlignmentRight; }
    [field.heightAnchor constraintEqualToConstant:44].active = YES; [stack addArrangedSubview:field]; return field;
}
- (void)addSectionHeader:(NSString *)title stack:(UIStackView *)stack { UILabel *label=[UILabel new]; label.text=title; label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]; label.textColor=UIColor.secondaryLabelColor; label.textAlignment=NSTextAlignmentRight; label.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft; [stack addArrangedSubview:label]; }
- (UITextField *)hiddenFieldWithValue:(NSString *)value { UITextField *field=[UITextField new]; field.text=value ?: @""; field.hidden=YES; return field; }
- (UISwitch *)switchRowWithTitle:(NSString *)title on:(BOOL)on stack:(UIStackView *)stack {
    UIStackView *row = [UIStackView new]; row.axis = UILayoutConstraintAxisHorizontal; row.spacing = 12; row.alignment = UIStackViewAlignmentCenter; row.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    UILabel *label = [UILabel new]; label.text = title; label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; label.textColor = UIColor.labelColor; label.numberOfLines = 0;
    UISwitch *toggle = [UISwitch new]; toggle.on = on;
    [row addArrangedSubview:label]; [row addArrangedSubview:toggle];
    [stack addArrangedSubview:row]; return toggle;
}
- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action stack:(UIStackView *)stack {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem]; [button setTitle:title forState:UIControlStateNormal];
    button.backgroundColor=UIColor.secondarySystemGroupedBackgroundColor; button.layer.borderColor=UIColor.separatorColor.CGColor; button.layer.borderWidth=0.5; button.layer.cornerRadius=12; button.clipsToBounds=YES; [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal]; [button setTitleColor:UIColor.tertiaryLabelColor forState:UIControlStateDisabled]; button.titleLabel.textAlignment=NSTextAlignmentCenter; button.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]; button.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button addTarget:self action:@selector(settingsButtonPressed:) forControlEvents:UIControlEventTouchDown];
    [button addTarget:self action:@selector(settingsButtonReleased:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [button.heightAnchor constraintEqualToConstant:44].active = YES; [stack addArrangedSubview:button]; return button;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"إعدادات IPA"; self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    __weak typeof(self) weakSelf = self;
    _githubActiveObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { __strong typeof(weakSelf) strongSelf=weakSelf; if (strongSelf) [strongSelf resumeGitHubDeviceFlow]; }];
    NSDictionary *config = IPAReadConfig(self.projectPath);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(githubAuthInvalid:) name:ZenithGitHubAuthInvalidNotification object:nil];
    if (self.gitHubOnly) { [self setupGitHubOnlyWithConfig:config]; return; }
    UIScrollView *scroll = [UIScrollView new]; scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboard)]; dismissTap.cancelsTouchesInView = NO; [self.view addGestureRecognizer:dismissTap]; scroll.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new]; stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO; [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor], [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16], [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16], [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16], [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16]]];
    [self addSectionHeader:@"إعدادات المشروع" stack:stack]; _nameField = [self fieldWithTitle:@"اسم التطبيق" value:IPAConfigString(config, @"displayName", self.projectPath.lastPathComponent) stack:stack ltr:NO];
    _bundleField = [self fieldWithTitle:@"معرّف الحزمة (Bundle ID)" value:IPAConfigString(config, @"bundleID", @"com.example.myapp") stack:stack ltr:YES];
    _versionField = [self fieldWithTitle:@"الإصدار" value:IPAConfigString(config, @"version", @"1.0") stack:stack ltr:YES];
    _buildField = [self fieldWithTitle:@"رقم البناء" value:IPAConfigString(config, @"build", @"1") stack:stack ltr:YES];
    _minimumField = [self fieldWithTitle:@"أقل إصدار iOS" value:IPAConfigString(config, @"minimumIOS", @"15.0") stack:stack ltr:YES];
    _frameworksField = [self fieldWithTitle:@"إطارات إضافية" value:IPAConfigString(config, @"frameworks", @"") stack:stack ltr:YES];
    _librariesField = [self fieldWithTitle:@"مكتبات إضافية" value:IPAConfigString(config, @"libraries", @"") stack:stack ltr:YES];
    _ownerField = [self hiddenFieldWithValue:IPAConfigString(config, @"githubOwner", @"")];
    _repoField = [self hiddenFieldWithValue:IPAConfigString(config, @"githubRepo", @"")];
    _branchField = [self hiddenFieldWithValue:IPAConfigString(config, @"githubBranch", @"main")];
    _tokenField = [self hiddenFieldWithValue:@""];
      [self addSectionHeader:@"الأيقونة والملفات" stack:stack]; _iconPreview = [UIImageView new]; _iconPreview.contentMode = UIViewContentModeScaleAspectFit; [_iconPreview.heightAnchor constraintEqualToConstant:96].active = YES; [stack addArrangedSubview:_iconPreview]; [self refreshIconPreview];
    [self buttonWithTitle:@"ملفات المشروع" action:@selector(openFiles) stack:stack];
    [self buttonWithTitle:@"اختيار أيقونة من الاستوديو أو الملفات" action:@selector(chooseIconSource) stack:stack];
    [self addSectionHeader:@"البناء والمشاركة" stack:stack]; _buildButton = [self buttonWithTitle:@"بناء IPA" action:@selector(buildIPA) stack:stack]; _buildButton.backgroundColor=UIColor.whiteColor; _buildButton.layer.borderColor=UIColor.whiteColor.CGColor; [_buildButton setTitleColor:UIColor.blackColor forState:UIControlStateNormal]; [_buildButton setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateDisabled]; [_buildButton.heightAnchor constraintEqualToConstant:52].active=YES;
    _previewButton = [self buttonWithTitle:@"معاينة" action:@selector(previewIPA) stack:stack];
    _signButton = [self buttonWithTitle:@"توقيع وتثبيت" action:@selector(signAndInstallIPA) stack:stack];
    _buildProgress = [ZSBuildProgressView new]; _buildProgress.hidden = YES; [stack addArrangedSubview:_buildProgress];
    _shareButton = [self buttonWithTitle:@"مشاركة / تصدير IPA" action:@selector(shareIPA) stack:stack]; _shareButton.alpha=_shareButton.enabled?1:0.45; _shareButton.enabled = NO;
    UILabel *logLabel = [UILabel new]; logLabel.text = @"سجل البناء"; logLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; logLabel.textColor=UIColor.labelColor; [stack addArrangedSubview:logLabel];
    _logView = [UITextView new]; _logView.editable = NO; _logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    _logView.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; _logView.layer.cornerRadius=12; _logView.layer.borderWidth=0.5; _logView.layer.borderColor=UIColor.separatorColor.CGColor; _logView.textColor=UIColor.labelColor; _logView.textContainerInset=UIEdgeInsetsMake(12,12,12,12); _logView.selectable = YES; _logView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; UILongPressGestureRecognizer *copyLogGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]; [_logView addGestureRecognizer:copyLogGesture]; NSString *savedLog = [NSString stringWithContentsOfFile:IPABuildLogPath(self.projectPath) encoding:NSUTF8StringEncoding error:nil]; if (savedLog.length) _logView.attributedText = ZSBuildLogAttributedString(IPADisplayLogTail(savedLog), _logView.font, UIColor.labelColor); [_logView.heightAnchor constraintEqualToConstant:260].active = YES; [stack addArrangedSubview:_logView];UIButton *exportLogButton=[UIButton buttonWithType:UIButtonTypeSystem];[exportLogButton setTitle:@"تصدير السجل" forState:UIControlStateNormal];[exportLogButton addTarget:self action:@selector(exportLog) forControlEvents:UIControlEventTouchUpInside];[stack addArrangedSubview:exportLogButton];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self refreshGitHubStatus];
    [self resumeGitHubDeviceFlow];
    NSString *action = self.pendingGitHubAction;
    self.pendingGitHubAction = nil;
    if ([action isEqual:@"link"]) [self chooseGitHubRepository];
    else if ([action isEqual:@"upload"]) [self uploadGitHub];
    else if ([action isEqual:@"download"]) [self downloadGitHub];
}
- (void)dealloc { if (_githubActiveObserver) [NSNotificationCenter.defaultCenter removeObserver:_githubActiveObserver]; _githubPollGeneration++; }

- (void)closeGitHubOnly{[self dismissViewControllerAnimated:YES completion:nil];}
- (void)setupGitHubOnlyWithConfig:(NSDictionary *)config{self.title=@"GitHub";self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"إغلاق" style:UIBarButtonItemStylePlain target:self action:@selector(closeGitHubOnly)];_ownerField=[UITextField new];_ownerField.text=IPAConfigString(config,@"githubOwner",@"");_repoField=[UITextField new];_repoField.text=IPAConfigString(config,@"githubRepo",@"");_branchField=[UITextField new];_branchField.text=IPAConfigString(config,@"githubBranch",@"main");_tokenField=[UITextField new];_tokenField.secureTextEntry=YES;_githubStatus=[UILabel new];_githubStatus.numberOfLines=0;_githubStatus.textAlignment=NSTextAlignmentCenter;_githubStatus.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];_githubStatus.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:_githubStatus];UIActivityIndicatorView *spinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];spinner.translatesAutoresizingMaskIntoConstraints=NO;[spinner startAnimating];[self.view addSubview:spinner];[NSLayoutConstraint activateConstraints:@[[_githubStatus.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24],[_githubStatus.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24],[_githubStatus.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],[spinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],[spinner.bottomAnchor constraintEqualToAnchor:_githubStatus.topAnchor constant:-18]]];[self refreshGitHubStatus];}
- (BOOL)saveSettings { if(self.gitHubOnly){NSMutableDictionary *merged=[IPAReadConfig(self.projectPath) mutableCopy];merged[@"githubOwner"]=IPATrim(_ownerField.text)?:@"";merged[@"githubRepo"]=IPATrim(_repoField.text)?:@"";merged[@"githubBranch"]=IPATrim(_branchField.text).length?IPATrim(_branchField.text):@"main";NSError *writeError=nil;BOOL ok=IPAWriteConfig(self.projectPath,merged,&writeError);if(ok==NO)IPAShowAlert(self,@"GitHub",writeError.localizedDescription?:@"تعذر حفظ ربط GitHub.");return ok;} NSString *minimumRaw = IPATrim(_minimumField.text); double minimumValue = minimumRaw.doubleValue; NSString *minimumFixed = (!IPAValidVersion(minimumRaw) || minimumValue < 12.0) ? @"15.0" : (minimumValue > 26.0 ? @"26.0" : minimumRaw); if (![minimumFixed isEqual:minimumRaw]) { _minimumField.text = minimumFixed; [self appendLog:[NSString stringWithFormat:@"تم إصلاح الحد الأدنى لإصدار iOS تلقائياً إلى %@. النطاق المدعوم 12.0 إلى 26.0.", minimumFixed]]; }
    NSDictionary *config = @{@"displayName": IPATrim(_nameField.text ?: @""), @"bundleID": IPATrim(_bundleField.text ?: @""), @"version": IPATrim(_versionField.text ?: @""), @"build": IPATrim(_buildField.text ?: @""), @"sdkVersion": @"16.4", @"minimumIOS": IPATrim(_minimumField.text ?: @""), @"frameworks": IPATrim(_frameworksField.text ?: @""), @"libraries": IPATrim(_librariesField.text ?: @""), @"githubOwner": IPATrim(_ownerField.text ?: @""), @"githubRepo": IPATrim(_repoField.text ?: @""), @"githubBranch": IPATrim(_branchField.text ?: @"main")};
    if (![config[@"displayName"] length]) { IPAShowAlert(self, @"اسم التطبيق فارغ", @"أدخل اسماً للتطبيق."); return NO; }
    if (!IPAValidBundleID(config[@"bundleID"])) { IPAShowAlert(self, @"معرّف حزمة غير صحيح", @"استخدم صيغة مثل com.example.myapp"); return NO; }
    if (!IPAValidVersion(config[@"version"]) || !IPAValidVersion(config[@"build"]) || !IPAValidVersion(config[@"minimumIOS"])) { IPAShowAlert(self, @"قيم غير صحيحة", @"الإصدار ورقم البناء وأقل iOS يجب أن تكون أرقاماً ونقاطاً فقط."); return NO; }
    NSError *error = nil;
    NSMutableDictionary *mergedConfig = [IPAReadConfig(self.projectPath) mutableCopy]; [mergedConfig addEntriesFromDictionary:config]; [mergedConfig removeObjectForKey:@"keyboardEnabled"]; if (!IPAWriteConfig(self.projectPath, mergedConfig, &error)) { IPAShowAlert(self, @"تعذر الحفظ", error.localizedDescription ?: @"خطأ غير معروف"); return NO; }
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

- (void)flushLogBuffer{_logFlushScheduled=NO;if(!_logBuffer.length||!_logView)return;BOOL nearBottom=_logView.contentSize.height<=_logView.bounds.size.height+80||_logView.contentOffset.y+_logView.bounds.size.height>=_logView.contentSize.height-80;NSString *chunk=[_logBuffer copy];[_logBuffer setString:@""];[_logView.textStorage beginEditing];[_logView.textStorage appendAttributedString:ZSBuildLogAttributedString(chunk,_logView.font,_logView.textColor?:UIColor.labelColor)];NSUInteger cap=120000;if(_logView.textStorage.length>cap){NSUInteger remove=_logView.textStorage.length-cap;NSString *head=[_logView.textStorage.string substringToIndex:MIN(remove+1000,_logView.textStorage.length)];NSRange nl=[head rangeOfString:@"\n" options:0 range:NSMakeRange(remove,head.length-remove)];if(nl.location!=NSNotFound)remove=nl.location+1;[_logView.textStorage deleteCharactersInRange:NSMakeRange(0,remove)];}[_logView.textStorage endEditing];if(nearBottom)[_logView scrollRangeToVisible:NSMakeRange(_logView.text.length,0)];}
- (void)appendLog:(NSString *)line{IPAPersistLog(self.projectPath,line);dispatch_async(dispatch_get_main_queue(),^{if(!self->_logBuffer)self->_logBuffer=[NSMutableString string];[self->_logBuffer appendFormat:@"%@\n",line];if(self->_logBuffer.length>20000){[self flushLogBuffer];return;}if(!self->_logFlushScheduled){self->_logFlushScheduled=YES;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.15*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[self flushLogBuffer];});}});}
- (void)exportLog{NSString *full=[NSString stringWithContentsOfFile:IPABuildLogPath(self.projectPath) encoding:NSUTF8StringEncoding error:nil]?:_logView.text?:@"";NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:@"ZenithStudio-BuildLog.txt"];NSError *error=nil;if(![full writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]){IPAShowAlert(self,@"تصدير السجل",error.localizedDescription?:@"تعذر إنشاء ملف السجل.");return;}UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];share.popoverPresentationController.sourceView=self.view;share.popoverPresentationController.sourceRect=self.view.bounds;[self presentViewController:share animated:YES completion:nil];}


- (BOOL)requireCertificateForAction:(NSString *)action {
    if (!ZSCertificateStore.sharedStore.hasCertificate) {
        IPAShowAlert(self, action, @"لا توجد شهادة مستوردة. أضف الشهادة من الإعدادات أولاً: ملف .p12 وملف .mobileprovision وكلمة مرور اختيارية.");
        return NO;
    }
    if (ZSCertificateStore.sharedStore.isExpired) {
        IPAShowAlert(self, action, @"الشهادة المستوردة منتهية. استبدلها من الإعدادات.");
        return NO;
    }
    return YES;
}
- (void)runBuildMode:(NSInteger)mode title:(NSString *)title completion:(void (^)(NSString *output))completion {
    if (![self saveSettings]) return;
    if (TMCBuildIsRunning()) { IPAShowAlert(self, @"بناء قيد التشغيل", @"يوجد بناء آخر قيد التشغيل. انتظر حتى ينتهي."); return; }
    _buildButton.enabled = NO; _previewButton.enabled = NO; _signButton.enabled = NO; _shareButton.enabled = NO;
    [_buildProgress startWithTitle:title stage:@"تجهيز ملفات المشروع"];
    _logView.text = @""; [NSFileManager.defaultManager removeItemAtPath:IPABuildLogPath(self.projectPath) error:nil];
    UIBackgroundTaskIdentifier backgroundTask = ZSBuildBackgroundBegin();
    NSString *projectPath = self.projectPath;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *output = nil; NSString *errorMessage = nil;
        BOOL ok = IPABuildProjectMode(projectPath,
            ^(NSString *line) { __strong typeof(weakSelf) strongSelf = weakSelf; if (strongSelf) [strongSelf appendLog:line]; else IPAPersistLog(projectPath, line); },
            ^(NSString *stage, double fraction) { dispatch_async(dispatch_get_main_queue(), ^{ __strong typeof(weakSelf) strongSelf = weakSelf; [strongSelf->_buildProgress updateFraction:fraction stage:stage]; }); },
            &output, &errorMessage, mode);
        dispatch_async(dispatch_get_main_queue(), ^{
            ZSBuildBackgroundEnd(backgroundTask);
            __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return;
            strongSelf->_buildButton.enabled = YES; strongSelf->_previewButton.enabled = YES; strongSelf->_signButton.enabled = YES;
            [strongSelf->_buildProgress finishWithSuccess:ok stage:ok?(mode==2?@"جاهز للتثبيت":mode==1?@"اكتمل بناء المعاينة":nil):nil];
            if (ok) { if (completion) completion(output); }
            else {
                [strongSelf appendLog:[NSString stringWithFormat:@"فشل %@: %@", title, errorMessage ?: @"خطأ غير معروف"]];
                IPAShowAlert(strongSelf, title, errorMessage ?: @"خطأ غير معروف");
            }
        });
    });
}
- (void)previewIPA {
    if (![self requireCertificateForAction:@"المعاينة"]) return;
    __weak typeof(self) weakSelf = self;
    [self runBuildMode:1 title:@"المعاينة" completion:^(NSString *output) {
        __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return;
        // Sign a uniquely named copy so dyld loads fresh code each time
        // and the build artifact itself is never modified.
        NSString *previewDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ZenithPreview"];
        [NSFileManager.defaultManager createDirectoryAtPath:previewDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *copy = [previewDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Preview-%@.dylib", NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        NSDictionary *config = IPAReadConfig(strongSelf.projectPath);
        NSString *bundleID = IPAConfigString(config, @"bundleID", @"com.zenith.preview");
        if (![NSFileManager.defaultManager copyItemAtPath:output toPath:copy error:&error] ||
            ![ZSSigner signMachOAtPath:copy ident:bundleID entitlements:nil infoPlistData:nil error:&error]) {
            IPAShowAlert(strongSelf, @"المعاينة", error.localizedDescription ?: @"تعذر توقيع كود المعاينة بالشهادة المستوردة.");
            return;
        }
        if (![ZSPreview presentIPAProjectPreviewDylibAtPath:copy from:strongSelf error:&error])
            IPAShowAlert(strongSelf, @"المعاينة", error.localizedDescription ?: @"تعذر فتح المعاينة.");
    }];
}
- (void)signAndInstallIPA {
    if (![self requireCertificateForAction:@"توقيع وتثبيت"]) return;
    __weak typeof(self) weakSelf = self;
    [self runBuildMode:2 title:@"توقيع وتثبيت" completion:^(NSString *output) {
        __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return;
        strongSelf->_lastIPA = output;
        strongSelf->_shareButton.enabled = YES; strongSelf->_shareButton.alpha = 1;
        NSDictionary *config = IPAReadConfig(strongSelf.projectPath);
        [ZSInstall presentInstallForSignedIPAAtPath:output
                                          bundleID:IPAConfigString(config, @"bundleID", @"com.example.myapp")
                                           version:IPAConfigString(config, @"version", @"1.0")
                                              name:IPAConfigString(config, @"displayName", strongSelf.projectPath.lastPathComponent)
                                              from:strongSelf];
    }];
}

- (void)buildIPA {
    if (![self saveSettings]) return;
    if (TMCBuildIsRunning()) { IPAShowAlert(self, @"بناء قيد التشغيل", @"يوجد بناء آخر قيد التشغيل. انتظر حتى ينتهي."); return; }
    _buildButton.enabled = NO; _shareButton.enabled = NO; [_buildProgress startWithTitle:@"بناء IPA" stage:@"تجهيز ملفات المشروع"]; _logView.text = @""; _lastIPA = nil; [NSFileManager.defaultManager removeItemAtPath:IPABuildLogPath(self.projectPath) error:nil]; UIBackgroundTaskIdentifier backgroundTask = ZSBuildBackgroundBegin(); [self appendLog:@"بدأ البناء. قد يستمر التنفيذ لفترة محدودة بعد مغادرة التطبيق، وفقاً لما يسمح به iOS."];
    NSString *projectPath = self.projectPath;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *output = nil; NSString *errorMessage = nil;
        BOOL ok = IPABuildProject(projectPath, ^(NSString *line) { __strong typeof(weakSelf) strongSelf = weakSelf; if (strongSelf) [strongSelf appendLog:line]; else IPAPersistLog(projectPath, line); }, ^(NSString *stage, double fraction) { dispatch_async(dispatch_get_main_queue(), ^{ __strong typeof(weakSelf) strongSelf = weakSelf; [strongSelf->_buildProgress updateFraction:fraction stage:stage]; }); }, &output, &errorMessage); dispatch_async(dispatch_get_main_queue(), ^{ ZSBuildBackgroundEnd(backgroundTask); });
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_buildButton.enabled = YES; [strongSelf->_buildProgress finishWithSuccess:ok];
            if (ok) { strongSelf->_lastIPA = output; strongSelf->_shareButton.enabled = YES; strongSelf->_shareButton.alpha=1; IPAShowAlert(strongSelf, @"اكتمل بناء IPA", [NSString stringWithFormat:@"الملف جاهز للمشاركة أو التصدير: %@", output.lastPathComponent]); }
            else { [strongSelf appendLog:[NSString stringWithFormat:@"فشل البناء: %@", errorMessage ?: @"خطأ غير معروف"]]; IPAShowAlert(strongSelf, @"فشل بناء IPA", errorMessage ?: @"خطأ غير معروف"); }
        });
    });
}
- (void)settingsButtonPressed:(UIButton *)button { [UIView animateWithDuration:0.12 animations:^{ button.alpha=0.72; button.transform=CGAffineTransformMakeScale(0.985,0.985); }]; }
- (void)settingsButtonReleased:(UIButton *)button { [UIView animateWithDuration:0.16 animations:^{ button.alpha=button.enabled?1.0:0.45; button.transform=CGAffineTransformIdentity; }]; }
- (void)dismissKeyboard { [self.view endEditing:YES]; } - (void)copyLog:(UILongPressGestureRecognizer *)gesture { if (gesture.state != UIGestureRecognizerStateBegan) return; UIPasteboard.generalPasteboard.string = [NSString stringWithContentsOfFile:IPABuildLogPath(self.projectPath) encoding:NSUTF8StringEncoding error:nil] ?: _logView.text ?: @""; [_logView selectAll:nil]; UIMenuController *menu = UIMenuController.sharedMenuController; [menu showMenuFromView:_logView rect:_logView.bounds]; IPAShowAlert(self, @"تم النسخ", @"تم نسخ سجل البناء كاملاً."); }
- (void)chooseMinimum { UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"أقل إصدار iOS" message:@"يظل أقل إصدار iOS مستقلاً عن إصدار SDK ولا يتغير تلقائياً." preferredStyle:UIAlertControllerStyleActionSheet]; for (NSString *version in @[@"12.0", @"13.0", @"14.0", @"15.0", @"15.5", @"16.0", @"16.4", @"17.0", @"18.0", @"26.0"]) [sheet addAction:[UIAlertAction actionWithTitle:version style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { _minimumField.text = version; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; sheet.popoverPresentationController.sourceView = self.view; [self presentViewController:sheet animated:YES completion:nil]; } - (NSString *)githubTokenToUse { NSString *entered = IPATrim(_tokenField.text); if (entered.length) { if (![TFGitHubRepositories saveIPAToken:entered]) { _githubStatus.text = @"تعذر حفظ التوكن في Keychain."; return nil; } _tokenField.text = @""; _tokenField.placeholder = @"توكن محفوظ في Keychain"; return entered; } return [TFGitHubRepositories savedIPAToken]; } - (void)saveGitHubConnection { if (![self saveSettings]) return; NSString *token = [self githubTokenToUse]; _githubStatus.text = token.length ? @"تم حفظ اتصال GitHub. التوكن في Keychain فقط." : @"أدخل رمز الوصول الشخصي أولاً."; } - (void)refreshGitHubStatus {
 if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self refreshGitHubStatus]; }); return; }
 NSString *token=[TFGitHubRepositories savedIPAToken];
 if (_tokenField && token.length) { _tokenField.text=@""; _tokenField.placeholder=@"توكن محفوظ في Keychain"; }
 if (!_githubStatus) return;
 _githubStatus.numberOfLines=0; _githubStatus.textAlignment=NSTextAlignmentRight;
 if (!token.length) { _githubStatus.text=@"غير متصل بـ GitHub. سجّل الدخول لاختيار مستودعك دون إدخال توكن يدويًا."; return; }
 if (_ownerField.text.length && _repoField.text.length) _githubStatus.text=[NSString stringWithFormat:@"متصل بـ GitHub • %@/%@ (%@)",_ownerField.text,_repoField.text,_branchField.text.length?_branchField.text:@"main"] ;
 else _githubStatus.text=@"متصل بـ GitHub • اختر مستودعًا للمزامنة.";
}
- (NSString *)githubOAuthClientID {
 NSString *cid=[[NSUserDefaults standardUserDefaults] stringForKey:@"ZenithGitHubOAuthClientID"];
 if (!cid.length) cid=[[NSBundle mainBundle] objectForInfoDictionaryKey:@"GitHubOAuthClientID"];
 if (!cid.length) cid=@"Ov23liyxpCZhzjWRYrJY";
 return [cid stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

- (void)clearGitHubSessionPreservingResume:(BOOL)preserve{if(preserve&&IPATrim(_ownerField.text).length&&IPATrim(_repoField.text).length){_githubResumeOwner=IPATrim(_ownerField.text);_githubResumeRepo=IPATrim(_repoField.text);_githubResumeBranch=IPATrim(_branchField.text).length?IPATrim(_branchField.text):@"main";}else{_githubResumeOwner=nil;_githubResumeRepo=nil;_githubResumeBranch=nil;}[TFGitHubRepositories clearIPAToken];_tokenField.text=@"";_ownerField.text=@"";_repoField.text=@"";_branchField.text=@"main";NSMutableDictionary *merged=[IPAReadConfig(self.projectPath) mutableCopy];merged[@"githubOwner"]=@"";merged[@"githubRepo"]=@"";merged[@"githubBranch"]=@"main";IPAWriteConfig(self.projectPath,merged,nil);[self refreshGitHubStatus];}
- (void)beginGitHubReauthForAction:(NSString *)action{if(_githubAuthRecovery)return;_githubAuthRecovery=YES;_githubResumeAction=action?:@"link";self.pendingGitHubAction=_githubResumeAction;[self clearGitHubSessionPreservingResume:![_githubResumeAction isEqualToString:@"link"]];_githubPolling=NO;_githubDeviceCode=nil;_githubUserCode=nil;_githubStatus.text=@"انتهت جلسة GitHub أو رُفض التوكن المحفوظ. جارٍ بدء تسجيل الدخول من جديد…";[self startGitHubDeviceFlowWithClientID:[self githubOAuthClientID]];}
- (void)ensureGitHubSessionForAction:(NSString *)action then:(void (^)(NSString *token))then{NSString *token=[self githubTokenToUse];if(!token.length){[self beginGitHubReauthForAction:action];return;}_githubStatus.text=@"جارٍ التحقق من حساب GitHub…";__weak typeof(self) weakSelf=self;[TFGitHubRepositories validateIPAToken:token completion:^(NSString *login,NSError *error){dispatch_async(dispatch_get_main_queue(),^{__strong typeof(weakSelf) strongSelf=weakSelf;if(!strongSelf)return;if(!error){[strongSelf refreshGitHubStatus];if(then)then(token);return;}if([TFGitHubRepositories isAuthError:error]){[strongSelf beginGitHubReauthForAction:action];return;}[strongSelf showGitHubMessage:error.localizedDescription?:@"تعذر التحقق من حساب GitHub."];});}];}
- (void)githubAuthInvalid:(NSNotification *)note{if(_githubAuthRecovery||!self.view.window)return;NSString *action=self.pendingGitHubAction.length?self.pendingGitHubAction:@"link";[self beginGitHubReauthForAction:action];}

- (void)resumeGitHubAfterAuth{_githubAuthRecovery=NO;NSString *action=_githubResumeAction.length?_githubResumeAction:self.pendingGitHubAction;if(([action isEqualToString:@"upload"]||[action isEqualToString:@"download"])&&_githubResumeOwner.length&&_githubResumeRepo.length){_ownerField.text=_githubResumeOwner;_repoField.text=_githubResumeRepo;_branchField.text=_githubResumeBranch.length?_githubResumeBranch:@"main";_githubResumeOwner=nil;_githubResumeRepo=nil;_githubResumeBranch=nil;_githubResumeAction=nil;self.pendingGitHubAction=nil;[self saveSettings];if([action isEqualToString:@"upload"])[self uploadGitHub];else [self performDownloadGitHub];return;}_githubResumeAction=nil;self.pendingGitHubAction=nil;[self chooseGitHubRepository];}








































































































- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session { return self.view.window ?: UIApplication.sharedApplication.windows.firstObject; }
- (void)signInGitHub {[self startGitHubDeviceFlowWithClientID:[self githubOAuthClientID]];}
- (void)postGitHubForm:(NSString *)url body:(NSString *)body completion:(void (^)(NSDictionary *,NSError *))completion {
 NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
 request.HTTPMethod=@"POST"; [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
 [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
 request.HTTPBody=[body dataUsingEncoding:NSUTF8StringEncoding];
 [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
  NSDictionary *json=IPAParseOAuthResponse(data);
  NSError *resultError=error?[NSError errorWithDomain:@"Zenith.GitHubOAuth" code:error.code userInfo:@{NSLocalizedDescriptionKey:IPAOAuthArabicError(nil,0),NSUnderlyingErrorKey:error}]:nil;
  NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class]?[(NSHTTPURLResponse *)response statusCode]:0;
  NSMutableDictionary *payload=[NSMutableDictionary dictionaryWithDictionary:[json isKindOfClass:NSDictionary.class]?json:@{}]; payload[@"_http_status"]=@(status); if (!resultError && (status<200 || status>=300) && !payload[@"error"] && !payload[@"access_token"] && !payload[@"device_code"]) resultError=[NSError errorWithDomain:@"Zenith.GitHubOAuth" code:status userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"HTTP %ld",(long)status]}];
  if (!resultError && ![json isKindOfClass:NSDictionary.class]) resultError=[NSError errorWithDomain:@"Zenith.GitHubOAuth" code:1 userInfo:@{NSLocalizedDescriptionKey:@"أعاد GitHub استجابة تسجيل دخول غير صالحة."}];
  dispatch_async(dispatch_get_main_queue(),^{ completion(payload,resultError); });
 }] resume];
}
- (void)startGitHubDeviceFlowWithClientID:(NSString *)cid {
 cid=IPATrim(cid);
 if (!cid.length) { [self showGitHubMessage:@"Client ID فارغ. أدخل معرّف OAuth App الصحيح ثم أعد المحاولة."]; return; }
 _githubPollGeneration++;
 _githubPollInFlight=NO;
 [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ZenithGitHubPendingDeviceFlow"];_githubAuthRecovery=NO;
 NSUInteger generation=_githubPollGeneration;
 __weak typeof(self) weakSelf=self;
 NSString *body=[NSString stringWithFormat:@"client_id=%@&scope=repo",IPAFormEncode(cid)];
 [self postGitHubForm:@"https://github.com/login/device/code" body:body completion:^(NSDictionary *json,NSError *error){
  __strong typeof(weakSelf) strongSelf=weakSelf;
  if (!strongSelf || generation!=strongSelf->_githubPollGeneration) return;
  NSString *oauthError=[json[@"error"] isKindOfClass:NSString.class]?json[@"error"]:nil; if (error || oauthError.length) { [strongSelf finishGitHubDeviceFlowWithError:error?error.localizedDescription:IPAOAuthArabicError(oauthError,[json[@"_http_status"] integerValue])]; return; }
  NSString *deviceCode=[json[@"device_code"] isKindOfClass:NSString.class]?json[@"device_code"]:@"";
  NSString *userCode=[json[@"user_code"] isKindOfClass:NSString.class]?json[@"user_code"]:@"";
  NSString *completeURI=[json[@"verification_uri_complete"] isKindOfClass:NSString.class]?json[@"verification_uri_complete"]:nil; NSString *uri=completeURI.length?completeURI:([json[@"verification_uri"] isKindOfClass:NSString.class]&&[json[@"verification_uri"] length]?json[@"verification_uri"]:@"https://github.com/login/device");
   
  if (![deviceCode isKindOfClass:NSString.class] || !deviceCode.length) { [strongSelf finishGitHubDeviceFlowWithError:IPAOAuthArabicError(json[@"error"],0)]; return; }
  NSTimeInterval interval=0,expiresIn=0;
  if (!userCode.length || !IPAOAuthPositiveDuration(json[@"interval"],&interval) || !IPAOAuthPositiveDuration(json[@"expires_in"],&expiresIn)) {
      [strongSelf finishGitHubDeviceFlowWithError:@"أعاد GitHub رمز جهاز أو فترة polling أو مهلة غير صالحة؛ لم يبدأ تسجيل الدخول."];
      return;
  }
  UIPasteboard.generalPasteboard.string=userCode;
  NSTimeInterval deadline=NSDate.date.timeIntervalSince1970+expiresIn;
  if (!isfinite(deadline)) { [strongSelf finishGitHubDeviceFlowWithError:@"أعاد GitHub مهلة تسجيل دخول غير صالحة."]; return; }
  NSDictionary *pending=@{@"device_code":deviceCode,@"client_id":cid,@"interval":@(interval),@"expires_at":@(deadline),@"deadline":@(deadline),@"next_poll_at":@(NSDate.date.timeIntervalSince1970+interval)};
  [NSUserDefaults.standardUserDefaults setObject:pending forKey:@"ZenithGitHubPendingDeviceFlow"];
  strongSelf->_githubStatus.text=[NSString stringWithFormat:@"رمز الجهاز: %@ (نُسخ). ستُفتح صفحة GitHub داخل التطبيق؛ أدخل الرمز ووافق على الربط وسيكتمل تلقائيًا.",userCode];
  NSURLComponents *verificationComponents=[NSURLComponents componentsWithString:uri];
NSString *verificationPath=verificationComponents.path ?: @"";
if (![verificationPath isEqualToString:@"/login/device"]) { [strongSelf finishGitHubDeviceFlowWithError:@"أعاد GitHub رابط تحقق غير صالح."]; return; }
verificationComponents.scheme=@"https"; verificationComponents.host=@"github.com"; verificationComponents.path=@"/login/device"; verificationComponents.fragment=nil;
if (!verificationComponents.query.length) verificationComponents.queryItems=@[[NSURLQueryItem queryItemWithName:@"user_code" value:userCode]];
NSURL *verificationURL=verificationComponents.URL;
if (!verificationURL) { [strongSelf finishGitHubDeviceFlowWithError:@"أعاد GitHub رابط تحقق غير صالح."]; return; }
ASWebAuthenticationSession *previousSession=strongSelf->_githubAuthSession; strongSelf->_githubAuthSession=nil; [previousSession cancel];
__weak IPAProjectViewController *weakSelf=strongSelf;
ASWebAuthenticationSession *authSession=[[ASWebAuthenticationSession alloc] initWithURL:verificationURL callbackURLScheme:@"zenithstudio" completionHandler:^(NSURL * _Nullable callbackURL, NSError * _Nullable authError) {
    IPAProjectViewController *sessionSelf=weakSelf;
    if (!sessionSelf || !sessionSelf->_githubAuthSession) return;
    sessionSelf->_githubAuthSession=nil;
    if (callbackURL) { sessionSelf->_githubStatus.text=@"تمت الموافقة في GitHub. جارٍ إكمال الربط…"; return; }
    if (authError && authError.code!=ASWebAuthenticationSessionErrorCodeCanceledLogin) sessionSelf->_githubStatus.text=@"تعذّر فتح صفحة GitHub داخل التطبيق. اضغط «تسجيل الدخول إلى GitHub» للمحاولة مرة أخرى.";
    else sessionSelf->_githubStatus.text=@"أُغلقت صفحة GitHub. إن كنت وافقت على الربط فسيكتمل تلقائيًا، وإلا اضغط «تسجيل الدخول إلى GitHub» مرة أخرى.";
}];
authSession.presentationContextProvider=strongSelf;
authSession.prefersEphemeralWebBrowserSession=NO;
strongSelf->_githubAuthSession=authSession;
if (![authSession start]) { strongSelf->_githubAuthSession=nil; [strongSelf finishGitHubDeviceFlowWithError:@"تعذّر بدء جلسة تسجيل دخول GitHub داخل التطبيق."]; return; }
  [strongSelf scheduleGitHubDevicePollAfter:interval];
 }];
}
- (void)showGitHubMessage:(NSString *)message {if(_githubAuthRecovery&&([message containsString:@"HTTP 401"]||[message containsString:@"Bad credentials"]))return;
 if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self showGitHubMessage:message]; }); return; }
 NSLog(@"GitHub OAuth: %@",message);
 UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"GitHub" message:message preferredStyle:UIAlertControllerStyleAlert];
 alert.view.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
 [alert addAction:[UIAlertAction actionWithTitle:@"حسنًا" style:UIAlertActionStyleDefault handler:nil]];
 UIViewController *presenter=self.presentedViewController ?: self;
 if (presenter.presentedViewController) presenter=presenter.presentedViewController;
 [presenter presentViewController:alert animated:YES completion:nil];
}
- (void)finishGitHubDeviceFlowWithError:(NSString *)message { ASWebAuthenticationSession *session=_githubAuthSession; _githubAuthSession=nil; [session cancel];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ZenithGitHubPendingDeviceFlow"];
    _githubPollGeneration++;
    _githubPollInFlight=NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_githubStatus.textColor=UIColor.secondaryLabelColor;
        self->_githubStatus.text=message ?: @"تعذر إكمال تسجيل الدخول إلى GitHub.";
        [self showGitHubMessage:self->_githubStatus.text];
    });
}
- (void)scheduleGitHubDevicePollAfter:(NSTimeInterval)delay {
    NSMutableDictionary *pending=[[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ZenithGitHubPendingDeviceFlow"] mutableCopy];
    if (!pending[@"device_code"]) return;
    NSTimeInterval remaining=[pending[@"deadline"] doubleValue]-NSDate.date.timeIntervalSince1970;
    NSTimeInterval wait=MIN(MAX(0,delay),MAX(0,remaining));
    pending[@"next_poll_at"]=@(NSDate.date.timeIntervalSince1970+wait);
    [NSUserDefaults.standardUserDefaults setObject:pending forKey:@"ZenithGitHubPendingDeviceFlow"];
    NSUInteger generation=++_githubPollGeneration;
    __weak typeof(self) weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf=weakSelf;
        if (!strongSelf || generation!=strongSelf->_githubPollGeneration) return;
        [strongSelf pollGitHubDeviceFlowImmediately:NO];
    });
}
- (void)resumeGitHubDeviceFlow {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self resumeGitHubDeviceFlow]; }); return; }
    NSDictionary *pending=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ZenithGitHubPendingDeviceFlow"];
    if (![pending[@"device_code"] isKindOfClass:NSString.class] || ![pending[@"client_id"] isKindOfClass:NSString.class]) return;
    if ([pending[@"deadline"] doubleValue]<=NSDate.date.timeIntervalSince1970) {
        [self finishGitHubDeviceFlowWithError:@"انتهت مهلة تسجيل الدخول إلى GitHub. ابدأ تسجيل الدخول من جديد."];
        return;
    }
    [self pollGitHubDeviceFlowImmediately:YES];
}
- (void)pollGitHubDeviceFlowImmediately:(BOOL)immediate {
    NSDictionary *pending=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ZenithGitHubPendingDeviceFlow"];
    NSString *deviceCode=pending[@"device_code"],*clientID=pending[@"client_id"];
    if (!deviceCode.length || !clientID.length || _githubPollInFlight) return;
    NSTimeInterval deadline=[pending[@"deadline"] doubleValue];
    if (deadline<=NSDate.date.timeIntervalSince1970) { [self finishGitHubDeviceFlowWithError:@"انتهت مهلة تسجيل الدخول إلى GitHub. ابدأ تسجيل الدخول من جديد."]; return; }
    NSTimeInterval wait=[pending[@"next_poll_at"] doubleValue]-NSDate.date.timeIntervalSince1970;
    if (!immediate && wait>0) { [self scheduleGitHubDevicePollAfter:wait]; return; }
    _githubPollInFlight=YES;
    NSUInteger generation=++_githubPollGeneration;
    NSString *body=[NSString stringWithFormat:@"client_id=%@&device_code=%@&grant_type=%@",IPAFormEncode(clientID),IPAFormEncode(deviceCode),IPAFormEncode(@"urn:ietf:params:oauth:grant-type:device_code")];
    __weak typeof(self) weakSelf=self;
    [self postGitHubForm:@"https://github.com/login/oauth/access_token" body:body completion:^(NSDictionary *json,NSError *error){
        __strong typeof(weakSelf) strongSelf=weakSelf;
        if (!strongSelf || generation!=strongSelf->_githubPollGeneration) return;
        strongSelf->_githubPollInFlight=NO;
        if (error) { if (deadline<=NSDate.date.timeIntervalSince1970) { [strongSelf finishGitHubDeviceFlowWithError:@"انتهت مهلة رمز الجهاز. ابدأ تسجيل الدخول إلى GitHub من جديد."]; } else { strongSelf->_githubStatus.text=@"انقطع الاتصال بـ GitHub — إعادة المحاولة تلقائياً…"; [strongSelf scheduleGitHubDevicePollAfter:MAX([pending[@"interval"] doubleValue],5)]; } return; }
        NSString *token=[json[@"access_token"] isKindOfClass:NSString.class]?json[@"access_token"]:@"";
        if (token.length) { [strongSelf verifyGitHubAccessToken:token generation:generation]; return; }
        NSString *oauthError=[json[@"error"] isKindOfClass:NSString.class]?json[@"error"]:@"";
        if ([oauthError isEqual:@"authorization_pending"]) {
            strongSelf->_githubStatus.text=@"بانتظار موافقتك في GitHub…";
            [strongSelf scheduleGitHubDevicePollAfter:[pending[@"interval"] doubleValue]];
        } else if ([oauthError isEqual:@"slow_down"]) {
            NSMutableDictionary *slower=[pending mutableCopy];
            slower[@"interval"]=@([pending[@"interval"] doubleValue]+5.0);
            [NSUserDefaults.standardUserDefaults setObject:slower forKey:@"ZenithGitHubPendingDeviceFlow"];
            [strongSelf scheduleGitHubDevicePollAfter:[slower[@"interval"] doubleValue]];
        } else {
            NSString *detail=[json[@"error_description"] isKindOfClass:NSString.class]?json[@"error_description"]:@"";
            NSString *message=IPAOAuthArabicError(oauthError,[json[@"_http_status"] integerValue]);
            if (detail.length) message=[message stringByAppendingFormat:@" (%@)",detail];
            [strongSelf finishGitHubDeviceFlowWithError:message];
        }
    }];
}
- (void)verifyGitHubAccessToken:(NSString *)token generation:(NSUInteger)generation {
    _githubPollInFlight=YES;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.github.com/user"]];
    request.HTTPMethod=@"GET";
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"Zenith-Studio" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];
    __weak typeof(self) weakSelf=self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class]?[(NSHTTPURLResponse *)response statusCode]:0;
        id user=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf=weakSelf;
            if (!strongSelf || generation!=strongSelf->_githubPollGeneration || ![NSUserDefaults.standardUserDefaults dictionaryForKey:@"ZenithGitHubPendingDeviceFlow"]) return;
            NSDictionary *pendingNow=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ZenithGitHubPendingDeviceFlow"]; if ((error || status==0 || status>=500) && [pendingNow[@"deadline"] doubleValue]>NSDate.date.timeIntervalSince1970) { strongSelf->_githubStatus.text=@"انقطع الاتصال أثناء التحقق — إعادة المحاولة تلقائياً…"; dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [strongSelf verifyGitHubAccessToken:token generation:generation]; }); return; } if (error || status<200 || status>=300 || ![user isKindOfClass:NSDictionary.class] || ![user[@"login"] isKindOfClass:NSString.class]) {
                [strongSelf finishGitHubDeviceFlowWithError:error?@"تعذر التحقق من جلسة GitHub بسبب مشكلة شبكة. لم يُحفظ التوكن.":IPAOAuthArabicError(nil,status)];
                return;
            }
            if (![TFGitHubRepositories saveIPAToken:token] || ![[TFGitHubRepositories savedIPAToken] isEqualToString:token]) {
                [strongSelf finishGitHubDeviceFlowWithError:@"تعذر حفظ جلسة GitHub أو التحقق من قراءتها من Keychain. لم يُعرض الاتصال كمتصل."];
                return;
            }
            [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ZenithGitHubPendingDeviceFlow"];
            strongSelf->_githubPollGeneration++;
            strongSelf->_githubPollInFlight=NO;
            strongSelf->_tokenField.text=@"";
            strongSelf->_tokenField.placeholder=@"توكن محفوظ في Keychain";
            [strongSelf refreshGitHubStatus];
            ASWebAuthenticationSession *authSession=strongSelf->_githubAuthSession; strongSelf->_githubAuthSession=nil; [authSession cancel]; UIViewController *presenter=strongSelf.presentedViewController;
            if (presenter) [presenter dismissViewControllerAnimated:YES completion:^{ [strongSelf chooseGitHubRepository]; }];
            else [strongSelf chooseGitHubRepository];
        });
    }] resume];
}
- (void)chooseGitHubRepository {self.pendingGitHubAction=@"link";__weak typeof(self) weakSelf=self;[self ensureGitHubSessionForAction:@"link" then:^(NSString *token){[weakSelf chooseGitHubRepositoryWithToken:token];}];}
- (void)chooseGitHubRepositoryWithToken:(NSString *)token {
 __weak typeof(self) weakSelf=self;
 TFGitHubRepositories *repos=[[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"] ;
 [repos listWithToken:token completion:^(NSArray *repositories,NSError *error){
  dispatch_async(dispatch_get_main_queue(), ^{
   __strong typeof(weakSelf) strongSelf=weakSelf;
   if (!strongSelf) return;
   if (error) { if([TFGitHubRepositories isAuthError:error]){[strongSelf beginGitHubReauthForAction:@"link"];}else{[strongSelf showGitHubMessage:error.localizedDescription?:@"تعذر جلب مستودعات GitHub."];} return; }
   NSArray<NSDictionary *> *safeRepositories=[repositories isKindOfClass:NSArray.class]?repositories:@[];
   IPARepositoryPickerViewController *picker=[[IPARepositoryPickerViewController alloc] initWithRepositories:safeRepositories selectionHandler:^(NSDictionary *repo) {
    __strong typeof(weakSelf) owner=weakSelf;
    if (!owner) return;
    NSDictionary *ownerInfo=[repo[@"owner"] isKindOfClass:NSDictionary.class]?repo[@"owner"]:@{};
    NSString *ownerName=[ownerInfo[@"login"] isKindOfClass:NSString.class]?ownerInfo[@"login"]:@"";
    NSString *repositoryName=[repo[@"name"] isKindOfClass:NSString.class]?repo[@"name"]:@"";
    NSString *branch=[repo[@"default_branch"] isKindOfClass:NSString.class]&&[repo[@"default_branch"] length]?repo[@"default_branch"]:@"main";
    if (!ownerName.length||!repositoryName.length) { [owner showGitHubMessage:@"تعذر قراءة اسم المالك أو المستودع. حدّث قائمة المستودعات وحاول مجدداً."]; return; }
    owner->_ownerField.text=ownerName; owner->_repoField.text=repositoryName; owner->_branchField.text=branch;
    if (![owner saveSettings]) return;
    [owner performDownloadGitHub];
   }];
   UINavigationController *navigation=[[UINavigationController alloc] initWithRootViewController:picker];
   navigation.modalPresentationStyle=UIModalPresentationPageSheet;
   navigation.view.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
   [strongSelf presentViewController:navigation animated:YES completion:nil];
  });
 }];
}

- (void)uploadGitHub {if(![self saveSettings])return;self.pendingGitHubAction=@"upload";__weak typeof(self) weakSelf=self;[self ensureGitHubSessionForAction:@"upload" then:^(NSString *token){[weakSelf performUploadGitHubWithToken:token];}];} - (void)performUploadGitHubWithToken:(NSString *)token {if(![self saveSettings])return; _githubClient = [[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"]; _githubStatus.text = @"جارٍ الرفع إلى GitHub…"; __weak typeof(self) weakSelf = self; [_githubClient uploadIPAProjectAtPath:self.projectPath owner:_ownerField.text repository:_repoField.text branch:_branchField.text token:token progress:^(NSString *message) { { __strong typeof(weakSelf) strongSelf = weakSelf; if (strongSelf) strongSelf->_githubStatus.text = message; } } completion:^(BOOL ok, NSString *message) { __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_githubStatus.text = message; IPAShowAlert(strongSelf, ok ? @"رفع إلى GitHub" : @"فشل الرفع", message); }]; } - (void)downloadGitHub { UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"تنزيل التحديث" message:@"سيتم استبدال ملفات المشروع المحلية بنسخة GitHub بعد تنزيلها والتحقق منها، مع حفظ نسخة احتياطية في Documents/IPABackups." preferredStyle:UIAlertControllerStyleAlert]; [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; [alert addAction:[UIAlertAction actionWithTitle:@"تنزيل واستبدال" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self performDownloadGitHub]; }]]; [self presentViewController:alert animated:YES completion:nil]; } - (void)performDownloadGitHub {if(![self saveSettings])return;self.pendingGitHubAction=@"download";__weak typeof(self) weakSelf=self;[self ensureGitHubSessionForAction:@"download" then:^(NSString *token){[weakSelf performDownloadGitHubWithToken:token];}];} - (void)performDownloadGitHubWithToken:(NSString *)token {if(![self saveSettings])return; _githubClient = [[TFGitHubRepositories alloc] initWithOrigin:@"https://github.com"]; _githubStatus.text = @"جارٍ تنزيل التحديث…"; __weak typeof(self) weakSelf = self; [_githubClient downloadIPAProjectToPath:self.projectPath owner:_ownerField.text repository:_repoField.text branch:_branchField.text token:token progress:^(NSString *message) { { __strong typeof(weakSelf) strongSelf = weakSelf; if (strongSelf) strongSelf->_githubStatus.text = message; } } completion:^(BOOL ok, NSString *message) { __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_githubStatus.text = message; if (ok) { NSDictionary *config = IPAReadConfig(strongSelf.projectPath); strongSelf->_nameField.text = IPAConfigString(config, @"displayName", strongSelf.projectPath.lastPathComponent); strongSelf->_bundleField.text = IPAConfigString(config, @"bundleID", @""); strongSelf->_versionField.text = IPAConfigString(config, @"version", @"1.0"); strongSelf->_buildField.text = IPAConfigString(config, @"build", @"1"); strongSelf->_minimumField.text = IPAConfigString(config, @"minimumIOS", @"15.0"); strongSelf->_ownerField.text = IPAConfigString(config, @"githubOwner", @""); strongSelf->_repoField.text = IPAConfigString(config, @"githubRepo", @""); strongSelf->_branchField.text = IPAConfigString(config, @"githubBranch", @"main"); [strongSelf refreshIconPreview]; } IPAShowAlert(strongSelf, ok ? @"تنزيل التحديث" : @"فشل التنزيل", message); }]; } - (void)clearGitHubToken { [TFGitHubRepositories clearIPAToken]; _tokenField.text = @""; _tokenField.placeholder = @"الصق التوكن هنا"; _githubStatus.text = @"تم مسح التوكن من Keychain."; } - (void)refreshIconPreview { _iconPreview.image = [UIImage imageWithContentsOfFile:[self.projectPath stringByAppendingPathComponent:@"AppIcon.png"]]; } - (void)chooseIconSource { UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"أيقونة التطبيق" message:@"اختر أي صورة؛ سيتم قصها مربعة وتحويلها داخلياً إلى PNG." preferredStyle:UIAlertControllerStyleActionSheet]; [sheet addAction:[UIAlertAction actionWithTitle:@"الاستوديو" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { PHPickerConfiguration *configuration = [PHPickerConfiguration new]; configuration.filter = [PHPickerFilter imagesFilter]; configuration.selectionLimit = 1; PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration]; picker.delegate = self; [self presentViewController:picker animated:YES completion:nil]; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"الملفات" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self importIcon]; }]]; [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]]; sheet.popoverPresentationController.sourceView = self.view; [self presentViewController:sheet animated:YES completion:nil]; } - (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results { [picker dismissViewControllerAnimated:YES completion:nil]; PHPickerResult *result = results.firstObject; if (!result) return; if (![result.itemProvider canLoadObjectOfClass:UIImage.class]) { IPAShowAlert(self, @"صورة غير صالحة", @"تعذر قراءة الصورة المختارة من الاستوديو."); return; } __weak typeof(self) weakSelf = self; [result.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return; if ([object isKindOfClass:UIImage.class]) [strongSelf saveIconImage:(UIImage *)object]; else IPAShowAlert(strongSelf, @"صورة غير صالحة", @"تعذر قراءة الصورة المختارة من الاستوديو."); }); }]; } - (void)saveIconImage:(UIImage *)image { if (!image) return; UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1024, 1024)]; UIImage *square = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) { CGFloat scale = MAX(1024 / image.size.width, 1024 / image.size.height); CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale); [image drawInRect:CGRectMake((1024 - size.width) / 2, (1024 - size.height) / 2, size.width, size.height)]; }]; NSData *data = UIImagePNGRepresentation(square); NSError *error = nil; if (data && [data writeToFile:[self.projectPath stringByAppendingPathComponent:@"AppIcon.png"] options:NSDataWritingAtomic error:&error]) { [self refreshIconPreview]; IPAShowAlert(self, @"الأيقونة", @"تم حفظ الأيقونة بعد قصها مربعة وتحويلها إلى PNG."); } else IPAShowAlert(self, @"تعذر حفظ الأيقونة", error.localizedDescription ?: @"حدث خطأ أثناء حفظ الأيقونة."); } - (void)shareIPA {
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
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return _projects.count ? @"المشاريع" : nil; }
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
- (void)renameProjectAtPath:(NSString *)path {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"إعادة تسمية المشروع" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=path.lastPathComponent;}];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
        NSString *name=IPATrim(alert.textFields.firstObject.text?:@"");
        NSCharacterSet *invalid=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"].invertedSet;
        if(!name.length||[name isEqual:@"."]||[name isEqual:@".."]||[name rangeOfCharacterFromSet:invalid].location!=NSNotFound){IPAShowAlert(self,@"اسم غير صالح",@"استخدم اسماً صالحاً للمشروع من دون مسارات.");return;}
        NSString *destination=[path.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
        if([NSFileManager.defaultManager fileExistsAtPath:destination]){IPAShowAlert(self,@"المشروع موجود",@"اختر اسماً غير مستخدم.");return;}
        NSError *error=nil;if(![NSFileManager.defaultManager moveItemAtPath:path toPath:destination error:&error]){IPAShowAlert(self,@"تعذرت إعادة التسمية",error.localizedDescription?:@"حدث خطأ أثناء إعادة التسمية.");return;}[self reload];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)deleteProjectAtPath:(NSString *)path {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"حذف المشروع؟" message:@"سيُحذف المشروع وملفاته نهائياً." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){NSError *error=nil;if(![NSFileManager.defaultManager removeItemAtPath:path error:&error])IPAShowAlert(self,@"تعذر حذف المشروع",error.localizedDescription?:@"حدث خطأ أثناء الحذف.");[self reload];}]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)performGitHubAction:(NSString *)action projectPath:(NSString *)path {IPAProjectViewController *detail=[IPAProjectViewController new];detail.projectPath=path;detail.pendingGitHubAction=action;detail.gitHubOnly=YES;UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:detail];nav.modalPresentationStyle=UIModalPresentationFormSheet;[self presentViewController:nav animated:YES completion:nil];}
- (void)showGitHubActionsForProject:(NSString *)path {
    NSDictionary *config = IPAReadConfig(path);
    BOOL linked = IPAConfigString(config, @"githubOwner", @"").length &&
                  IPAConfigString(config, @"githubRepo", @"").length;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"GitHub" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"ربط GitHub" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [weakSelf performGitHubAction:@"link" projectPath:path];
    }]];
    if (linked) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"رفع إلى GitHub" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [weakSelf performGitHubAction:@"upload" projectPath:path];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"تنزيل التحديث" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [weakSelf performGitHubAction:@"download" projectPath:path];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *path=_projects[indexPath.row];__weak typeof(self) weakSelf=self;
    UIContextualAction *remove=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"حذف المشروع" handler:^(__unused UIContextualAction *action,__unused UIView *view,void(^completion)(BOOL)){completion(YES);[weakSelf deleteProjectAtPath:path];}];
    remove.backgroundColor=UIColor.secondaryLabelColor;
    UIContextualAction *rename=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"إعادة تسمية المشروع" handler:^(__unused UIContextualAction *action,__unused UIView *view,void(^completion)(BOOL)){completion(YES);[weakSelf renameProjectAtPath:path];}];
    rename.backgroundColor=UIColor.systemGrayColor;
    UIContextualAction *github=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"GitHub" handler:^(__unused UIContextualAction *action,__unused UIView *view,void(^completion)(BOOL)){completion(YES);[weakSelf showGitHubActionsForProject:path];}];
    github.backgroundColor=UIColor.secondaryLabelColor;
    UISwipeActionsConfiguration *configuration=[UISwipeActionsConfiguration configurationWithActions:@[remove,rename,github]];configuration.performsFirstActionWithFullSwipe=NO;return configuration;
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point {
    if(indexPath.row>=_projects.count)return nil;NSString *path=_projects[indexPath.row];__weak typeof(self) weakSelf=self;
    UIAction *open=[UIAction actionWithTitle:@"فتح المشروع" image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(__unused UIAction *action){[weakSelf openProjectAtPath:path];}];
    UIAction *rename=[UIAction actionWithTitle:@"إعادة تسمية المشروع" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__unused UIAction *action){[weakSelf renameProjectAtPath:path];}];
    UIAction *remove=[UIAction actionWithTitle:@"حذف المشروع" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__unused UIAction *action){[weakSelf deleteProjectAtPath:path];}];
    NSDictionary *config=IPAReadConfig(path);
    BOOL linked=IPAConfigString(config,@"githubOwner",@"").length&&IPAConfigString(config,@"githubRepo",@"").length;
    UIAction *link=[UIAction actionWithTitle:@"ربط GitHub" image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(__unused UIAction *action){[weakSelf performGitHubAction:@"link" projectPath:path];}];
    NSMutableArray<UIMenuElement *> *actions=[NSMutableArray arrayWithObjects:open,rename,remove,link,nil];
    if(linked){
        [actions addObject:[UIAction actionWithTitle:@"رفع إلى GitHub" image:[UIImage systemImageNamed:@"arrow.up"] identifier:nil handler:^(__unused UIAction *action){[weakSelf performGitHubAction:@"upload" projectPath:path];}]];
        [actions addObject:[UIAction actionWithTitle:@"تنزيل التحديث" image:[UIImage systemImageNamed:@"arrow.down"] identifier:nil handler:^(__unused UIAction *action){[weakSelf performGitHubAction:@"download" projectPath:path];}]];
    }
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested){return [UIMenu menuWithTitle:path.lastPathComponent children:actions];}];
}
- (void)createProject {
    UIAlertController *types=[UIAlertController alertControllerWithTitle:@"قالب مشروع IPA" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    NSArray *options=@[
        @{@"title":@"Objective-C",@"type":@"objc"},
        @{@"title":@"Objective-C++",@"type":@"objcxx"},
        @{@"title":@"C",@"type":@"c"},
        @{@"title":@"C++",@"type":@"cpp"},
        @{@"title":@"JavaScript",@"type":@"javascript"},
        @{@"title":@"لوحة مفاتيح — Objective-C",@"type":@"objc",@"keyboard":@YES},
        @{@"title":@"Swift",@"type":@"swift"},
        @{@"title":@"Dart",@"type":@"dart"}
    ];
    for (NSDictionary *option in options) {
        BOOL unsupported=[@[@"swift",@"dart"] containsObject:option[@"type"]];
        NSString *optionTitle=unsupported?[NSString stringWithFormat:@"%@ — غير مدعومة بشكل كامل في الوقت الحالي",option[@"title"]]:option[@"title"];
        UIAlertAction *languageAction=[UIAlertAction actionWithTitle:optionTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            UIAlertController *nameAlert=[UIAlertController alertControllerWithTitle:option[@"title"] message:[option[@"keyboard"] boolValue] ? @"أدخل اسم التطبيق. تنبيه: لوحة المفاتيح تستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع." : @"أدخل اسم التطبيق" preferredStyle:UIAlertControllerStyleAlert];
            [nameAlert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder=@"اسم التطبيق"; }];
            [nameAlert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
            [nameAlert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *createAction) {
                __strong typeof(weakSelf) strongSelf=weakSelf;
                if (!strongSelf) return;
                NSString *name=IPATrim(nameAlert.textFields.firstObject.text ?: @"");
                if (!name.length) { IPAShowAlert(strongSelf,@"اسم فارغ",@"أدخل اسماً للتطبيق."); return; }
                NSString *path=nil,*errorMessage=nil;
                if (IPACreateProject(name,option[@"type"],[option[@"keyboard"] boolValue],&path,&errorMessage)) {
                    [strongSelf reload];
                    UIAlertController *link = [UIAlertController alertControllerWithTitle:@"ربط المشروع بـ GitHub؟" message:nil preferredStyle:UIAlertControllerStyleAlert];
                    [link addAction:[UIAlertAction actionWithTitle:@"تخطي" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
                        [strongSelf openProjectAtPath:path];
                    }]];
                    [link addAction:[UIAlertAction actionWithTitle:@"تسجيل الدخول واختيار مستودع" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                        [strongSelf performGitHubAction:@"link" projectPath:path];
                    }]];
                    [strongSelf presentViewController:link animated:YES completion:nil];
                }
                else IPAShowAlert(strongSelf,@"تعذر إنشاء المشروع",errorMessage ?: @"خطأ غير معروف");
            }]];
            __strong typeof(weakSelf) strongSelf=weakSelf;
            if (strongSelf) [strongSelf presentViewController:nameAlert animated:YES completion:nil];
        }];
        languageAction.enabled=!unsupported;
        [types addAction:languageAction];
    }
    [types addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    types.popoverPresentationController.sourceView=self.view;
    types.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);
    [self presentViewController:types animated:YES completion:nil];
}
@end
UIViewController *TMCIPAStudioRoot(void) { return [IPAProjectListViewController new]; }
