#import "ZTSceneDelegate.h"
#import "../ViewControllers/ZTViewController.h"

@implementation ZTSceneDelegate

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.window.rootViewController = [[ZTViewController alloc] init];
    [self.window makeKeyAndVisible];
}

@end
