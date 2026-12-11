#import <UIKit/UIKit.h>
FOUNDATION_EXPORT UIViewController *ZSTerminalISHPreviewController(NSDictionary *info,NSString *session);
FOUNDATION_EXPORT void ZSTerminalISHReadPreview(NSDictionary *info,NSString *session,void(^completion)(NSDictionary *,NSError *));

FOUNDATION_EXPORT void ZSTerminalISHBrowserAction(NSDictionary *arguments,NSString *session,void(^completion)(NSDictionary *,NSError *));
