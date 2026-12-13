#import "ZTAppDelegate.h"
#import "ZTSceneDelegate.h"

@implementation ZTAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration =
        [[UISceneConfiguration alloc]
            initWithName:@"Default Configuration"
             sessionRole:connectingSceneSession.role];
    configuration.delegateClass = [ZTSceneDelegate class];
    return configuration;
}

@end
