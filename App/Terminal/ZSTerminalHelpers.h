#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
NSString *ZSTerminalDigest(NSData *data);
NSString *_Nullable ZSTerminalSafePath(NSString *root, NSString *relative, BOOL allowRoot, NSError *_Nullable *_Nullable error);
NSError *ZSTerminalError(NSInteger code, NSString *message);
BOOL ZSTerminalContainsSecret(NSString *text);
NS_ASSUME_NONNULL_END
