#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// On-device install attempt for an IPA signed inside Studio.
//
// iOS only installs OTA packages from an itms-services manifest served
// over trusted HTTPS. Studio serves the signed IPA from a local HTTP
// server on the device itself and uses the public plistserver relay
// (api.palera.in/genPlist, the same route Feather's semi-local mode
// uses) only to generate the HTTPS manifest pointing back at the local
// server. The IPA and certificate never leave the device; the relay
// sees only bundle ID, name, version, and the local fetch URL.
// If iOS refuses the install (entitlements/iOS-version changes), the
// signed IPA remains saved and can be shared/saved from the same sheet.
@interface ZSInstall : NSObject

+ (void)presentInstallForSignedIPAAtPath:(NSString *)ipaPath
                                bundleID:(NSString *)bundleID
                                 version:(NSString *)version
                                    name:(NSString *)name
                                    from:(UIViewController *)presenter;

@end

NS_ASSUME_NONNULL_END
