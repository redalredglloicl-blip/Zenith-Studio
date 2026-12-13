#import <UIKit/UIKit.h>
BOOL ZSStudioLanguageIsEnglish(void);
NSString *ZSStudioLocalized(NSString *text);
UIViewController *ZSStudioLanguageController(void);
@interface ZSBuildProgressView : UIView
- (void)startWithTitle:(NSString *)title stage:(NSString *)stage;
- (void)startWithStage:(NSString *)stage;
- (void)updateFraction:(double)fraction stage:(NSString *)stage;
- (void)finishWithSuccess:(BOOL)success;
@end
