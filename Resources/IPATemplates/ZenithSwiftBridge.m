#import "ZenithSwiftBridge.h"
#import <UIKit/UIKit.h>

@interface ZenithNativeButtonTarget : NSObject
@property (nonatomic, copy) void (^callback)(void);
- (void)invoke;
@end

@interface ZenithNativeHostController : UIViewController
@end

@interface ZenithNativeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@interface ZenithNativeAppDelegate : UIResponder <UIApplicationDelegate>
@end

static NSMutableArray *ZenithNativeControls(void) { static NSMutableArray *items; static dispatch_once_t once; dispatch_once(&once,^{items=[NSMutableArray new];}); return items; }
static NSMutableArray *ZenithNativeTargets(void) { static NSMutableArray *items; static dispatch_once_t once; dispatch_once(&once,^{items=[NSMutableArray new];}); return items; }
static NSString *ZenithNativeTitle(void) { return [NSUserDefaults.standardUserDefaults objectForKey:@"Zenith.NativeTitle"] ?: @"Zenith"; }

@implementation ZenithNativeButtonTarget
- (void)invoke { if (self.callback) self.callback(); }
@end

@implementation Zenith
+ (void)setTitle:(NSString *)title { [NSUserDefaults.standardUserDefaults setObject:title ?: @"Zenith" forKey:@"Zenith.NativeTitle"]; }
+ (NSNumber *)label:(NSString *)text {
    UILabel *label=[UILabel new]; label.text=text ?: @""; label.textColor=UIColor.labelColor; label.textAlignment=NSTextAlignmentCenter; label.numberOfLines=0; label.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
    [ZenithNativeControls() addObject:label]; return @(ZenithNativeControls().count-1);
}
+ (void)setLabel:(NSNumber *)index text:(NSString *)text {
    NSUInteger i=index.unsignedIntegerValue; if(i<ZenithNativeControls().count&&[ZenithNativeControls()[i] isKindOfClass:UILabel.class])[(UILabel *)ZenithNativeControls()[i] setText:text ?: @""];
}
+ (void)button:(NSString *)title action:(void (^)(void))callback {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:title ?: @"زر" forState:UIControlStateNormal];button.backgroundColor=[UIColor colorWithWhite:0.14 alpha:1];button.layer.cornerRadius=10;button.layer.borderWidth=1.5;button.layer.borderColor=UIColor.systemGrayColor.CGColor;[button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];[button.heightAnchor constraintGreaterThanOrEqualToConstant:48].active=YES;
    ZenithNativeButtonTarget *target=[ZenithNativeButtonTarget new];target.callback=callback;[ZenithNativeTargets() addObject:target];[button addTarget:target action:@selector(invoke) forControlEvents:UIControlEventTouchUpInside];[ZenithNativeControls() addObject:button];
}
+ (NSNumber *)textField:(NSString *)placeholder {
    UITextField *field=[UITextField new];field.placeholder=placeholder ?: @"أدخل نصاً";field.borderStyle=UITextBorderStyleRoundedRect;field.textAlignment=NSTextAlignmentRight;field.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;[ZenithNativeControls() addObject:field];return @(ZenithNativeControls().count-1);
}
+ (NSString *)getText:(NSNumber *)index { NSUInteger i=index.unsignedIntegerValue;return i<ZenithNativeControls().count&&[ZenithNativeControls()[i] isKindOfClass:UITextField.class]?(((UITextField *)ZenithNativeControls()[i]).text ?: @""):@""; }
+ (void)setText:(NSNumber *)index text:(NSString *)text { NSUInteger i=index.unsignedIntegerValue;if(i<ZenithNativeControls().count&&[ZenithNativeControls()[i] isKindOfClass:UITextField.class])[(UITextField *)ZenithNativeControls()[i] setText:text ?: @""]; }
+ (void)storageSet:(NSString *)key value:(NSString *)value { if(key.length)[NSUserDefaults.standardUserDefaults setObject:value ?: @"" forKey:[@"ZenithUser." stringByAppendingString:key]]; }
+ (NSString *)storageGet:(NSString *)key { id value=key.length?[NSUserDefaults.standardUserDefaults objectForKey:[@"ZenithUser." stringByAppendingString:key]]:nil;return [value isKindOfClass:NSString.class]?value:@""; }
+ (void)log:(id)value { NSLog(@"Zenith Swift: %@",value); }
+ (void)alert:(NSString *)message { dispatch_async(dispatch_get_main_queue(),^{UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Zenith" message:message ?: @"" preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];UIViewController *host=((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).keyWindow.rootViewController;[host presentViewController:alert animated:YES completion:nil];}); }
+ (void)run { @autoreleasepool { UIApplicationMain(0,NULL,nil,NSStringFromClass(ZenithNativeAppDelegate.class)); } }
@end

@implementation ZenithNativeHostController
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;self.view.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:scroll];UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=14;stack.layoutMargins=UIEdgeInsetsMake(28,20,28,20);stack.layoutMarginsRelativeArrangement=YES;stack.translatesAutoresizingMaskIntoConstraints=NO;[scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],[stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],[stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor],[stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor]]];
    for(UIView *view in ZenithNativeControls())[stack addArrangedSubview:view];
}
@end

@implementation ZenithNativeSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window=[[UIWindow alloc]initWithWindowScene:(UIWindowScene *)scene];UINavigationController *navigation=[[UINavigationController alloc]initWithRootViewController:[ZenithNativeHostController new]];navigation.topViewController.title=ZenithNativeTitle();self.window.rootViewController=navigation;[self.window makeKeyAndVisible];
}
@end
@implementation ZenithNativeAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options { return YES; }
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration=[[UISceneConfiguration alloc]initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
    configuration.delegateClass=ZenithNativeSceneDelegate.class;
    return configuration;
}
@end
