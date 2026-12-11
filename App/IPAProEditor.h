#import <UIKit/UIKit.h>
@interface IPAProEditorViewController : UIViewController
@property(nonatomic,copy)NSString *filePath;
@property(nonatomic,copy)NSString *projectPath;
-(instancetype)initWithFilePath:(NSString *)filePath projectPath:(NSString *)projectPath;
-(void)goToLine:(NSUInteger)line;
@end
