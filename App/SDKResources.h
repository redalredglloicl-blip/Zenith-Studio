#import <Foundation/Foundation.h>

// Zenith enhanced SDK 16.4 is the sole embedded build SDK. It carries
// iOS 26 essentials (Liquid Glass declarations) resolved at runtime.
NSString *TMCPrepareSDK(NSBundle *bundle, NSString *cacheRoot, NSError **error);
NSDictionary *TMCSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error);
NSString *TMCPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version, NSError **error);
BOOL TMCSDKIsInstalled(NSBundle *bundle, NSString *cacheRoot, NSString *version);
BOOL TMCWriteEnhancedSDKHeader(NSString *path, NSError **error);
