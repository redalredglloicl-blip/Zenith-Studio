#import "SDKResources.h"
#import "ArchiveImport.h"
#import "Terminal/DXResourceStore.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *SDKError(NSString *message){return [NSError errorWithDomain:@"TweakForgeSDK" code:4 userInfo:@{NSLocalizedDescriptionKey:message}];}
NSDictionary *TMCSDKBuildSettings(NSDictionary *config,NSUserDefaults *defaults,NSError **error){
 id sdk=config[@"sdkVersion"]?:[defaults objectForKey:@"StudioSDKVersion"]?:@"26.0";
 if(!config[@"sdkVersion"]&&[sdk isEqual:@"16.4"]&&![defaults boolForKey:@"StudioSDKVersionExplicit"])sdk=@"26.0";
 id minimum=config[@"deploymentTarget"]?:[defaults objectForKey:@"StudioDeploymentTarget"]?:@"15.0";
 if(![sdk isKindOfClass:NSString.class]||![@[@"16.4",@"26.0"] containsObject:sdk]){if(error)*error=SDKError(@"اختر SDK iOS 16.4 أو 26.0.");return nil;}
 NSRegularExpression *versionPattern=[NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,2}\\.[0-9]{1,2}(?:\\.[0-9]{1,2})?$" options:0 error:nil];
 if(![minimum isKindOfClass:NSString.class]||![versionPattern firstMatchInString:minimum options:0 range:NSMakeRange(0,[minimum length])])minimum=@"15.0"; if([minimum compare:@"12.0" options:NSNumericSearch]==NSOrderedAscending)minimum=@"12.0"; if([minimum compare:sdk options:NSNumericSearch]==NSOrderedDescending)minimum=sdk;
 return @{@"sdkVersion":sdk,@"deploymentTarget":minimum};
}
NSString *TMCPrepareSDK(NSBundle *bundle,NSString *cacheRoot,NSError **error){return TMCPrepareSelectedSDK(bundle,cacheRoot,@"26.0",error);}
NSString *TMCPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,NSError **error) {
    if(![@[@"16.4",@"26.0"] containsObject:version]){if(error)*error=SDKError(@"النسخة الداخلية من SDK");return nil;}
    @synchronized(NSBundle.class) {
        NSFileManager *fm=NSFileManager.defaultManager;
        NSString *stem=[version isEqual:@"16.4"]?@"SDK":@"SDK26";
        NSString *archive=[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]];
        BOOL optional=[version isEqual:@"26.0"]&&![fm fileExistsAtPath:archive];
        NSDictionary *manifest=[NSDictionary dictionaryWithContentsOfFile:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
        NSString *digest=manifest[@"sha256"];
        if(![digest isKindOfClass:NSString.class]||digest.length!=64||[digest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound) {
            if(error)*error=[NSError errorWithDomain:@"TweakForgeSDK" code:1 userInfo:@{NSLocalizedDescriptionKey:@"قائمة (زكس كيز) الداخلية فاسدة، من فضلك أعيد تركيب البرمجيات."}];
            return nil;
        }
        NSString *root=[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"];
        if(optional)root=[DXResourceStore.directory stringByAppendingPathComponent:@"SDK26Installed"];
        NSString *destination=[root stringByAppendingPathComponent:digest];
        NSString *marker=[destination stringByAppendingPathComponent:@".complete"];
        if([[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"usr/include/stdio.h"]])return destination;
        if(optional){
            NSString *old=[[[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"] stringByAppendingPathComponent:digest] stringByStandardizingPath];
            if([[NSString stringWithContentsOfFile:[old stringByAppendingPathComponent:@".complete"] encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[fm fileExistsAtPath:[old stringByAppendingPathComponent:@"usr/include/stdio.h"]]){
                [fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
                if([fm moveItemAtPath:old toPath:destination error:nil])return destination;
                return old; // Preserve a valid old extraction if migration cannot complete.
            }
        }
        if(optional){
            archive=[DXResourceStore verifiedPath:@"sdk26" error:nil];
            if(!archive){
                if(NSThread.isMainThread){if(error)*error=SDKError(@"حمّل وثبّت SDK iOS 26.0 من أدوات التثبيت أولاً.");return nil;}
                dispatch_semaphore_t ready=dispatch_semaphore_create(0);__block NSString *downloaded=nil;__block NSError *failure=nil;
                [DXResourceStore.shared fetch:@"sdk26" completion:^(NSString *path,NSError *e){downloaded=path;failure=e;dispatch_semaphore_signal(ready);}];
                if(dispatch_semaphore_wait(ready,dispatch_time(DISPATCH_TIME_NOW,1810*NSEC_PER_SEC))!=0){if(error)*error=SDKError(@"SDK؛ يرجى محاولة البناء مرة أخرى بعد تركيب صفحة الأدوات لرؤية الوضع.");return nil;}
                if(!downloaded){if(error)*error=failure;return nil;}archive=downloaded;
            }
        }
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
 if(![@[@"16.4",@"26.0"] containsObject:version])return NO;NSString *stem=[version isEqual:@"16.4"]?@"SDK":@"SDK26";
 // Bundled SDKs are ready offline; extracted optional SDKs need a matching marker.
 if([NSFileManager.defaultManager fileExistsAtPath:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]]])return YES;
 NSDictionary *m=[NSDictionary dictionaryWithContentsOfFile:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];NSString *digest=m[@"sha256"];if(digest.length!=64)return NO;
 for(NSString *base in @[[DXResourceStore.directory stringByAppendingPathComponent:@"SDK26Installed"],[cacheRoot stringByAppendingPathComponent:@"TweakForgeSDK"]]){NSString *root=[base stringByAppendingPathComponent:digest];if([[NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@".complete"] encoding:NSUTF8StringEncoding error:nil] isEqual:digest]&&[NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingPathComponent:@"usr/include/stdio.h"]])return YES;}return NO;
}
