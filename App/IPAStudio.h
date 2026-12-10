#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
UIViewController *TMCIPAStudioRoot(void);
BOOL TMCBuildIsRunning(void);
int TMCRunCompilerTool(NSArray<NSString *> *arguments, NSString * _Nullable * _Nullable output);
NS_ASSUME_NONNULL_END
