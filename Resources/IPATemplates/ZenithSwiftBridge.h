#import <Foundation/Foundation.h>

@interface Zenith : NSObject
+ (void)setTitle:(NSString *)title;
+ (NSNumber *)label:(NSString *)text;
+ (void)setLabel:(NSNumber *)index text:(NSString *)text;
+ (void)button:(NSString *)title action:(void (^)(void))callback;
+ (NSNumber *)textField:(NSString *)placeholder;
+ (NSString *)getText:(NSNumber *)index;
+ (void)setText:(NSNumber *)index text:(NSString *)text;
+ (void)storageSet:(NSString *)key value:(NSString *)value;
+ (NSString *)storageGet:(NSString *)key;
+ (void)log:(id)value;
+ (void)alert:(NSString *)message;
+ (void)run;
@end
