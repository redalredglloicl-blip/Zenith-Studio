#import "IPAStudio.h"
#import "ArchiveImport.h"
#import "SDKResources.h"
#import "GitHubRepositories.h"
#import "IPAProEditor.h"
#import "Studio.h"
#import "StudioLanguage.h"
#import "RemotePatch.h"
#import "ZSSwiftSDK.h"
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
#include <unistd.h>
#include <errno.h>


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
static BOOL IPACopyTree(NSString *sourceRoot, NSString *destinationRoot, BOOL projectRoot, NSString *executableName, NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:sourceRoot];
    NSString *relative = nil;
    NSSet *sourceExtensions = [NSSet setWithArray:@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"h", @"hh", @"hpp", @"swift"]];
    while ((relative = [enumerator nextObject])) {
        NSString *first = relative.pathComponents.firstObject.lowercaseString;
        if (projectRoot && (([@[@"output", @".ipa-build", @".git", @"resources", @"keyboard", @"extensions", @"frameworks", @"libraries"] containsObject:first] || [relative.pathComponents.firstObject isEqual:@"لوحة مفاتيح"]) || [first hasPrefix:@"."])) {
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
        if (projectRoot && ([@[@"IPAProject.json", @"README.md", @"entitlements.plist"] containsObject:name] || [sourceExtensions containsObject:extension])) continue;
        if ([relative containsString:@".xcassets/"] || [relative hasSuffix:@".xcassets"]) { [enumerator skipDescendants]; continue; }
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

// MARK: - Build 79: per-project compile/link settings
// IPAProject.json (and Extension.json) may carry "defines",
// "includePaths", "compilerFlags" and "linkerFlags" as string lists
// (a comma-separated string is also accepted). Everything is
// allowlisted and shell metacharacters are rejected: these values end
// up as compiler/linker arguments, never in a shell, but a pasted
// "-o /etc/passwd" or "$(...)" must fail loudly instead of silently
// changing the build. Include paths are project-relative only.
static NSArray<NSString *> *IPAConfigStringList(NSDictionary *config,
                                                NSString *key) {
    id value = config[key];
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value)
            if ([item isKindOfClass:NSString.class] &&
                [IPATrim(item) length])
                [items addObject:IPATrim(item)];
    } else if ([value isKindOfClass:NSString.class]) {
        for (NSString *item in [value componentsSeparatedByCharactersInSet:
                 [NSCharacterSet characterSetWithCharactersInString:@",\n"]])
            if ([IPATrim(item) length]) [items addObject:IPATrim(item)];
    }
    return items;
}
static BOOL IPAFlagTextIsClean(NSString *value) {
    if (!value.length) return NO;
    NSCharacterSet *bad = [NSCharacterSet
        characterSetWithCharactersInString:@";&|$`<>(){}*?~#'\"\\ \t\r\n"];
    return [value rangeOfCharacterFromSet:bad].location == NSNotFound;
}
static BOOL IPAValidDefine(NSString *value) {
    if (!IPAFlagTextIsClean(value)) return NO;
    NSRange equal = [value rangeOfString:@"="];
    NSString *name = equal.location == NSNotFound
        ? value : [value substringToIndex:equal.location];
    if (!name.length) return NO;
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        BOOL ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                  c == '_' || (i && c >= '0' && c <= '9');
        if (!ok) return NO;
    }
    if (equal.location != NSNotFound) {
        NSString *rest = [value substringFromIndex:equal.location + 1];
        if (!rest.length) return NO;
        NSCharacterSet *allowed = [NSCharacterSet
            characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
                 "0123456789_.-+/:@,"];
        if ([rest rangeOfCharacterFromSet:allowed.invertedSet].location
                != NSNotFound)
            return NO;
    }
    return YES;
}
static BOOL IPAValidRelativeInclude(NSString *value) {
    if (!IPAFlagTextIsClean(value) || [value isAbsolutePath] ||
        [value hasPrefix:@"~"])
        return NO;
    for (NSString *part in value.pathComponents)
        if ([part isEqualToString:@".."]) return NO;
    NSCharacterSet *allowed = [NSCharacterSet
        characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
             "0123456789_.-+/"];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location
        == NSNotFound;
}
static BOOL IPAValidLinkName(NSString *value) {
    if (!IPAFlagTextIsClean(value) ||
        [value containsString:@"/"])
        return NO;
    NSCharacterSet *allowed = [NSCharacterSet
        characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
             "0123456789_+.-"];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location
        == NSNotFound;
}
// Validated clang arguments from defines/includePaths/compilerFlags,
// or nil with an Arabic error naming the rejected entry.
static NSArray<NSString *> *IPAProjectCompileArguments(
        NSDictionary *config, NSString *projectPath,
        NSString **errorMessage) {
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    for (NSString *define in IPAConfigStringList(config, @"defines")) {
        if (!IPAValidDefine(define)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعريف غير صالح في defines: %@ (المسموح: NAME أو NAME=value).",
                define];
            return nil;
        }
        [arguments addObject:[@"-D" stringByAppendingString:define]];
    }
    for (NSString *include in IPAConfigStringList(config, @"includePaths")) {
        if (!IPAValidRelativeInclude(include)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"مسار تضمين غير صالح في includePaths: %@ (يجب أن يكون نسبياً داخل المشروع).",
                include];
            return nil;
        }
        [arguments addObjectsFromArray:@[@"-I",
            [projectPath stringByAppendingPathComponent:include]]];
    }
    NSArray<NSString *> *flags = IPAConfigStringList(config, @"compilerFlags");
    NSSet *exact = [NSSet setWithArray:@[@"-fobjc-arc", @"-fno-objc-arc",
        @"-fapplication-extension", @"-fno-application-extension",
        @"-fblocks", @"-fno-blocks", @"-fexceptions", @"-fno-exceptions",
        @"-fcxx-exceptions", @"-fno-cxx-exceptions"]];
    NSSet *standards = [NSSet setWithArray:@[@"-std=gnu17", @"-std=c17",
        @"-std=gnu11", @"-std=c11", @"-std=gnu++17", @"-std=c++17",
        @"-std=gnu++14", @"-std=c++14"]];
    for (NSUInteger i = 0; i < flags.count; i++) {
        NSString *flag = flags[i];
        if ([exact containsObject:flag] || [standards containsObject:flag]) {
            [arguments addObject:flag];
        } else if ([flag hasPrefix:@"-D"] &&
                   IPAValidDefine([flag substringFromIndex:2])) {
            [arguments addObject:flag];
        } else if ([flag hasPrefix:@"-I"] && flag.length > 2 &&
                   IPAValidRelativeInclude([flag substringFromIndex:2])) {
            [arguments addObjectsFromArray:@[@"-I",
                [projectPath stringByAppendingPathComponent:
                    [flag substringFromIndex:2]]]];
        } else if ([flag isEqualToString:@"-I"] && i + 1 < flags.count &&
                   IPAValidRelativeInclude(flags[i + 1])) {
            [arguments addObjectsFromArray:@[@"-I",
                [projectPath stringByAppendingPathComponent:flags[++i]]]];
        } else if ([flag hasPrefix:@"-Wno-"] &&
                   IPAValidLinkName([flag substringFromIndex:5])) {
            [arguments addObject:flag];
        } else if (flag.length == 3 && [flag hasPrefix:@"-O"] &&
                   [@"0123sz" containsString:[flag substringFromIndex:2]]) {
            [arguments addObject:flag];
        } else {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"علم مترجم غير مسموح في compilerFlags: %@ (المسموح: -D و-I نسبي و-Wno- و-fobjc-arc/-fno-objc-arc و-fapplication-extension و-std و-O).",
                flag];
            return nil;
        }
    }
    return arguments;
}
// Validated linker arguments from linkerFlags, or nil with an error.
static NSArray<NSString *> *IPAProjectLinkArguments(
        NSDictionary *config, NSString **errorMessage) {
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    NSArray<NSString *> *flags = IPAConfigStringList(config, @"linkerFlags");
    NSSet *rpaths = [NSSet setWithArray:@[@"@executable_path/Frameworks",
        @"@executable_path/../../Frameworks", @"/usr/lib/swift"]];
    for (NSUInteger i = 0; i < flags.count; i++) {
        NSString *flag = flags[i];
        if ([flag hasPrefix:@"-Wl,-needed_framework,"] &&
            IPAValidLinkName([flag substringFromIndex:22])) {
            [arguments addObject:flag];
        } else if ([flag hasPrefix:@"-Wl,-rpath,"] &&
                   [rpaths containsObject:[flag substringFromIndex:11]]) {
            [arguments addObject:flag];
        } else if ([flag isEqualToString:@"-needed_framework"] &&
                   i + 1 < flags.count && IPAValidLinkName(flags[i + 1])) {
            [arguments addObjectsFromArray:@[flag, flags[++i]]];
        } else if ([flag isEqualToString:@"-weak_framework"] &&
                   i + 1 < flags.count && IPAValidLinkName(flags[i + 1])) {
            [arguments addObjectsFromArray:@[flag, flags[++i]]];
        } else if ([flag isEqualToString:@"-framework"] &&
                   i + 1 < flags.count && IPAValidLinkName(flags[i + 1])) {
            [arguments addObjectsFromArray:@[flag, flags[++i]]];
        } else if ([flag hasPrefix:@"-l"] && flag.length > 2 &&
                   IPAValidLinkName([flag substringFromIndex:2])) {
            [arguments addObject:flag];
        } else {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"علم رابط غير مسموح في linkerFlags: %@ (المسموح: -Wl,-needed_framework,NAME و-needed_framework NAME و-weak_framework NAME و-framework NAME و-lNAME و-Wl,-rpath لمسارات معروفة).",
                flag];
            return nil;
        }
    }
    return arguments;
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
        // Swift: `import X` (also @testable import / import struct X.Y).
        if ([source.pathExtension.lowercaseString isEqual:@"swift"]) {
            NSRegularExpression *swiftImports = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:@\\w+\\s+)?import\\s+(?:(?:struct|class|enum|protocol|typealias|func|var|let)\\s+)?([A-Za-z_]\\w*)" options:0 error:nil];
            [swiftImports enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
                NSString *name=IPANormalizeFrameworkName([text substringWithRange:[match rangeAtIndex:1]]);
                if([known containsObject:name])[detected addObject:name];
            }];
        }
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
static uint32_t IPACRC32Update(uint32_t crc, const uint8_t *bytes,
                               NSUInteger length) {
    static uint32_t table[256]; static BOOL ready = NO;
    if (!ready) { for (uint32_t i = 0; i < 256; i++) { uint32_t c = i; for (int k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320U ^ (c >> 1)) : (c >> 1); table[i] = c; } ready = YES; }
    for (NSUInteger i = 0; i < length; i++)
        crc = table[(crc ^ bytes[i]) & 0xff] ^ (crc >> 8);
    return crc;
}
static BOOL IPAWriteAll(NSOutputStream *stream, const void *bytes,
                        NSUInteger length) {
    const uint8_t *cursor = bytes;
    while (length) {
        NSInteger written = [stream write:cursor maxLength:length];
        if (written <= 0) return NO;
        cursor += written;
        length -= (NSUInteger)written;
    }
    return YES;
}
// Streaming IPA writer (build 75 payload carry): the old writer held
// the whole IPA plus each file in RAM, which cannot carry a ~460 MB
// self-build payload on device. Files stream in 1 MB chunks (CRC pass
// then copy pass); only the central directory stays in memory.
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
    [fm removeItemAtPath:zipPath error:nil];
    NSOutputStream *zip = [NSOutputStream outputStreamToFileAtPath:zipPath
                                                            append:NO];
    [zip open];
    NSMutableData *central = [NSMutableData data];
    uint64_t offset = 0;
    // Heap buffer: a 1 MB stack array overflowed the 544 KB GCD
    // thread stack (build 76 crash in IPAWriteCodeResources).
    NSMutableData *bufferData = [NSMutableData dataWithLength:1024 * 1024];
    uint8_t *buffer = bufferData.mutableBytes;
    for (NSString *rel in relativeFiles) {
        NSString *full = [payloadPath stringByAppendingPathComponent:rel];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        uint64_t fileSize = [attrs fileSize];
        if (fileSize > 0xffffffffULL || offset > 0xffffffffULL) {
            [zip close];
            *errorMessage = @"الحزمة أكبر من حد ZIP الحالي (4 GB).";
            return NO;
        }
        uint32_t permissions = [attrs[NSFilePosixPermissions] unsignedIntValue];
        if (!permissions) permissions = 0644;
        uint32_t external = (0100000U | permissions) << 16;
        // CRC pass, streamed.
        NSInputStream *input = [NSInputStream inputStreamWithFileAtPath:full];
        if (!input) { [zip close]; *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف: %@", rel]; return NO; }
        [input open];
        uint32_t crc = 0xffffffffU;
        NSInteger read = 0;
        while ((read = [input read:buffer maxLength:bufferData.length]) > 0)
            crc = IPACRC32Update(crc, buffer, (NSUInteger)read);
        [input close];
        if (read < 0) { [zip close]; *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف: %@", rel]; return NO; }
        crc ^= 0xffffffffU;
        NSString *entryName = [@"Payload" stringByAppendingPathComponent:rel];
        NSData *nameData = [entryName dataUsingEncoding:NSUTF8StringEncoding];
        NSMutableData *header = [NSMutableData data];
        IPAAppendLE32(header, 0x04034b50U); IPAAppendLE16(header, 20); IPAAppendLE16(header, 0x0800);
        IPAAppendLE16(header, 0); IPAAppendLE16(header, 0); IPAAppendLE16(header, 0x21);
        IPAAppendLE32(header, crc); IPAAppendLE32(header, (uint32_t)fileSize); IPAAppendLE32(header, (uint32_t)fileSize);
        IPAAppendLE16(header, (uint16_t)nameData.length); IPAAppendLE16(header, 0);
        [header appendData:nameData];
        if (!IPAWriteAll(zip, header.bytes, header.length)) {
            [zip close]; *errorMessage = @"تعذر كتابة IPA (مساحة التخزين؟).";
            return NO;
        }
        uint32_t entryOffset = (uint32_t)offset;
        offset += header.length;
        input = [NSInputStream inputStreamWithFileAtPath:full];
        [input open];
        while ((read = [input read:buffer maxLength:bufferData.length]) > 0) {
            if (!IPAWriteAll(zip, buffer, (NSUInteger)read)) {
                [input close]; [zip close];
                *errorMessage = @"تعذر كتابة IPA (مساحة التخزين؟).";
                return NO;
            }
            offset += (uint64_t)read;
        }
        [input close];
        if (read < 0) { [zip close]; *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف: %@", rel]; return NO; }
        IPAAppendLE32(central, 0x02014b50U); IPAAppendLE16(central, 0x031e); IPAAppendLE16(central, 20);
        IPAAppendLE16(central, 0x0800); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0x21);
        IPAAppendLE32(central, crc); IPAAppendLE32(central, (uint32_t)fileSize); IPAAppendLE32(central, (uint32_t)fileSize);
        IPAAppendLE16(central, (uint16_t)nameData.length); IPAAppendLE16(central, 0); IPAAppendLE16(central, 0);
        IPAAppendLE16(central, 0); IPAAppendLE16(central, 0); IPAAppendLE32(central, external); IPAAppendLE32(central, entryOffset);
        [central appendData:nameData];
    }
    uint32_t centralOffset = (uint32_t)offset;
    NSMutableData *tail = [NSMutableData data];
    [tail appendData:central];
    IPAAppendLE32(tail, 0x06054b50U); IPAAppendLE16(tail, 0); IPAAppendLE16(tail, 0);
    IPAAppendLE16(tail, (uint16_t)relativeFiles.count); IPAAppendLE16(tail, (uint16_t)relativeFiles.count);
    IPAAppendLE32(tail, (uint32_t)central.length); IPAAppendLE32(tail, centralOffset); IPAAppendLE16(tail, 0);
    BOOL ok = IPAWriteAll(zip, tail.bytes, tail.length);
    [zip close];
    if (!ok) { *errorMessage = @"تعذر كتابة IPA (مساحة التخزين؟)."; return NO; }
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
        // Streamed hashing (build 75 payload): never load a whole
        // 187 MB framework just to hash it.
        unsigned char sha1[CC_SHA1_DIGEST_LENGTH];
        unsigned char sha256[CC_SHA256_DIGEST_LENGTH];
        {
            NSInputStream *input =
                [NSInputStream inputStreamWithFileAtPath:full];
            if (!input) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف أثناء إنشاء CodeResources: %@", relative];
                return NO;
            }
            [input open];
            CC_SHA1_CTX sha1Context; CC_SHA1_Init(&sha1Context);
            CC_SHA256_CTX sha256Context; CC_SHA256_Init(&sha256Context);
            NSMutableData *bufferData = [NSMutableData dataWithLength:1024 * 1024];
            uint8_t *buffer = bufferData.mutableBytes;
            NSInteger read = 0;
            while ((read = [input read:buffer
                             maxLength:bufferData.length]) > 0) {
                CC_SHA1_Update(&sha1Context, buffer, (CC_LONG)read);
                CC_SHA256_Update(&sha256Context, buffer, (CC_LONG)read);
            }
            [input close];
            if (read < 0) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"تعذر قراءة الملف أثناء إنشاء CodeResources: %@", relative];
                return NO;
            }
            CC_SHA1_Final(sha1, &sha1Context);
            CC_SHA256_Final(sha256, &sha256Context);
        }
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
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 || header.filetype != MH_EXECUTE) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ليس تطبيق arm64 صالحاً.";
        return NO;
    }
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    NSUInteger dyldCommandOffset = NSNotFound;
    NSUInteger linkeditCommandOffset = NSNotFound;
    NSUInteger signatureCommandOffset = NSNotFound;
    struct linkedit_data_command signatureCommand = {0};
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
            if (strcmp(name, "__LINKEDIT") == 0) linkeditCommandOffset = offset;
        } else if (command.cmd == LC_DYLD_INFO_ONLY && command.cmdsize >= sizeof(struct dyld_info_command)) {
            dyldCommandOffset = offset;
            memcpy(&dyldInfo, bytes + offset, sizeof(dyldInfo));
        } else if (command.cmd == LC_DYLD_CHAINED_FIXUPS) {
            hasChained = YES;
        } else if (command.cmd == LC_CODE_SIGNATURE && command.cmdsize >= sizeof(struct linkedit_data_command)) {
            signatureCommandOffset = offset;
            memcpy(&signatureCommand, bytes + offset, sizeof(signatureCommand));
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
        BOOL blobFitsRegion = regionStart && regionEnd <= data.length &&
            blobSize <= regionEnd - regionStart &&
            !(dyldInfo.export_off && dyldInfo.export_off < regionStart + blobSize);
        uint32_t blobOffset = regionStart;
        if (!blobFitsRegion) {
            // Grow: blob takes the signature's place at EOF, signature
            // moves after it. Only when LINKEDIT+signature end at EOF.
            NSDictionary *linkeditSegment = nil;
            for (NSDictionary *segment in segments)
                if ([segment[@"name"] isEqualToString:@"__LINKEDIT"]) linkeditSegment = segment;
            uint64_t linkeditEnd = linkeditSegment ?
                [linkeditSegment[@"fileoff"] unsignedLongLongValue] +
                [linkeditSegment[@"filesize"] unsignedLongLongValue] : 0;
            if (!regionStart || regionEnd > data.length ||
                linkeditCommandOffset == NSNotFound ||
                signatureCommandOffset == NSNotFound ||
                !signatureCommand.dataoff || !signatureCommand.datasize ||
                (uint64_t)signatureCommand.dataoff + signatureCommand.datasize != data.length ||
                linkeditEnd != data.length) {
                if (errorMessage) *errorMessage = @"تعذر تحويل إصلاحات dyld إلى chained fixups: لا توجد مساحة كافية داخل الملف التنفيذي.";
                return NO;
            }
            blobOffset = (signatureCommand.dataoff + 7) & ~7U;
            uint32_t newSignatureOffset = (blobOffset + blobSize + 15) & ~15U;
            NSData *signatureBytes = [data subdataWithRange:
                NSMakeRange(signatureCommand.dataoff, signatureCommand.datasize)];
            [data setLength:newSignatureOffset + signatureCommand.datasize];
            bytes = data.mutableBytes;
            memset(bytes + signatureCommand.dataoff, 0,
                   newSignatureOffset - signatureCommand.dataoff);
            memcpy(bytes + newSignatureOffset, signatureBytes.bytes,
                   signatureBytes.length);
            struct linkedit_data_command movedSignature = signatureCommand;
            movedSignature.dataoff = newSignatureOffset;
            memcpy(bytes + signatureCommandOffset, &movedSignature,
                   sizeof(movedSignature));
            struct segment_command_64 linkedit;
            memcpy(&linkedit, bytes + linkeditCommandOffset, sizeof(linkedit));
            linkedit.filesize += newSignatureOffset - signatureCommand.dataoff;
            uint64_t alignedVMSize = (linkedit.filesize + 0x3fffULL) & ~0x3fffULL;
            if (alignedVMSize > linkedit.vmsize) linkedit.vmsize = alignedVMSize;
            memcpy(bytes + linkeditCommandOffset, &linkedit, sizeof(linkedit));
            // Point the CodeDirectory codeLimit at the moved signature so
            // the later signature-space reservation refreshes page hashes
            // over the whole grown file.
            uint8_t *superBlob = bytes + newSignatureOffset;
            if (signatureCommand.datasize >= 12 &&
                IPAReadBE32(superBlob) == 0xfade0cc0U) {
                uint32_t slotCount = IPAReadBE32(superBlob + 8);
                if (slotCount <= 64 &&
                    12 + (uint64_t)slotCount * 8 <= signatureCommand.datasize) {
                    for (uint32_t slot = 0; slot < slotCount; slot++) {
                        uint8_t *entry = superBlob + 12 + slot * 8;
                        if (IPAReadBE32(entry) != 0) continue;
                        uint32_t cdOffset = IPAReadBE32(entry + 4);
                        if (cdOffset <= signatureCommand.datasize &&
                            signatureCommand.datasize - cdOffset >= 44 &&
                            IPAReadBE32(superBlob + cdOffset) == 0xfade0c02U) {
                            uint8_t *codeLimitField = superBlob + cdOffset + 32;
                            codeLimitField[0] = (newSignatureOffset >> 24) & 0xff;
                            codeLimitField[1] = (newSignatureOffset >> 16) & 0xff;
                            codeLimitField[2] = (newSignatureOffset >> 8) & 0xff;
                            codeLimitField[3] = newSignatureOffset & 0xff;
                        }
                        break;
                    }
                }
            }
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
        memcpy(bytes + blobOffset, blobBytes, blobSize);
        // Replace LC_DYLD_INFO_ONLY (48 bytes) with the two 16-byte
        // linkedit commands and shift the remaining load commands up.
        struct linkedit_data_command chained = {LC_DYLD_CHAINED_FIXUPS, 16, blobOffset, blobSize};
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
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64 || (header.filetype != MH_EXECUTE && header.filetype != MH_DYLIB)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج ليس تطبيق arm64 صالحاً.";
        return NO;
    }
    NSUInteger signatureCommandOffset = NSNotFound;
    NSUInteger linkeditCommandOffset = NSNotFound;
    struct linkedit_data_command signature = {0};
    struct segment_command_64 linkedit = {0};
    uint64_t firstSegmentDataOffset = UINT64_MAX;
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
            if (segment.fileoff > 0 && segment.filesize > 0 &&
                segment.fileoff < firstSegmentDataOffset)
                firstSegmentDataOffset = segment.fileoff;
        }
        offset += command.cmdsize;
    }
    if (linkeditCommandOffset == NSNotFound) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج بلا موضع توقيع LC_CODE_SIGNATURE أو مقطع __LINKEDIT.";
        return NO;
    }
    if (signatureCommandOffset == NSNotFound) {
        // Embedded dylibs built elsewhere may carry no signature command
        // at all (device warning for libZenithTest.dylib). Synthesize an
        // ad-hoc placeholder: append a minimal SuperBlob+CodeDirectory at
        // EOF inside __LINKEDIT and add LC_CODE_SIGNATURE in the headerpad
        // slack after the load commands, so the signer has room to write.
        NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
        uint64_t linkeditEnd = linkedit.fileoff + linkedit.filesize;
        if (linkeditEnd != data.length || commandsEnd + 16 > data.length ||
            commandsEnd + 16 > firstSegmentDataOffset ||
            memcmp(bytes + commandsEnd, "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0", 16) != 0) {
            if (errorMessage) *errorMessage = @"الملف التنفيذي الناتج بلا موضع توقيع LC_CODE_SIGNATURE أو مقطع __LINKEDIT.";
            return NO;
        }
        uint32_t pageSize = 0x4000;
        uint32_t codeSlots = (uint32_t)((data.length + pageSize - 1) / pageSize);
        uint32_t hashOffset = 88;
        uint32_t cdLength = hashOffset + codeSlots * CC_SHA256_DIGEST_LENGTH;
        uint32_t superLength = 20 + cdLength;
        uint32_t signatureOffset = (uint32_t)data.length;
        [data increaseLengthBy:superLength];
        bytes = data.mutableBytes;
        uint8_t *superBlob = bytes + signatureOffset;
        memset(superBlob, 0, superLength);
        uint8_t *cd = superBlob + 20;
        // SuperBlob header + one CodeDirectory slot (big-endian fields).
        #define IPAWriteBE32At(ptr, val) do { uint32_t _v = (val); (ptr)[0]=(_v>>24)&0xff; (ptr)[1]=(_v>>16)&0xff; (ptr)[2]=(_v>>8)&0xff; (ptr)[3]=_v&0xff; } while (0)
        IPAWriteBE32At(superBlob, 0xfade0cc0U);
        IPAWriteBE32At(superBlob + 4, superLength);
        IPAWriteBE32At(superBlob + 8, 1);
        IPAWriteBE32At(superBlob + 12, 0);
        IPAWriteBE32At(superBlob + 16, 20);
        IPAWriteBE32At(cd, 0xfade0c02U);
        IPAWriteBE32At(cd + 4, cdLength);
        IPAWriteBE32At(cd + 8, 0x20400U); // version
        IPAWriteBE32At(cd + 12, 0x2U);    // flags: ad-hoc
        IPAWriteBE32At(cd + 16, hashOffset);
        IPAWriteBE32At(cd + 20, 0);       // identOffset
        IPAWriteBE32At(cd + 24, 0);       // specialSlots
        IPAWriteBE32At(cd + 28, codeSlots);
        IPAWriteBE32At(cd + 32, signatureOffset); // codeLimit
        cd[36] = CC_SHA256_DIGEST_LENGTH;
        cd[37] = 2;                       // SHA-256
        cd[38] = 0;                       // platform
        cd[39] = 14;                      // pageSize 2^14
        for (uint32_t page = 0; page < codeSlots; page++) {
            uint64_t start = (uint64_t)page * pageSize;
            uint32_t length = (uint32_t)MIN((uint64_t)pageSize,
                                            signatureOffset - start);
            CC_SHA256(bytes + start, length,
                      cd + hashOffset + (uint64_t)page * CC_SHA256_DIGEST_LENGTH);
        }
        struct linkedit_data_command created = {LC_CODE_SIGNATURE, 16,
                                                signatureOffset, superLength};
        memcpy(bytes + commandsEnd, &created, sizeof(created));
        header.ncmds += 1;
        header.sizeofcmds += 16;
        memcpy(bytes, &header, sizeof(header));
        struct segment_command_64 grownLinkedit = linkedit;
        grownLinkedit.filesize += superLength;
        uint64_t aligned = (grownLinkedit.filesize + 0x3fffULL) & ~0x3fffULL;
        if (aligned > grownLinkedit.vmsize) grownLinkedit.vmsize = aligned;
        memcpy(bytes + linkeditCommandOffset, &grownLinkedit,
               sizeof(grownLinkedit));
        // Fall through: normal padding below grows this to full room.
        signatureCommandOffset = commandsEnd;
        signature = created;
        linkedit = grownLinkedit;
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
    // Legacy AppDelegate-window apps: the injected scene manifest makes
    // UIKit connect a scene, so the app delegate's own window (created in
    // didFinishLaunching, not attached to any scene) never displays and
    // the user sees a black screen. Attach that very window to the
    // connecting scene instead of moving its root view controller into a
    // new window; retry on activation in case the legacy window appears
    // after connection.
    NSString *body =
        @"#import <UIKit/UIKit.h>\n"
        @"@interface %1$@ : UIResponder <UIWindowSceneDelegate>\n"
        @"@property(nonatomic,strong) UIWindow *window;\n"
        @"@end\n"
        @"@implementation %1$@\n"
        @"- (UIWindow *)zenithLegacyWindow {\n"
        @"    id appDelegate = UIApplication.sharedApplication.delegate;\n"
        @"    if ([appDelegate respondsToSelector:@selector(window)]) {\n"
        @"        UIWindow *window = [appDelegate window];\n"
        @"        if (window.rootViewController) return window;\n"
        @"    }\n"
        @"    for (UIWindow *window in UIApplication.sharedApplication.windows) {\n"
        @"        if (window.rootViewController && window != self.window) return window;\n"
        @"    }\n"
        @"    return nil;\n"
        @"}\n"
        @"- (void)zenithAttachToScene:(UIWindowScene *)scene {\n"
        @"    UIWindow *legacyWindow = [self zenithLegacyWindow];\n"
        @"    if (legacyWindow) {\n"
        @"        legacyWindow.windowScene = scene;\n"
        @"        legacyWindow.frame = scene.coordinateSpace.bounds;\n"
        @"        self.window = legacyWindow;\n"
        @"    } else if (!self.window) {\n"
        @"        self.window = [[UIWindow alloc] initWithWindowScene:scene];\n"
        @"        UIViewController *root = [UIViewController new];\n"
        @"        root.view.backgroundColor = UIColor.systemBackgroundColor;\n"
        @"        self.window.rootViewController = root;\n"
        @"    } else {\n"
        @"        self.window.windowScene = scene;\n"
        @"    }\n"
        @"    id appDelegate = UIApplication.sharedApplication.delegate;\n"
        @"    if ([appDelegate respondsToSelector:@selector(setWindow:)]) [appDelegate setWindow:self.window];\n"
        @"    [self.window makeKeyAndVisible];\n"
        @"}\n"
        @"- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {\n"
        @"    if (![scene isKindOfClass:UIWindowScene.class]) return;\n"
        @"    [self zenithAttachToScene:(UIWindowScene *)scene];\n"
        @"}\n"
        @"- (void)sceneDidBecomeActive:(UIScene *)scene {\n"
        @"    if (![scene isKindOfClass:UIWindowScene.class]) return;\n"
        @"    if (!self.window.rootViewController || [self zenithLegacyWindow])\n"
        @"        [self zenithAttachToScene:(UIWindowScene *)scene];\n"
        @"    else [self.window makeKeyAndVisible];\n"
        @"}\n"
        @"@end\n";
    return [NSString stringWithFormat:body, className];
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
        if (progress) progress([NSString stringWithFormat:@"تجميع لوحة المفاتيح %lu/%lu", (unsigned long)(index + 1), (unsigned long)sources.count], 0.90 + 0.03 * ((double)(index + 1) / MAX(1, (double)sources.count)));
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

// MARK: - Build 74: embedded frameworks, entitlements, generic extensions
// Phase 1 of building Studio inside Studio: a project may now carry
// Frameworks/ (embedded .framework/.dylib, linked and copied into
// <App>.app/Frameworks), Libraries/ (static .a linked, not embedded),
// Extensions/<Name>/ (generic ObjC/C/C++ app extensions built into
// PlugIns/<Name>.appex, like the keyboard path but configurable through
// Extension.json), entitlements (config "entitlements" dict or a root
// entitlements.plist, embedded as the XML entitlements blob in the
// placeholder signature), a Swift bridging header, and a precompiled
// Assets.car with config "iconName". Swift extensions, install-name
// rewriting, actool/ibtool and package managers remain later phases
// (docs/SELF_BUILD.md).

static void IPAWriteBE32(uint8_t *p, uint32_t v) {
    p[0] = (v >> 24) & 0xff; p[1] = (v >> 16) & 0xff;
    p[2] = (v >> 8) & 0xff; p[3] = v & 0xff;
}

// Embed XML entitlements as CSSLOT_ENTITLEMENTS (5) in the ad-hoc
// SuperBlob, inside the 64 KB signature room reserved earlier. The
// CodeDirectory blob is copied verbatim (its page hashes and codeLimit
// stay valid); the external signer may still replace entitlements from
// its provisioning profile, exactly as with an Xcode-built app.
static BOOL IPAEmbedEntitlements(NSString *path, NSDictionary *entitlements,
                                 NSString **errorMessage) {
    if (!entitlements.count) return YES;
    NSError *error = nil;
    NSData *xml = [NSPropertyListSerialization
        dataWithPropertyList:entitlements
                      format:NSPropertyListXMLFormat_v1_0
                     options:0 error:&error];
    if (!xml) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"تعذر ترميز الاستحقاقات: %@", error.localizedDescription ?: @""];
        return NO;
    }
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:path];
    if (data.length < sizeof(struct mach_header_64)) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي ناقص؛ تعذر تضمين الاستحقاقات.";
        return NO;
    }
    uint8_t *bytes = data.mutableBytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64) {
        if (errorMessage) *errorMessage = @"الملف التنفيذي ليس arm64؛ تعذر تضمين الاستحقاقات.";
        return NO;
    }
    struct linkedit_data_command signature = {0};
    BOOL foundSignature = NO;
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) break;
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) break;
        if (command.cmd == LC_CODE_SIGNATURE &&
            command.cmdsize >= sizeof(struct linkedit_data_command)) {
            memcpy(&signature, bytes + offset, sizeof(signature));
            foundSignature = YES;
        }
        offset += command.cmdsize;
    }
    if (!foundSignature || signature.dataoff > data.length ||
        signature.datasize > data.length - signature.dataoff ||
        signature.datasize < 12) {
        if (errorMessage) *errorMessage = @"لا موضع توقيع صالح لتضمين الاستحقاقات.";
        return NO;
    }
    uint8_t *superBlob = bytes + signature.dataoff;
    if (IPAReadBE32(superBlob) != 0xfade0cc0U) { // CSMAGIC_EMBEDDED_SIGNATURE
        if (errorMessage) *errorMessage = @"بنية التوقيع غير معروفة؛ تعذر تضمين الاستحقاقات.";
        return NO;
    }
    uint32_t slotCount = IPAReadBE32(superBlob + 8);
    if (slotCount > 64 || 12 + (uint64_t)slotCount * 8 > signature.datasize) {
        if (errorMessage) *errorMessage = @"بنية التوقيع تالفة؛ تعذر تضمين الاستحقاقات.";
        return NO;
    }
    // Collect existing blobs (except any old entitlements slot).
    NSMutableArray<NSNumber *> *slotTypes = [NSMutableArray array];
    NSMutableArray<NSData *> *slotBlobs = [NSMutableArray array];
    for (uint32_t slot = 0; slot < slotCount; slot++) {
        uint8_t *entry = superBlob + 12 + slot * 8;
        uint32_t type = IPAReadBE32(entry);
        uint32_t blobOffset = IPAReadBE32(entry + 4);
        if (type == 5) continue; // CSSLOT_ENTITLEMENTS, replaced below
        if (blobOffset > signature.datasize ||
            signature.datasize - blobOffset < 8) {
            if (errorMessage) *errorMessage = @"بنية التوقيع تالفة؛ تعذر تضمين الاستحقاقات.";
            return NO;
        }
        uint32_t blobLength = IPAReadBE32(superBlob + blobOffset + 4);
        if (blobLength < 8 || blobLength > signature.datasize - blobOffset) {
            if (errorMessage) *errorMessage = @"بنية التوقيع تالفة؛ تعذر تضمين الاستحقاقات.";
            return NO;
        }
        [slotTypes addObject:@(type)];
        [slotBlobs addObject:[NSData dataWithBytes:superBlob + blobOffset
                                            length:blobLength]];
    }
    NSMutableData *entitlementsBlob = [NSMutableData dataWithLength:8];
    IPAWriteBE32(entitlementsBlob.mutableBytes, 0xfade7171U); // CSMAGIC_ENTITLEMENTS
    IPAWriteBE32((uint8_t *)entitlementsBlob.mutableBytes + 4,
                 (uint32_t)(8 + xml.length));
    [entitlementsBlob appendData:xml];
    // Insert keeping slot types ascending, as codesign emits them.
    NSUInteger insertAt = slotTypes.count;
    for (NSUInteger i = 0; i < slotTypes.count; i++)
        if (slotTypes[i].unsignedIntValue > 5) { insertAt = i; break; }
    [slotTypes insertObject:@5 atIndex:insertAt];
    [slotBlobs insertObject:entitlementsBlob atIndex:insertAt];
    uint32_t newCount = (uint32_t)slotTypes.count;
    uint64_t total = 12 + (uint64_t)newCount * 8;
    for (NSData *blob in slotBlobs) total += (blob.length + 15) & ~15ULL;
    if (total > signature.datasize) {
        if (errorMessage) *errorMessage = @"الاستحقاقات أكبر من مساحة التوقيع المحجوزة.";
        return NO;
    }
    memset(superBlob, 0, signature.datasize);
    IPAWriteBE32(superBlob, 0xfade0cc0U);
    IPAWriteBE32(superBlob + 4, (uint32_t)total);
    IPAWriteBE32(superBlob + 8, newCount);
    uint32_t cursor = 12 + newCount * 8;
    for (NSUInteger i = 0; i < slotTypes.count; i++) {
        NSData *blob = slotBlobs[i];
        uint8_t *entry = superBlob + 12 + i * 8;
        IPAWriteBE32(entry, slotTypes[i].unsignedIntValue);
        IPAWriteBE32(entry + 4, cursor);
        memcpy(superBlob + cursor, blob.bytes, blob.length);
        cursor += (uint32_t)((blob.length + 15) & ~15ULL);
    }
    if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"تعذر كتابة الاستحقاقات: %@", error.localizedDescription ?: @""];
        return NO;
    }
    return YES;
}

// Entitlements for the host: config "entitlements" dictionary, else a
// root entitlements.plist file. Returns nil when neither exists.
static NSDictionary *IPAProjectEntitlements(NSDictionary *config,
                                            NSString *projectPath,
                                            NSString **errorMessage) {
    id value = config[@"entitlements"];
    if ([value isKindOfClass:NSDictionary.class]) {
        for (id key in (NSDictionary *)value)
            if (![key isKindOfClass:NSString.class] ||
                !IPAIsPlistValue(((NSDictionary *)value)[key])) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"مفتاح استحقاقات غير صالح: %@", key];
                return nil;
            }
        return value;
    }
    NSString *plistPath = [projectPath stringByAppendingPathComponent:@"entitlements.plist"];
    NSData *data = [NSData dataWithContentsOfFile:plistPath];
    if (!data) return nil;
    id parsed = [NSPropertyListSerialization propertyListWithData:data
                                                            options:0
                                                             format:nil
                                                              error:nil];
    if (![parsed isKindOfClass:NSDictionary.class]) {
        if (errorMessage) *errorMessage =
            @"ملف entitlements.plist غير صالح؛ يجب أن يكون قاموساً.";
        return nil;
    }
    return parsed;
}

// Thin arm64 Mach-O facts for an embedded binary: file type and
// LC_ID_DYLIB install name. Fat binaries are rejected with guidance
// (the signer and dyld both prefer the thin arm64 slice here).
static BOOL IPAMachOFacts(NSString *path, uint32_t *fileType,
                          NSString **installName, NSString **errorMessage) {
    NSData *data = [NSData dataWithContentsOfFile:path
                                          options:NSDataReadingMappedIfSafe
                                            error:nil];
    if (data.length < sizeof(struct mach_header_64)) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"الملف %@ ليس Mach-O صالحاً.", path.lastPathComponent];
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    if (header.magic == 0xcafebabeU || header.magic == 0xbebafecaU) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"الملف %@ سمين (fat)؛ ضع شريحة arm64 وحدها.", path.lastPathComponent];
        return NO;
    }
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"الملف %@ ليس arm64.", path.lastPathComponent];
        return NO;
    }
    if (fileType) *fileType = header.filetype;
    if (installName) *installName = nil;
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length || data.length - offset < sizeof(struct load_command)) break;
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > data.length - offset) break;
        if (command.cmd == LC_ID_DYLIB && installName &&
            command.cmdsize >= sizeof(struct dylib_command)) {
            struct dylib_command dylib;
            memcpy(&dylib, bytes + offset, sizeof(dylib));
            uint32_t nameOffset = dylib.dylib.name.offset;
            if (nameOffset < command.cmdsize) {
                const char *name = (const char *)(bytes + offset + nameOffset);
                NSUInteger maxLength = command.cmdsize - nameOffset;
                NSUInteger length = 0;
                while (length < maxLength && name[length]) length++;
                *installName = [[NSString alloc] initWithBytes:name
                                                        length:length
                                                      encoding:NSUTF8StringEncoding];
            }
        }
        offset += command.cmdsize;
    }
    return YES;
}

// The embedded LLD 14 requires LC_DYLD_INFO_ONLY in every dylib input
// (fixed upstream in LLVM 15, D129430); modern chained-fixups dylibs
// carry only LC_DYLD_EXPORTS_TRIE, so linking against the binary
// fails with "LC_DYLD_INFO_ONLY not found" regardless of
// -fixup_chains. For such binaries, synthesize a .tbd stub from the
// export trie and link against the stub; the binary itself is still
// embedded verbatim.
static BOOL IPAWalkExportTrie(const uint8_t *trie, NSUInteger length,
                              NSUInteger position, NSMutableString *prefix,
                              NSMutableArray *symbols,
                              NSMutableArray *weakSymbols,
                              NSMutableArray *threadLocalSymbols,
                              unsigned depth) {
    if (depth > 64 || position >= length) return NO;
    NSUInteger cursor = position;
    uint8_t terminalSize = trie[cursor++];
    if (terminalSize) {
        uint64_t flags = 0;
        if (!IPAReadULEB(trie, length, &cursor, &flags)) return NO;
        if (flags & 0x08) { // EXPORT_SYMBOL_FLAGS_REEXPORT
            uint64_t ordinal = 0;
            if (!IPAReadULEB(trie, length, &cursor, &ordinal)) return NO;
            while (cursor < length && trie[cursor]) cursor++;
            cursor++;
        } else if (flags & 0x10) { // STUB_AND_RESOLVER
            uint64_t ignored = 0;
            if (!IPAReadULEB(trie, length, &cursor, &ignored) ||
                !IPAReadULEB(trie, length, &cursor, &ignored)) return NO;
        } else {
            uint64_t address = 0;
            if (!IPAReadULEB(trie, length, &cursor, &address)) return NO;
        }
        if (flags & 0x04) [weakSymbols addObject:[prefix copy]];
        else if ((flags & 0x03) == 0x01)
            [threadLocalSymbols addObject:[prefix copy]];
        else [symbols addObject:[prefix copy]];
    }
    cursor = position + 1 + terminalSize;
    if (cursor >= length) return NO;
    uint8_t children = trie[cursor++];
    for (uint8_t index = 0; index < children; index++) {
        NSUInteger labelStart = cursor;
        while (cursor < length && trie[cursor]) cursor++;
        if (cursor >= length) return NO;
        NSString *label = [[NSString alloc]
            initWithBytes:trie + labelStart
                   length:cursor - labelStart
                 encoding:NSUTF8StringEncoding];
        cursor++;
        uint64_t child = 0;
        if (!label || !IPAReadULEB(trie, length, &cursor, &child) ||
            child >= length) return NO;
        NSUInteger saved = prefix.length;
        [prefix appendString:label];
        BOOL ok = IPAWalkExportTrie(trie, length, (NSUInteger)child,
                                    prefix, symbols, weakSymbols,
                                    threadLocalSymbols, depth + 1);
        [prefix deleteCharactersInRange:
            NSMakeRange(saved, prefix.length - saved)];
        if (!ok) return NO;
    }
    return YES;
}
// Returns a .tbd path to link instead of the binary, the binary path
// itself when LLD 14 can read it, or nil with an Arabic error.
static NSString *IPADylibLinkInput(NSString *binary, NSString *stubDir,
                                   NSString *stubName,
                                   NSString **errorMessage) {
    NSData *data = [NSData dataWithContentsOfFile:binary
                                          options:NSDataReadingMappedIfSafe
                                            error:nil];
    if (data.length < sizeof(struct mach_header_64)) return binary;
    const uint8_t *bytes = data.bytes;
    struct mach_header_64 header;
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return binary;
    BOOL hasDyldInfo = NO;
    uint32_t trieOffset = 0, trieSize = 0;
    NSString *installName = nil;
    NSUInteger offset = sizeof(header);
    for (uint32_t index = 0; index < header.ncmds; index++) {
        if (offset > data.length ||
            data.length - offset < sizeof(struct load_command)) break;
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) ||
            command.cmdsize > data.length - offset) break;
        if (command.cmd == LC_DYLD_INFO_ONLY) hasDyldInfo = YES;
        if (command.cmd == LC_DYLD_EXPORTS_TRIE &&
            command.cmdsize >= sizeof(struct linkedit_data_command)) {
            struct linkedit_data_command linkedit;
            memcpy(&linkedit, bytes + offset, sizeof(linkedit));
            trieOffset = linkedit.dataoff;
            trieSize = linkedit.datasize;
        }
        if (command.cmd == LC_ID_DYLIB &&
            command.cmdsize >= sizeof(struct dylib_command)) {
            struct dylib_command dylib;
            memcpy(&dylib, bytes + offset, sizeof(dylib));
            uint32_t nameOffset = dylib.dylib.name.offset;
            if (nameOffset < command.cmdsize) {
                const char *name =
                    (const char *)(bytes + offset + nameOffset);
                NSUInteger maxLength = command.cmdsize - nameOffset;
                NSUInteger length = 0;
                while (length < maxLength && name[length]) length++;
                installName = [[NSString alloc] initWithBytes:name
                    length:length encoding:NSUTF8StringEncoding];
            }
        }
        offset += command.cmdsize;
    }
    if (hasDyldInfo) return binary;
    if (!trieSize || trieOffset >= data.length ||
        trieSize > data.length - trieOffset) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"المكتبة %@ بصيغة حديثة بلا صادرات قابلة للقراءة؛ "
             "أعد بناءها أو ضع نسخة LC_DYLD_INFO_ONLY.",
            binary.lastPathComponent];
        return nil;
    }
    NSMutableArray *symbols = [NSMutableArray array];
    NSMutableArray *weakSymbols = [NSMutableArray array];
    NSMutableArray *threadLocalSymbols = [NSMutableArray array];
    NSMutableString *prefix = [NSMutableString string];
    if (!IPAWalkExportTrie(bytes + trieOffset, trieSize, 0, prefix,
                           symbols, weakSymbols, threadLocalSymbols, 0) ||
        (!symbols.count && !weakSymbols.count &&
         !threadLocalSymbols.count)) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"تعذر قراءة صادرات المكتبة %@ لتوليد ملف ربط.",
            binary.lastPathComponent];
        return nil;
    }
    if (!installName.length)
        installName = [@"@rpath/" stringByAppendingString:
            binary.lastPathComponent];
    NSMutableArray *objcClasses = [NSMutableArray array];
    NSMutableArray *objcIvars = [NSMutableArray array];
    NSMutableArray *plain = [NSMutableArray array];
    for (NSString *symbol in symbols) {
        if ([symbol hasPrefix:@"_OBJC_CLASS_$_"])
            [objcClasses addObject:
                [symbol substringFromIndex:14]];
        else if ([symbol hasPrefix:@"_OBJC_METACLASS_$_"]) continue;
        else if ([symbol hasPrefix:@"_OBJC_IVAR_$_"])
            [objcIvars addObject:[symbol substringFromIndex:13]];
        else [plain addObject:symbol];
    }
    NSMutableString *tbd = [NSMutableString stringWithFormat:
        @"--- !tapi-tbd\ntbd-version: 4\n"
         "targets: [ arm64-ios ]\ninstall-name: '%@'\nexports:\n"
         "  - targets: [ arm64-ios ]\n", installName];
    struct { NSString *key; NSArray *values; } sections[] = {
        {@"symbols", plain}, {@"weak-symbols", weakSymbols},
        {@"thread-local-symbols", threadLocalSymbols},
        {@"objc-classes", objcClasses}, {@"objc-ivars", objcIvars}};
    for (unsigned section = 0; section < 5; section++) {
        if (!sections[section].values.count) continue;
        [tbd appendFormat:@"    %@: [ %@ ]\n", sections[section].key,
            [sections[section].values componentsJoinedByString:@", "]];
    }
    [tbd appendString:@"...\n"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:stubDir
        withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *stubPath = [stubDir stringByAppendingPathComponent:stubName];
    if (![tbd writeToFile:stubPath atomically:YES
                 encoding:NSUTF8StringEncoding error:nil]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"تعذر كتابة ملف ربط المكتبة %@.",
            binary.lastPathComponent];
        return nil;
    }
    return stubPath;
}


// Prebuilt static/dynamic libraries carried in the project (the
// CMake/Meson/Cargo route for self-build) can be pinned by SHA-256:
// Frameworks/checksums.json and/or Libraries/checksums.json mapping
// file name -> hex digest. Verification streams in 1 MB chunks so a
// 187 MB framework never loads whole into RAM.
static NSString *IPAStreamingSHA256(NSString *path) {
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    if (!stream) return nil;
    [stream open];
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    NSMutableData *bufferData = [NSMutableData dataWithLength:1024 * 1024];
    uint8_t *buffer = bufferData.mutableBytes;
    NSInteger read = 0;
    while ((read = [stream read:buffer maxLength:bufferData.length]) > 0)
        CC_SHA256_Update(&context, buffer, (CC_LONG)read);
    [stream close];
    if (read < 0) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString string];
    for (unsigned index = 0; index < CC_SHA256_DIGEST_LENGTH; index++)
        [hex appendFormat:@"%02x", digest[index]];
    return hex;
}
static BOOL IPAVerifyPinnedLibraries(NSString *projectPath,
                                     NSString **errorMessage) {
    for (NSString *folder in @[@"Frameworks", @"Libraries"]) {
        NSString *dir = [projectPath stringByAppendingPathComponent:folder];
        NSString *manifestPath =
            [dir stringByAppendingPathComponent:@"checksums.json"];
        NSData *data = [NSData dataWithContentsOfFile:manifestPath];
        if (!data) continue;
        id parsed = [NSJSONSerialization JSONObjectWithData:data
                                                    options:0 error:nil];
        if (![parsed isKindOfClass:NSDictionary.class]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"%@/checksums.json غير صالح؛ يجب أن يكون قاموس "
                 "اسم ملف إلى بصمة SHA-256.", folder];
            return NO;
        }
        for (NSString *name in parsed) {
            NSString *expected = [parsed[name] isKindOfClass:NSString.class]
                ? [parsed[name] lowercaseString] : @"";
            NSString *path = [dir stringByAppendingPathComponent:name];
            NSString *actual = IPAStreamingSHA256(path);
            if (!actual || ![actual isEqualToString:expected]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"بصمة %@/%@ لا تطابق المثبّتة؛ أعد تنزيل المكتبة "
                     "الجاهزة أو حدّث checksums.json.", folder, name];
                return NO;
            }
        }
    }
    return YES;
}

// Scan Frameworks/ and Libraries/ once. Result keys:
//   frameworkNames  [NSString]  embedded .framework names (link -framework)
//   linkInputs      [NSString]  absolute paths passed to the linker
//                               (dylibs and static .a; frameworks link by name)
//   embedPaths      [NSString]  absolute paths copied into app Frameworks/
static NSDictionary *IPAEmbeddedLibraries(NSString *projectPath,
                                          NSString *stubDir,
                                          NSString **errorMessage) {
    if (!IPAVerifyPinnedLibraries(projectPath, errorMessage)) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *frameworkNames = [NSMutableArray array];
    NSMutableArray<NSString *> *linkInputs = [NSMutableArray array];
    NSMutableArray<NSString *> *linkInputNames = [NSMutableArray array];
    NSMutableArray<NSString *> *embedPaths = [NSMutableArray array];
    NSString *frameworksDir = [projectPath stringByAppendingPathComponent:@"Frameworks"];
    for (NSString *name in [fm contentsOfDirectoryAtPath:frameworksDir error:nil] ?: @[]) {
        NSString *full = [frameworksDir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"Frameworks/%@ رابط رمزي؛ لا تُقبل الروابط داخل IPA.", name];
            return nil;
        }
        if ([name.pathExtension isEqualToString:@"framework"] &&
            [attrs[NSFileType] isEqualToString:NSFileTypeDirectory]) {
            NSString *base = name.stringByDeletingPathExtension;
            NSString *binary = [full stringByAppendingPathComponent:base];
            if (![fm fileExistsAtPath:binary]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"الإطار %@ بلا ملف تنفيذي بنفس الاسم.", name];
                return nil;
            }
            if (!IPAMachOFacts(binary, NULL, NULL, errorMessage)) return nil;
            // Chained-fixups-only framework binary: shadow it with a
            // stub .framework/<base>.tbd in stubDir (searched first).
            NSString *stubFrameworkDir = [stubDir
                stringByAppendingPathComponent:name];
            NSString *linkInput = IPADylibLinkInput(binary,
                stubFrameworkDir,
                [base stringByAppendingPathExtension:@"tbd"],
                errorMessage);
            if (!linkInput) return nil;
            [frameworkNames addObject:base];
            [embedPaths addObject:full];
        } else if ([name.pathExtension.lowercaseString isEqualToString:@"dylib"] &&
                   [attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            if (!IPAMachOFacts(full, NULL, NULL, errorMessage)) return nil;
            NSString *linkInput = IPADylibLinkInput(full, stubDir,
                [name.stringByDeletingPathExtension
                    stringByAppendingPathExtension:@"tbd"], errorMessage);
            if (!linkInput) return nil;
            [linkInputs addObject:linkInput];
            [linkInputNames addObject:name];
            [embedPaths addObject:full];
        } else if ([name.pathExtension.lowercaseString isEqualToString:@"a"] &&
                   [attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            [linkInputs addObject:full]; // static: linked, never embedded
            [linkInputNames addObject:name];
        }
    }
    NSString *librariesDir = [projectPath stringByAppendingPathComponent:@"Libraries"];
    for (NSString *name in [fm contentsOfDirectoryAtPath:librariesDir error:nil] ?: @[]) {
        NSString *full = [librariesDir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        if ([name.pathExtension.lowercaseString isEqualToString:@"a"]) {
            [linkInputs addObject:full];
            [linkInputNames addObject:name];
        } else if ([name.pathExtension.lowercaseString
                     isEqualToString:@"dylib"]) {
            NSString *linkInput = IPADylibLinkInput(full, stubDir,
                [name.stringByDeletingPathExtension
                    stringByAppendingPathExtension:@"tbd"], errorMessage);
            if (!linkInput) return nil;
            [linkInputs addObject:linkInput];
            [linkInputNames addObject:name];
        }
    }
    return @{@"frameworkNames": frameworkNames,
             @"linkInputs": linkInputs,
             @"linkInputNames": linkInputNames,
             @"embedPaths": embedPaths,
             @"stubDir": stubDir ?: @""};
}

// Copy embedded frameworks/dylibs verbatim into <App>.app/Frameworks
// (Info.plist and headers preserved, unlike the resource tree pass),
// reserve signer room in each binary, and warn when an install name
// will not resolve through @executable_path/Frameworks.
static BOOL IPAEmbedFrameworks(NSDictionary *embedded, NSString *appDir,
                               void (^log)(NSString *),
                               NSString **errorMessage) {
    NSArray<NSString *> *embedPaths = embedded[@"embedPaths"];
    if (!embedPaths.count) return YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *destinationDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
    NSError *error = nil;
    if (![fm createDirectoryAtPath:destinationDir
       withIntermediateDirectories:YES attributes:nil error:&error]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:
            @"تعذر إنشاء مجلد Frameworks: %@", error.localizedDescription ?: @""];
        return NO;
    }
    for (NSString *source in embedPaths) {
        NSString *destination = [destinationDir
            stringByAppendingPathComponent:source.lastPathComponent];
        if ([fm fileExistsAtPath:destination]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"يتكرر %@ داخل Frameworks والموارد.", source.lastPathComponent];
            return NO;
        }
        // Reject symlinks anywhere inside an embedded framework.
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:source];
        NSString *relative = nil;
        while ((relative = [enumerator nextObject])) {
            NSDictionary *attrs = [fm attributesOfItemAtPath:
                [source stringByAppendingPathComponent:relative] error:nil];
            if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"داخل %@ رابط رمزي (%@)؛ استبدله بالملف الحقيقي.",
                    source.lastPathComponent, relative];
                return NO;
            }
        }
        if (![fm copyItemAtPath:source toPath:destination error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر تضمين %@: %@", source.lastPathComponent,
                error.localizedDescription ?: @""];
            return NO;
        }
        NSString *binary = [destination.pathExtension isEqualToString:@"framework"]
            ? [destination stringByAppendingPathComponent:
                  destination.lastPathComponent.stringByDeletingPathExtension]
            : destination;
        NSString *installName = nil;
        uint32_t fileType = 0;
        if (IPAMachOFacts(binary, &fileType, &installName, NULL)) {
            if (installName.length &&
                ![installName hasPrefix:@"@rpath/"] &&
                ![installName hasPrefix:@"@executable_path/Frameworks/"])
                log([NSString stringWithFormat:
                    @"تنبيه: اسم تثبيت %@ هو %@؛ قد لا يجده dyld. الأفضل @rpath/%@.",
                    binary.lastPathComponent, installName,
                    binary.lastPathComponent]);
            NSString *reserveError = nil;
            if (fileType == MH_DYLIB &&
                !IPAReserveCodeSignatureSpace(binary, &reserveError))
                log([NSString stringWithFormat:
                    @"تنبيه: تعذر حجز مساحة توقيع في %@: %@",
                    binary.lastPathComponent, reserveError ?: @""]);
        }
        [fm setAttributes:@{NSFilePosixPermissions: @0755}
             ofItemAtPath:binary error:nil];
        log([NSString stringWithFormat:@"ضُمّن داخل Frameworks: %@",
             source.lastPathComponent]);
    }
    return YES;
}

// Generic app extensions: Extensions/<Name>/ with ObjC/C/C++ sources
// and an optional Extension.json:
//   {"displayName": "...", "bundleID": "com.example.app.share" (or
//    "bundleIDSuffix": "share"), "principalClass": "ShareViewController",
//    "extensionPoint": "com.apple.share-services",
//    "frameworks": "Social", "libraries": "", "weakFrameworks": "",
//    "infoPlist": {...}, "entitlements": {...}}
// Built exactly like the keyboard appex (clang + ld64.lld
// -application_extension -e _NSExtensionMain, chained fixups, reserved
// signature room, own CodeResources) against the enhanced 16.4 SDK,
// so it also works inside a Swift host. Swift extensions compile with
// the downloaded SDK through otc_frontend/otc_link and (build 79) work
// under an Objective-C host too, not only a Swift host; the host then
// links with the embedded lld so otc_link runs once, for the extension.
// Extension.json also honours "minimumIOS" (e.g. Live Activity 16.1),
// per-target embedded linking ("linkEmbedded": false, or
// "embeddedFrameworks": "A,B" selecting a subset; default links every
// embedded input, as before build 79), and the same
// defines/includePaths/compilerFlags/linkerFlags allowlists as the host.
static BOOL IPABuildGenericExtensions(NSString *projectPath, NSString *buildDir,
                                      NSString *appDir, NSString *hostSDK,
                                      NSString *headers, NSString *include,
                                      NSString *vendorFrameworks,
                                      NSString *glassHeader,
                                      NSString *hostMinimum,
                                      NSString *hostSDKVersion,
                                      BOOL hostIsSwift,
                                      NSDictionary *embedded,
                                      NSString *version, NSString *buildNumber,
                                      NSString *hostBundleID,
                                      void (^log)(NSString *),
                                      void (^progress)(NSString *, double),
                                      NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *extensionsDir = [projectPath stringByAppendingPathComponent:@"Extensions"];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:extensionsDir isDirectory:&isDir] || !isDir)
        return YES;
    NSMutableArray<NSString *> *extensionNames = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:extensionsDir error:nil] ?: @[]) {
        NSString *full = [extensionsDir stringByAppendingPathComponent:name];
        BOOL dir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&dir] && dir &&
            ![name hasPrefix:@"."])
            [extensionNames addObject:name];
    }
    [extensionNames sortUsingSelector:@selector(compare:)];
    if (!extensionNames.count) return YES;

    // Extensions always compile against the enhanced 16.4 SDK with the
    // embedded clang; a Swift host's downloaded 27.3 headers cannot be
    // parsed by clang 14 (build 72 device log).
    NSString *sdk = hostSDK;
    NSString *sdkVersion = hostSDKVersion;
    NSString *minimum = hostMinimum;
    if (hostIsSwift) {
        NSString *cacheRoot = NSSearchPathForDirectoriesInDomains(
            NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        NSError *sdkError = nil;
        sdk = TMCPrepareSelectedSDK(NSBundle.mainBundle, cacheRoot,
                                    @"16.4", &sdkError);
        if (!sdk.length) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر تجهيز SDK 16.4 لبناء الامتدادات: %@",
                sdkError.localizedDescription ?: @""];
            return NO;
        }
        sdkVersion = @"16.4";
        if (minimum.doubleValue > 16.4) minimum = @"16.4";
    }

    for (NSString *extensionName in extensionNames) {
        NSString *extensionDir = [extensionsDir
            stringByAppendingPathComponent:extensionName];
        NSDictionary *extConfig = @{};
        NSData *configData = [NSData dataWithContentsOfFile:
            [extensionDir stringByAppendingPathComponent:@"Extension.json"]];
        if (configData) {
            id parsed = [NSJSONSerialization JSONObjectWithData:configData
                                                          options:0 error:nil];
            if (![parsed isKindOfClass:NSDictionary.class]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"ملف Extensions/%@/Extension.json غير صالح.", extensionName];
                return NO;
            }
            extConfig = parsed;
        }
        NSString *displayName = IPAConfigString(extConfig, @"displayName",
                                                extensionName);
        NSString *executableName = IPAExecutableName(displayName);
        NSString *bundleID = IPAConfigString(extConfig, @"bundleID", @"");
        if (!bundleID.length) {
            NSString *suffix = IPAConfigString(extConfig, @"bundleIDSuffix",
                extensionName.lowercaseString);
            bundleID = [NSString stringWithFormat:@"%@.%@",
                        hostBundleID, suffix];
        }
        if (!IPAValidBundleID(bundleID)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"معرّف حزمة الامتداد %@ غير صحيح: %@", extensionName, bundleID];
            return NO;
        }
        NSMutableArray<NSString *> *sources = [NSMutableArray array];
        NSMutableArray<NSString *> *swiftSources = [NSMutableArray array];
        NSMutableArray<NSString *> *textFiles = [NSMutableArray array];
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:extensionDir];
        NSString *relative = nil;
        while ((relative = [enumerator nextObject])) {
            NSString *full = [extensionDir stringByAppendingPathComponent:relative];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"الملف %@ داخل Extensions/%@ رابط رمزي.",
                    relative, extensionName];
                return NO;
            }
            if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
            NSString *ext = relative.pathExtension.lowercaseString;
            if ([ext isEqualToString:@"swift"]) {
                [swiftSources addObject:full];
                [textFiles addObject:full];
                continue;
            }
            if (IPAIsNativeSourceExtension(ext)) {
                [sources addObject:full];
                [textFiles addObject:full];
            } else if ([@[@"h", @"hh", @"hpp"] containsObject:ext]) {
                [textFiles addObject:full];
            }
        }
        [sources sortUsingSelector:@selector(compare:)];
        [swiftSources sortUsingSelector:@selector(compare:)];
        BOOL isSwiftExt = swiftSources.count > 0;
        if (isSwiftExt && sources.count) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@ يخلط Swift مع Objective-C/C؛ افصلهما في امتدادين أو اجعله Swift فقط.",
                extensionName];
            return NO;
        }
        if (!sources.count && !swiftSources.count) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@ بلا ملفات مصدر (.swift أو .m أو .mm أو .c أو .cpp).",
                extensionName];
            return NO;
        }
        // Per-extension SDK values: native extensions use the enhanced
        // 16.4 SDK; Swift extensions use the downloaded 27.3 SDK and
        // the host minimum (never the 16.4 clamp).
        NSString *baseSDK = sdk, *baseSDKVersion = sdkVersion;
        NSString *baseMinimum = minimum;
        NSString *swiftModuleName = nil;
        // Per-extension minimum (build 79): Extension.json
        // "minimumIOS" wins over the host minimum, e.g. a Live
        // Activity extension at 16.1 inside a 15.0 host.
        NSString *extMinimumRaw =
            IPAConfigString(extConfig, @"minimumIOS", @"");
        NSString *extMinimum = nil;
        if (extMinimumRaw.length) {
            if (!IPAValidVersion(extMinimumRaw) ||
                extMinimumRaw.doubleValue < 12.0 ||
                extMinimumRaw.doubleValue > 27.3) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"minimumIOS غير صالح في Extension.json للامتداد %@: %@.",
                    extensionName, extMinimumRaw];
                return NO;
            }
            extMinimum = extMinimumRaw;
        }
        if (isSwiftExt) {
            if (!ZSSwiftSDKManager.sharedManager.installedSDKPath) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"الامتداد %@ بلغة Swift ويحتاج SDK منزَّلاً من الإعدادات ← البناء ← Swift SDK (يعمل داخل مضيف Objective-C أيضاً).",
                    extensionName];
                return NO;
            }
            sdk = ZSSwiftSDKManager.sharedManager.installedSDKPath;
            sdkVersion = @"27.3";
            minimum = extMinimum ?: hostMinimum;
            NSMutableString *module = [NSMutableString string];
            for (NSUInteger i = 0; i < executableName.length; i++) {
                unichar c = [executableName characterAtIndex:i];
                BOOL ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                          (c >= '0' && c <= '9') || c == '_';
                [module appendFormat:@"%C", ok ? c : (unichar)'_'];
            }
            if (!module.length ||
                [module characterAtIndex:0] < 'A' ||
                [module isEqualToString:@"ZenithApp"])
                [module insertString:@"Ext" atIndex:0];
            swiftModuleName = module;
        }
        if (!isSwiftExt && extMinimum) minimum = extMinimum;
        // Principal class: Extension.json, else the implemented class
        // whose interface declares a superclass.
        NSString *principalClass = IPAConfigString(extConfig,
                                                   @"principalClass", @"");
        NSRegularExpression *mainRegex = [NSRegularExpression
            regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\("
                                 options:0 error:nil];
        NSRegularExpression *implementationRegex = [NSRegularExpression
            regularExpressionWithPattern:@"@implementation\\s+([A-Za-z_]\\w*)"
                                 options:0 error:nil];
        NSRegularExpression *interfaceRegex = [NSRegularExpression
            regularExpressionWithPattern:
                @"@interface\\s+([A-Za-z_]\\w*)\\s*:\\s*([A-Za-z_]\\w*)"
                                 options:0 error:nil];
        NSMutableSet<NSString *> *implemented = [NSMutableSet set];
        for (NSString *source in sources) {
            NSString *text = [NSString stringWithContentsOfFile:source
                encoding:NSUTF8StringEncoding error:nil] ?: @"";
            if ([mainRegex firstMatchInString:text options:0
                                        range:NSMakeRange(0, text.length)]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"ملف الامتداد %@ يحتوي دالة main؛ احذفها، فنقطة دخول الامتداد هي _NSExtensionMain.",
                    source.lastPathComponent];
                return NO;
            }
            for (NSTextCheckingResult *match in
                 [implementationRegex matchesInString:text options:0
                                                range:NSMakeRange(0, text.length)])
                if (match.numberOfRanges > 1)
                    [implemented addObject:[text substringWithRange:
                        [match rangeAtIndex:1]]];
        }
        NSString *principalSuperclass = nil;
        if (isSwiftExt) {
            NSRegularExpression *swiftMainRegex = [NSRegularExpression
                regularExpressionWithPattern:
                    @"@main\\s+(?:struct|class)\\s+([A-Za-z_]\\w*)"
                                     options:0 error:nil];
            NSString *mainStruct = nil;
            NSUInteger swiftMainCount = 0;
            for (NSString *source in swiftSources) {
                NSString *text = [NSString stringWithContentsOfFile:source
                    encoding:NSUTF8StringEncoding error:nil] ?: @"";
                for (NSString *construct in @[@"@State", @"@Observable",
                                              @"#Preview", @"@Model"]) {
                    NSString *pattern = [NSString stringWithFormat:
                        @"%@(?![A-Za-z0-9_])",
                        [NSRegularExpression
                            escapedPatternForString:construct]];
                    NSRegularExpression *regex = [NSRegularExpression
                        regularExpressionWithPattern:pattern
                                             options:0 error:nil];
                    if ([regex firstMatchInString:text options:0
                        range:NSMakeRange(0, text.length)]) {
                        if (errorMessage) *errorMessage =
                            [NSString stringWithFormat:
                            @"%@ في %@ غير مدعوم: يحتاج إضافات مترجم غير مضمّنة.",
                            construct, source.lastPathComponent];
                        return NO;
                    }
                }
                for (NSTextCheckingResult *match in
                     [swiftMainRegex matchesInString:text options:0
                        range:NSMakeRange(0, text.length)]) {
                    swiftMainCount++;
                    if (match.numberOfRanges > 1)
                        mainStruct = [text substringWithRange:
                            [match rangeAtIndex:1]];
                }
            }
            if (swiftMainCount != 1 || !mainStruct.length) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"الامتداد %@ يحتاج @main واحداً بالضبط (وجد %lu).",
                    extensionName, (unsigned long)swiftMainCount];
                return NO;
            }
            if (!principalClass.length)
                principalClass = [NSString stringWithFormat:@"%@.%@",
                    swiftModuleName, mainStruct];
            else if (![principalClass containsString:@"."])
                principalClass = [NSString stringWithFormat:@"%@.%@",
                    swiftModuleName, principalClass];
        }
        if (!isSwiftExt && !principalClass.length) {
            NSMutableArray<NSString *> *candidates = [NSMutableArray array];
            for (NSString *file in textFiles) {
                NSString *text = [NSString stringWithContentsOfFile:file
                    encoding:NSUTF8StringEncoding error:nil] ?: @"";
                for (NSTextCheckingResult *match in
                     [interfaceRegex matchesInString:text options:0
                                               range:NSMakeRange(0, text.length)]) {
                    if (match.numberOfRanges < 3) continue;
                    NSString *candidate = [text substringWithRange:
                        [match rangeAtIndex:1]];
                    if ([implemented containsObject:candidate] &&
                        ![candidates containsObject:candidate]) {
                        [candidates addObject:candidate];
                        if (!principalSuperclass)
                            principalSuperclass = [text substringWithRange:
                                [match rangeAtIndex:2]];
                    }
                }
            }
            if (candidates.count == 1) {
                principalClass = candidates.firstObject;
            } else {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"تعذر تحديد الكلاس الرئيسي للامتداد %@ (المرشحون: %@). حدّد principalClass في Extension.json.",
                    extensionName,
                    candidates.count ? [candidates componentsJoinedByString:@", "]
                                     : @"لا أحد"];
                return NO;
            }
        }
        NSString *extensionPoint = IPAConfigString(extConfig,
                                                   @"extensionPoint", @"");
        if (!extensionPoint.length) {
            if (isSwiftExt)
                extensionPoint = @"com.apple.widgetkit-extension";
            else if ([principalSuperclass isEqualToString:@"UIInputViewController"])
                extensionPoint = @"com.apple.keyboard-service";
            else
                extensionPoint = @"com.apple.share-services";
        }
        log([NSString stringWithFormat:
            @"بناء امتداد: %@ (%@) — الكلاس الرئيسي: %@ — النقطة: %@",
            displayName, bundleID, principalClass, extensionPoint]);
        log(@"تنبيه: كل امتداد يستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع.");

        NSString *extSettingsError = nil;
        NSArray<NSString *> *extCompileArguments =
            IPAProjectCompileArguments(extConfig, projectPath,
                                       &extSettingsError);
        NSArray<NSString *> *extLinkArguments =
            IPAProjectLinkArguments(extConfig, &extSettingsError);
        if (!extCompileArguments || !extLinkArguments) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName,
                extSettingsError ?: @"إعدادات تجميع غير صالحة."];
            return NO;
        }
        NSMutableArray<NSString *> *objects = [NSMutableArray array];
        if (isSwiftExt) {
            NSString *swiftObject = [buildDir stringByAppendingPathComponent:
                [NSString stringWithFormat:@"ext-%@-swift.o", extensionName]];
            NSString *appSupport = NSSearchPathForDirectoriesInDomains(
                NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
            NSString *swiftModuleCache = [[appSupport
                stringByAppendingPathComponent:@"ZenithStudio"]
                stringByAppendingPathComponent:@"SwiftModuleCache-27.3"];
            [fm createDirectoryAtPath:swiftModuleCache
                withIntermediateDirectories:YES attributes:nil error:nil];
            NSMutableArray<NSString *> *swiftArguments =
                [NSMutableArray arrayWithObject:@"-c"];
            [swiftArguments addObjectsFromArray:swiftSources];
            [swiftArguments addObjectsFromArray:@[
                @"-target", [NSString stringWithFormat:
                    @"arm64-apple-ios%@", minimum],
                @"-sdk", sdk,
                @"-resource-dir", ZSSwiftResourceDirPath(),
                @"-module-name", swiftModuleName,
                @"-Onone", @"-swift-version", @"5",
                @"-module-cache-path", swiftModuleCache,
                @"-diagnostic-style", @"llvm", @"-no-color-diagnostics",
                @"-enable-cross-import-overlays",
                @"-parse-as-library", @"-application-extension",
                @"-o", swiftObject]];
            log([NSString stringWithFormat:
                @"تجميع Swift للامتداد %@ (وحدة كاملة)...", extensionName]);
            if (progress) progress([NSString stringWithFormat:
                @"تجميع الامتداد %@", extensionName], 0.94);
            NSDate *swiftStart = NSDate.date;
            NSString *swiftOutput = nil;
            int swiftStatus = ZSRunSwiftFrontend(swiftArguments,
                                                 &swiftOutput);
            if (swiftOutput.length) log(swiftOutput);
            log([NSString stringWithFormat:
                @"استغرق تجميع Swift للامتداد %.1f ثانية.",
                -swiftStart.timeIntervalSinceNow]);
            if (swiftStatus != 0 || ![fm fileExistsAtPath:swiftObject]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"فشل تجميع Swift للامتداد %@. راجع سجل البناء.",
                    extensionName];
                return NO;
            }
            [objects addObject:swiftObject];
            // Availability shim object (built for the host; rebuild
            // headerless if absent).
            NSString *shimObject = [buildDir stringByAppendingPathComponent:
                @"zenith-availability.o"];
            if (![fm fileExistsAtPath:shimObject]) {
                NSString *shimSource = [buildDir
                    stringByAppendingPathComponent:@"ZenithAvailability.c"];
                NSString *shimCode =
                    @"typedef unsigned int uint32_t;\n"
                    @"typedef long NSInteger;\n"
                    @"struct ZenithOSVersion { NSInteger major; NSInteger minor; NSInteger patch; };\n"
                    @"extern void *objc_getClass(const char *name);\n"
                    @"extern void *sel_registerName(const char *name);\n"
                    @"extern void *objc_msgSend(void *self, void *op, ...);\n"
                    @"int __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t subminor) {\n"
                    @"    (void)platform;\n"
                    @"    void *cls = objc_getClass(\"NSProcessInfo\");\n"
                    @"    void *info = objc_msgSend(cls, sel_registerName(\"processInfo\"));\n"
                    @"    struct ZenithOSVersion v = ((struct ZenithOSVersion (*)(void *, void *))objc_msgSend)(info, sel_registerName(\"operatingSystemVersion\"));\n"
                    @"    if (v.major != (NSInteger)major) return v.major > (NSInteger)major;\n"
                    @"    if (v.minor != (NSInteger)minor) return v.minor > (NSInteger)minor;\n"
                    @"    return v.patch >= (NSInteger)subminor;\n"
                    @"}\n";
                [shimCode writeToFile:shimSource atomically:YES
                             encoding:NSUTF8StringEncoding error:nil];
                NSString *shimOutput = nil;
                TMCRunCompilerTool(@[@"clang", @"-cc1", @"-triple",
                    [NSString stringWithFormat:@"arm64-apple-ios%@",
                        minimum],
                    @"-emit-obj", @"-x", @"c", @"-O2",
                    @"-o", shimObject, shimSource], &shimOutput);
            }
            if ([fm fileExistsAtPath:shimObject])
                [objects addObject:shimObject];
        }
        for (NSUInteger index = 0; index < sources.count; index++) {
            NSString *source = sources[index];
            NSString *ext = source.pathExtension.lowercaseString;
            BOOL cpp = [@[@"mm", @"cpp", @"cc", @"cxx", @"cp", @"c++"]
                        containsObject:ext];
            BOOL objc = [@[@"m", @"mm"] containsObject:ext];
            NSString *object = [buildDir stringByAppendingPathComponent:
                [NSString stringWithFormat:@"ext-%@-%lu.o",
                    extensionName, (unsigned long)index]];
            NSMutableArray *arguments = [@[@"clang", @"-cc1",
                @"-ferror-limit", @"20", @"-fdiagnostics-parseable-fixits",
                @"-triple", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum],
                @"-emit-obj", @"-target-cpu", @"apple-a7",
                @"-target-feature", @"+neon", @"-target-feature", @"+fp-armv8",
                @"-target-abi", @"darwinpcs", @"-fgnuc-version=4.2.1",
                @"-mrelocation-model", @"pic", @"-pic-level", @"2",
                @"-fblocks", @"-isysroot", sdk,
                @"-internal-isystem", headers] mutableCopy];
            if (cpp) [arguments addObjectsFromArray:@[@"-stdlib=libc++",
                @"-std=gnu++17", @"-internal-isystem",
                [sdk stringByAppendingPathComponent:@"usr/include/c++/v1"]]];
            [arguments addObjectsFromArray:@[@"-internal-isystem",
                [sdk stringByAppendingPathComponent:@"usr/include"],
                @"-I", include, @"-I", projectPath, @"-I", extensionDir,
                @"-I", source.stringByDeletingLastPathComponent,
                @"-I", [projectPath stringByAppendingPathComponent:@"Sources"],
                @"-I", [projectPath stringByAppendingPathComponent:@"App"],
                @"-I", [projectPath stringByAppendingPathComponent:@"include"],
                @"-F", [sdk stringByAppendingPathComponent:
                           @"System/Library/Frameworks"],
                @"-F", [projectPath stringByAppendingPathComponent:@"Frameworks"],
                @"-mframe-pointer=non-leaf", @"-funwind-tables=1"]];
            [arguments addObjectsFromArray:@[@"-include", glassHeader]];
            if (!cpp) [arguments addObject:@"-std=gnu17"];
            [arguments addObject:[ZSRemotePatch buildSettings][@"optimization"]
                                 ?: @"-O2"];
            [arguments addObjectsFromArray:
                [ZSRemotePatch buildSettings][@"compilerFlags"] ?: @[]];
            if (cpp) [arguments addObjectsFromArray:@[@"-x",
                objc ? @"objective-c++" : @"c++", @"-fcxx-exceptions"]];
            else if (objc) [arguments addObjectsFromArray:@[@"-x",
                @"objective-c"]];
            else [arguments addObjectsFromArray:@[@"-x", @"c"]];
            if (objc) [arguments addObjectsFromArray:@[@"-fobjc-arc",
                [NSString stringWithFormat:@"-fobjc-runtime=ios-%@", minimum],
                @"-fobjc-exceptions", @"-fexceptions"]];
            if (cpp) [arguments addObject:@"-fexceptions"];
            // Extension.json defines/includePaths/compilerFlags last,
            // so e.g. -fno-objc-arc wins over the default above.
            [arguments addObjectsFromArray:extCompileArguments];
            [arguments addObjectsFromArray:@[@"-o", object, source]];
            log([NSString stringWithFormat:@"تجميع الامتداد %@ %lu/%lu: %@",
                 extensionName, (unsigned long)(index + 1),
                 (unsigned long)sources.count, source.lastPathComponent]);
            if (progress) progress([NSString stringWithFormat:
                @"تجميع الامتداد %@", extensionName], 0.94);
            NSString *toolOutput = nil;
            int status = TMCRunCompilerTool(arguments, &toolOutput);
            if (toolOutput.length) log(toolOutput);
            if (status != 0 || ![fm fileExistsAtPath:object]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"فشل تجميع ملف الامتداد %@ (%@). راجع سجل البناء.",
                    extensionName, source.lastPathComponent];
                return NO;
            }
            [objects addObject:object];
        }

        NSString *appexDir = [[appDir stringByAppendingPathComponent:@"PlugIns"]
            stringByAppendingPathComponent:
                [executableName stringByAppendingPathExtension:@"appex"]];
        NSError *error = nil;
        if ([fm fileExistsAtPath:appexDir]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"يوجد مسبقاً PlugIns/%@.appex داخل موارد المشروع؛ احذفه حتى يُبنى الامتداد من Extensions/%@.",
                executableName, extensionName];
            return NO;
        }
        if (![fm createDirectoryAtPath:appexDir
           withIntermediateDirectories:YES attributes:nil error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر إنشاء مجلد الامتداد %@: %@", extensionName,
                error.localizedDescription ?: @""];
            return NO;
        }
        NSString *linkedPath = [buildDir stringByAppendingPathComponent:bundleID];
        [fm removeItemAtPath:linkedPath error:nil];
        NSMutableArray *linkArguments = [@[@"ld64.lld", @"-arch", @"arm64",
            @"-execute", @"-pie", @"-adhoc_codesign",
            @"-application_extension", @"-e", @"_NSExtensionMain",
            @"-headerpad", @"0x1000", @"-platform_version", @"ios",
            minimum, sdkVersion, @"-syslibroot", sdk,
            @"-L", [sdk stringByAppendingPathComponent:@"usr/lib"],
            @"-F", [sdk stringByAppendingPathComponent:
                       @"System/Library/Frameworks"],
            @"-lSystem", @"-lobjc",
            @"-framework", @"Foundation", @"-framework", @"UIKit",
            @"-framework", @"CoreGraphics", @"-framework", @"QuartzCore",
            @"-framework", @"CoreFoundation",
            @"-F", vendorFrameworks,
            @"-rpath", @"@executable_path/Frameworks",
            @"-rpath", @"@executable_path/../../Frameworks"] mutableCopy];
        if (!isSwiftExt) [linkArguments addObject:@"-lc++"];
        if (isSwiftExt) {
            [linkArguments addObjectsFromArray:@[
                @"-L", [sdk stringByAppendingPathComponent:@"usr/lib/swift"],
                @"-rpath", @"/usr/lib/swift"]];
            for (NSString *library in @[@"swiftCore", @"swiftFoundation",
                    @"swiftDispatch", @"swiftObjectiveC", @"swiftUIKit",
                    @"swiftSwiftUI", @"swift_Concurrency", @"swiftXPC",
                    @"swiftos", @"swiftDarwin", @"swift_errno",
                    @"swift_math", @"swift_StringProcessing",
                    @"swiftRegexBuilder", @"swiftObservation",
                    @"swiftSynchronization"]) {
                NSString *libPath = [[sdk stringByAppendingPathComponent:
                    @"usr/lib/swift"] stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"lib%@.tbd", library]];
                NSString *dylibPath = [[sdk stringByAppendingPathComponent:
                    @"usr/lib/swift"] stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"lib%@.dylib", library]];
                if ([fm fileExistsAtPath:libPath] ||
                    [fm fileExistsAtPath:dylibPath])
                    [linkArguments addObject:
                        [@"-l" stringByAppendingString:library]];
            }
        }
        if ([embedded[@"stubDir"] length])
            [linkArguments addObjectsFromArray:
                @[@"-F", embedded[@"stubDir"]]];
        [linkArguments addObjectsFromArray:@[@"-F",
            [projectPath stringByAppendingPathComponent:@"Frameworks"]]];
        NSArray<NSString *> *minimumParts =
            [minimum componentsSeparatedByString:@"."];
        NSInteger minimumMajor = minimumParts.count
            ? minimumParts[0].integerValue : 0;
        NSInteger minimumMinor = minimumParts.count > 1
            ? minimumParts[1].integerValue : 0;
        if (minimumMajor > 13 ||
            (minimumMajor == 13 && minimumMinor >= 4))
            [linkArguments addObject:@"-fixup_chains"];
        NSSet *defaultFrameworks = [NSSet setWithArray:@[@"Foundation",
            @"UIKit", @"CoreGraphics", @"QuartzCore", @"CoreFoundation"]];
        NSSet *weakFrameworks = [NSSet setWithArray:@[@"ActivityKit",
            @"WidgetKit", @"Translation", @"AppIntents", @"TipKit",
            @"Charts", @"VisionKit", @"MusicKit", @"ShazamKit",
            @"WeatherKit", @"FoundationModels", @"AlarmKit",
            @"AccessorySetupKit", @"FinanceKit"]];
        NSMutableOrderedSet<NSString *> *extFrameworks =
            [NSMutableOrderedSet orderedSet];
        for (NSString *framework in IPAAutoDetectFrameworks(
                 isSwiftExt ? swiftSources : sources))
            [extFrameworks addObject:framework];
        if (isSwiftExt)
            [extFrameworks addObjectsFromArray:
                @[@"WidgetKit", @"ActivityKit", @"SwiftUI", @"Combine"]];
        for (NSString *entry in IPAListValue(
                 IPAConfigString(extConfig, @"frameworks", @"")))
            [extFrameworks addObject:IPANormalizeFrameworkName(entry)];
        NSMutableSet<NSString *> *extWeak = [NSMutableSet set];
        for (NSString *entry in IPAListValue(
                 IPAConfigString(extConfig, @"weakFrameworks", @""))) {
            NSString *framework = IPANormalizeFrameworkName(entry);
            [extWeak addObject:framework];
            [extFrameworks addObject:framework];
        }
        // Per-target embedded linking (build 79). Default keeps the
        // pre-79 behaviour (every embedded input links into every
        // extension); "linkEmbedded": false links none, and
        // "embeddedFrameworks": "A,B" (present, even when empty)
        // selects only the named embedded frameworks/libraries.
        // Names match the file name, its base name, or the base name
        // without a leading "lib", case-insensitively.
        BOOL linkEmbedded = YES;
        id linkEmbeddedValue = extConfig[@"linkEmbedded"];
        if ([linkEmbeddedValue isKindOfClass:NSNumber.class])
            linkEmbedded = [linkEmbeddedValue boolValue];
        BOOL hasEmbeddedSelection =
            extConfig[@"embeddedFrameworks"] != nil;
        NSMutableSet<NSString *> *embeddedSelection = [NSMutableSet set];
        if (hasEmbeddedSelection)
            for (NSString *entry in IPAListValue(
                     IPAConfigString(extConfig, @"embeddedFrameworks", @"")))
                [embeddedSelection addObject:entry.lowercaseString];
        NSMutableArray<NSString *> *selectedLinkInputs = [NSMutableArray array];
        NSMutableSet<NSString *> *selectedFrameworkNames = [NSMutableSet set];
        if (linkEmbedded) {
            NSArray<NSString *> *allInputs = embedded[@"linkInputs"] ?: @[];
            NSArray<NSString *> *allNames = embedded[@"linkInputNames"] ?: @[];
            for (NSUInteger inputIndex = 0;
                 inputIndex < allInputs.count; inputIndex++) {
                if (hasEmbeddedSelection) {
                    NSString *name = inputIndex < allNames.count
                        ? allNames[inputIndex] : @"";
                    NSString *base = name.stringByDeletingPathExtension;
                    NSString *bare = [base hasPrefix:@"lib"]
                        ? [base substringFromIndex:3] : base;
                    if (![embeddedSelection containsObject:name.lowercaseString] &&
                        ![embeddedSelection containsObject:base.lowercaseString] &&
                        ![embeddedSelection containsObject:bare.lowercaseString])
                        continue;
                }
                [selectedLinkInputs addObject:allInputs[inputIndex]];
            }
            for (NSString *name in embedded[@"frameworkNames"] ?: @[])
                if (!hasEmbeddedSelection ||
                    [embeddedSelection containsObject:name.lowercaseString])
                    [selectedFrameworkNames addObject:name];
        }
        if (hasEmbeddedSelection || !linkEmbedded)
            log([NSString stringWithFormat:
                @"الامتداد %@: مدخلات مضمّنة مختارة %lu من %lu.",
                extensionName, (unsigned long)selectedLinkInputs.count,
                (unsigned long)[embedded[@"linkInputs"] count]]);
        for (NSString *framework in extFrameworks) {
            if (!framework.length ||
                [defaultFrameworks containsObject:framework]) continue;
            BOOL exists = [fm fileExistsAtPath:
                [[sdk stringByAppendingPathComponent:
                    @"System/Library/Frameworks"]
                    stringByAppendingPathComponent:
                        [framework stringByAppendingPathExtension:@"framework"]]];
            if (!exists) exists = [fm fileExistsAtPath:
                [vendorFrameworks stringByAppendingPathComponent:
                    [framework stringByAppendingPathExtension:@"framework"]]];
            if (!exists) exists = [selectedFrameworkNames
                                   containsObject:framework];
            if (!exists) {
                log([NSString stringWithFormat:
                    @"إطار الامتداد الحديث %@ سيُحل وقت التشغيل على iOS الأحدث.",
                    framework]);
                continue;
            }
            // otc_link accepts -weak_framework like lld, so an
            // explicit weakFrameworks entry is honoured for Swift
            // extensions too; the automatic modern-framework set
            // stays native-only so WidgetKit/ActivityKit keep
            // linking strongly into a widget extension by default.
            BOOL weak = [extWeak containsObject:framework] ||
                        (!isSwiftExt &&
                         [weakFrameworks containsObject:framework]);
            [linkArguments addObjectsFromArray:@[
                weak ? @"-weak_framework" : @"-framework", framework]];
        }
        for (NSString *entry in IPAListValue(
                 IPAConfigString(extConfig, @"libraries", @"")))
            [linkArguments addObject:[@"-l" stringByAppendingString:
                IPANormalizeFrameworkName(entry)]];
        [linkArguments addObjectsFromArray:selectedLinkInputs];
        [linkArguments addObjectsFromArray:extLinkArguments];
        [linkArguments addObjectsFromArray:objects];
        [linkArguments addObjectsFromArray:@[@"-o", linkedPath]];
        log([NSString stringWithFormat:@"ربط الامتداد %@ arm64...",
             extensionName]);
        NSString *linkOutput = nil;
        int linkStatus;
        if (isSwiftExt) {
            linkStatus = ZSRunSwiftLinker([linkArguments
                subarrayWithRange:NSMakeRange(1, linkArguments.count - 1)],
                &linkOutput);
            if (linkOutput.length) log(linkOutput);
            if (linkStatus == 126) {
                if (errorMessage) *errorMessage =
                    @"أعد تشغيل Zenith Studio ثم ابنِ من جديد (الرابط الداخلي لا يعمل مرة ثانية في نفس الجلسة).";
                return NO;
            }
        } else {
            linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
            if (linkOutput.length) log(linkOutput);
            if (linkStatus != 0 || ![fm fileExistsAtPath:linkedPath]) {
                [linkArguments insertObjects:
                    @[@"-undefined", @"dynamic_lookup"]
                    atIndexes:[NSIndexSet indexSetWithIndexesInRange:
                        NSMakeRange(1, 2)]];
                linkOutput = nil;
                linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
                if (linkOutput.length) log(linkOutput);
            }
        }
        if (linkStatus != 0 || ![fm fileExistsAtPath:linkedPath]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"فشل ربط الامتداد %@. تأكد من الكلاس الرئيسي ومن الإطارات. راجع سجل البناء.",
                extensionName];
            return NO;
        }
        NSString *executablePath = [appexDir
            stringByAppendingPathComponent:executableName];
        [fm removeItemAtPath:executablePath error:nil];
        if (![fm moveItemAtPath:linkedPath toPath:executablePath error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر وضع ملف الامتداد %@ داخل PlugIns: %@", extensionName,
                error.localizedDescription ?: @""];
            return NO;
        }
        NSString *executableError = nil;
        if (minimumMajor >= 14 &&
            !IPAConvertLegacyFixupsToChained(executablePath, &executableError)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName, executableError ?: @""];
            return NO;
        }
        if (!IPAReserveCodeSignatureSpace(executablePath, &executableError)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName, executableError ?: @""];
            return NO;
        }
        id extEntitlements = extConfig[@"entitlements"];
        if ([extEntitlements isKindOfClass:NSDictionary.class] &&
            !IPAEmbedEntitlements(executablePath, extEntitlements,
                                  &executableError)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName, executableError ?: @""];
            return NO;
        }
        if (!IPAValidateGeneratedExecutable(executablePath, sdkVersion,
                                            minimum, &executableError)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName, executableError ?: @""];
            return NO;
        }
        [fm setAttributes:@{NSFilePosixPermissions: @0755}
             ofItemAtPath:executablePath error:nil];
        // Extension resources: non-source files, Resources/ flattened.
        enumerator = [fm enumeratorAtPath:extensionDir];
        while ((relative = [enumerator nextObject])) {
            NSString *full = [extensionDir stringByAppendingPathComponent:relative];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
            NSString *ext = relative.pathExtension.lowercaseString;
            NSString *name = relative.lastPathComponent;
            if (IPAIsNativeSourceExtension(ext) ||
                [ext isEqualToString:@"swift"] ||
                [@[@"h", @"hh", @"hpp", @"md"] containsObject:ext] ||
                [@[@"Info.plist", @"PkgInfo", @"Extension.json",
                   @".DS_Store"] containsObject:name] ||
                [name isEqual:executableName]) continue;
            NSString *destinationRelative =
                [relative hasPrefix:@"Resources/"]
                    ? [relative substringFromIndex:[@"Resources/" length]]
                    : relative;
            NSString *destination = [appexDir
                stringByAppendingPathComponent:destinationRelative];
            if ([fm fileExistsAtPath:destination]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"يتكرر مورد الامتداد %@ داخل %@", relative, extensionName];
                return NO;
            }
            if (![fm createDirectoryAtPath:
                     destination.stringByDeletingLastPathComponent
                withIntermediateDirectories:YES attributes:nil error:&error] ||
                ![fm copyItemAtPath:full toPath:destination error:&error]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:
                    @"تعذر نسخ مورد الامتداد %@: %@", relative,
                    error.localizedDescription ?: @""];
                return NO;
            }
        }
        NSMutableDictionary *plist = [@{
            @"CFBundleExecutable": executableName,
            @"CFBundleIdentifier": bundleID,
            @"CFBundleName": displayName,
            @"CFBundleDisplayName": displayName,
            @"CFBundleShortVersionString": version,
            @"CFBundleVersion": buildNumber,
            @"CFBundlePackageType": @"XPC!",
            @"CFBundleSignature": @"????",
            @"CFBundleInfoDictionaryVersion": @"6.0",
            @"CFBundleSupportedPlatforms": @[@"iPhoneOS"],
            @"MinimumOSVersion": minimum,
            @"UIDeviceFamily": @[@1, @2],
            @"UIRequiredDeviceCapabilities": @[@"arm64"],
            @"DTPlatformName": @"iphoneos",
            @"DTPlatformVersion": sdkVersion,
            @"DTSDKName": [@"iphoneos" stringByAppendingString:sdkVersion],
            @"NSExtension": @{
                @"NSExtensionPointIdentifier": extensionPoint,
                @"NSExtensionPrincipalClass": principalClass,
            }
        } mutableCopy];
        id customPlist = extConfig[@"infoPlist"];
        if ([customPlist isKindOfClass:NSDictionary.class]) {
            for (id key in (NSDictionary *)customPlist) {
                id value = ((NSDictionary *)customPlist)[key];
                if ([key isKindOfClass:NSString.class] &&
                    IPAIsPlistValue(value))
                    plist[key] = value;
                else
                    log([NSString stringWithFormat:
                        @"تجاهل مفتاح infoPlist غير صالح في الامتداد %@: %@",
                        extensionName, key]);
            }
        }
        plist[@"CFBundleExecutable"] = executableName;
        plist[@"CFBundleIdentifier"] = bundleID;
        plist[@"CFBundlePackageType"] = @"XPC!";
        plist[@"MinimumOSVersion"] = minimum;
        NSData *plistData = [NSPropertyListSerialization
            dataWithPropertyList:plist
                          format:NSPropertyListXMLFormat_v1_0
                         options:0 error:&error];
        if (!plistData ||
            ![plistData writeToFile:[appexDir
                stringByAppendingPathComponent:@"Info.plist"]
                            options:NSDataWritingAtomic error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر كتابة Info.plist للامتداد %@: %@", extensionName,
                error.localizedDescription ?: @""];
            return NO;
        }
        if (![@"XPC!????" writeToFile:[appexDir
                stringByAppendingPathComponent:@"PkgInfo"]
                            atomically:YES
                              encoding:NSASCIIStringEncoding error:&error]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"تعذر كتابة PkgInfo للامتداد %@: %@", extensionName,
                error.localizedDescription ?: @""];
            return NO;
        }
        NSString *codeResourcesError = nil;
        if (!IPAWriteCodeResources(appexDir, executableName,
                                   &codeResourcesError)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:
                @"الامتداد %@: %@", extensionName, codeResourcesError ?: @""];
            return NO;
        }
        sdk = baseSDK; sdkVersion = baseSDKVersion;
        minimum = baseMinimum;
        log([NSString stringWithFormat:
            @"اكتمل الامتداد: PlugIns/%@.appex (%@)",
            executableName, bundleID]);
    }
    return YES;
}

static NSDictionary<NSString *,NSString *> *IPATemplateFiles(NSString *type, NSString *displayName){NSMutableDictionary *files=[NSMutableDictionary dictionary];files[@"README.md"]=[NSString stringWithFormat:@"# %@\n\nمشروع IPA بلغة %@ منظم مثل مشاريع GitHub.\n\n- `Sources/` شيفرة التطبيق\n- `Sources/Models/` النماذج\n- `Resources/` الموارد\n- `IPAProject.json` إعدادات المشروع\n- `Extensions/<الاسم>/` امتدادات تطبيق (مشاركة وWidgetKit/Live Activity وغيرها) بلغة Swift أو Objective-C أو C أو C++ مع `Extension.json` اختياري، و`Shared/*.swift` مشتركة مع المضيف\n- `Frameworks/` إطارات ومكتبات مضمّنة (.framework و.dylib و.a) و`Libraries/` مكتبات ثابتة للربط، مع `checksums.json` اختياري لتثبيت بصمات SHA-256\n- `entitlements` داخل IPAProject.json أو ملف `entitlements.plist`: استحقاقات التطبيق\n- `BridgingHeader.h`: جسر Swift إلى Objective-C، و`Assets.car` جاهز مع `iconName` في الإعدادات\n- `infoPlist` داخل IPAProject.json (اختياري): مفاتيح Info.plist مخصصة، مثل نص إذن الكاميرا NSCameraUsageDescription. أذونات الكاميرا والمايك والصور والموقع وغيرها تُضاف تلقائياً بنصوص عربية.\n- إعدادات بناء (نسخة 79): `defines` و`includePaths` (نسبية) و`compilerFlags` و`linkerFlags` قوائم نصية مسموحة محددة، وملفات `.swift` داخل مشروع Objective-C تُجمَّع في المضيف (بلا `@main`، وحدة `swiftModule`)، وامتداد Swift يعمل داخل مضيف Objective-C مع `minimumIOS` و`linkEmbedded`/`embeddedFrameworks` في Extension.json. مجلد `Resources/` للموارد فقط ولا يُجمَّع.\n",displayName,type];files[@"Resources/README.txt"]=@"ضع هنا الصور والملفات التي يحتاجها التطبيق.\n";

if([type isEqualToString:@"objc"]||[type isEqualToString:@"objcxx"]){BOOL xx=[type isEqualToString:@"objcxx"];NSString *ext=xx?@"mm":@"m";files[@"Sources/AppDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface AppDelegate : UIResponder <UIApplicationDelegate>\n@end\n";files[@"Sources/SceneDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>\n@property(nonatomic,strong) UIWindow *window;\n@end\n";files[[@"Sources/SceneDelegate." stringByAppendingString:ext]]=@"#import \"SceneDelegate.h\"\n#import \"ViewController.h\"\n@implementation SceneDelegate\n- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions{if(![scene isKindOfClass:UIWindowScene.class])return;self.window=[[UIWindow alloc]initWithWindowScene:(UIWindowScene *)scene];self.window.rootViewController=[ViewController new];[self.window makeKeyAndVisible];}\n@end\n";files[[@"Sources/AppDelegate." stringByAppendingString:ext]]=@"#import \"AppDelegate.h\"\n#import \"SceneDelegate.h\"\n@implementation AppDelegate\n- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options{return YES;}\n- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options{UISceneConfiguration *configuration=[[UISceneConfiguration alloc]initWithName:@\"Default Configuration\" sessionRole:connectingSceneSession.role];configuration.delegateClass=SceneDelegate.class;return configuration;}\n@end\n";files[@"Sources/ViewController.h"]=@"#import <UIKit/UIKit.h>\n@interface ViewController : UIViewController\n@end\n";files[@"Sources/Models/Greeting.h"]=@"#import <Foundation/Foundation.h>\n@interface Greeting : NSObject\n+ (NSString *)text;\n@end\n";

files[[@"Sources/ViewController." stringByAppendingString:ext]]=@"#import \"ViewController.h\"\n#import \"Models/Greeting.h\"\n@implementation ViewController\n- (void)viewDidLoad{[super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;UILabel *label=[UILabel new];label.text=[Greeting text];label.textAlignment=NSTextAlignmentCenter;label.numberOfLines=0;label.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:label];[NSLayoutConstraint activateConstraints:@[[label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],[label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],[label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],[label.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24]]];}\n@end\n";files[[@"Sources/Models/Greeting." stringByAppendingString:ext]]=xx?@"#import \"Greeting.h\"\n#include <algorithm>\n#include <string>\n#include <vector>\n@implementation Greeting\n+ (NSString *)text{std::vector<std::string> words={\"Zenith\",\"Studio\"};std::sort(words.begin(),words.end());return [NSString stringWithUTF8String:(words[0]+\" \"+words[1]).c_str()];}\n@end\n":@"#import \"Greeting.h\"\n@implementation Greeting\n+ (NSString *)text{return @\"Zenith Studio\";}\n@end\n";files[[@"Sources/main." stringByAppendingString:ext]]=@"#import <UIKit/UIKit.h>\n#import \"AppDelegate.h\"\nint main(int argc,char *argv[]){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(AppDelegate.class));}}\n";}

else if([type isEqualToString:@"c"]||[type isEqualToString:@"cpp"]){BOOL cpp=[type isEqualToString:@"cpp"];files[@"Sources/AppDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface AppDelegate : UIResponder <UIApplicationDelegate>\n@end\n";files[@"Sources/SceneDelegate.h"]=@"#import <UIKit/UIKit.h>\n@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>\n@property(nonatomic,strong) UIWindow *window;\n@end\n";files[@"Sources/SceneDelegate.mm"]=@"#import \"SceneDelegate.h\"\n#import \"ViewController.h\"\n@implementation SceneDelegate\n- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions{if(![scene isKindOfClass:UIWindowScene.class])return;self.window=[[UIWindow alloc]initWithWindowScene:(UIWindowScene *)scene];self.window.rootViewController=[ViewController new];[self.window makeKeyAndVisible];}\n@end\n";files[@"Sources/AppDelegate.mm"]=@"#import \"AppDelegate.h\"\n#import \"SceneDelegate.h\"\n@implementation AppDelegate\n- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options{return YES;}\n- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options{UISceneConfiguration *configuration=[[UISceneConfiguration alloc]initWithName:@\"Default Configuration\" sessionRole:connectingSceneSession.role];configuration.delegateClass=SceneDelegate.class;return configuration;}\n@end\n";files[@"Sources/ViewController.h"]=@"#import <UIKit/UIKit.h>\n@interface ViewController : UIViewController\n@end\n";files[@"Sources/ViewController.mm"]=[NSString stringWithFormat:@"#import \"ViewController.h\"\n#import \"Models/Greeting.%@\"\n@implementation ViewController\n- (void)viewDidLoad{[super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;UILabel *label=[UILabel new];label.text=[NSString stringWithUTF8String:ZenithGreetingText()];label.textAlignment=NSTextAlignmentCenter;label.numberOfLines=0;label.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:label];[NSLayoutConstraint activateConstraints:@[[label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],[label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]]];}\n@end\n",cpp?@"hpp":@"h"];files[@"Sources/main.mm"]=@"#import <UIKit/UIKit.h>\n#import \"AppDelegate.h\"\nint main(int argc,char *argv[]){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(AppDelegate.class));}}\n";

if(cpp){files[@"Sources/Models/Greeting.hpp"]=@"#pragma once\n#ifdef __cplusplus\nextern \"C\" {\n#endif\nconst char *ZenithGreetingText(void);\n#ifdef __cplusplus\n}\n#endif\n";files[@"Sources/main.cpp"]=@"#include \"Models/Greeting.hpp\"\n#include <algorithm>\n#include <string>\n#include <vector>\nconst char *ZenithGreetingText(void){static std::string text;std::vector<std::string> words={\"Zenith\",\"Studio\"};std::sort(words.begin(),words.end());text=words[0]+\" \"+words[1];return text.c_str();}\n";}else{files[@"Sources/Models/Greeting.h"]=@"#pragma once\nconst char *ZenithGreetingText(void);\n";files[@"Sources/main.c"]=@"#include \"Models/Greeting.h\"\nconst char *ZenithGreetingText(void){return \"Zenith Studio\";}\n";}}

else if([type isEqualToString:@"swift"]){
// Synced with Resources/IPATemplates/Swift on disk (same contents).
files[@"Sources/Models/Counter.swift"]=@"import Foundation\n\nfinal class Counter: ObservableObject {\n    @Published var count = 0\n}\n";
files[@"Sources/ContentView.swift"]=@"import SwiftUI\n\nstruct ContentView: View {\n    @StateObject private var counter = Counter()\n\n    var body: some View {\n        VStack(spacing: 16) {\n            Text(\"العدد: \\(counter.count)\")\n                .font(.largeTitle)\n            Button(\"زيادة العدد\") {\n                counter.count += 1\n            }\n        }\n        .padding()\n    }\n}\n";
files[@"Sources/ZenithApp.swift"]=@"import SwiftUI\n\n@main\nstruct ZenithApp: App {\n    var body: some Scene {\n        WindowGroup {\n            ContentView()\n        }\n    }\n}\n";
files[@"README.md"]=@"# Swift — Zenith Studio\n\nمشروع Swift وSwiftUI حقيقي يُجمَّع داخل Zenith Studio.\n\n- نقطة الدخول: `Sources/ZenithApp.swift` مع `@main`.\n- الحالة: `@StateObject` مع `ObservableObject`.\n- غير مدعوم في الوقت الحالي: `@State` و`@Observable` و`#Preview` و`@Model` (تحتاج إضافات مترجم غير مضمّنة).\n- يلزم تنزيل iOS SDK من الإعدادات ← البناء ← Swift SDK بحساب Apple الخاص بك قبل أول بناء.\n";
}
else if([type isEqualToString:@"javascript"]){files[@"Sources/Models/Greeting.js"]=@"function greetingText() { return \"Zenith Studio\"; }\n";files[@"Sources/main.js"]=@"// JavaScriptCore app. See LANGUAGES.md for the native Zenith bridge.\nZenith.setTitle(\"Zenith\");\nvar count = 0;\nvar countLabel = Zenith.label(greetingText());\nZenith.button(\"زيادة العدد\", function () { count += 1; Zenith.setLabel(countLabel, \"العدد: \" + count); });\n";}
[files addEntriesFromDictionary:[ZSRemotePatch templateFilesForType:type displayName:displayName]];
return files;}


static BOOL IPAFileContainsObjC(NSString *path){NSString *t=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];for(NSString *k in @[@"@interface",@"@implementation",@"@protocol",@"@end",@"@property",@"@autoreleasepool",@"IBOutlet",@"IBAction",@"#import <"])if([t containsString:k])return YES;return NO;}
static BOOL IPAFileContainsCxx(NSString *path){NSString *t=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];for(NSString *k in @[@"std::",@"namespace ",@"template<",@"template <",@"#include <vector>",@"#include <string>",@"#include <algorithm>",@"#include <memory>",@"#include <iostream>"])if([t containsString:k])return YES;return NO;}
static NSString *IPADisplayLogTail(NSString *text){NSUInteger cap=120000;if(text.length<=cap)return text?:@"";NSString *tail=[text substringFromIndex:text.length-cap];NSRange nl=[tail rangeOfString:@"\n"];if(nl.location!=NSNotFound)tail=[tail substringFromIndex:nl.location+1];return [@"… تم اختصار بداية السجل للعرض فقط؛ السجل الكامل محفوظ ويمكن تصديره.\n" stringByAppendingString:tail];}
static BOOL IPACreateProject(NSString *name, NSString *projectType, BOOL keyboardEnabled, NSString **createdPath, NSString **errorMessage) {
    NSFileManager *fm = NSFileManager.defaultManager;
    // Name reuse is blocked only by a live project with the same display
    // name. The on-disk folder is a sanitized form (every Arabic name
    // becomes ZenithApp), so folder existence alone must not block
    // creation after a same-named project was deleted.
    for (NSString *entry in [fm contentsOfDirectoryAtPath:IPAProjectsRoot() error:nil] ?: @[]) {
        NSString *existing = [IPAProjectsRoot() stringByAppendingPathComponent:entry];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:existing isDirectory:&isDir] || !isDir) continue;
        NSString *existingName = IPAConfigString(IPAReadConfig(existing), @"displayName", @"");
        if (existingName.length &&
            [existingName caseInsensitiveCompare:IPATrim(name)] == NSOrderedSame) {
            *errorMessage = @"يوجد مشروع IPA بهذا الاسم. اختر اسماً آخر.";
            return NO;
        }
    }
    NSString *folder = IPAExecutableName(name);
    NSString *path = [IPAProjectsRoot() stringByAppendingPathComponent:folder];
    for (NSUInteger suffix = 2; [fm fileExistsAtPath:path]; suffix++) {
        // Empty stale folder (interrupted create/delete): reclaim it.
        if (![fm contentsOfDirectoryAtPath:path error:nil].count &&
            [fm removeItemAtPath:path error:nil]) break;
        path = [IPAProjectsRoot() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@-%lu", folder, (unsigned long)suffix]];
    }
    NSError *error = nil;
    if (![fm createDirectoryAtPath:[path stringByAppendingPathComponent:@"Resources"] withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSDictionary *config = @{@"displayName": name, @"bundleID": @"com.example.myapp", @"version": @"1.0", @"build": @"1", @"minimumIOS": @"15.0", @"sdkVersion": [projectType isEqual:@"swift"] ? @"27.3" : @"16.4", @"frameworks": @"", @"libraries": @"", @"projectType": projectType ?: @"objc", @"keyboardName": name, @"keyboardRequestsOpenAccess": @NO, @"keyboardPrimaryLanguage": @"ar"};
    if (!IPAWriteConfig(path, config, &error)) { *errorMessage = error.localizedDescription; return NO; }
    if(!IPATemplateFiles(projectType,name).count){*errorMessage=@"نوع مشروع غير مدعوم.";return NO;} if(!IPAWriteTemplateFiles(path,IPATemplateFiles(projectType,name),errorMessage))return NO; if(keyboardEnabled){ if(!IPAEnsureKeyboardTemplate(path,errorMessage))return NO; if(!IPAWriteTemplateFiles(path,@{@"Sources/ViewController.m":IPAKeyboardHostViewControllerSource()},errorMessage))return NO; } *createdPath = path; return YES;
}
typedef void (^IPALogBlock)(NSString *line);
typedef void (^IPAProgressBlock)(NSString *stage, double fraction);
static BOOL IPABuildProject(NSString *projectPath, IPALogBlock log, IPAProgressBlock progress, NSString **outputIPA, NSString **errorMessage) {
    if (progress) progress(@"تجهيز ملفات المشروع", 0.02);
    NSDictionary *config = IPAReadConfig(projectPath);
    NSString *projectType = IPAConfigString(config, @"projectType", @"objc");
    if ([projectType isEqual:@"dart"]) { *errorMessage = @"هذه اللغة البرمجية غير مدعومة بشكل كامل في الوقت الحالي."; return NO; }
    if (![@[@"objc", @"objcxx", @"c", @"cpp", @"javascript", @"swift"] containsObject:projectType]) { *errorMessage = [NSString stringWithFormat:@"نوع مشروع IPA غير معروف: %@.", projectType]; return NO; }
    BOOL isSwiftProject = [projectType isEqual:@"swift"];
    BOOL usesJavaScriptCoreHost = [projectType isEqual:@"javascript"];
    BOOL keyboardEnabled = IPAHasKeyboardSources(projectPath);
    NSString *displayName = IPAConfigString(config, @"displayName", projectPath.lastPathComponent);
    NSString *bundleID = IPAConfigString(config, @"bundleID", @"");
    NSString *version = IPAConfigString(config, @"version", @"1.0");
    NSString *buildNumber = IPAConfigString(config, @"build", @"1");
    NSString *minimumRaw = IPAConfigString(config, @"minimumIOS", @"15.0"); double minimumValue = minimumRaw.doubleValue; NSString *minimum = (!IPAValidVersion(minimumRaw) || minimumValue < 12.0) ? @"15.0" : (minimumValue > 26.0 ? @"26.0" : minimumRaw);
    // Build 70: ToolchainKit itself needs iOS 17 and the downloaded
    // SDK's Swift modules are built for modern deployment targets;
    // never hand the frontend a pre-17 Swift target.
    if (isSwiftProject && minimum.doubleValue < 17.0) { minimum = @"17.0"; log(@"الحد الأدنى لـ Swift هو iOS 17.0؛ تم رفعه تلقائياً."); } if (!isSwiftProject && ![minimum isEqual:minimumRaw]) log([NSString stringWithFormat:@"تم إصلاح الحد الأدنى لإصدار iOS تلقائياً من %@ إلى %@.", minimumRaw, minimum]);
    if (isSwiftProject) {
        // Explicit Swift minimum: never silently clamp down. SwiftUI @main
        // and @StateObject need iOS 14+; the downloaded SDK is 27.3. The
        // raised 17.0 floor above must survive into -target/link/plist:
        // build 71 overwrote it with minimumRaw here, so the log claimed
        // 17.0 while the frontend still targeted iOS 15.0.
        if (!IPAValidVersion(minimumRaw) || minimumValue < 14.0 || minimumValue > 27.3) {
            *errorMessage = @"أقل إصدار iOS لمشروع Swift يجب أن يكون بين 14.0 و27.3 (SwiftUI مع @main و@StateObject يحتاج iOS 14 أو أحدث، وSDK المنزَّل هو 27.3). عدّل أقل iOS في إعدادات المشروع ثم ابنِ من جديد.";
            return NO;
        }
        minimum = minimumValue < 17.0 ? @"17.0" : minimumRaw;
    }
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
            if ([parts containsObject:@".ipa-build"] || [parts containsObject:@"Output"] || [parts containsObject:@".git"] || IPAIsKeyboardFolderName(parts.firstObject) || [@[@"extensions", @"frameworks", @"libraries", @"resources"] containsObject:parts.firstObject.lowercaseString]) { [hostEn skipDescendants]; continue; }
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
    NSString *ipaName = [executableName stringByAppendingPathExtension:@"ipa"];
    NSString *finalIPA = [outputDir stringByAppendingPathComponent:ipaName];
    [fm removeItemAtPath:finalIPA error:nil];
    NSSet *extensions = [NSSet setWithArray:@[@"m", @"mm", @"c", @"cpp", @"cc", @"cxx", @"cp", @"c++", @"swift", @"js", @"mjs", @"json", @"html", @"css", @"txt", @"png", @"jpg", @"jpeg", @"gif", @"webp", @"svg"]];
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    NSMutableArray<NSString *> *languageSources = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:projectPath];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject])) {
        NSArray<NSString *> *relativeParts = relative.pathComponents; if ([relativeParts containsObject:@".ipa-build"] || [relativeParts containsObject:@"Output"] || [relativeParts containsObject:@".git"] || IPAIsKeyboardFolderName(relativeParts.firstObject) || [@[@"extensions", @"frameworks", @"libraries", @"resources"] containsObject:relativeParts.firstObject.lowercaseString]) { [enumerator skipDescendants]; continue; }
        NSString *full = [projectPath stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSString *extension = full.pathExtension.lowercaseString;
        if (![extensions containsObject:extension]) continue;
        if (IPAIsNativeSourceExtension(extension)) {
            if (usesJavaScriptCoreHost || isSwiftProject) {
                NSString *contents = [NSString stringWithContentsOfFile:full encoding:NSUTF8StringEncoding error:nil] ?: @"";
                NSRegularExpression *mainPattern = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*(?:int|void)\\s+main\\s*\\(" options:0 error:nil];
                if ([mainPattern firstMatchInString:contents options:0 range:NSMakeRange(0, contents.length)]) {
                    log([NSString stringWithFormat:@"تخطي نقطة الدخول الأصلية %@؛ نقطة دخول هذا المشروع ليست main أصلية.", relative]);
                    continue;
                }
            }
            [sources addObject:full];
        } else if ([extension isEqual:@"swift"]) {
            [languageSources addObject:full];
        }
    }
    [sources sortUsingSelector:@selector(compare:)];
    [languageSources sortUsingSelector:@selector(compare:)];
    if (!usesJavaScriptCoreHost) {
        // Extensions/<Name>/Shared/*.swift compiles into BOTH host and
        // extension (e.g. ActivityAttributes defined once, like Xcode).
        // Build 79: this also applies to a mixed Objective-C host.
        NSString *extensionsRoot = [projectPath
            stringByAppendingPathComponent:@"Extensions"];
        for (NSString *extName in
             [fm contentsOfDirectoryAtPath:extensionsRoot error:nil] ?: @[]) {
            NSString *sharedDir = [[extensionsRoot
                stringByAppendingPathComponent:extName]
                stringByAppendingPathComponent:@"Shared"];
            for (NSString *file in
                 [fm contentsOfDirectoryAtPath:sharedDir error:nil] ?: @[]) {
                if (![file.pathExtension.lowercaseString
                        isEqualToString:@"swift"]) continue;
                NSString *full = [sharedDir
                    stringByAppendingPathComponent:file];
                if (![languageSources containsObject:full])
                    [languageSources addObject:full];
            }
        }
        [languageSources sortUsingSelector:@selector(compare:)];
    }
    if (!usesJavaScriptCoreHost && !isSwiftProject) {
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
    if (!usesJavaScriptCoreHost && !isSwiftProject && !sources.count) { *errorMessage = @"لا توجد ملفات مصدر (.m أو .mm أو .c أو .cpp) في المشروع."; return NO; }
    if (isSwiftProject && !languageSources.count) { *errorMessage = @"لا توجد ملفات .swift في مشروع Swift."; return NO; }
    // Mixed host Swift (build 79): .swift files inside a native
    // (Objective-C/C/C++) project compile whole-module with
    // otc_frontend against the downloaded SDK and link into the host
    // with the embedded lld, so a Swift extension in the same build
    // still gets the single otc_link run. No @main in host Swift:
    // the native main stays the entry point. Config
    // "hostSwift": "stub" opts out (host Swift files are skipped;
    // the project must then provide its own native replacements).
    NSString *hostSwiftMode = IPAConfigString(config, @"hostSwift", @"");
    BOOL nativeHost = [@[@"objc", @"objcxx", @"c", @"cpp"]
        containsObject:projectType];
    BOOL hasHostSwift = nativeHost && languageSources.count &&
        ![hostSwiftMode isEqualToString:@"stub"];
    NSString *hostSwiftModule = IPAConfigString(config, @"swiftModule",
                                                @"ZenithApp");
    if (languageSources.count && usesJavaScriptCoreHost) {
        *errorMessage = @"ملفات Swift داخل مشروع JavaScript غير مدعومة؛ انقلها إلى امتداد أو غيّر نوع المشروع.";
        return NO;
    }
    if (languageSources.count && nativeHost &&
        [hostSwiftMode isEqualToString:@"stub"])
        log(@"hostSwift=stub: تُخطى ملفات Swift في المضيف؛ يجب أن يوفر المشروع بدائل Objective-C بنفس الرموز.");
    if (hasHostSwift) {
        if (!ZSSwiftSDKManager.sharedManager.installedSDKPath) {
            *errorMessage = @"في المشروع ملفات Swift داخل مضيف Objective-C؛ يلزم تنزيل iOS SDK من الإعدادات ← البناء ← Swift SDK بحساب Apple الخاص بك، ثم البناء من جديد.";
            return NO;
        }
        if (!ZSSwiftResourceDirPath()) {
            *errorMessage = @"إطار ToolchainKit غير موجود داخل هذه النسخة؛ لا يمكن تجميع Swift في المضيف.";
            return NO;
        }
        BOOL moduleOK = hostSwiftModule.length > 0;
        for (NSUInteger i = 0; i < hostSwiftModule.length && moduleOK; i++) {
            unichar c = [hostSwiftModule characterAtIndex:i];
            moduleOK = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                       c == '_' || (i && c >= '0' && c <= '9');
        }
        if (!moduleOK) {
            *errorMessage = [NSString stringWithFormat:
                @"swiftModule غير صالح: %@ (حروف وأرقام و_ فقط، ولا يبدأ برقم).",
                hostSwiftModule];
            return NO;
        }
        NSRegularExpression *hostMainRegex = [NSRegularExpression
            regularExpressionWithPattern:@"(?m)^\s*@main\b"
                                 options:0 error:nil];
        for (NSString *source in languageSources) {
            NSString *text = [NSString stringWithContentsOfFile:source
                encoding:NSUTF8StringEncoding error:nil];
            if (!text) {
                *errorMessage = [NSString stringWithFormat:
                    @"تعذر قراءة %@ (الترميز ليس UTF-8).",
                    source.lastPathComponent];
                return NO;
            }
            if ([hostMainRegex firstMatchInString:text options:0
                    range:NSMakeRange(0, text.length)]) {
                *errorMessage = [NSString stringWithFormat:
                    @"@main في %@ غير مسموح داخل مضيف Objective-C؛ نقطة الدخول هي main الأصلية. احذف @main أو اجعل المشروع Swift كاملاً.",
                    source.lastPathComponent];
                return NO;
            }
            for (NSString *construct in @[@"@State", @"@Observable",
                                          @"#Preview", @"@Model"]) {
                NSString *pattern = [NSString stringWithFormat:
                    @"%@(?![A-Za-z0-9_])",
                    [NSRegularExpression
                        escapedPatternForString:construct]];
                NSRegularExpression *regex = [NSRegularExpression
                    regularExpressionWithPattern:pattern
                                         options:0 error:nil];
                if ([regex firstMatchInString:text options:0
                        range:NSMakeRange(0, text.length)]) {
                    *errorMessage = [NSString stringWithFormat:
                        @"%@ في %@ غير مدعوم في الوقت الحالي: يحتاج إضافات مترجم (macro plugins) غير مضمّنة.",
                        construct, source.lastPathComponent];
                    return NO;
                }
            }
        }
        log([NSString stringWithFormat:
            @"Swift داخل مضيف Objective-C: %lu ملف، وحدة %@، أقل iOS %@ (SDK المنزَّل).",
            (unsigned long)languageSources.count, hostSwiftModule, minimum]);
    }
    // A Swift extension links through otc_link, which runs once per
    // Studio session; fail before compiling anything when it is spent.
    {
        NSString *extensionsRoot = [projectPath
            stringByAppendingPathComponent:@"Extensions"];
        NSDirectoryEnumerator *extEnum =
            [fm enumeratorAtPath:extensionsRoot];
        NSString *extRelative = nil;
        BOOL hasSwiftExtension = NO;
        while ((extRelative = [extEnum nextObject])) {
            if ([extRelative.pathExtension.lowercaseString
                    isEqualToString:@"swift"] &&
                ![extRelative.pathComponents containsObject:@"Shared"]) {
                hasSwiftExtension = YES;
                break;
            }
        }
        if (hasSwiftExtension && !ZSSwiftLinkerCanRunAgain()) {
            *errorMessage = @"أعد تشغيل Zenith Studio ثم ابنِ من جديد (رابط Swift الداخلي لا يعمل مرة ثانية في نفس الجلسة، والامتداد يحتاجه).";
            return NO;
        }
    }
    BOOL swiftUIApp = NO;
    if (isSwiftProject) {
        // Gate: real Swift needs the user-downloaded SDK; never fall back
        // to a subset/transpile path.
        if (!ZSSwiftSDKManager.sharedManager.installedSDKPath) {
            *errorMessage = @"يلزم تنزيل iOS SDK لبناء Swift. افتح الإعدادات ← البناء ← Swift SDK، وسجّل الدخول بحساب Apple الخاص بك لتنزيله، ثم ابنِ من جديد.";
            return NO;
        }
        if (!ZSSwiftResourceDirPath()) {
            *errorMessage = @"إطار ToolchainKit غير موجود داخل هذه النسخة؛ لا يمكن تجميع Swift.";
            return NO;
        }
        if (!ZSSwiftLinkerCanRunAgain()) {
            *errorMessage = @"أعد تشغيل Zenith Studio ثم ابنِ Swift من جديد (الرابط الداخلي لا يعمل مرة ثانية في نفس الجلسة).";
            return NO;
        }
        // Exactly one @main entry point; macro-plugin constructs are
        // honestly out of scope (no plugins are bundled).
        NSUInteger mainCount = 0;
        NSRegularExpression *mainRegex = [NSRegularExpression
            regularExpressionWithPattern:@"(?m)^\\s*@main\\b" options:0 error:nil];
        NSDictionary<NSString *, NSString *> *scopedOut = @{
            @"@State": @"@State", @"@Observable": @"@Observable",
            @"#Preview": @"#Preview", @"@Model": @"@Model"};
        for (NSString *source in languageSources) {
            NSString *text = [NSString stringWithContentsOfFile:source
                encoding:NSUTF8StringEncoding error:nil];
            if (!text) { *errorMessage = [NSString stringWithFormat:@"تعذر قراءة %@ (الترميز ليس UTF-8).", source.lastPathComponent]; return NO; }
            mainCount += [mainRegex numberOfMatchesInString:text options:0
                range:NSMakeRange(0, text.length)];
            for (NSString *construct in scopedOut) {
                NSString *pattern = [NSString stringWithFormat:@"%@(?![A-Za-z0-9_])",
                    [NSRegularExpression escapedPatternForString:construct]];
                NSRegularExpression *regex = [NSRegularExpression
                    regularExpressionWithPattern:pattern options:0 error:nil];
                if ([regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) {
                    *errorMessage = [NSString stringWithFormat:
                        @"%@ في %@ غير مدعوم في الوقت الحالي: يحتاج إضافات مترجم (macro plugins) غير مضمّنة. المدعوم: Swift وSwiftUI مع @StateObject وObservableObject.",
                        construct, source.lastPathComponent];
                    return NO;
                }
            }
        }
        if (mainCount == 0) {
            *errorMessage = @"لا توجد نقطة دخول @main في مشروع Swift. أضف @main إلى بنية App (مثل قالب Swift) ثم ابنِ من جديد.";
            return NO;
        }
        if (mainCount > 1) {
            *errorMessage = @"يوجد أكثر من @main واحد في مشروع Swift؛ اترك نقطة دخول واحدة فقط ثم ابنِ من جديد.";
            return NO;
        }
        swiftUIApp = YES;
        log([NSString stringWithFormat:@"بناء Swift حقيقي: %lu ملف .swift، نقطة دخول @main واحدة، أقل iOS %@.",
             (unsigned long)languageSources.count, minimum]);
    }
    if (usesJavaScriptCoreHost) {
        NSString *hostTemplate = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"IPATemplates/ZenithIPAHost.m"];
        NSError *hostError = nil;
        NSString *hostSource = [ZSRemotePatch assetNamed:@"ZenithIPAHost.m"] ?: [NSString stringWithContentsOfFile:hostTemplate encoding:NSUTF8StringEncoding error:&hostError];
        if (!hostSource) { *errorMessage = [NSString stringWithFormat:@"تعذر تحميل مضيف JavaScriptCore: %@", hostError.localizedDescription ?: @"الملف غير موجود."]; return NO; }
        NSString *hostPath = [buildDir stringByAppendingPathComponent:@"ZenithIPAHost.m"];
        if (![hostSource writeToFile:hostPath atomically:YES encoding:NSUTF8StringEncoding error:&hostError]) { *errorMessage = hostError.localizedDescription; return NO; }
        [sources addObject:hostPath];
        NSString *javascript = nil;
            NSString *entry = [projectPath stringByAppendingPathComponent:@"main.js"];
            if (![fm fileExistsAtPath:entry]) { NSDirectoryEnumerator *jsEn=[fm enumeratorAtPath:projectPath]; NSString *jsRel; while((jsRel=[jsEn nextObject])){if([jsRel.lastPathComponent isEqual:@"main.js"]){entry=[projectPath stringByAppendingPathComponent:jsRel];break;}} }
            javascript = [NSString stringWithContentsOfFile:entry encoding:NSUTF8StringEncoding error:&hostError];
            if (!javascript) { *errorMessage = [NSString stringWithFormat:@"تعذر قراءة نقطة الدخول main.js: %@", hostError.localizedDescription ?: @"الملف غير موجود."]; return NO; }
        NSString *generatedEntry = [buildDir stringByAppendingPathComponent:@"main.js"];
        if (![javascript writeToFile:generatedEntry atomically:YES encoding:NSUTF8StringEncoding error:&hostError]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة JavaScript الناتج: %@", hostError.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
    }
    BOOL sceneAware = NO;
    NSString *sceneDelegateClass = swiftUIApp ? nil
        : IPADetectSceneDelegateClass(projectPath, sources, &sceneAware);
    if (!swiftUIApp && !sceneDelegateClass.length) {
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
    log([NSString stringWithFormat:@"بدء بناء IPA: %@ (%@)", displayName, bundleID]);
    if (keyboardEnabled) log([NSString stringWithFormat:@"وُجدت شيفرة لوحة مفاتيح في مجلد Keyboard: %@.keyboard — تنبيه: يستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع.", bundleID]);
    if (swiftUIApp) log(@"دورة حياة المشهد يديرها SwiftUI @main؛ لا SceneDelegate احتياطي ولا UIApplicationSceneManifest مفروض.");
    else log([NSString stringWithFormat:@"SceneDelegate داخل التطبيق: %@", sceneDelegateClass]);
    log([NSString stringWithFormat:@"عدد ملفات المصدر: %lu", (unsigned long)(sources.count + ((isSwiftProject || hasHostSwift) ? languageSources.count : 0))]); if (progress) progress(@"تجهيز SDK", 0.08);
    NSString *embeddedError = nil;
    NSDictionary *embedded = IPAEmbeddedLibraries(projectPath,
        [buildDir stringByAppendingPathComponent:@"ZenithStubs"],
        &embeddedError);
    if (!embedded) { *errorMessage = embeddedError ?: @"تعذر فحص Frameworks وLibraries."; return NO; }
    if ([embedded[@"frameworkNames"] count] || [embedded[@"linkInputs"] count])
        log([NSString stringWithFormat:@"مكتبات مضمّنة: إطارات %@، مدخلات ربط %lu.",
             [embedded[@"frameworkNames"] componentsJoinedByString:@", "],
             (unsigned long)[embedded[@"linkInputs"] count]]);
    NSString *settingsError = nil;
    NSArray<NSString *> *hostCompileArguments =
        IPAProjectCompileArguments(config, projectPath, &settingsError);
    NSArray<NSString *> *hostLinkArguments =
        IPAProjectLinkArguments(config, &settingsError);
    if (!hostCompileArguments || !hostLinkArguments) {
        *errorMessage = settingsError ?: @"إعدادات تجميع المشروع غير صالحة.";
        return NO;
    }
    if (hostCompileArguments.count || hostLinkArguments.count)
        log([NSString stringWithFormat:
            @"إعدادات مشروع: %lu علم تجميع، %lu علم ربط.",
            (unsigned long)hostCompileArguments.count,
            (unsigned long)hostLinkArguments.count]);
    NSMutableSet<NSString *> *configWeakFrameworks = [NSMutableSet set];
    for (NSString *entry in IPAListValue(IPAConfigString(config, @"weakFrameworks", @"")))
        [configWeakFrameworks addObject:IPANormalizeFrameworkName(entry)];
    NSMutableArray *manualFrameworks = [NSMutableArray array];
    NSMutableArray *manualLibraries = [NSMutableArray array];
    for (NSString *entry in IPAListValue(IPAConfigString(config, @"frameworks", @""))) {
        NSString *framework = IPANormalizeFrameworkName(entry);
        if (!framework.length) continue;
        if (IPAFrameworkKnownSDKValue(framework)) {
            *errorMessage = [NSString stringWithFormat:@"القيمة «%@» وضعت في إطارات المشروع؛ احذف رقم SDK؛ الأساس الوحيد SDK Zenith المطوّر 16.4.", framework];
            return NO;
        }
        if (![IPAFrameworkNames() containsObject:framework] &&
            ![embedded[@"frameworkNames"] containsObject:framework]) {
            *errorMessage = [NSString stringWithFormat:@"اسم الإطار غير معروف: %@. ضعه في Frameworks إن كان إطاراً مضمّناً.", framework];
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
    NSMutableArray *detectedFrameworks = [IPAAutoDetectFrameworks((isSwiftProject || hasHostSwift) ? [sources arrayByAddingObjectsFromArray:languageSources] : sources) mutableCopy];
    if (detectedFrameworks.count) {
        log([NSString stringWithFormat:@"الإطارات المكتشفة تلقائياً من المصدر: %@.", [detectedFrameworks componentsJoinedByString:@", "]]);
    }
    NSString *sdk = nil;
    NSString *sdkVersion = nil;
    NSString *toolchainSDKVersion = nil;
    if (isSwiftProject) {
        sdk = ZSSwiftSDKManager.sharedManager.installedSDKPath;
        sdkVersion = @"27.3";
        toolchainSDKVersion = @"27.3";
        if (progress) progress(@"تجهيز SDK", 0.15);
        log([NSString stringWithFormat:@"iOS SDK المنزَّل 27.3 — أقل iOS: %@ — arm64.", minimum]);
    } else {
        NSMutableDictionary *sdkConfig = [config mutableCopy]; sdkConfig[@"deploymentTarget"] = minimum; sdkConfig[@"sdkVersion"] = @"16.4";
        // Sole base for non-Swift: Zenith enhanced SDK 16.4 with iOS 26
        // essentials; the recorded SDK stamp stays 16.4.
        NSDictionary *sdkSettings = TMCSDKBuildSettings(sdkConfig, NSUserDefaults.standardUserDefaults, &error);
        if (!sdkSettings) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز إعدادات SDK: %@", error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
        sdkVersion = @"16.4"; // explicit stamp, like working Yy.ipa
        if ([sdkSettings[@"deploymentTarget"] isKindOfClass:NSString.class]) minimum = sdkSettings[@"deploymentTarget"];
        toolchainSDKVersion = @"16.4";
        NSString *cacheRoot = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        if (progress) progress(@"تجهيز SDK", 0.10);
        sdk = TMCPrepareSelectedSDK(NSBundle.mainBundle, cacheRoot, toolchainSDKVersion, &error);
        if (!sdk.length) { *errorMessage = [NSString stringWithFormat:@"تعذر تجهيز SDK %@: %@", toolchainSDKVersion, error.localizedDescription ?: @"خطأ غير معروف"]; return NO; }
        if (progress) progress(@"تجهيز SDK", 0.15);
        log([NSString stringWithFormat:@"SDK Zenith المطوّر 16.4 مع أساسيات iOS 26 — أقل iOS: %@ — arm64.", minimum]);
    }
    NSString *linkSDK = sdk;
    NSFileManager *sdkFileManager = NSFileManager.defaultManager;
    NSMutableArray *allFrameworks = [NSMutableArray array];
    for (NSString *framework in [detectedFrameworks arrayByAddingObjectsFromArray:manualFrameworks]) {
        if (![allFrameworks containsObject:framework]) [allFrameworks addObject:framework];
        BOOL exists = [sdkFileManager fileExistsAtPath:[[sdk stringByAppendingPathComponent:@"System/Library/Frameworks"] stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) exists = [sdkFileManager fileExistsAtPath:[[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"VendorFrameworks"] stringByAppendingPathComponent:[framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) exists = [embedded[@"frameworkNames"] containsObject:framework];
        if (!exists && hasHostSwift &&
            ZSSwiftSDKManager.sharedManager.installedSDKPath)
            exists = [sdkFileManager fileExistsAtPath:
                [[ZSSwiftSDKManager.sharedManager.installedSDKPath
                    stringByAppendingPathComponent:
                        @"System/Library/Frameworks"]
                    stringByAppendingPathComponent:
                        [framework stringByAppendingPathExtension:@"framework"]]];
        if (!exists) {
            if (isSwiftProject) {
                log([NSString stringWithFormat:@"الإطار %@ غير موجود في SDK المنزَّل؛ لن يُربط.", framework]);
            } else {
                // Modern framework absent from enhanced 16.4 stubs: do not fail.
                // Its symbols resolve at runtime via dynamic lookup on newer iOS.
                log([NSString stringWithFormat:@"الإطار الحديث %@ سيُحل وقت التشغيل على iOS الأحدث.", framework]);
            }
            [allFrameworks removeObject:framework];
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
    // Compile progress is weighted by source size so one large file
    // does not sit still then jump; reports reflect files already
    // compiled, never the file currently compiling.
    NSMutableArray<NSNumber *> *sourceWeights = [NSMutableArray array];
    double totalSourceWeight = 0;
    for (NSString *weightedSource in sources) {
        unsigned long long bytes = [[fm attributesOfItemAtPath:weightedSource error:nil][NSFileSize] unsignedLongLongValue];
        double weight = MAX(1024.0, (double)bytes);
        [sourceWeights addObject:@(weight)];
        totalSourceWeight += weight;
    }
    double completedSourceWeight = 0;
    for (NSUInteger index = 0; index < sources.count; index++) {
        NSString *source = sources[index];
        NSString *ext = source.pathExtension.lowercaseString;
        BOOL cpp = [@[@"mm", @"cpp", @"cc", @"cxx", @"cp", @"c++"] containsObject:ext];
        BOOL objc = [@[@"m", @"mm"] containsObject:ext];
        NSString *object = [buildDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu.o", (unsigned long)index]];
        NSMutableArray *arguments = [@[@"clang", @"-cc1", @"-ferror-limit", @"20", @"-fdiagnostics-parseable-fixits", @"-triple", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum], @"-emit-obj", @"-target-cpu", @"apple-a7", @"-target-feature", @"+neon", @"-target-feature", @"+fp-armv8", @"-target-abi", @"darwinpcs", @"-fgnuc-version=4.2.1", @"-mrelocation-model", @"pic", @"-pic-level", @"2", @"-fblocks", @"-isysroot", sdk, @"-internal-isystem", headers] mutableCopy];
        if (cpp) [arguments addObjectsFromArray:@[@"-stdlib=libc++", @"-std=gnu++17", @"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include/c++/v1"]]];
        [arguments addObjectsFromArray:@[@"-internal-isystem", [sdk stringByAppendingPathComponent:@"usr/include"], @"-I", include, @"-I", projectPath, @"-I", source.stringByDeletingLastPathComponent, @"-I", [projectPath stringByAppendingPathComponent:@"Sources"], @"-I", [projectPath stringByAppendingPathComponent:@"App"], @"-I", [projectPath stringByAppendingPathComponent:@"include"], @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-F", [projectPath stringByAppendingPathComponent:@"Frameworks"], @"-mframe-pointer=non-leaf", @"-funwind-tables=1"]];
        if (!isSwiftProject) [arguments addObjectsFromArray:@[@"-include", glassHeader]]; if (!cpp) [arguments addObject:@"-std=gnu17"];
        [arguments addObject:[ZSRemotePatch buildSettings][@"optimization"] ?: @"-O2"];
        [arguments addObjectsFromArray:[ZSRemotePatch buildSettings][@"compilerFlags"] ?: @[]];
        if (cpp) [arguments addObjectsFromArray:@[@"-x", objc ? @"objective-c++" : @"c++", @"-fcxx-exceptions"]];
        else if (objc) [arguments addObjectsFromArray:@[@"-x", @"objective-c"]];
        else [arguments addObjectsFromArray:@[@"-x", @"c"]];
        if (objc) [arguments addObjectsFromArray:@[@"-fobjc-arc", [NSString stringWithFormat:@"-fobjc-runtime=ios-%@", minimum], @"-fobjc-exceptions", @"-fexceptions"]];
        if (cpp) [arguments addObject:@"-fexceptions"];
        // IPAProject.json defines/includePaths/compilerFlags last, so
        // e.g. -fno-objc-arc wins over the default above.
        [arguments addObjectsFromArray:hostCompileArguments];
        [arguments addObjectsFromArray:@[@"-o", object, source]];
        log([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent]); if (progress) progress([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent], 0.15 + 0.65 * (totalSourceWeight > 0 ? completedSourceWeight / totalSourceWeight : 0));
        NSString *toolOutput = nil;
        int status = TMCRunCompilerTool(arguments, &toolOutput);
        if (toolOutput.length) log(toolOutput);
        if (status != 0 || ![fm fileExistsAtPath:object]) { *errorMessage = [NSString stringWithFormat:@"فشل تجميع %@. راجع سجل البناء.", source.lastPathComponent]; [fm removeItemAtPath:finalIPA error:nil]; return NO; } completedSourceWeight += sourceWeights[index].doubleValue; if (progress) progress([NSString stringWithFormat:@"تجميع %lu/%lu: %@", (unsigned long)(index + 1), (unsigned long)sources.count, source.lastPathComponent], 0.15 + 0.65 * (totalSourceWeight > 0 ? completedSourceWeight / totalSourceWeight : 1));
        [objects addObject:object];
    }
    if (isSwiftProject || hasHostSwift) {
        // Whole-module in-process frontend (otc_frontend). The stage is
        // opaque: report the stage-start fraction, then the completion
        // fraction only after success; elapsed time is shown by the bar.
        NSString *swiftObject = [buildDir stringByAppendingPathComponent:@"swift-main.o"];
        // Persistent module cache across builds (build 72 speed): the
        // per-build .ipa-build cache forced the frontend to reload the
        // whole SwiftUI/Foundation module graph every build (~90s on
        // device). Appwright keeps its cache in Caches per target/SDK,
        // which is why repeat builds there take seconds.
        NSString *appSupport = NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        NSString *swiftModuleCache = [[appSupport stringByAppendingPathComponent:@"ZenithStudio"]
            stringByAppendingPathComponent:@"SwiftModuleCache-27.3"];
        // A mixed host compiles its Swift against the downloaded SDK
        // while its Objective-C compiles against enhanced 16.4; a
        // pure Swift host uses the downloaded SDK for both.
        NSString *swiftSDKPath = isSwiftProject ? sdk
            : ZSSwiftSDKManager.sharedManager.installedSDKPath;
        NSMutableArray<NSString *> *swiftArguments = [NSMutableArray arrayWithObject:@"-c"];
        [swiftArguments addObjectsFromArray:languageSources];
        [swiftArguments addObjectsFromArray:@[
            @"-target", [NSString stringWithFormat:@"arm64-apple-ios%@", minimum],
            @"-sdk", swiftSDKPath,
            @"-resource-dir", ZSSwiftResourceDirPath(),
            @"-module-name", isSwiftProject ? @"ZenithApp" : hostSwiftModule,
            @"-F", [projectPath stringByAppendingPathComponent:@"Frameworks"],
            @"-Onone", @"-swift-version", @"5",
            @"-module-cache-path", swiftModuleCache,
            @"-diagnostic-style", @"llvm", @"-no-color-diagnostics",
            @"-enable-cross-import-overlays",
            // No -num-threads: with several inputs and one -o it switches
            // the frontend to per-file outputs and fails at the end with
            // "too few output file names specified" (build 71 device log,
            // after 88s of successful typechecking). Appwright's verified
            // whole-module invocation passes no such flag and no WMO flag:
            // plain inputs + single -o is whole-module mode.
            @"-parse-as-library"]];
        // Bridging header (build 74): Swift sees the project's ObjC/C
        // declarations. Config "bridgingHeader" path, else a root or
        // Sources/ BridgingHeader.h. Native objects already link into
        // the same executable; this adds the declaration surface.
        NSString *bridgingHeader = IPAConfigString(config, @"bridgingHeader", @"");
        if (bridgingHeader.length &&
            ![bridgingHeader isAbsolutePath])
            bridgingHeader = [projectPath stringByAppendingPathComponent:bridgingHeader];
        if (!bridgingHeader.length) {
            for (NSString *candidate in @[@"BridgingHeader.h",
                                          @"Sources/BridgingHeader.h"]) {
                NSString *full = [projectPath stringByAppendingPathComponent:candidate];
                if ([fm fileExistsAtPath:full]) { bridgingHeader = full; break; }
            }
        }
        if (bridgingHeader.length && [fm fileExistsAtPath:bridgingHeader]) {
            [swiftArguments addObjectsFromArray:@[@"-import-objc-header",
                bridgingHeader,
                @"-Xcc", [@"-I" stringByAppendingString:projectPath],
                @"-Xcc", [@"-I" stringByAppendingString:
                    [projectPath stringByAppendingPathComponent:@"Sources"]],
                @"-Xcc", [@"-I" stringByAppendingString:
                    [projectPath stringByAppendingPathComponent:@"App"]],
                @"-Xcc", [@"-I" stringByAppendingString:
                    [projectPath stringByAppendingPathComponent:@"include"]]]];
            // Project defines/include paths reach the bridging
            // header's clang importer as -Xcc arguments.
            for (NSUInteger flagIndex = 0;
                 flagIndex < hostCompileArguments.count; flagIndex++) {
                NSString *flag = hostCompileArguments[flagIndex];
                if ([flag hasPrefix:@"-D"])
                    [swiftArguments addObjectsFromArray:@[@"-Xcc", flag]];
                else if ([flag isEqualToString:@"-I"] &&
                         flagIndex + 1 < hostCompileArguments.count)
                    [swiftArguments addObjectsFromArray:@[@"-Xcc",
                        [@"-I" stringByAppendingString:
                            hostCompileArguments[++flagIndex]]]];
            }
            log([NSString stringWithFormat:@"جسر Swift إلى Objective-C: %@",
                 bridgingHeader.lastPathComponent]);
        }
        // Remote-patch channel (build 70): safe Swift frontend flags
        // can be adjusted without a new IPA.
        NSArray *patchSwiftFlags = [ZSRemotePatch buildSettings][@"swiftFrontendFlags"];
        if ([patchSwiftFlags isKindOfClass:NSArray.class])
            for (id flag in patchSwiftFlags)
                if ([flag isKindOfClass:NSString.class]) [swiftArguments addObject:flag];
        [swiftArguments addObjectsFromArray:@[@"-o", swiftObject]];
        // No macro-plugin flags: @State/@Observable/#Preview/@Model were
        // rejected above instead of failing obscurely in the frontend.
        [fm createDirectoryAtPath:swiftModuleCache
            withIntermediateDirectories:YES attributes:nil error:nil];
        log(hasHostSwift
            ? @"تجميع Swift المضيف (وحدة كاملة) داخل العملية..."
            : @"تجميع Swift (وحدة كاملة) داخل العملية...");
        if (progress) progress(@"تجميع Swift", 0.55);
        NSDate *swiftStart = NSDate.date;
        NSString *swiftOutput = nil;
        int swiftStatus = ZSRunSwiftFrontend(swiftArguments, &swiftOutput);
        if (swiftOutput.length) log(swiftOutput);
        log([NSString stringWithFormat:@"استغرق تجميع Swift %.1f ثانية.",
             -swiftStart.timeIntervalSinceNow]);
        if (swiftStatus != 0 || ![fm fileExistsAtPath:swiftObject]) {
            *errorMessage = @"فشل تجميع Swift. راجع سجل البناء لرسائل المترجم.";
            [fm removeItemAtPath:finalIPA error:nil];
            return NO;
        }
        if (progress) progress(@"تجميع Swift", 0.78);
        [objects addObject:swiftObject];
        // Availability checks in the Swift object call
        // ___isPlatformVersionAtLeast, normally from Apple's
        // libclang_rt.ios.a, which we must not redistribute (Appwright
        // links it explicitly). Provide our own implementation so the
        // link stage does not fail on the next cycle.
        // Pure C, headerless (build 73): the embedded clang 14 cannot
        // parse SDK 27.3 Foundation headers (175 errors on device in
        // build 72), and this shim needs none of them. It declares the
        // ObjC runtime entry points itself and reads the OS version
        // through objc_msgSend; NSOperatingSystemVersion is three
        // NSInteger fields. Signature matches libclang_rt:
        // int __isPlatformVersionAtLeast(uint32_t, uint32_t, uint32_t, uint32_t).
        NSString *shimSource = [buildDir stringByAppendingPathComponent:@"ZenithAvailability.c"];
        NSString *shimObject = [buildDir stringByAppendingPathComponent:@"zenith-availability.o"];
        NSString *shimCode =
            @"typedef unsigned int uint32_t;\n"
            @"typedef long NSInteger;\n"
            @"struct ZenithOSVersion { NSInteger major; NSInteger minor; NSInteger patch; };\n"
            @"extern void *objc_getClass(const char *name);\n"
            @"extern void *sel_registerName(const char *name);\n"
            @"extern void *objc_msgSend(void *self, void *op, ...);\n"
            @"int __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t subminor) {\n"
            @"    (void)platform;\n"
            @"    void *cls = objc_getClass(\"NSProcessInfo\");\n"
            @"    void *info = objc_msgSend(cls, sel_registerName(\"processInfo\"));\n"
            @"    struct ZenithOSVersion v = ((struct ZenithOSVersion (*)(void *, void *))objc_msgSend)"
            @"(info, sel_registerName(\"operatingSystemVersion\"));\n"
            @"    if (v.major != (NSInteger)major) return v.major > (NSInteger)major;\n"
            @"    if (v.minor != (NSInteger)minor) return v.minor > (NSInteger)minor;\n"
            @"    return v.patch >= (NSInteger)subminor;\n"
            @"}\n";
        if ([shimCode writeToFile:shimSource atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
            NSArray *shimArguments = @[@"clang", @"-cc1", @"-triple",
                [NSString stringWithFormat:@"arm64-apple-ios%@", minimum],
                @"-emit-obj", @"-x", @"c", @"-O2",
                @"-o", shimObject, shimSource];
            NSString *shimOutput = nil;
            int shimStatus = TMCRunCompilerTool(shimArguments, &shimOutput);
            if (shimStatus == 0 && [fm fileExistsAtPath:shimObject]) {
                [objects addObject:shimObject];
            } else {
                log([NSString stringWithFormat:@"تعذر بناء بديل فحص الإصدار؛ قد يفشل الربط. %@", shimOutput ?: @""]);
            }
        }
    }
    NSString *payloadDir = [buildDir stringByAppendingPathComponent:@"Payload"];
    NSString *appDir = [payloadDir stringByAppendingPathComponent:[executableName stringByAppendingPathExtension:@"app"]];
    if (![fm createDirectoryAtPath:appDir withIntermediateDirectories:YES attributes:nil error:&error]) { *errorMessage = error.localizedDescription; return NO; }
    NSString *executablePath = [appDir stringByAppendingPathComponent:executableName];
    // LLD uses the output file name as the ad-hoc CodeDirectory identifier.
    // Link under the bundle ID first, then move it to CFBundleExecutable, so
    // the placeholder signature identifier matches CFBundleIdentifier like
    // an Xcode-built app instead of being only the display/executable name.
    NSString *linkedExecutablePath = [buildDir stringByAppendingPathComponent:bundleID];
    [fm removeItemAtPath:linkedExecutablePath error:nil];
    NSMutableArray *linkArguments = [@[@"ld64.lld", @"-arch", @"arm64", @"-execute", @"-pie", @"-adhoc_codesign", @"-headerpad", @"0x1000", @"-platform_version", @"ios", minimum, toolchainSDKVersion, @"-syslibroot", linkSDK, @"-L", [linkSDK stringByAppendingPathComponent:@"usr/lib"], @"-F", [linkSDK stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-lSystem", @"-lobjc", @"-framework", @"Foundation", @"-framework", @"UIKit",@"-framework",@"CoreGraphics",@"-framework",@"QuartzCore",@"-framework",@"CoreFoundation", @"-F", vendorFrameworks, @"-rpath", @"@executable_path/Frameworks"] mutableCopy];
    // Apple ld emits chained fixups for modern iOS. The embedded LLD 14
    // accepts -fixup_chains but does not implement it (verified in the
    // generated IPA: still LC_DYLD_INFO_ONLY, and such apps are killed at
    // launch after signing while an Apple-ld build opens), so keep the
    // flag for a future linker and convert the legacy opcode streams to
    // chained fixups after linking (IPAConvertLegacyFixupsToChained).
    NSArray<NSString *> *minimumParts = [minimum componentsSeparatedByString:@"."];
    NSInteger minimumMajor = minimumParts.count ? minimumParts[0].integerValue : 0;
    NSInteger minimumMinor = minimumParts.count > 1 ? minimumParts[1].integerValue : 0;
    if (minimumMajor > 13 || (minimumMajor == 13 && minimumMinor >= 4)) [linkArguments addObject:@"-fixup_chains"];
    // -lc++ only for the enhanced 16.4 SDK, which ships libc++.tbd;
    // the downloaded SDK 27.3 index has no usr/lib/libc++.tbd and
    // Appwright's Swift link passes no -lc++ either (build 72 log:
    // "library not found for -lc++").
    if (!isSwiftProject) [linkArguments addObject:@"-lc++"];
    if (usesJavaScriptCoreHost) [linkArguments addObjectsFromArray:@[@"-framework", @"JavaScriptCore"]];
    if (isSwiftProject || hasHostSwift) {
        // Selected Swift runtime libraries from the downloaded SDK;
        // at run time they resolve from /usr/lib/swift on the device.
        // No libswift dylibs are embedded in the IPA. A mixed host
        // still links with the embedded lld against enhanced 16.4;
        // the downloaded SDK is only a fallback framework/library
        // search path (appended after the 16.4 -F above), which is
        // what keeps otc_link free for a Swift extension.
        NSString *swiftLinkSDK = isSwiftProject ? linkSDK
            : ZSSwiftSDKManager.sharedManager.installedSDKPath;
        [linkArguments addObjectsFromArray:@[
            @"-L", [swiftLinkSDK stringByAppendingPathComponent:@"usr/lib/swift"],
            @"-rpath", @"/usr/lib/swift"]];
        if (hasHostSwift)
            [linkArguments addObjectsFromArray:@[@"-F",
                [swiftLinkSDK stringByAppendingPathComponent:
                    @"System/Library/Frameworks"]]];
        for (NSString *library in @[@"swiftCore", @"swiftFoundation", @"swiftDispatch",
                                    @"swiftObjectiveC", @"swiftUIKit", @"swiftSwiftUI",
                                    @"swift_Concurrency", @"swiftXPC", @"swiftos",
                                    @"swiftDarwin", @"swift_errno", @"swift_math",
                                    @"swift_StringProcessing", @"swiftRegexBuilder",
                                    @"swiftObservation", @"swiftSynchronization"]) {
            NSString *path = [[swiftLinkSDK stringByAppendingPathComponent:@"usr/lib/swift"]
                stringByAppendingPathComponent:[NSString stringWithFormat:@"lib%@.tbd", library]];
            NSString *dylibPath = [[swiftLinkSDK stringByAppendingPathComponent:@"usr/lib/swift"]
                stringByAppendingPathComponent:[NSString stringWithFormat:@"lib%@.dylib", library]];
            if ([fm fileExistsAtPath:path] || [fm fileExistsAtPath:dylibPath])
                [linkArguments addObject:[@"-l" stringByAppendingString:library]];
        }
        // SwiftUI/Combine are not in the default set; link what the
        // sources import (auto-detected above) plus SwiftUI for @main apps.
        if (isSwiftProject) {
            if (![allFrameworks containsObject:@"SwiftUI"]) [allFrameworks addObject:@"SwiftUI"];
            if (![allFrameworks containsObject:@"Combine"]) [allFrameworks addObject:@"Combine"];
        }
    }
    NSSet *defaultFrameworks=[NSSet setWithArray:@[@"Foundation",@"UIKit",@"CoreGraphics",@"QuartzCore",@"CoreFoundation"]];
    NSSet *weakFrameworks=[NSSet setWithArray:@[@"ActivityKit",@"WidgetKit",@"Translation",@"AppIntents",@"TipKit",@"Charts",@"VisionKit",@"MusicKit",@"ShazamKit",@"WeatherKit",@"FoundationModels",@"AlarmKit",@"AccessorySetupKit",@"FinanceKit"]];
    for (NSString *framework in allFrameworks) if (![defaultFrameworks containsObject:framework]) [linkArguments addObjectsFromArray:@[([weakFrameworks containsObject:framework] || [configWeakFrameworks containsObject:framework])?@"-weak_framework":@"-framework", framework]];
    for (NSString *library in manualLibraries) [linkArguments addObject:[@"-l" stringByAppendingString:library]];
    [linkArguments addObjectsFromArray:[ZSRemotePatch buildSettings][@"linkerFlags"] ?: @[]];
    // Embedded frameworks/dylibs/static libraries (build 74): link
    // against Frameworks/ and pass dylib/.a paths as link inputs; the
    // binaries themselves are copied into the app after linking.
    if ([embedded[@"stubDir"] length])
        [linkArguments addObjectsFromArray:@[@"-F", embedded[@"stubDir"]]];
    [linkArguments addObjectsFromArray:@[@"-F",
        [projectPath stringByAppendingPathComponent:@"Frameworks"]]];
    for (NSString *framework in embedded[@"frameworkNames"])
        if (![allFrameworks containsObject:framework])
            [linkArguments addObjectsFromArray:@[@"-framework", framework]];
    [linkArguments addObjectsFromArray:embedded[@"linkInputs"]];
    // IPAProject.json linkerFlags (allowlisted), e.g.
    // -Wl,-needed_framework,libLLVM for a framework that must load
    // even when no host symbol references it directly.
    [linkArguments addObjectsFromArray:hostLinkArguments];
    [linkArguments addObjectsFromArray:objects];
    [linkArguments addObjectsFromArray:@[@"-o", linkedExecutablePath]];
    log(@"ربط الملف التنفيذي arm64..."); if (progress) progress(@"ربط الملف التنفيذي", 0.80);
    NSString *linkOutput = nil;
    int linkStatus;
    if (isSwiftProject) {
        // otc_link takes ld64-style arguments without argv[0].
        linkStatus = ZSRunSwiftLinker(
            [linkArguments subarrayWithRange:NSMakeRange(1, linkArguments.count - 1)],
            &linkOutput);
        if (linkStatus == 126) {
            *errorMessage = @"أعد تشغيل Zenith Studio ثم ابنِ Swift من جديد (الرابط الداخلي لا يعمل مرة ثانية في نفس الجلسة).";
            [fm removeItemAtPath:finalIPA error:nil];
            return NO;
        }
    } else {
        linkStatus = TMCRunCompilerTool(linkArguments, &linkOutput);
    }
    if (linkOutput.length) log(linkOutput);
    if (!isSwiftProject && (linkStatus != 0 || ![fm fileExistsAtPath:linkedExecutablePath])) {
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
    log(isSwiftProject ? @"ختم SDK التطبيق 27.3 (SDK المنزَّل)." : @"ختم SDK التطبيق 16.4 صريح مثل النسخة الشغالة، وGlass بالبحث الديناميكي وقت التشغيل.");
    if (!IPAReserveCodeSignatureSpace(executablePath, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    log(@"تم حجز مساحة توقيع كاملة داخل الملف التنفيذي حتى يكتب الموقّع الاستحقاقات والتوقيع الحقيقي.");
    {
        NSString *entitlementsError = nil;
        NSDictionary *entitlements = IPAProjectEntitlements(config, projectPath, &entitlementsError);
        if (entitlementsError) { *errorMessage = entitlementsError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        if (entitlements.count) {
            if (!IPAEmbedEntitlements(executablePath, entitlements, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
            log([NSString stringWithFormat:@"ضُمّنت الاستحقاقات في التوقيع (%lu مفتاحاً)؛ قد يستبدلها الموقّع الخارجي من ملف التعريف.", (unsigned long)entitlements.count]);
        }
    }
    if (!IPAValidateGeneratedExecutable(executablePath, sdkVersion, minimum, &executableError)) { *errorMessage = executableError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:executablePath error:nil];
    if (progress) progress(@"تجهيز الحزمة", 0.86);
    NSString *resourcesDir = [projectPath stringByAppendingPathComponent:@"Resources"];
    if (!IPACopyTree(resourcesDir, appDir, NO, executableName, errorMessage) || !IPACopyTree(projectPath, appDir, YES, executableName, errorMessage)) { [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    BOOL hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]];
    if (!hasIcon) {
        NSString *icon = [projectPath stringByAppendingPathComponent:@"AppIcon.png"];
        if ([fm fileExistsAtPath:icon]) { [fm copyItemAtPath:icon toPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"] error:nil]; hasIcon = [fm fileExistsAtPath:[appDir stringByAppendingPathComponent:@"AppIcon.png"]]; }
    }
    NSMutableDictionary *plist = [@{@"CFBundleExecutable": executableName, @"CFBundleIdentifier": bundleID, @"CFBundleName": displayName, @"CFBundleDisplayName": displayName, @"CFBundleShortVersionString": version, @"CFBundleVersion": buildNumber, @"CFBundlePackageType": @"APPL", @"CFBundleSignature": @"????", @"LSRequiresIPhoneOS": @YES, @"CFBundleInfoDictionaryVersion": @"6.0", @"MinimumOSVersion": minimum, @"UIDeviceFamily": @[@1, @2], @"UIRequiredDeviceCapabilities": @[@"arm64"], @"UISupportedInterfaceOrientations": @[@"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"], @"CFBundleDevelopmentRegion": @"ar", @"CFBundleLocalizations": @[@"ar", @"en"], @"CFBundleSupportedPlatforms": @[@"iPhoneOS"], @"DTPlatformName": @"iphoneos", @"DTPlatformVersion": sdkVersion, @"DTSDKName": [@"iphoneos" stringByAppendingString:sdkVersion], @"UIApplicationSupportsIndirectInputEvents": @YES} mutableCopy];
    if (!swiftUIApp) {
        if (!sceneDelegateClass.length) { *errorMessage = @"تعذر تحديد SceneDelegate منفّذ داخل التطبيق."; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        NSMutableDictionary *sceneConfiguration = [@{@"UISceneConfigurationName": @"Default Configuration", @"UISceneClassName": @"UIWindowScene", @"UISceneDelegateClassName": sceneDelegateClass} mutableCopy];
        plist[@"UIApplicationSceneManifest"] = @{@"UIApplicationSupportsMultipleScenes": @NO, @"UISceneConfigurations": @{@"UIWindowSceneSessionRoleApplication": @[sceneConfiguration]}};
    }
    plist[@"UILaunchScreen"] = @{};
    {
        // WidgetKit/Live Activity extension present: host must declare
        // NSSupportsLiveActivities or Activity.request fails silently.
        NSString *extensionsRoot = [projectPath
            stringByAppendingPathComponent:@"Extensions"];
        NSDirectoryEnumerator *extEnum =
            [fm enumeratorAtPath:extensionsRoot];
        NSString *extRelative = nil;
        while ((extRelative = [extEnum nextObject])) {
            if (![extRelative.pathExtension.lowercaseString
                    isEqualToString:@"swift"]) continue;
            NSString *text = [NSString stringWithContentsOfFile:
                [extensionsRoot stringByAppendingPathComponent:extRelative]
                encoding:NSUTF8StringEncoding error:nil] ?: @"";
            if ([text containsString:@"ActivityConfiguration"] ||
                [text containsString:@"WidgetBundle"]) {
                plist[@"NSSupportsLiveActivities"] = @YES;
                log(@"أُضيف NSSupportsLiveActivities لوجود امتداد WidgetKit.");
                break;
            }
        }
    }
    if (hasIcon) plist[@"CFBundleIcons"] = @{@"CFBundlePrimaryIcon": @{@"CFBundleIconFiles": @[@"AppIcon"], @"UIPrerenderedIcon": @NO}};
    {
        // Precompiled Assets.car passthrough (build 74): copied verbatim
        // by the resource passes; config "iconName" references its icon.
        NSString *assetsCarPath = [appDir stringByAppendingPathComponent:@"Assets.car"];
        BOOL hasAssetsCar = [fm fileExistsAtPath:assetsCarPath];
        NSString *iconName = IPAConfigString(config, @"iconName", @"");
        if (hasAssetsCar) {
            // No actool in Studio: a precompiled Assets.car is the
            // only catalog route. Validate the BOMStore header so a
            // truncated/renamed file fails loudly here, not on device.
            NSFileHandle *handle =
                [NSFileHandle fileHandleForReadingAtPath:assetsCarPath];
            NSData *magic = [handle readDataOfLength:8];
            [handle closeFile];
            unsigned long long carSize = [[fm attributesOfItemAtPath:
                assetsCarPath error:nil] fileSize];
            if (!carSize || ![magic isEqualToData:
                    [@"BOMStore" dataUsingEncoding:NSASCIIStringEncoding]])
                log(@"تنبيه: Assets.car غير صالح (بلا ترويسة BOMStore)؛ "
                     "قد لا تظهر الأيقونة. ضع ملفاً مولّداً من Xcode.");
            else
                log([NSString stringWithFormat:
                    @"وُجد Assets.car جاهز (%.1f MB) وسيُمرَّر كما هو.",
                    carSize / 1048576.0]);
            if (!iconName.length)
                log(@"تنبيه: Assets.car موجود بلا iconName في الإعدادات؛ "
                     "لن تُربط أيقونته تلقائياً.");
        } else if (iconName.length) {
            log(@"تنبيه: iconName مضبوط بلا Assets.car؛ ضع Assets.car "
                 "جاهزاً في Resources أو احذف iconName.");
        }
        if (iconName.length) {
            NSMutableDictionary *primaryIcon = [@{@"CFBundleIconName": iconName} mutableCopy];
            if (hasIcon) primaryIcon[@"CFBundleIconFiles"] = @[@"AppIcon"];
            plist[@"CFBundleIcons"] = @{@"CFBundlePrimaryIcon": primaryIcon};
        }
    }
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
    if (swiftUIApp) [plist removeObjectForKey:@"UIApplicationSceneManifest"];
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!plistData || ![plistData writeToFile:[appDir stringByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة Info.plist: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (![@"APPL????" writeToFile:[appDir stringByAppendingPathComponent:@"PkgInfo"] atomically:YES encoding:NSASCIIStringEncoding error:&error]) { *errorMessage = [NSString stringWithFormat:@"تعذر كتابة PkgInfo: %@", error.localizedDescription ?: @"خطأ غير معروف"]; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (progress) progress(@"تجهيز الحزمة", 0.90);
    if (keyboardEnabled) {
        NSString *keyboardError = nil;
        if (!IPABuildKeyboardExtension(projectPath, buildDir, appDir, sdk, headers, include, vendorFrameworks, glassHeader, minimum, sdkVersion, version, buildNumber, bundleID, displayName, config, log, progress, &keyboardError)) { *errorMessage = keyboardError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    }
    {
        NSString *embedError = nil;
        if (!IPAEmbedFrameworks(embedded, appDir, log, &embedError)) { *errorMessage = embedError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
        NSString *extensionsError = nil;
        if (!IPABuildGenericExtensions(projectPath, buildDir, appDir, sdk, headers, include, vendorFrameworks, glassHeader, minimum, sdkVersion, isSwiftProject, embedded, version, buildNumber, bundleID, log, progress, &extensionsError)) { *errorMessage = extensionsError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    }
    NSString *codeResourcesError = nil;
    if (!IPAWriteCodeResources(appDir, executableName, &codeResourcesError)) { *errorMessage = codeResourcesError; [fm removeItemAtPath:finalIPA error:nil]; return NO; }
    if (progress) progress(@"تغليف IPA", 0.95); log(@"تغليف Payload داخل IPA بدون روابط رمزية...");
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
    NSString *stagingRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"IPAImport-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    __block NSString *staging = stagingRoot;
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
        if (ok && !strongSelf.currentFolder.length &&
            ![NSFileManager.defaultManager fileExistsAtPath:
                [staging stringByAppendingPathComponent:@"IPAProject.json"]]) {
            // Archives often wrap the project in one top folder; unwrap
            // it so IPAProject.json lands at the project root and its
            // identity (name/bundle/version) actually applies.
            NSArray<NSString *> *top = [NSFileManager.defaultManager
                contentsOfDirectoryAtPath:staging error:nil] ?: @[];
            NSMutableArray<NSString *> *dirs = [NSMutableArray array];
            for (NSString *entry in top) {
                if ([entry hasPrefix:@"."]) continue;
                BOOL isDir = NO;
                NSString *child = [staging stringByAppendingPathComponent:entry];
                if ([NSFileManager.defaultManager fileExistsAtPath:child isDirectory:&isDir] && isDir)
                    [dirs addObject:child];
            }
            if (dirs.count == 1 && [NSFileManager.defaultManager fileExistsAtPath:
                    [dirs.firstObject stringByAppendingPathComponent:@"IPAProject.json"]])
                staging = dirs.firstObject;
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
        [NSFileManager.defaultManager removeItemAtPath:stagingRoot error:nil];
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"ملف جديد" message:@"المصادر: .m/.mm/.c/.cpp/.swift/.js/.mjs؛ والموارد: .json/.html/.css/.txt والصور داخل Resources/." preferredStyle:UIAlertControllerStyleAlert];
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
    NSDictionary *_loadedFieldValues;
    UITextView *_logView; ZSBuildProgressView *_buildProgress; UIButton *_buildButton; UIButton *_shareButton; NSString *_lastIPA; UITextField *_ownerField; UITextField *_repoField; UITextField *_branchField; UITextField *_tokenField; UILabel *_githubStatus; UIImageView *_iconPreview; TFGitHubRepositories *_githubClient; NSString *_backgroundToken; BOOL _githubAuthRecovery; NSString *_githubResumeAction; NSString *_githubResumeOwner; NSString *_githubResumeRepo; NSString *_githubResumeBranch; NSMutableString *_logBuffer; BOOL _logFlushScheduled; NSString *_githubDeviceCode; NSString *_githubUserCode; BOOL _githubPolling; NSUInteger _githubPollGeneration; BOOL _githubPollInFlight; ASWebAuthenticationSession *_githubAuthSession; id _githubActiveObserver;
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
    _loadedFieldValues = @{
        @"displayName": _nameField.text ?: @"", @"bundleID": _bundleField.text ?: @"",
        @"version": _versionField.text ?: @"", @"build": _buildField.text ?: @"",
        @"minimumIOS": _minimumField.text ?: @"", @"frameworks": _frameworksField.text ?: @"",
        @"libraries": _librariesField.text ?: @"",
    };
      [self addSectionHeader:@"الأيقونة والملفات" stack:stack]; _iconPreview = [UIImageView new]; _iconPreview.contentMode = UIViewContentModeScaleAspectFit; [_iconPreview.heightAnchor constraintEqualToConstant:96].active = YES; [stack addArrangedSubview:_iconPreview]; [self refreshIconPreview];
    [self buttonWithTitle:@"ملفات المشروع" action:@selector(openFiles) stack:stack];
    [self buttonWithTitle:@"اختيار أيقونة من الاستوديو أو الملفات" action:@selector(chooseIconSource) stack:stack];
    [self addSectionHeader:@"البناء والمشاركة" stack:stack]; _buildButton = [self buttonWithTitle:@"بناء IPA" action:@selector(buildIPA) stack:stack]; _buildButton.backgroundColor=UIColor.whiteColor; _buildButton.layer.borderColor=UIColor.whiteColor.CGColor; [_buildButton setTitleColor:UIColor.blackColor forState:UIControlStateNormal]; [_buildButton setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateDisabled]; [_buildButton.heightAnchor constraintEqualToConstant:52].active=YES;
    _buildProgress = [ZSBuildProgressView new]; _buildProgress.hidden = YES; [stack addArrangedSubview:_buildProgress];
    _shareButton = [self buttonWithTitle:@"مشاركة / تصدير IPA" action:@selector(shareIPA) stack:stack]; _shareButton.alpha=_shareButton.enabled?1:0.45; _shareButton.enabled = NO;
    UILabel *logLabel = [UILabel new]; logLabel.text = @"سجل البناء"; logLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; logLabel.textColor=UIColor.labelColor; [stack addArrangedSubview:logLabel];
    _logView = [UITextView new]; _logView.editable = NO; _logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    _logView.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; _logView.layer.cornerRadius=12; _logView.layer.borderWidth=0.5; _logView.layer.borderColor=UIColor.separatorColor.CGColor; _logView.textColor=UIColor.labelColor; _logView.textContainerInset=UIEdgeInsetsMake(12,12,12,12); _logView.selectable = YES; _logView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive; UILongPressGestureRecognizer *copyLogGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]; [_logView addGestureRecognizer:copyLogGesture]; NSString *savedLog = [NSString stringWithContentsOfFile:IPABuildLogPath(self.projectPath) encoding:NSUTF8StringEncoding error:nil]; if (savedLog.length) _logView.attributedText = ZSBuildLogAttributedString(IPADisplayLogTail(savedLog), _logView.font, UIColor.labelColor); [_logView.heightAnchor constraintEqualToConstant:260].active = YES; [stack addArrangedSubview:_logView];UIButton *exportLogButton=[UIButton buttonWithType:UIButtonTypeSystem];[exportLogButton setTitle:@"تصدير السجل" forState:UIControlStateNormal];[exportLogButton addTarget:self action:@selector(exportLog) forControlEvents:UIControlEventTouchUpInside];[stack addArrangedSubview:exportLogButton];
}
- (void)reloadConfigFieldsIfChangedOnDisk {
    if (self.gitHubOnly || !_nameField) return;
    NSDictionary *config = IPAReadConfig(self.projectPath);
    NSDictionary *disk = @{
        @"displayName": IPAConfigString(config, @"displayName", self.projectPath.lastPathComponent),
        @"bundleID": IPAConfigString(config, @"bundleID", @"com.example.myapp"),
        @"version": IPAConfigString(config, @"version", @"1.0"),
        @"build": IPAConfigString(config, @"build", @"1"),
        @"minimumIOS": IPAConfigString(config, @"minimumIOS", @"15.0"),
        @"frameworks": IPAConfigString(config, @"frameworks", @""),
        @"libraries": IPAConfigString(config, @"libraries", @""),
    };
    if (!_loadedFieldValues) { _loadedFieldValues = disk; return; }
    // Apply disk values only to fields the user has not edited since
    // they were loaded, so imported identity wins without losing edits.
    NSMutableDictionary *loaded = [_loadedFieldValues mutableCopy];
    struct { NSString *key; UITextField *field; } rows[] = {
        {@"displayName", _nameField}, {@"bundleID", _bundleField},
        {@"version", _versionField}, {@"build", _buildField},
        {@"minimumIOS", _minimumField}, {@"frameworks", _frameworksField},
        {@"libraries", _librariesField},
    };
    for (NSUInteger i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        NSString *key = rows[i].key;
        if ([IPATrim(rows[i].field.text ?: @"") isEqual:loaded[key] ?: @""] &&
            ![disk[key] isEqual:loaded[key] ?: @""]) {
            rows[i].field.text = disk[key];
            loaded[key] = disk[key];
        }
    }
    _loadedFieldValues = loaded;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self reloadConfigFieldsIfChangedOnDisk];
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
    NSDictionary *diskConfig = IPAReadConfig(self.projectPath);
    NSString *sdkVersion = IPAConfigString(diskConfig, @"sdkVersion",
        [IPAConfigString(diskConfig, @"projectType", @"objc") isEqual:@"swift"] ? @"27.3" : @"16.4");
    NSDictionary *config = @{@"displayName": IPATrim(_nameField.text ?: @""), @"bundleID": IPATrim(_bundleField.text ?: @""), @"version": IPATrim(_versionField.text ?: @""), @"build": IPATrim(_buildField.text ?: @""), @"sdkVersion": sdkVersion, @"minimumIOS": IPATrim(_minimumField.text ?: @""), @"frameworks": IPATrim(_frameworksField.text ?: @""), @"libraries": IPATrim(_librariesField.text ?: @""), @"githubOwner": IPATrim(_ownerField.text ?: @""), @"githubRepo": IPATrim(_repoField.text ?: @""), @"githubBranch": IPATrim(_branchField.text ?: @"main")};
    if (![config[@"displayName"] length]) { IPAShowAlert(self, @"اسم التطبيق فارغ", @"أدخل اسماً للتطبيق."); return NO; }
    if (!IPAValidBundleID(config[@"bundleID"])) { IPAShowAlert(self, @"معرّف حزمة غير صحيح", @"استخدم صيغة مثل com.example.myapp"); return NO; }
    if (!IPAValidVersion(config[@"version"]) || !IPAValidVersion(config[@"build"]) || !IPAValidVersion(config[@"minimumIOS"])) { IPAShowAlert(self, @"قيم غير صحيحة", @"الإصدار ورقم البناء وأقل iOS يجب أن تكون أرقاماً ونقاطاً فقط."); return NO; }
    NSError *error = nil;
    NSMutableDictionary *mergedConfig = [IPAReadConfig(self.projectPath) mutableCopy]; [mergedConfig addEntriesFromDictionary:config]; [mergedConfig removeObjectForKey:@"keyboardEnabled"]; if (!IPAWriteConfig(self.projectPath, mergedConfig, &error)) { IPAShowAlert(self, @"تعذر الحفظ", error.localizedDescription ?: @"خطأ غير معروف"); return NO; }
    _loadedFieldValues = @{
        @"displayName": config[@"displayName"], @"bundleID": config[@"bundleID"],
        @"version": config[@"version"], @"build": config[@"build"],
        @"minimumIOS": config[@"minimumIOS"], @"frameworks": config[@"frameworks"],
        @"libraries": config[@"libraries"],
    };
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

- (void)buildIPA {
    if (![self saveSettings]) return;
    if (TMCBuildIsRunning()) { IPAShowAlert(self, @"بناء قيد التشغيل", @"يوجد بناء آخر قيد التشغيل. انتظر حتى ينتهي."); return; }
    _buildButton.enabled = NO; _shareButton.enabled = NO; [_buildProgress startWithTitle:@"بناء IPA" stage:@"تجهيز ملفات المشروع"]; _logView.text = @""; _lastIPA = nil; [NSFileManager.defaultManager removeItemAtPath:IPABuildLogPath(self.projectPath) error:nil]; UIBackgroundTaskIdentifier backgroundTask = ZSBuildBackgroundBegin(); [self appendLog:@"بدأ البناء. قد يستمر التنفيذ لفترة محدودة بعد مغادرة التطبيق، وفقاً لما يسمح به iOS."];
    NSString *projectPath = self.projectPath;
    __weak typeof(self) weakSelf = self;
    // Dedicated 64 MB-stack thread (build 77): GCD worker stacks are
    // 544 KB and the build path (clang/lld in-process) needs far more.
    NSThread *buildThread = [[NSThread alloc] initWithBlock:^{
        NSString *output = nil; NSString *errorMessage = nil;
        BOOL ok = IPABuildProject(projectPath, ^(NSString *line) { __strong typeof(weakSelf) strongSelf = weakSelf; if (strongSelf) [strongSelf appendLog:line]; else IPAPersistLog(projectPath, line); }, ^(NSString *stage, double fraction) { dispatch_async(dispatch_get_main_queue(), ^{ __strong typeof(weakSelf) strongSelf = weakSelf; [strongSelf->_buildProgress updateFraction:fraction stage:stage]; }); }, &output, &errorMessage); dispatch_async(dispatch_get_main_queue(), ^{ ZSBuildBackgroundEnd(backgroundTask); });
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return; strongSelf->_buildButton.enabled = YES; [strongSelf->_buildProgress finishWithSuccess:ok];
            if (ok) { strongSelf->_lastIPA = output; strongSelf->_shareButton.enabled = YES; strongSelf->_shareButton.alpha=1; IPAShowAlert(strongSelf, @"اكتمل بناء IPA", [NSString stringWithFormat:@"الملف جاهز للمشاركة أو التصدير: %@", output.lastPathComponent]); }
            else { [strongSelf appendLog:[NSString stringWithFormat:@"فشل البناء: %@", errorMessage ?: @"خطأ غير معروف"]]; IPAShowAlert(strongSelf, @"فشل بناء IPA", errorMessage ?: @"خطأ غير معروف"); }
        });
    }];
    buildThread.stackSize = 64 * 1024 * 1024;
    buildThread.qualityOfService = NSQualityOfServiceUserInitiated;
    [buildThread start];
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
        if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) continue;
        // Clean stale empty folders left by interrupted create/delete so
        // they neither list as projects nor reserve a name.
        if (![fm contentsOfDirectoryAtPath:path error:nil].count) {
            [fm removeItemAtPath:path error:nil];
            continue;
        }
        [projects addObject:path];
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
        @{@"title":@"Swift",@"type":@"swift"}
    ];
    for (NSDictionary *option in options) {
        BOOL isSwift=[option[@"type"] isEqual:@"swift"];
        BOOL swiftSDKReady=ZSSwiftSDKManager.sharedManager.installedSDKPath!=nil;
        NSString *optionTitle=isSwift&&!swiftSDKReady
            ?@"Swift — يلزم تنزيل SDK من الإعدادات ← البناء ← Swift SDK"
            :option[@"title"];
        UIAlertAction *languageAction=[UIAlertAction actionWithTitle:optionTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            NSString *nameMessage=[option[@"keyboard"] boolValue]
                ?@"أدخل اسم التطبيق. تنبيه: لوحة المفاتيح تستهلك معرّف تطبيق إضافياً (App ID) عند التوقيع."
                :(isSwift&&!swiftSDKReady
                    ?@"أدخل اسم التطبيق. تنبيه: بناء Swift يحتاج تنزيل iOS SDK أولاً من الإعدادات ← البناء ← Swift SDK بحساب Apple الخاص بك؛ يمكنك إنشاء المشروع الآن وتنزيل SDK قبل البناء. حدود Swift: @StateObject يعمل، و@State و@Observable و#Preview و@Model غير مدعومة في الوقت الحالي."
                    :@"أدخل اسم التطبيق");
            UIAlertController *nameAlert=[UIAlertController alertControllerWithTitle:option[@"title"] message:nameMessage preferredStyle:UIAlertControllerStyleAlert];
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
        // Swift stays selectable; without the SDK the name alert below
        // explains the download step instead of silently disabling it.
        languageAction.enabled=YES;
        [types addAction:languageAction];
    }
    [types addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    types.popoverPresentationController.sourceView=self.view;
    types.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);
    [self presentViewController:types animated:YES completion:nil];
}
@end
UIViewController *TMCIPAStudioRoot(void) { return [IPAProjectListViewController new]; }
