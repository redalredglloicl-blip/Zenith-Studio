#import <UIKit/UIKit.h>
BOOL ZSStudioLanguageIsEnglish(void);
NSString *ZSStudioLocalized(NSString *text);
// Build-log styling shared by the dylib and IPA builders: only genuine
// error/failure lines are red; warnings and other lines keep the base color.
BOOL ZSBuildLogLineIsError(NSString *line);
NSAttributedString *ZSBuildLogAttributedString(NSString *text, UIFont *font, UIColor *baseColor);
UIViewController *ZSStudioLanguageController(void);
@interface ZSBuildProgressView : UIView
- (void)startWithTitle:(NSString *)title stage:(NSString *)stage;
- (void)startWithStage:(NSString *)stage;
- (void)updateFraction:(double)fraction stage:(NSString *)stage;
- (void)finishWithSuccess:(BOOL)success;
- (void)finishWithSuccess:(BOOL)success stage:(NSString *)stage;
@end
