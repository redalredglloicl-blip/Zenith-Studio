#import <Foundation/Foundation.h>
NSString *TMCBuildInputFingerprint(NSString *root,NSDictionary *config);
BOOL TMCBuildRestoreObject(NSString *fingerprint,NSArray *arguments,NSString *root,NSString *build,NSString *object,NSString *cache);
void TMCBuildSaveObject(NSString *fingerprint,NSArray *arguments,NSString *root,NSString *build,NSString *object,NSString *cache);
