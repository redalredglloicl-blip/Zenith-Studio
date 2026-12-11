#import <Foundation/Foundation.h>
#define TFShareGroup @"group.com.zenith.studio.share"
NSDictionary *TFIncomingStage(NSURL *url,NSError **error);
NSDictionary *TFIncomingIdentify(NSString *path,NSError **error);
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
void TFIncomingReceive(UIViewController *host,NSURL *url);
void TFIncomingDrain(UIViewController *host);
void TFIncomingPresent(UIViewController *host,NSDictionary *record);
UIViewController *TFIncomingHistory(void);
#endif
