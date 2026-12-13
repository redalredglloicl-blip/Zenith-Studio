#import "RemotePatch.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>

NSNotificationName const ZSRemotePatchDidChangeNotification = @"ZSRemotePatchDidChangeNotification";

static NSString * const ZSRemotePatchURL = @"https://spychat-4f8d5-default-rtdb.firebaseio.com/zenithStudio/patch.json";
static const NSUInteger ZSRemotePatchMaximumBytes = 1024 * 1024;
static const NSTimeInterval ZSRemotePatchThrottle = 5 * 60;

static NSDictionary *ZSRemotePatchCurrent;
static NSString *ZSRemotePatchCurrentHash;
static NSString *ZSRemotePatchStatusCode = @"bundled";
static BOOL ZSRemotePatchLoaded;
static BOOL ZSRemotePatchRefreshing;
static UIView *ZSRemotePatchToast;
static UIActivityIndicatorView *ZSRemotePatchSpinner;
static UILabel *ZSRemotePatchToastLabel;
static UIProgressView *ZSRemotePatchProgress;

static BOOL ZSRemotePatchIsBool(id value) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    const char *type = [value objCType];
    return type && (strcmp(type, @encode(BOOL)) == 0 || strcmp(type, "c") == 0);
}

static BOOL ZSRemotePatchInteger(id value, NSInteger minimum, NSInteger maximum, NSInteger *result) {
    if (![value isKindOfClass:NSNumber.class] || ZSRemotePatchIsBool(value)) return NO;
    double number = [value doubleValue];
    if (!isfinite(number) || floor(number) != number || number < minimum || number > maximum) return NO;
    if (result) *result = (NSInteger)number;
    return YES;
}

static BOOL ZSRemotePatchVersionString(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *text = value;
    if (!text.length || text.length > 16) return NO;
    for (NSString *part in [text componentsSeparatedByString:@"."]) {
        if (!part.length || part.length > 3) return NO;
        if ([part rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) return NO;
    }
    return YES;
}

static NSArray<NSString *> *ZSRemotePatchFormatTokens(NSString *text) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"%(?:\\d+\\$)?[-+ #0]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiouxXfFeEgGaAcCsSp%]"
                                                                             options:0 error:nil];
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSTextCheckingResult *match in [regex matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *token = [text substringWithRange:match.range];
        if (![token isEqual:@"%%"]) [tokens addObject:token];
    }
    return tokens;
}

static BOOL ZSRemotePatchSafeRelativePath(NSString *path) {
    if (!path.length || path.length > 240 || [path hasPrefix:@"/"] || [path containsString:@"\\"] ||
        [path containsString:@"\0"]) return NO;
    NSArray *parts = [path componentsSeparatedByString:@"/"];
    if (!parts.count || parts.count > 7) return NO;
    for (NSString *part in parts) {
        if (!part.length || [part isEqual:@"."] || [part isEqual:@".."] || [part hasPrefix:@"."]) return NO;
    }
    NSSet *extensions = [NSSet setWithArray:@[@"m", @"mm", @"h", @"c", @"cpp", @"cc", @"cxx", @"C",
                                               @"swift", @"dart", @"js", @"json", @"md", @"txt", @"plist"]];
    return [extensions containsObject:path.pathExtension];
}

static BOOL ZSRemotePatchPlistValue(id value, NSUInteger depth) {
    if (depth > 5) return NO;
    if ([value isKindOfClass:NSString.class]) return [value length] <= 2000;
    if ([value isKindOfClass:NSNumber.class]) return isfinite([value doubleValue]);
    if ([value isKindOfClass:NSArray.class]) {
        if ([value count] > 100) return NO;
        for (id item in value) if (!ZSRemotePatchPlistValue(item, depth + 1)) return NO;
        return YES;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value count] > 100) return NO;
        for (id key in value) {
            if (![key isKindOfClass:NSString.class] || ![key length] || [key length] > 200 ||
                !ZSRemotePatchPlistValue(value[key], depth + 1)) return NO;
        }
        return YES;
    }
    return NO;
}

static BOOL ZSRemotePatchSafeName(NSString *name) {
    if (!name.length || name.length > 80) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+-."];
    return [name rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound &&
           ![name containsString:@".."];
}

static BOOL ZSRemotePatchCompilerFlag(NSString *flag) {
    if (!flag.length || flag.length > 120 || [flag containsString:@" "] || [flag containsString:@"/"]) return NO;
    NSSet *exact = [NSSet setWithArray:@[@"-O0", @"-O1", @"-O2", @"-O3", @"-Os", @"-Oz",
        @"-fobjc-arc", @"-fno-objc-arc", @"-fexceptions", @"-fno-exceptions",
        @"-fcxx-exceptions", @"-fno-cxx-exceptions", @"-funwind-tables", @"-fno-unwind-tables",
        @"-fvisibility=hidden", @"-fvisibility=default", @"-Wall", @"-Wextra", @"-Wno-unused-parameter",
        @"-Wno-unused-variable", @"-Wno-unused-function", @"-Wno-deprecated-declarations"]];
    if ([exact containsObject:flag]) return YES;
    if ([flag hasPrefix:@"-std="]) {
        return [@[@"-std=c11", @"-std=c17", @"-std=gnu11", @"-std=gnu17", @"-std=c++14", @"-std=gnu++14",
                  @"-std=c++17", @"-std=gnu++17", @"-std=c++20", @"-std=gnu++20"] containsObject:flag];
    }
    if ([flag hasPrefix:@"-D"]) {
        NSString *body = [flag substringFromIndex:2];
        NSArray *parts = [body componentsSeparatedByString:@"="];
        if (parts.count > 2 || !ZSRemotePatchSafeName(parts.firstObject)) return NO;
        return parts.count == 1 || ZSRemotePatchSafeName(parts.lastObject);
    }
    if ([flag hasPrefix:@"-Wno-"] || [flag hasPrefix:@"-W"]) return ZSRemotePatchSafeName([flag substringFromIndex:2]);
    return NO;
}

static BOOL ZSRemotePatchLinkerFlag(NSString *flag) {
    if (!flag.length || flag.length > 160 || [flag containsString:@" "]) return NO;
    NSSet *exact = [NSSet setWithArray:@[@"-dead_strip", @"-no_dead_strip", @"-fixup_chains",
                                          @"-no_fixup_chains", @"-export_dynamic", @"-all_load", @"-ObjC"]];
    if ([exact containsObject:flag]) return YES;
    if ([flag hasPrefix:@"-l"]) return ZSRemotePatchSafeName([flag substringFromIndex:2]);
    if ([flag hasPrefix:@"-rpath,@executable_path/"]) {
        NSString *path = [flag substringFromIndex:@"-rpath,@executable_path/".length];
        return path.length && ![path containsString:@".."] && ![path containsString:@"\\"];
    }
    return NO;
}

static BOOL ZSRemotePatchValidateStringMap(id value, NSUInteger maximumCount, NSUInteger maximumLength,
                                           BOOL checkFormats) {
    if (!value) return YES;
    if (![value isKindOfClass:NSDictionary.class] || [value count] > maximumCount) return NO;
    for (id key in value) {
        id item = value[key];
        if (![key isKindOfClass:NSString.class] || ![key length] || [key length] > maximumLength ||
            ![item isKindOfClass:NSString.class] || [item length] > maximumLength) return NO;
        if (checkFormats && ![ZSRemotePatchFormatTokens(key) isEqual:ZSRemotePatchFormatTokens(item)]) return NO;
    }
    return YES;
}

static BOOL ZSRemotePatchValidate(NSDictionary *patch, NSString **reason) {
    if (![patch isKindOfClass:NSDictionary.class]) { *reason = @"not-object"; return NO; }
    NSInteger schema = 0, version = 0;
    if (!ZSRemotePatchInteger(patch[@"schemaVersion"], 1, 1, &schema) ||
        !ZSRemotePatchInteger(patch[@"patchVersion"], 1, 1000000000, &version)) {
        *reason = @"version"; return NO;
    }
    if (patch[@"enabled"] && !ZSRemotePatchIsBool(patch[@"enabled"])) { *reason = @"enabled"; return NO; }
    NSInteger build = [NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] integerValue];
    NSInteger bound = 0;
    if (patch[@"minBuild"]) {
        if (!ZSRemotePatchInteger(patch[@"minBuild"], 1, 1000000000, &bound) || build < bound) {
            *reason = @"min-build"; return NO;
        }
    }
    if (patch[@"maxBuild"]) {
        if (!ZSRemotePatchInteger(patch[@"maxBuild"], 1, 1000000000, &bound) || build > bound) {
            *reason = @"max-build"; return NO;
        }
    }
    if (patch[@"notes"] && (![patch[@"notes"] isKindOfClass:NSString.class] || [patch[@"notes"] length] > 1000)) {
        *reason = @"notes"; return NO;
    }

    id translations = patch[@"translations"];
    if (translations) {
        if (![translations isKindOfClass:NSDictionary.class]) { *reason = @"translations"; return NO; }
        for (NSString *language in translations) {
            if (![@[@"ar", @"en"] containsObject:language] ||
                !ZSRemotePatchValidateStringMap(translations[language], 2000, 1000, YES)) {
                *reason = @"translations"; return NO;
            }
        }
    }

    id templates = patch[@"templates"];
    if (templates) {
        if (![templates isKindOfClass:NSDictionary.class]) { *reason = @"templates"; return NO; }
        NSSet *types = [NSSet setWithArray:@[@"objc", @"objcxx", @"c", @"cpp", @"swift", @"dart", @"javascript"]];
        for (NSString *type in templates) {
            NSDictionary *files = templates[type];
            if (![types containsObject:type] || ![files isKindOfClass:NSDictionary.class] || files.count > 100) {
                *reason = @"templates"; return NO;
            }
            for (NSString *path in files) {
                id content = files[path];
                if (!ZSRemotePatchSafeRelativePath(path) || ![content isKindOfClass:NSString.class] ||
                    [content length] > 131072) { *reason = @"template-file"; return NO; }
            }
        }
    }

    id assets = patch[@"assets"];
    if (assets) {
        if (![assets isKindOfClass:NSDictionary.class]) { *reason = @"assets"; return NO; }
        NSSet *allowed = [NSSet setWithArray:@[@"ZenithIPAHost.m", @"ZenithSwiftBridge.h", @"ZenithSwiftBridge.m"]];
        for (NSString *name in assets) {
            id content = assets[name];
            if (![allowed containsObject:name] || ![content isKindOfClass:NSString.class] ||
                [content length] > 262144) { *reason = @"asset"; return NO; }
        }
    }

    id settings = patch[@"settings"];
    if (settings) {
        if (![settings isKindOfClass:NSDictionary.class]) { *reason = @"settings"; return NO; }
        id defaults = settings[@"defaults"];
        if (defaults) {
            if (![defaults isKindOfClass:NSDictionary.class]) { *reason = @"defaults"; return NO; }
            for (NSString *key in defaults) {
                id value = defaults[key]; BOOL valid = NO;
                if ([key isEqual:@"StudioTheme"]) valid = ZSRemotePatchInteger(value, 0, 3, NULL);
                else if ([key isEqual:@"StudioFont"]) valid = ZSRemotePatchInteger(value, 10, 24, NULL);
                else if ([key isEqual:@"StudioSDKVersion"]) valid = [@[@"16.4", @"26.0"] containsObject:value];
                else if ([key isEqual:@"StudioDeploymentTarget"]) valid = ZSRemotePatchVersionString(value) && [value doubleValue] >= 12.0 && [value doubleValue] <= 26.0;
                else if ([key isEqual:@"StudioOptimization"]) valid = [@[@"debug", @"release-size", @"release-speed", @"-O0", @"-O1", @"-O2", @"-O3", @"-Os", @"-Oz"] containsObject:value];
                else if ([key isEqual:@"StudioSymbolPolicy"]) valid = [@[@"auto", @"keep"] containsObject:value];
                else if ([key isEqual:@"StudioCxxStandard"]) valid = [@[@"c++14", @"gnu++14", @"c++17", @"gnu++17", @"c++20", @"gnu++20"] containsObject:value];
                if (!valid) { *reason = @"default-value"; return NO; }
            }
        }
        id buildSettings = settings[@"build"];
        if (buildSettings) {
            if (![buildSettings isKindOfClass:NSDictionary.class]) { *reason = @"build-settings"; return NO; }
            id optimization = buildSettings[@"optimization"];
            if (optimization && ![@[@"-O0", @"-O1", @"-O2", @"-O3", @"-Os", @"-Oz"] containsObject:optimization]) {
                *reason = @"optimization"; return NO;
            }
            for (NSString *key in @[@"frameworks", @"libraries"]) {
                id values = buildSettings[key];
                if (!values) continue;
                if (![values isKindOfClass:NSArray.class] || [values count] > 50) { *reason = key; return NO; }
                for (id value in values) if (![value isKindOfClass:NSString.class] || !ZSRemotePatchSafeName(value)) {
                    *reason = key; return NO;
                }
            }
            for (NSString *key in @[@"compilerFlags", @"linkerFlags"]) {
                id values = buildSettings[key];
                if (!values) continue;
                if (![values isKindOfClass:NSArray.class] || [values count] > 50) { *reason = key; return NO; }
                for (id value in values) {
                    BOOL valid = [value isKindOfClass:NSString.class] &&
                        ([key isEqual:@"compilerFlags"] ? ZSRemotePatchCompilerFlag(value)
                                                        : ZSRemotePatchLinkerFlag(value));
                    if (!valid) { *reason = key; return NO; }
                }
            }
        }
    }

    id plist = patch[@"generatedPlist"];
    if (plist) {
        if (![plist isKindOfClass:NSDictionary.class]) { *reason = @"plist"; return NO; }
        NSSet *allowed = [NSSet setWithArray:@[
            @"UILaunchScreen", @"UISupportedInterfaceOrientations", @"UIStatusBarStyle",
            @"UIViewControllerBasedStatusBarAppearance", @"UIRequiresFullScreen", @"UIUserInterfaceStyle",
            @"CFBundleLocalizations", @"CFBundleDevelopmentRegion",
            @"UIApplicationSupportsIndirectInputEvents", @"ITSAppUsesNonExemptEncryption",
            @"LSApplicationQueriesSchemes", @"NSAppTransportSecurity", @"UIBackgroundModes",
            @"UIFileSharingEnabled", @"LSSupportsOpeningDocumentsInPlace", @"UISupportsDocumentBrowser",
            @"CADisableMinimumFrameDurationOnPhone", @"GCSupportsControllerUserInteraction",
            @"NSCameraUsageDescription", @"NSPhotoLibraryUsageDescription", @"NSMicrophoneUsageDescription",
            @"NSLocationWhenInUseUsageDescription", @"NSContactsUsageDescription",
            @"NSCalendarsUsageDescription", @"NSRemindersUsageDescription", @"NSBluetoothAlwaysUsageDescription",
            @"NSLocalNetworkUsageDescription", @"NSUserTrackingUsageDescription"]];
        for (NSString *key in plist) {
            if (![allowed containsObject:key] || !ZSRemotePatchPlistValue(plist[key], 0)) {
                *reason = @"plist-key"; return NO;
            }
        }
    }
    return YES;
}

static NSString *ZSRemotePatchHash(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hash = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hash appendFormat:@"%02x", digest[i]];
    return hash;
}

static NSString *ZSRemotePatchDirectory(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *directory = [[base stringByAppendingPathComponent:@"ZenithStudio"] stringByAppendingPathComponent:@"RemotePatch"];
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    return directory;
}

static NSString *ZSRemotePatchPath(NSString *name) {
    return [ZSRemotePatchDirectory() stringByAppendingPathComponent:name];
}

static NSDictionary *ZSRemotePatchReadFile(NSString *name, NSString **hash) {
    NSData *data = [NSData dataWithContentsOfFile:ZSRemotePatchPath(name)];
    if (!data.length || data.length > ZSRemotePatchMaximumBytes) return nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *reason = nil;
    if (![object isKindOfClass:NSDictionary.class] || !ZSRemotePatchValidate(object, &reason) ||
        (object[@"enabled"] && ![object[@"enabled"] boolValue])) return nil;
    if (hash) *hash = ZSRemotePatchHash(data);
    return object;
}

static void ZSRemotePatchApplyDefaults(void) {
    // Rebuild the registration domain so rollback also removes defaults that
    // came from the patch being rolled back. Explicit user values live in a
    // different domain and are not touched.
    [NSUserDefaults.standardUserDefaults removeVolatileDomainForName:NSRegistrationDomain];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        @"StudioTheme": @1, @"StudioFont": @14,
        @"StudioSDKVersion": @"26.0", @"StudioDeploymentTarget": @"15.0"}];
    NSDictionary *defaults = ZSRemotePatchCurrent[@"settings"][@"defaults"];
    if ([defaults isKindOfClass:NSDictionary.class] && defaults.count)
        [NSUserDefaults.standardUserDefaults registerDefaults:defaults];
}

static void ZSRemotePatchSetCurrent(NSDictionary *patch, NSString *hash, NSString *status) {
    @synchronized (ZSRemotePatch.class) {
        ZSRemotePatchCurrent = [patch copy];
        ZSRemotePatchCurrentHash = [hash copy];
        ZSRemotePatchStatusCode = [status copy];
        ZSRemotePatchLoaded = YES;
    }
    ZSRemotePatchApplyDefaults();
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:ZSRemotePatchDidChangeNotification object:nil];
    });
}

static void ZSRemotePatchLoadCached(void) {
    @synchronized (ZSRemotePatch.class) {
        if (ZSRemotePatchLoaded) return;
        ZSRemotePatchLoaded = YES;
    }
    NSString *hash = nil;
    NSDictionary *patch = ZSRemotePatchReadFile(@"current.json", &hash);
    if (patch) ZSRemotePatchSetCurrent(patch, hash, @"cached");
    else ZSRemotePatchApplyDefaults();
}

static BOOL ZSRemotePatchEnglish(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"StudioLanguage"] isEqual:@"en"];
}

static UIWindow *ZSRemotePatchKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in [(UIWindowScene *)scene windows])
            if (window.isKeyWindow) return window;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

static void ZSRemotePatchShowToast(NSString *text, BOOL spinning, float progress, BOOL autoHide) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = ZSRemotePatchKeyWindow();
        if (!window) return;
        if (!ZSRemotePatchToast) {
            ZSRemotePatchToast = [[UIView alloc] initWithFrame:CGRectZero];
            ZSRemotePatchToast.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
            ZSRemotePatchToast.layer.cornerRadius = 18;
            ZSRemotePatchToast.layer.masksToBounds = YES;
            ZSRemotePatchToast.userInteractionEnabled = NO;
            ZSRemotePatchSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            ZSRemotePatchSpinner.color = UIColor.whiteColor;
            ZSRemotePatchToastLabel = [UILabel new];
            ZSRemotePatchToastLabel.textColor = UIColor.whiteColor;
            ZSRemotePatchToastLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
            ZSRemotePatchToastLabel.numberOfLines = 2;
            ZSRemotePatchToastLabel.textAlignment = NSTextAlignmentCenter;
            ZSRemotePatchProgress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
            ZSRemotePatchProgress.tintColor = UIColor.whiteColor;
            ZSRemotePatchProgress.trackTintColor = [UIColor colorWithWhite:1 alpha:0.25];
            for (UIView *view in @[ZSRemotePatchSpinner, ZSRemotePatchToastLabel, ZSRemotePatchProgress]) {
                view.translatesAutoresizingMaskIntoConstraints = NO;
                [ZSRemotePatchToast addSubview:view];
            }
            [NSLayoutConstraint activateConstraints:@[
                [ZSRemotePatchSpinner.leadingAnchor constraintEqualToAnchor:ZSRemotePatchToast.leadingAnchor constant:14],
                [ZSRemotePatchSpinner.centerYAnchor constraintEqualToAnchor:ZSRemotePatchToast.centerYAnchor],
                [ZSRemotePatchToastLabel.leadingAnchor constraintEqualToAnchor:ZSRemotePatchSpinner.trailingAnchor constant:10],
                [ZSRemotePatchToastLabel.trailingAnchor constraintEqualToAnchor:ZSRemotePatchToast.trailingAnchor constant:-14],
                [ZSRemotePatchToastLabel.topAnchor constraintEqualToAnchor:ZSRemotePatchToast.topAnchor constant:10],
                [ZSRemotePatchProgress.leadingAnchor constraintEqualToAnchor:ZSRemotePatchToastLabel.leadingAnchor],
                [ZSRemotePatchProgress.trailingAnchor constraintEqualToAnchor:ZSRemotePatchToastLabel.trailingAnchor],
                [ZSRemotePatchProgress.topAnchor constraintEqualToAnchor:ZSRemotePatchToastLabel.bottomAnchor constant:7],
                [ZSRemotePatchProgress.bottomAnchor constraintEqualToAnchor:ZSRemotePatchToast.bottomAnchor constant:-10],
                [ZSRemotePatchProgress.heightAnchor constraintEqualToConstant:3]
            ]];
        }
        if (ZSRemotePatchToast.superview != window) {
            [ZSRemotePatchToast removeFromSuperview];
            ZSRemotePatchToast.translatesAutoresizingMaskIntoConstraints = NO;
            [window addSubview:ZSRemotePatchToast];
            [NSLayoutConstraint activateConstraints:@[
                [ZSRemotePatchToast.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
                [ZSRemotePatchToast.topAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.topAnchor constant:12],
                [ZSRemotePatchToast.widthAnchor constraintLessThanOrEqualToAnchor:window.widthAnchor multiplier:0.88],
                [ZSRemotePatchToast.widthAnchor constraintGreaterThanOrEqualToConstant:220]
            ]];
        }
        [window bringSubviewToFront:ZSRemotePatchToast];
        ZSRemotePatchToast.alpha = 1;
        ZSRemotePatchToastLabel.text = text;
        ZSRemotePatchProgress.hidden = progress < 0;
        if (progress >= 0) [ZSRemotePatchProgress setProgress:MIN(1, MAX(0, progress)) animated:YES];
        if (spinning) [ZSRemotePatchSpinner startAnimating]; else [ZSRemotePatchSpinner stopAnimating];
        ZSRemotePatchSpinner.hidden = !spinning;
        [NSObject cancelPreviousPerformRequestsWithTarget:ZSRemotePatch.class
                                                 selector:@selector(hideToast)
                                                   object:nil];
        if (autoHide)
            [ZSRemotePatch.class performSelector:@selector(hideToast) withObject:nil afterDelay:2.6];
    });
}

@interface ZSRemotePatchDownloadDelegate : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, copy) void (^completion)(NSData *, NSURLResponse *, NSError *);
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic) BOOL showProgress;
@end

@implementation ZSRemotePatchDownloadDelegate
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
    [self.data appendData:data];
    if (self.data.length > ZSRemotePatchMaximumBytes) {
        [task cancel];
        return;
    }
    if (self.showProgress) {
        long long expected = task.response.expectedContentLength;
        float fraction = expected > 0 ? (float)self.data.length / (float)expected : -1;
        ZSRemotePatchShowToast(ZSRemotePatchEnglish() ? @"Downloading internal patch…" : @"جارٍ تنزيل الرقعة الداخلية…",
                               YES, fraction, NO);
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
    void (^completion)(NSData *, NSURLResponse *, NSError *) = self.completion;
    self.completion = nil;
    if (completion) completion(self.data, task.response, error);
    [session finishTasksAndInvalidate];
}
@end

@implementation ZSRemotePatch

+ (void)hideToast {
    [UIView animateWithDuration:0.25 animations:^{ ZSRemotePatchToast.alpha = 0; }
                     completion:^(__unused BOOL finished) { [ZSRemotePatchToast removeFromSuperview]; }];
}

+ (void)loadCachedPatch { ZSRemotePatchLoadCached(); }

+ (void)start {
    ZSRemotePatchLoadCached();
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationDidBecomeActive:)
                                                   name:UIApplicationDidBecomeActiveNotification
                                                 object:nil];
    });
    [self refreshIfNeededShowingProgress:YES];
}

+ (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self refreshIfNeededShowingProgress:YES];
}

+ (void)refreshIfNeededShowingProgress:(BOOL)showProgress {
    NSDate *last = [NSUserDefaults.standardUserDefaults objectForKey:@"ZSRemotePatchLastCheck"];
    if ([last isKindOfClass:NSDate.class] && [NSDate.date timeIntervalSinceDate:last] < ZSRemotePatchThrottle) return;
    [self refreshShowingProgress:showProgress completion:nil];
}

+ (void)refreshWithCompletion:(void (^)(BOOL, NSString *))completion {
    [self refreshShowingProgress:YES completion:completion];
}

+ (void)refreshShowingProgress:(BOOL)showProgress
                    completion:(void (^)(BOOL, NSString *))completion {
    ZSRemotePatchLoadCached();
    @synchronized (self) {
        if (ZSRemotePatchRefreshing) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, ZSRemotePatchEnglish() ? @"Patch check is already running." : @"فحص الرقعة يعمل الآن.");
            });
            return;
        }
        ZSRemotePatchRefreshing = YES;
    }
    if (showProgress)
        ZSRemotePatchShowToast(ZSRemotePatchEnglish() ? @"Checking for internal patch…" : @"جارٍ فحص الرقعة الداخلية…",
                               YES, -1, NO);

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:ZSRemotePatchURL]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:10];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    ZSRemotePatchDownloadDelegate *delegate = [ZSRemotePatchDownloadDelegate new];
    delegate.data = [NSMutableData data];
    delegate.showProgress = showProgress;
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 10;
    configuration.timeoutIntervalForResource = 20;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration
                                                          delegate:delegate
                                                     delegateQueue:nil];
    __weak typeof(self) weakSelf = self;
    delegate.completion = ^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        @synchronized (strongSelf) { ZSRemotePatchRefreshing = NO; }
        [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:@"ZSRemotePatchLastCheck"];
        BOOL english = ZSRemotePatchEnglish();
        void (^finish)(BOOL, NSString *, BOOL) = ^(BOOL success, NSString *message, BOOL toast) {
            if (showProgress && toast) ZSRemotePatchShowToast(message, NO, -1, YES);
            else if (showProgress) dispatch_async(dispatch_get_main_queue(), ^{ [strongSelf hideToast]; });
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(success, message); });
        };

        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (error || http.statusCode != 200 || !data.length || data.length > ZSRemotePatchMaximumBytes) {
            @synchronized (strongSelf) { ZSRemotePatchStatusCode = ZSRemotePatchCurrent ? @"offline-cached" : @"offline"; }
            finish(NO, english ? @"Offline or patch unavailable. Continuing normally."
                               : @"لا يوجد اتصال أو الرقعة غير متاحة. سيستمر التطبيق طبيعياً.", NO);
            return;
        }
        id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (object == NSNull.null || !object) {
            finish(NO, english ? @"No internal patch is published." : @"لا توجد رقعة داخلية منشورة.", NO);
            return;
        }
        NSString *reason = nil;
        if (![object isKindOfClass:NSDictionary.class] || !ZSRemotePatchValidate(object, &reason)) {
            @synchronized (strongSelf) { ZSRemotePatchStatusCode = @"invalid"; }
            finish(NO, english ? @"The published patch is invalid and was ignored."
                               : @"الرقعة المنشورة غير صالحة وتم تجاهلها.", YES);
            return;
        }
        NSDictionary *patch = object;
        NSInteger remoteVersion = [patch[@"patchVersion"] integerValue];
        NSInteger currentVersion = [strongSelf patchVersion];
        NSString *hash = ZSRemotePatchHash(data);
        NSInteger suppressed = [NSUserDefaults.standardUserDefaults integerForKey:@"ZSRemotePatchSuppressedVersion"];

        if (patch[@"enabled"] && ![patch[@"enabled"] boolValue]) {
            if (remoteVersion >= currentVersion && currentVersion > 0) {
                NSString *currentPath = ZSRemotePatchPath(@"current.json");
                NSString *previousPath = ZSRemotePatchPath(@"previous.json");
                [NSFileManager.defaultManager removeItemAtPath:previousPath error:nil];
                [NSFileManager.defaultManager moveItemAtPath:currentPath toPath:previousPath error:nil];
                ZSRemotePatchSetCurrent(nil, nil, @"disabled");
                finish(YES, english ? @"Internal patch disabled; bundled data restored."
                                    : @"تم تعطيل الرقعة الداخلية واستعادة البيانات الأصلية.", YES);
            } else {
                finish(YES, english ? @"Internal patch is disabled." : @"الرقعة الداخلية معطلة.", NO);
            }
            return;
        }
        if (remoteVersion <= suppressed) {
            finish(YES, english ? @"Rolled-back patch remains suppressed."
                                : @"الرقعة التي تم الرجوع عنها ما زالت موقوفة.", NO);
            return;
        }
        if (remoteVersion < currentVersion) {
            finish(YES, english ? @"A newer cached patch is already active."
                                : @"توجد رقعة أحدث مفعلة من الكاش.", NO);
            return;
        }
        if (remoteVersion == currentVersion) {
            if ([hash isEqual:ZSRemotePatchCurrentHash]) {
                finish(YES, english ? @"Internal patch is up to date." : @"الرقعة الداخلية محدثة.", NO);
            } else {
                finish(NO, english ? @"Patch changed without increasing patchVersion; ignored."
                                   : @"تغيرت الرقعة دون زيادة patchVersion؛ تم تجاهلها.", YES);
            }
            return;
        }

        NSString *currentPath = ZSRemotePatchPath(@"current.json");
        NSString *previousPath = ZSRemotePatchPath(@"previous.json");
        NSString *temporaryPath = ZSRemotePatchPath(@"candidate.json");
        if (![data writeToFile:temporaryPath options:NSDataWritingAtomic error:nil]) {
            finish(NO, english ? @"Could not cache the patch." : @"تعذر حفظ الرقعة في الكاش.", YES);
            return;
        }
        [NSFileManager.defaultManager removeItemAtPath:previousPath error:nil];
        if ([NSFileManager.defaultManager fileExistsAtPath:currentPath])
            [NSFileManager.defaultManager moveItemAtPath:currentPath toPath:previousPath error:nil];
        NSError *moveError = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:temporaryPath toPath:currentPath error:&moveError]) {
            if ([NSFileManager.defaultManager fileExistsAtPath:previousPath])
                [NSFileManager.defaultManager moveItemAtPath:previousPath toPath:currentPath error:nil];
            finish(NO, english ? @"Could not activate the patch." : @"تعذر تفعيل الرقعة.", YES);
            return;
        }
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ZSRemotePatchSuppressedVersion"];
        ZSRemotePatchSetCurrent(patch, hash, @"applied");
        NSString *message = english
            ? [NSString stringWithFormat:@"Internal patch %ld applied.", (long)remoteVersion]
            : [NSString stringWithFormat:@"تم تطبيق الرقعة الداخلية %ld.", (long)remoteVersion];
        finish(YES, message, YES);
    };
    [[session dataTaskWithRequest:request] resume];
}

+ (void)rollbackWithCompletion:(void (^)(BOOL, NSString *))completion {
    ZSRemotePatchLoadCached();
    BOOL english = ZSRemotePatchEnglish();
    NSInteger currentVersion = [self patchVersion];
    NSString *currentPath = ZSRemotePatchPath(@"current.json");
    NSString *previousPath = ZSRemotePatchPath(@"previous.json");
    NSString *swapPath = ZSRemotePatchPath(@"rollback-swap.json");
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:swapPath error:nil];
    BOOL hadCurrent = [fm fileExistsAtPath:currentPath];
    BOOL hadPrevious = [fm fileExistsAtPath:previousPath];
    if (hadCurrent) [fm moveItemAtPath:currentPath toPath:swapPath error:nil];
    if (hadPrevious) [fm moveItemAtPath:previousPath toPath:currentPath error:nil];
    if (hadCurrent) [fm moveItemAtPath:swapPath toPath:previousPath error:nil];
    if (currentVersion > 0)
        [NSUserDefaults.standardUserDefaults setInteger:currentVersion forKey:@"ZSRemotePatchSuppressedVersion"];
    NSString *hash = nil;
    NSDictionary *patch = ZSRemotePatchReadFile(@"current.json", &hash);
    ZSRemotePatchSetCurrent(patch, hash, patch ? @"rolled-back" : @"bundled");
    NSString *message = patch
        ? (english ? @"Rolled back to the previous patch." : @"تم الرجوع إلى الرقعة السابقة.")
        : (english ? @"Rolled back to bundled data." : @"تم الرجوع إلى البيانات الأصلية.");
    ZSRemotePatchShowToast(message, NO, -1, YES);
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES, message); });
}

+ (NSInteger)patchVersion {
    ZSRemotePatchLoadCached();
    @synchronized (self) { return [ZSRemotePatchCurrent[@"patchVersion"] integerValue]; }
}

+ (NSString *)statusTextEnglish:(BOOL)english {
    ZSRemotePatchLoadCached();
    NSInteger version = [self patchVersion];
    NSString *status;
    @synchronized (self) { status = ZSRemotePatchStatusCode; }
    if (version > 0) {
        NSDictionary *labels = english
            ? @{@"cached": @"cached", @"applied": @"applied", @"rolled-back": @"rolled back",
                @"offline-cached": @"offline, using cache", @"invalid": @"invalid remote patch ignored"}
            : @{@"cached": @"من الكاش", @"applied": @"مطبقة", @"rolled-back": @"تم الرجوع",
                @"offline-cached": @"بدون اتصال، من الكاش", @"invalid": @"رقعة بعيدة غير صالحة"};
        return english ? [NSString stringWithFormat:@"Patch %ld · %@", (long)version, labels[status] ?: status]
                       : [NSString stringWithFormat:@"رقعة %ld · %@", (long)version, labels[status] ?: status];
    }
    return english ? @"Bundled data" : @"البيانات الأصلية";
}

+ (NSString *)translationForText:(NSString *)text english:(BOOL)english {
    if (!text.length) return nil;
    ZSRemotePatchLoadCached();
    NSDictionary *map;
    @synchronized (self) { map = ZSRemotePatchCurrent[@"translations"][english ? @"en" : @"ar"]; }
    if (![map isKindOfClass:NSDictionary.class]) return nil;
    NSString *exact = map[text];
    if ([exact isKindOfClass:NSString.class]) return exact;
    if (!english) return nil;
    NSMutableString *result = [text mutableCopy];
    BOOL changed = NO;
    NSArray *keys = [map.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return a.length > b.length ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (NSString *key in keys) {
        if (key.length < 3 || [key containsString:@"%"]) continue;
        if ([result containsString:key]) {
            [result replaceOccurrencesOfString:key withString:map[key] options:0
                                         range:NSMakeRange(0, result.length)];
            changed = YES;
        }
    }
    return changed ? result : nil;
}

+ (NSDictionary<NSString *, NSString *> *)templateFilesForType:(NSString *)type
                                                   displayName:(NSString *)displayName {
    ZSRemotePatchLoadCached();
    NSDictionary *files;
    @synchronized (self) { files = ZSRemotePatchCurrent[@"templates"][type]; }
    if (![files isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *path in files) {
        NSString *content = files[path];
        if (![content isKindOfClass:NSString.class]) continue;
        content = [content stringByReplacingOccurrencesOfString:@"{{DISPLAY_NAME}}" withString:displayName ?: @""];
        content = [content stringByReplacingOccurrencesOfString:@"{{PROJECT_TYPE}}" withString:type ?: @""];
        result[path] = content;
    }
    return result;
}

+ (NSString *)assetNamed:(NSString *)name {
    ZSRemotePatchLoadCached();
    id value;
    @synchronized (self) { value = ZSRemotePatchCurrent[@"assets"][name]; }
    return [value isKindOfClass:NSString.class] ? value : nil;
}

+ (NSDictionary<NSString *, id> *)settingsDefaults {
    ZSRemotePatchLoadCached();
    id value;
    @synchronized (self) { value = ZSRemotePatchCurrent[@"settings"][@"defaults"]; }
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

+ (NSDictionary<NSString *, id> *)buildSettings {
    ZSRemotePatchLoadCached();
    id value;
    @synchronized (self) { value = ZSRemotePatchCurrent[@"settings"][@"build"]; }
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

+ (NSDictionary<NSString *, id> *)generatedPlistOverrides {
    ZSRemotePatchLoadCached();
    id value;
    @synchronized (self) { value = ZSRemotePatchCurrent[@"generatedPlist"]; }
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

@end
