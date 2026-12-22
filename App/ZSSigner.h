#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Local code signing with the certificate imported in Settings.
// Everything happens on-device; the certificate copy is only read.
@interface ZSSigner : NSObject

// Sign a Mach-O file (dylib/framework binary/app executable) in place.
// ident: CodeDirectory identifier (bundle ID for apps, file name for dylibs).
// entitlements: plist dictionary to embed, or nil for none (dylibs).
// infoPlistData: Info.plist bytes for the special slot, or nil.
+ (BOOL)signMachOAtPath:(NSString *)path
                  ident:(NSString *)ident
           entitlements:(nullable NSDictionary *)entitlements
          infoPlistData:(nullable NSData *)infoPlistData
                  error:(NSError **)error;

// Sign every Mach-O inside an .app bundle (nested dylibs/frameworks/
// extensions first, main executable last), embed the imported
// provisioning profile, and write _CodeSignature/CodeResources.
+ (BOOL)signAppBundleAtPath:(NSString *)appPath error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
