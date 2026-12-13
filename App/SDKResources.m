#import "SDKResources.h"
#import "ArchiveImport.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *SDKError(NSString *message){return [NSError errorWithDomain:@"TweakForgeSDK" code:4 userInfo:@{NSLocalizedDescriptionKey:message}];}
NSDictionary *TMCSDKBuildSettings(NSDictionary *config,NSUserDefaults *defaults,NSError **error){
 // Sole base: Zenith enhanced SDK 16.4. Legacy sdkVersion values are ignored.
 NSString *sdk=@"16.4";
 id minimum=config[@"deploymentTarget"]?:[defaults objectForKey:@"StudioDeploymentTarget"]?:@"15.0";
 NSRegularExpression *versionPattern=[NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,2}\.[0-9]{1,2}(?:\.[0-9]{1,2})?$" options:0 error:nil];
 if(![minimum isKindOfClass:NSString.class]||![versionPattern firstMatchInString:minimum options:0 range:NSMakeRange(0,[minimum length])])minimum=@"15.0"; if([minimum compare:@"12.0" options:NSNumericSearch]==NSOrderedAscending)minimum=@"12.0"; if([minimum compare:@"26.0" options:NSNumericSearch]==NSOrderedDescending)minimum=@"26.0";
 return @{@"sdkVersion":sdk,@"deploymentTarget":minimum};
}
NSString *TMCPrepareSDK(NSBundle *bundle,NSString *cacheRoot,NSError **error){return TMCPrepareSelectedSDK(bundle,cacheRoot,@"16.4",error);}
NSString *TMCPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,NSError **error) {
    if(![version isEqual:@"16.4"]){if(error)*error=SDKError(@"SDK Zenith المطوّر 16.4 هو الأساس الوحيد.");return nil;}
    @synchronized(NSBundle.class) {
        NSFileManager *fm=NSFileManager.defaultManager;
        NSString *stem=@"SDK";
        NSString *archive=[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]];
                NSDictionary *manifest=[NSDictionary dictionaryWithContentsOfFile:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
        NSString *digest=manifest[@"sha256"];
        if(![digest isKindOfClass:NSString.class]||digest.length!=64||[digest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound) {
            if(error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:1 userInfo:@{NSLocalizedDescriptionKey:@"قائمة (زكس كيز) الداخلية فاسدة، من فضلك أعيد تركيب البرمجيات."}];
            return nil;
        }
        NSString *root=[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"];
        NSString *destination=[root stringByAppendingPathComponent:digest];
        NSString *marker=[destination stringByAppendingPathComponent:@".complete"];
        if([[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"usr/include/stdio.h"]])return destination;
        NSData *data=[NSData dataWithContentsOfFile:archive options:NSDataReadingMappedIfSafe error:error];
        if(!data)return nil;
        unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
        NSMutableString *actual=[NSMutableString new];for(NSUInteger i=0;i<sizeof(hash);i++)[actual appendFormat:@"%02x",hash[i]];
        if(![actual isEqual:digest]) {
            if(error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:2 userInfo:@{NSLocalizedDescriptionKey:@"فشل التحقق الداخلي من SDK. إعادة تركيب البرمجيات."}];
            return nil;
        }
        if(![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error])return nil;
        NSString *staging=[root stringByAppendingPathComponent:[@"preparing-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if(!TMCExtractArchive([NSURL fileURLWithPath:archive],[NSURL fileURLWithPath:staging],nil,nil,nil,error)){[fm removeItemAtPath:staging error:nil];return nil;}
        NSDictionary *settings=[NSDictionary dictionaryWithContentsOfFile:[staging stringByAppendingPathComponent:@"SDKSettings.plist"]];
        BOOL ok=[settings[@"Version"] isEqual:version]&&[fm fileExistsAtPath:[staging stringByAppendingPathComponent:@"usr/include/stdio.h"]];
        if(!ok&&error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:3 userInfo:@{NSLocalizedDescriptionKey:@"داخلي SDK مفقود."}];
        if(ok)ok=[digest writeToFile:[staging stringByAppendingPathComponent:@".complete"] atomically:YES encoding:NSUTF8StringEncoding error:error];
        if(ok){[fm removeItemAtPath:destination error:nil];ok=[fm moveItemAtPath:staging toPath:destination error:error];}
        if(!ok){[fm removeItemAtPath:staging error:nil];return nil;}
        return destination;
    }
}

BOOL TMCSDKIsInstalled(NSBundle *bundle,NSString *cacheRoot,NSString *version){
 if(![version isEqual:@"16.4"])return NO;
 return [NSFileManager.defaultManager fileExistsAtPath:[bundle.bundlePath stringByAppendingPathComponent:@"SDK.zip"]];
}
BOOL TMCWriteEnhancedSDKHeader(NSString *path, NSError **error){
 NSString *header=@"#pragma once\n"
 "#undef __IPHONE_OS_VERSION_MAX_ALLOWED\n#define __IPHONE_OS_VERSION_MAX_ALLOWED 260000\n"
 "#if defined(__cplusplus)\nnamespace std{typedef decltype(nullptr) nullptr_t;} using std::nullptr_t;\n#endif\n"
 "#if defined(__OBJC__)\n"
 "#import <UIKit/UIKit.h>\n"
 "#undef __IPHONE_OS_VERSION_MAX_ALLOWED\n#define __IPHONE_OS_VERSION_MAX_ALLOWED 260000\n"
 "#ifndef __IPHONE_26_0\n#define __IPHONE_26_0 260000\n#endif\n"
 "typedef NS_ENUM(NSInteger,UIGlassEffectStyle){UIGlassEffectStyleRegular=0,UIGlassEffectStyleClear=1};\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIGlassEffect:UIVisualEffect\n"
 "+(nonnull instancetype)effectWithStyle:(UIGlassEffectStyle)style;\n"
 "@property(nonatomic,readonly)UIGlassEffectStyle style;\n"
 "@property(nonatomic,strong,nullable)UIColor *tintColor;\n"
 "@property(nonatomic,getter=isInteractive)BOOL interactive;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIGlassContainerEffect:UIVisualEffect\n"
 "@property(nonatomic)CGFloat spacing;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIButtonConfiguration(ZenithEnhancedSDK)\n"
 "+(nonnull instancetype)glassButtonConfiguration;\n"
 "+(nonnull instancetype)prominentGlassButtonConfiguration;\n"
 "+(nonnull instancetype)tintedGlassButtonConfiguration;\n"
 "+(nonnull instancetype)clearGlassButtonConfiguration;\n"
 "+(nonnull instancetype)prominentClearGlassButtonConfiguration;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIBarButtonItem(ZenithEnhancedSDK)\n"
 "@property(nonatomic)BOOL hidesSharedBackground;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIScrollEdgeEffect:NSObject\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UINavigationItem(ZenithEnhancedSDK)\n"
 "@property(nonatomic,strong,nullable)UIScrollEdgeEffect *scrollEdgeEffect;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UICornerConfiguration:NSObject\n"
 "+(nonnull instancetype)uniformCornerRadius:(CGFloat)radius;\n"
 "+(nonnull instancetype)capsuleCornerConfiguration;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIView(ZenithEnhancedSDK)\n"
 "@property(nonatomic,strong,nullable)UICornerConfiguration *cornerConfiguration;\n@end\n"

 "#if defined(__OBJC__)\n"
 "// iOS 17-26 essentials absent from 16.4 headers; runtime-resolved.\n"
 "__attribute__((availability(ios,introduced=17.0))) @interface UIContentUnavailableConfiguration:NSObject\n"
 "+(nonnull instancetype)emptyConfiguration; +(nonnull instancetype)searchConfiguration; +(nonnull instancetype)loadingConfiguration;\n"
 "@property(nonatomic,copy,nullable)NSString *text; @property(nonatomic,copy,nullable)NSString *secondaryText;\n"
 "@property(nonatomic,strong,nullable)UIImage *image; @property(nonatomic,strong,nullable)UIButtonConfiguration *button;\n@end\n"
 "__attribute__((availability(ios,introduced=17.0))) @interface UIViewController(ZenithEnhancedSDK17)\n"
 "@property(nonatomic,strong,nullable)UIContentUnavailableConfiguration *contentUnavailableConfiguration;\n@end\n"
 "__attribute__((availability(ios,introduced=17.0))) @interface UIScrollView(ZenithEnhancedSDK17)\n"
 "@property(nonatomic)BOOL automaticallyAdjustsScrollIndicatorInsets;\n@end\n"
 "__attribute__((availability(ios,introduced=18.0))) @interface UITab:NSObject\n"
 "- (nonnull instancetype)initWithTitle:(nonnull NSString *)title image:(nullable UIImage *)image identifier:(nonnull NSString *)identifier viewControllerProvider:(nonnull UIViewController * _Nonnull (^)(UITab * _Nonnull))provider;\n"
 "@property(nonatomic,copy,readonly,nonnull)NSString *title; @property(nonatomic,strong,readonly,nullable)UIImage *image;\n"
 "@property(nonatomic,copy,readonly,nonnull)NSString *identifier; @property(nonatomic,strong,nullable)UIViewController *viewController;\n@end\n"
 "__attribute__((availability(ios,introduced=18.0))) @interface UITabBarController(ZenithEnhancedSDK18)\n"
 "@property(nonatomic,copy,nonnull)NSArray<UITab *> *tabs; @property(nonatomic,strong,nullable)UITab *selectedTab;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UISearchTab:UITab\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UIView(ZenithEnhancedSDK26)\n"
 "@property(nonatomic)BOOL prefersGlassEffect;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UINavigationBar(ZenithEnhancedSDK26)\n"
 "@property(nonatomic)BOOL prefersLargeTitleGlassBackground;\n@end\n"
 "__attribute__((availability(ios,introduced=26.0))) @interface UITabBar(ZenithEnhancedSDK26)\n"
 "@property(nonatomic)BOOL minimizesOnScroll;\n@end\n"
 "#endif\n"
 "#ifndef __IPHONE_17_0\n#define __IPHONE_17_0 170000\n#endif\n"
 "#ifndef __IPHONE_18_0\n#define __IPHONE_18_0 180000\n#endif\n"
 "#endif\n";
 return [header writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error];
}
