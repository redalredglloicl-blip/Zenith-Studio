#import <Foundation/Foundation.h>
#import "ZSTerminalDirectoryAccess.h"
@interface ZSTerminalDirectoryRegistry : NSObject
+ (NSArray<NSDictionary *> *)entries;
+ (NSDictionary *)add:(NSURL *)url error:(NSError **)error;
+ (BOOL)remove:(NSString *)identifier error:(NSError **)error;
@end
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
UIViewController *ZSTerminalDirectoryRegistryController(NSString *session);
#endif
