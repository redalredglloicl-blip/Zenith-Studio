#import <Foundation/Foundation.h>
extern NSString * const ZenithGitHubAuthInvalidNotification;
@interface TFGitHubRepositories : NSObject <NSURLSessionTaskDelegate>
@property(nonatomic)NSURLSession *session;
@property(nonatomic,readonly)NSString *origin;
@property(nonatomic,readonly)NSString *serviceName;
// Only GitHub.com and Gitee.com API endpoints; token never follows redirects.
-(instancetype)initWithOrigin:(NSString *)origin;
-(void)listWithToken:(NSString *)token completion:(void(^)(NSArray *,NSError *))completion;
-(void)createPrivate:(NSString *)name token:(NSString *)token completion:(void(^)(NSDictionary *,NSError *))completion;
+(BOOL)validRepositoryName:(NSString *)name;
// IPA project sync. Token is stored only in Keychain via TMCGitService.
+(NSString *)savedIPAToken;
+(BOOL)saveIPAToken:(NSString *)token;
+(void)clearIPAToken;
+ (BOOL)isAuthError:(NSError *)error;
+ (void)validateIPAToken:(NSString *)token completion:(void (^)(NSString *login, NSError *error))completion;
-(void)uploadIPAProjectAtPath:(NSString *)path owner:(NSString *)owner repository:(NSString *)repo branch:(NSString *)branch token:(NSString *)token progress:(void(^)(NSString *))progress completion:(void(^)(BOOL,NSString *))completion;
-(void)downloadIPAProjectToPath:(NSString *)path owner:(NSString *)owner repository:(NSString *)repo branch:(NSString *)branch token:(NSString *)token progress:(void(^)(NSString *))progress completion:(void(^)(BOOL,NSString *))completion;
@end
