#import "ZSBuildBackground.h"

static NSMutableSet<NSNumber *> *ActiveBuildTasks(void) {
    static NSMutableSet<NSNumber *> *tasks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ tasks=[NSMutableSet new]; });
    return tasks;
}

UIBackgroundTaskIdentifier ZSBuildBackgroundBegin(void) {
    __block UIBackgroundTaskIdentifier identifier = UIBackgroundTaskInvalid;
    identifier = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Zenith Studio IPA build" expirationHandler:^{
        ZSBuildBackgroundEnd(identifier);
    }];
    if(identifier!=UIBackgroundTaskInvalid)@synchronized(ActiveBuildTasks()){[ActiveBuildTasks() addObject:@(identifier)];}
    return identifier;
}

void ZSBuildBackgroundEnd(UIBackgroundTaskIdentifier identifier) {
    if(identifier==UIBackgroundTaskInvalid)return;
    BOOL active=NO;
    @synchronized(ActiveBuildTasks()){active=[ActiveBuildTasks() containsObject:@(identifier)];[ActiveBuildTasks() removeObject:@(identifier)];}
    if(active) {
        [UIApplication.sharedApplication endBackgroundTask:identifier];
    }
}
