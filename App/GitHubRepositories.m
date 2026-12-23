#import "GitHubRepositories.h"
#import "GitService.h"

NSString * const ZenithGitHubAuthInvalidNotification = @"ZenithGitHubAuthInvalidNotification";
static NSError *GHErrorWithStatus(NSString *message, NSInteger status){return [NSError errorWithDomain:@"TweakForge.GitHub" code:status userInfo:@{NSLocalizedDescriptionKey:message?:@"",@"TFHTTPStatus":@(status)}];}
static NSError *GHError(NSString *message){return [NSError errorWithDomain:@"TweakForge.GitHub" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];}
@interface TFGitHubRedirectPolicy : NSObject <NSURLSessionTaskDelegate>
@end
@implementation TFGitHubRedirectPolicy
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion{completion(nil);}
@end
@implementation TFGitHubRepositories
- (instancetype)init{return [self initWithOrigin:@"https://github.com"];}
- (instancetype)initWithOrigin:(NSString *)origin{if(![@[@"https://github.com",@"https://gitee.com"] containsObject:origin])return nil;if((self=[super init])){_origin=[origin copy];_serviceName=[origin isEqual:@"https://gitee.com"]?@"Gitee":@"GitHub";NSURLSessionConfiguration *c=NSURLSessionConfiguration.ephemeralSessionConfiguration;c.timeoutIntervalForRequest=30;c.timeoutIntervalForResource=60;c.URLCache=nil;c.HTTPCookieStorage=nil;c.URLCredentialStorage=nil;_session=[NSURLSession sessionWithConfiguration:c delegate:[TFGitHubRedirectPolicy new] delegateQueue:nil];}return self;}
- (BOOL)isGitee{return [self.origin isEqual:@"https://gitee.com"];}
- (void)dealloc{[_session invalidateAndCancel];}
+ (BOOL)validRepositoryName:(NSString *)name{if(![name isKindOfClass:NSString.class]||!name.length||name.length>100||[@[@".",@".."] containsObject:name])return NO;return [name rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"] invertedSet]].location==NSNotFound;}
- (void)request:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token completion:(void (^)(id,NSError *))completion{
 if(!token.length){completion(nil,GHError(@"لا يوجد رمز وصول محفوظ لهذا الحساب. افتح إعدادات GitHub وأدخل الرمز أولاً."));return;}
 NSString *base=self.isGitee?@"https://gitee.com/api/v5":@"https://api.github.com";
 NSURLComponents *url=[NSURLComponents componentsWithString:[base stringByAppendingString:path]];
 NSMutableDictionary *payload=[body mutableCopy];
 if(self.isGitee){if([method isEqual:@"GET"]){NSMutableArray *query=[url.queryItems mutableCopy]?:[NSMutableArray new];[query addObject:[NSURLQueryItem queryItemWithName:@"access_token" value:token]];url.queryItems=query;}else{if(!payload)payload=[NSMutableDictionary new];payload[@"access_token"]=token;}}
 NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url.URL];r.HTTPMethod=method;
 if(!self.isGitee){[r setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];[r setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];}
 [r setValue:self.isGitee?@"application/json":@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];[r setValue:@"Zenith Studio" forHTTPHeaderField:@"User-Agent"];
 if(payload){r.HTTPBody=[NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];[r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];}

 [[self.session dataTaskWithRequest:r completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){if(error){completion(nil,GHError([NSString stringWithFormat:@"تعذر الاتصال بـ %@. تحقق من الشبكة وحاول مجدداً.",self.serviceName]));return;}NSInteger status=[(NSHTTPURLResponse *)response statusCode];if(status<200||status>=300){NSString *message=[NSString stringWithFormat:@"رفض %@ الطلب (HTTP %ld). تحقق من الحساب والصلاحيات وحاول مجدداً.",self.serviceName,(long)status];if(self.isGitee){message=[message stringByReplacingOccurrencesOfString:@"GitHub" withString:@"Gitee"];if(status==403)message=@"Gitee Denied هذا الإجراء: دخول مخزن الحسابات، نطاقات المشاريع المكشوفة، الحد الأقصى للحساب أو الحد الأقصى للتردد.";}id apiBody=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSString *apiMessage=[apiBody isKindOfClass:NSDictionary.class]?apiBody[@"message"]:@"";if([apiMessage isKindOfClass:NSString.class]&&apiMessage.length)message=[message stringByAppendingFormat:@" (%@)",apiMessage];NSError *httpError=GHErrorWithStatus(message,status);if([TFGitHubRepositories isAuthError:httpError])dispatch_async(dispatch_get_main_queue(),^{[NSNotificationCenter.defaultCenter postNotificationName:ZenithGitHubAuthInvalidNotification object:nil userInfo:@{@"status":@(status)}];});completion(nil,httpError);return;}if(data.length>10*1024*1024){completion(nil,GHError(@"بيانات المستودعات (زكس كيز) كبيرة جداً، رجاءً حاول لاحقاً."));return;}id value=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];if(!value){completion(nil,GHError(@"الشكل الخاطئ للمحتوى الخاص بخدمة المستودعات."));return;}completion(value,nil);}] resume];
}
- (NSDictionary *)repository:(id)value{if(![value isKindOfClass:NSDictionary.class])return nil;
 id rawFullName=value[@"full_name"],rawName=value[@"name"],rawURL=self.isGitee?value[@"html_url"]:value[@"clone_url"];
 NSString *fullName=[rawFullName isKindOfClass:NSString.class]?[(NSString *)rawFullName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;
 NSString *name=[rawName isKindOfClass:NSString.class]?[(NSString *)rawName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;
 id rawOwner=value[@"owner"];id rawLogin=[rawOwner isKindOfClass:NSDictionary.class]?rawOwner[@"login"]:nil;
 NSString *owner=[rawLogin isKindOfClass:NSString.class]?[(NSString *)rawLogin stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;
 if(!owner.length&&fullName.length){NSArray *parts=[fullName componentsSeparatedByString:@"/"];if(parts.count==2){owner=parts.firstObject;if(!name.length)name=parts.lastObject;}}
 if(!fullName.length&&owner.length&&name.length)fullName=[NSString stringWithFormat:@"%@/%@",owner,name];
 id rawDefaultBranch=value[@"default_branch"];NSString *defaultBranch=[rawDefaultBranch isKindOfClass:NSString.class]?[(NSString *)rawDefaultBranch stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;
 NSString *url=[rawURL isKindOfClass:NSString.class]?rawURL:nil;
 NSURLComponents *c=[url isKindOfClass:NSString.class]?[NSURLComponents componentsWithString:url]:nil;
 NSString *host=self.isGitee?@"gitee.com":@"github.com";
 if(!owner.length||!name.length||!fullName.length||![c.scheme isEqual:@"https"]||![c.host isEqual:host]||c.user.length||c.password.length||c.query.length||c.fragment.length||c.port||c.path.pathComponents.count!=3)return nil;
 for(NSString *part in c.path.pathComponents)if([@[@".",@".."] containsObject:part]||[part containsString:@"%"]||[part containsString:@"\\"]||[part containsString:@"?"]||[part containsString:@"#"])return nil;
 if(self.isGitee&&![url hasSuffix:@".git"])url=[url stringByAppendingString:@".git"];
 id permissions=value[self.isGitee?@"permission":@"permissions"];
 BOOL push=[permissions isKindOfClass:NSDictionary.class]&&[permissions[@"push"] isKindOfClass:NSNumber.class]&&[permissions[@"push"] boolValue];
 id privateValue=value[@"private"];BOOL isPrivate=[privateValue isKindOfClass:NSNumber.class]?[privateValue boolValue]:NO;
 return @{@"name":name,@"full_name":fullName,@"owner":@{@"login":owner},@"default_branch":defaultBranch.length?defaultBranch:@"main",@"url":url,@"private":@(isPrivate),@"push":@(push)};
}
- (void)page:(NSUInteger)page token:(NSString *)token results:(NSMutableArray *)results completion:(void (^)(NSArray *,NSError *))completion{[self request:[NSString stringWithFormat:@"/user/repos?per_page=100&page=%lu&sort=updated&affiliation=owner,collaborator,organization_member",(unsigned long)page] method:@"GET" body:nil token:token completion:^(id value,NSError *error){if(error){completion(nil,error);return;}if(![value isKindOfClass:NSArray.class]){completion(nil,GHError(@"تعذر قراءة قائمة المستودعات من الخدمة."));return;}for(id item in value){NSDictionary *repo=[self repository:item];if(repo)[results addObject:repo];}if([value count]==100&&page<20){[self page:page+1 token:token results:results completion:completion];return;}if([value count]==100&&page==20){completion(nil,GHError(@"تجاوز عدد المستودعات الحد الأقصى للصفحات المتاحة. قلّص النتائج وحاول مجدداً."));return;}completion(results,nil);}];}
- (void)listWithToken:(NSString *)token completion:(void (^)(NSArray *,NSError *))completion{[self page:1 token:token results:[NSMutableArray new] completion:completion];}
- (void)createPrivate:(NSString *)name token:(NSString *)token completion:(void (^)(NSDictionary *,NSError *))completion{if(![self.class validRepositoryName:name]){completion(nil,GHError(@"الاسم الودي من 1 إلى 100 رسالة، الأرقام، النقاط، ناقصة أو قصيرة."));return;}[self request:@"/user/repos" method:@"POST" body:self.isGitee?@{@"name":name,@"path":name,@"private":@YES,@"auto_init":@NO}:@{@"name":name,@"private":@YES,@"auto_init":@NO} token:token completion:^(id value,NSError *error){if(error){completion(nil,error);return;}NSDictionary *repo=[self repository:value];if(!repo||![repo[@"private"] boolValue]){completion(nil,GHError(@"وحدة المعلومات الخاصة بالمستودع رجوع. يرجى التحقق من نتائج إنشاء الخدمة المناظرة وعدم ربطها بهذا البند."));return;}completion(repo,nil);}];}
@end

@interface TFGitHubRepositories (IPAPrivate)
-(void)request:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token completion:(void(^)(id,NSError *))completion;
-(BOOL)isGitee;
@end
static NSString *IPATrim(NSString *s){return [s isKindOfClass:NSString.class]?[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:@"";}
static BOOL IPAValidName(NSString *s){if(!s.length||s.length>100)return NO;NSCharacterSet *bad=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."].invertedSet;return [s rangeOfCharacterFromSet:bad].location==NSNotFound&&![s hasPrefix:@"."]&&![s containsString:@".."];}
static BOOL IPAValidBranch(NSString *s){return s.length&&s.length<200&&![s containsString:@" "]&&![s containsString:@".."]&&![s hasPrefix:@"/"]&&![s hasSuffix:@"/"]&&![s containsString:@"\\"]&&![s containsString:@"~"]&&![s containsString:@"^"]&&![s containsString:@":"]&&![s containsString:@"?"]&&![s containsString:@"*"]&&![s containsString:@"["];}
@implementation TFGitHubRepositories (IPASync)
+(NSString *)savedIPAToken{NSDictionary *c=[TMCGitService credentialForURL:@"https://github.com"];NSString *t=c[@"token"];return [t isKindOfClass:NSString.class]&&t.length?t:nil;}
+(BOOL)saveIPAToken:(NSString *)token{token=IPATrim(token);if(!token.length)return NO;NSError *e=nil;return [TMCGitService saveCredentialForURL:@"https://github.com" username:@"x-access-token" token:token error:&e];}

+ (BOOL)isAuthError:(NSError *)error{if(!error)return NO;NSInteger status=[error.userInfo[@"TFHTTPStatus"] integerValue]?:error.code;if(status==401)return YES;return status==403&&[error.localizedDescription rangeOfString:@"Bad credentials" options:NSCaseInsensitiveSearch].location!=NSNotFound;}
+ (void)validateIPAToken:(NSString *)token completion:(void (^)(NSString *login, NSError *error))completion{if(!token.length){if(completion)completion(nil,GHErrorWithStatus(@"لا يوجد توكن GitHub محفوظ.",401));return;}TFGitHubRepositories *service=[[TFGitHubRepositories alloc]initWithOrigin:@"https://github.com"];[service request:@"/user" method:@"GET" body:nil token:token completion:^(id json,NSError *error){NSString *login=[json isKindOfClass:NSDictionary.class]?json[@"login"]:nil;if(!error&&![login isKindOfClass:NSString.class])error=GHErrorWithStatus(@"تعذر التحقق من حساب GitHub.",401);if(completion)completion(error?nil:login,error);}];}
+(void)clearIPAToken{[TMCGitService deleteCredentialForURL:@"https://github.com"];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"ZenithGitHubPendingDeviceFlow"];}
-(void)ipaFinish:(void(^)(BOOL,NSString *))done ok:(BOOL)ok message:(NSString *)message{dispatch_async(dispatch_get_main_queue(),^{if(done)done(ok,message);});}
-(void)ipaProgress:(void(^)(NSString *))progress message:(NSString *)message{dispatch_async(dispatch_get_main_queue(),^{if(progress)progress(message);});}
-(NSString *)ipaValidateOwner:(NSString *)owner repo:(NSString *)repo branch:(NSString *)branch token:(NSString *)token{if(self.isGitee)return @"مزامنة مشاريع IPA متاحة مع GitHub فقط.";if(!IPAValidName(owner))return @"أدخل اسم مالك المستودع بصورة صحيحة.";if(!IPAValidName(repo))return @"أدخل اسم المستودع بصورة صحيحة.";if(!IPAValidBranch(branch))return @"أدخل اسم فرع صحيحاً.";if(!token.length)return @"أدخل رمز الوصول الشخصي أولاً. يحتاج صلاحية Contents: Read and write للمستودع.";return nil;}
-(void)uploadIPAProjectAtPath:(NSString *)path owner:(NSString *)owner repository:(NSString *)repo branch:(NSString *)branch token:(NSString *)token progress:(void(^)(NSString *))progress completion:(void(^)(BOOL,NSString *))done{
 owner=IPATrim(owner);repo=IPATrim(repo);branch=IPATrim(branch).length?IPATrim(branch):@"main";token=IPATrim(token);
 NSString *bad=[self ipaValidateOwner:owner repo:repo branch:branch token:token];if(bad){[self ipaFinish:done ok:NO message:bad];return;}
 NSFileManager *fm=NSFileManager.defaultManager;NSMutableArray<NSString *> *files=[NSMutableArray array];NSMutableDictionary<NSString *,NSString *> *fileSources=[NSMutableDictionary dictionary];__block NSUInteger skippedUpload=0;
 NSString *projectRoot=path.stringByStandardizingPath;
 void(^addUploadFile)(NSString *,NSString *)=^(NSString *relative,NSString *full){
  if(fileSources[relative])return;
  NSString *ext=relative.pathExtension.lowercaseString;
  if([@[@"ipa",@"deb",@"o",@"dylib"] containsObject:ext])return;
  [files addObject:relative];fileSources[relative]=full;};
 NSDirectoryEnumerator *en=[fm enumeratorAtPath:path];NSString *rel;
 while((rel=[en nextObject])){NSArray *parts=rel.pathComponents;BOOL skip=NO;
  for(NSString *p in parts){if([p isEqual:@"Output"]||[p isEqual:@".ipa-build"]||[p isEqual:@".git"]||[p isEqual:@".DS_Store"])skip=YES;}
  if(skip){[en skipDescendants];continue;}
  NSString *full=[path stringByAppendingPathComponent:rel];NSDictionary *attrs=[fm attributesOfItemAtPath:full error:nil];
  if([attrs[NSFileType] isEqual:NSFileTypeSymbolicLink]){
   [en skipDescendants];
   NSString *target=[fm destinationOfSymbolicLinkAtPath:full error:nil];
   NSString *resolved=target.length?([target isAbsolutePath]?target:[[full.stringByDeletingLastPathComponent stringByAppendingPathComponent:target] stringByStandardizingPath]):nil;
   if(!resolved.length||![resolved isEqual:projectRoot]&&![resolved hasPrefix:[projectRoot stringByAppendingString:@"/"]]){skippedUpload++;continue;}
   NSDictionary *targetAttrs=[fm attributesOfItemAtPath:resolved error:nil];
   if([targetAttrs[NSFileType] isEqual:NSFileTypeRegular]){addUploadFile(rel,resolved);continue;}
   if([targetAttrs[NSFileType] isEqual:NSFileTypeDirectory]){
    NSDirectoryEnumerator *sub=[fm enumeratorAtPath:resolved];NSString *subRel;BOOL any=NO;
    while((subRel=[sub nextObject])){
     if([subRel.pathComponents containsObject:@".git"]||[subRel.pathComponents containsObject:@".DS_Store"]){[sub skipDescendants];continue;}
     NSString *subFull=[resolved stringByAppendingPathComponent:subRel];
     NSDictionary *subAttrs=[fm attributesOfItemAtPath:subFull error:nil];
     if([subAttrs[NSFileType] isEqual:NSFileTypeSymbolicLink]){[sub skipDescendants];skippedUpload++;continue;}
     if(![subAttrs[NSFileType] isEqual:NSFileTypeRegular])continue;
     addUploadFile([rel stringByAppendingPathComponent:subRel],subFull);any=YES;}
    if(!any)skippedUpload++;
    continue;}
   skippedUpload++;continue;}
  if(![attrs[NSFileType] isEqual:NSFileTypeRegular])continue;
  addUploadFile(rel,full);}
 [files sortUsingSelector:@selector(compare:)];
 if(!files.count){[self ipaFinish:done ok:NO message:@"لا توجد ملفات مشروع لرفعها."];return;}
 NSString *base=[NSString stringWithFormat:@"/repos/%@/%@",owner,repo];
 [self ipaProgress:progress message:@"جارٍ التحقق من المستودع…"];
 [self request:base method:@"GET" body:nil token:token completion:^(id repoInfo,NSError *error){
  if(error||![repoInfo isKindOfClass:NSDictionary.class]){[self ipaFinish:done ok:NO message:@"تعذر الوصول إلى المستودع. تحقق من المالك والاسم والتوكن وصلاحية Contents: Read and write."];return;}
  NSString *refPath=[NSString stringWithFormat:@"%@/git/ref/heads/%@",base,branch];
  void(^beginUpload)(NSString *)=^(NSString *parentSHA){
   NSMutableArray *tree=[NSMutableArray array];__block NSUInteger index=0;
   __block void(^next)(void);next=[^{ __attribute__((objc_precise_lifetime)) void(^keepAlive)(void)=next;
    if(index>=files.count){
     next=nil;
     [self ipaProgress:progress message:@"جارٍ إنشاء شجرة الملفات والالتزام…"];
     [self request:[base stringByAppendingString:@"/git/trees"] method:@"POST" body:@{@"tree":tree} token:token completion:^(id treeInfo,NSError *e2){
      NSString *treeSHA=[treeInfo isKindOfClass:NSDictionary.class]?treeInfo[@"sha"]:nil;
      if(e2||![treeSHA isKindOfClass:NSString.class]){[self ipaFinish:done ok:NO message:@"فشل إنشاء شجرة ملفات المشروع على GitHub."];return;}
      NSMutableDictionary *commitBody=[@{@"message":[NSString stringWithFormat:@"Upload IPA project %@ from Zenith Studio",path.lastPathComponent],@"tree":treeSHA} mutableCopy];
      if(parentSHA.length)commitBody[@"parents"]=@[parentSHA];
      [self request:[base stringByAppendingString:@"/git/commits"] method:@"POST" body:commitBody token:token completion:^(id commitInfo,NSError *e3){
       NSString *commitSHA=[commitInfo isKindOfClass:NSDictionary.class]?commitInfo[@"sha"]:nil;
       if(e3||![commitSHA isKindOfClass:NSString.class]){[self ipaFinish:done ok:NO message:@"فشل إنشاء الالتزام على GitHub."];return;}
       if(parentSHA.length){
        [self request:[NSString stringWithFormat:@"%@/git/refs/heads/%@",base,branch] method:@"PATCH" body:@{@"sha":commitSHA,@"force":@NO} token:token completion:^(id info,NSError *e4){
         if(e4){[self ipaFinish:done ok:NO message:@"فشل تحديث الفرع. ربما تغيّر الفرع على GitHub؛ نزّل التحديث أولاً ثم أعد الرفع."];return;}
         [self ipaFinish:done ok:YES message:[NSString stringWithFormat:@"تم رفع المشروع إلى GitHub بنجاح (%lu ملفاً) في الفرع %@.%@",(unsigned long)files.count,branch,skippedUpload?[NSString stringWithFormat:@" تم تخطي %lu رابطاً رمزياً غير آمن أو خارج المشروع.",(unsigned long)skippedUpload]:@""]];}];
       }else{
        [self request:[base stringByAppendingString:@"/git/refs"] method:@"POST" body:@{@"ref":[NSString stringWithFormat:@"refs/heads/%@",branch],@"sha":commitSHA} token:token completion:^(id info,NSError *e4){
         if(e4){[self ipaFinish:done ok:NO message:@"فشل إنشاء الفرع على GitHub."];return;}
         [self ipaFinish:done ok:YES message:[NSString stringWithFormat:@"تم رفع المشروع إلى GitHub بنجاح (%lu ملفاً) في الفرع %@.%@",(unsigned long)files.count,branch,skippedUpload?[NSString stringWithFormat:@" تم تخطي %lu رابطاً رمزياً غير آمن أو خارج المشروع.",(unsigned long)skippedUpload]:@""]];}];
       }}];}];
     return;}
    NSString *relative=files[index];index++;
    [self ipaProgress:progress message:[NSString stringWithFormat:@"جارٍ رفع %@ (%lu/%lu)…",relative,(unsigned long)index,(unsigned long)files.count]];
    NSData *data=[NSData dataWithContentsOfFile:fileSources[relative]?:[path stringByAppendingPathComponent:relative]];
    if(!data){[self ipaFinish:done ok:NO message:[NSString stringWithFormat:@"تعذر قراءة الملف %@.",relative]];next=nil;return;}
    [self request:[base stringByAppendingString:@"/git/blobs"] method:@"POST" body:@{@"content":[data base64EncodedStringWithOptions:0],@"encoding":@"base64"} token:token completion:^(id blob,NSError *e2){
     NSString *sha=[blob isKindOfClass:NSDictionary.class]?blob[@"sha"]:nil;
     if(e2||![sha isKindOfClass:NSString.class]){[self ipaFinish:done ok:NO message:[NSString stringWithFormat:@"فشل رفع الملف %@. تحقق من التوكن والاتصال.",relative]];next=nil;return;}
     NSDictionary *attrs=[fm attributesOfItemAtPath:fileSources[relative]?:[path stringByAppendingPathComponent:relative] error:nil];
     BOOL executable=([attrs[NSFilePosixPermissions] unsignedLongValue]&0100)!=0;
     [tree addObject:@{@"path":relative,@"mode":executable?@"100755":@"100644",@"type":@"blob",@"sha":sha}];
     next();}];
   } copy];
   next();
  };
  [self request:refPath method:@"GET" body:nil token:token completion:^(id refInfo,NSError *refError){
   NSString *parentSHA=nil;
   if([refInfo isKindOfClass:NSDictionary.class]&&[refInfo[@"object"] isKindOfClass:NSDictionary.class])parentSHA=refInfo[@"object"][@"sha"];
   if([parentSHA isKindOfClass:NSString.class]&&parentSHA.length){beginUpload(parentSHA);return;}
   [self ipaProgress:progress message:@"الفرع غير موجود بعد؛ جارٍ تهيئته…"];
   NSString *initContent=[[@"Zenith Studio IPA project\n" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
   [self request:[base stringByAppendingString:@"/contents/.zenith-init"] method:@"PUT" body:@{@"message":@"Initialize IPA project branch",@"content":initContent,@"branch":branch} token:token completion:^(id info,NSError *e2){
    if(e2){[self ipaFinish:done ok:NO message:@"تعذر إنشاء الفرع. تحقق من اسم الفرع وصلاحية التوكن Contents: Read and write."];return;}
    [self request:refPath method:@"GET" body:nil token:token completion:^(id ref2,NSError *e3){
     NSString *sha=nil;if([ref2 isKindOfClass:NSDictionary.class]&&[ref2[@"object"] isKindOfClass:NSDictionary.class])sha=ref2[@"object"][@"sha"];
     beginUpload([sha isKindOfClass:NSString.class]?sha:nil);}];}];
  }];
 }];
}
-(void)downloadIPAProjectToPath:(NSString *)path owner:(NSString *)owner repository:(NSString *)repo branch:(NSString *)branch token:(NSString *)token progress:(void(^)(NSString *))progress completion:(void(^)(BOOL,NSString *))done{
 owner=IPATrim(owner);repo=IPATrim(repo);branch=IPATrim(branch).length?IPATrim(branch):@"main";token=IPATrim(token);
 NSString *bad=[self ipaValidateOwner:owner repo:repo branch:branch token:token];if(bad){[self ipaFinish:done ok:NO message:bad];return;}
 NSString *base=[NSString stringWithFormat:@"/repos/%@/%@",owner,repo];
 [self ipaProgress:progress message:@"جارٍ قراءة الفرع من GitHub…"];
 [self request:[NSString stringWithFormat:@"%@/git/ref/heads/%@",base,branch] method:@"GET" body:nil token:token completion:^(id refInfo,NSError *error){
  NSString *commitSHA=nil;if([refInfo isKindOfClass:NSDictionary.class]&&[refInfo[@"object"] isKindOfClass:NSDictionary.class])commitSHA=refInfo[@"object"][@"sha"];
  if(error||![commitSHA isKindOfClass:NSString.class]){[self ipaFinish:done ok:NO message:@"تعذر العثور على الفرع. تحقق من المالك والمستودع والفرع والتوكن."];return;}
  [self request:[NSString stringWithFormat:@"%@/git/commits/%@",base,commitSHA] method:@"GET" body:nil token:token completion:^(id commitInfo,NSError *e2){
   NSString *treeSHA=nil;if([commitInfo isKindOfClass:NSDictionary.class]&&[commitInfo[@"tree"] isKindOfClass:NSDictionary.class])treeSHA=commitInfo[@"tree"][@"sha"];
   if(e2||![treeSHA isKindOfClass:NSString.class]){[self ipaFinish:done ok:NO message:@"تعذر قراءة آخر التزام في الفرع."];return;}
   [self request:[NSString stringWithFormat:@"%@/git/trees/%@?recursive=1",base,treeSHA] method:@"GET" body:nil token:token completion:^(id treeInfo,NSError *e3){
    if(e3||![treeInfo isKindOfClass:NSDictionary.class]||[treeInfo[@"truncated"] boolValue]){[self ipaFinish:done ok:NO message:@"تعذر قراءة قائمة ملفات المشروع كاملة من GitHub."];return;}
    NSMutableArray *entries=[NSMutableArray array];NSMutableArray *linkEntries=[NSMutableArray array];__block NSUInteger skippedDownload=0;__block NSUInteger failedLinks=0;
    for(id item in treeInfo[@"tree"]){if(![item isKindOfClass:NSDictionary.class])continue;
     NSString *type=item[@"type"],*mode=item[@"mode"],*relative=item[@"path"];
     if([type isEqual:@"tree"])continue;
     if([type isEqual:@"commit"]||[mode isEqual:@"160000"]){skippedDownload++;continue;}
     if(![type isEqual:@"blob"]||![relative isKindOfClass:NSString.class]||!relative.length||[relative hasPrefix:@"/"]||[relative.pathComponents containsObject:@".."]||[relative.pathComponents containsObject:@"."]||[relative.pathComponents containsObject:@".git"]){skippedDownload++;continue;}
     if([mode isEqual:@"120000"])[linkEntries addObject:item];else [entries addObject:item];}
    BOOL valid=NO;for(NSDictionary *item in entries){NSString *relative=item[@"path"];if([relative isEqual:@"IPAProject.json"]||[@[@"m",@"mm",@"c",@"cpp",@"cc",@"cxx",@"h",@"hh",@"hpp",@"swift",@"js",@"mjs",@"json",@"html",@"css",@"txt",@"png",@"jpg",@"jpeg",@"gif",@"webp",@"svg"] containsObject:relative.pathExtension.lowercaseString])valid=YES;}
    BOOL hasUnsupportedLanguage=NO,hasSupported=NO;for(NSDictionary *item in entries){NSString *ext=[item[@"path"] pathExtension].lowercaseString;if([ext isEqual:@"dart"])hasUnsupportedLanguage=YES;if([@[@"m",@"mm",@"c",@"cpp",@"cc",@"cxx",@"cp",@"c++",@"js",@"mjs",@"swift"] containsObject:ext])hasSupported=YES;}
    if(hasUnsupportedLanguage&&!hasSupported){[self ipaFinish:done ok:NO message:@"هذه اللغة البرمجية غير مدعومة بشكل كامل في الوقت الحالي. لم يتغير المشروع المحلي."];return;}
    if(!entries.count||!valid){[self ipaFinish:done ok:NO message:@"لا يحتوي الفرع مشروع IPA صالحاً (IPAProject.json أو ملفات مصدر). لم يتغير المشروع المحلي."];return;}
    [entries addObjectsFromArray:linkEntries];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *stage=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"ZenithIPA-%@",NSUUID.UUID.UUIDString]];
    [fm createDirectoryAtPath:stage withIntermediateDirectories:YES attributes:nil error:nil];
    __block NSUInteger index=0;__block void(^next)(void);
    next=[^{ __attribute__((objc_precise_lifetime)) void(^keepAlive)(void)=next;
     if(index>=entries.count){
      next=nil;
      // Unwrap a single nested project root (repo/ProjectName/...) so
      // sources and IPAProject.json land at the project root.
      {
       NSSet *srcExt=[NSSet setWithArray:@[@"m",@"mm",@"c",@"cpp",@"cc",@"cxx",@"cp",@"c++",@"swift",@"js",@"mjs"]];
       BOOL rootHas=NO; NSDirectoryEnumerator *rootEn=[fm enumeratorAtPath:stage]; NSString *rootRel;
       while((rootRel=[rootEn nextObject])){if([rootRel isEqual:@"IPAProject.json"]||[srcExt containsObject:rootRel.pathExtension.lowercaseString]){if(rootRel.pathComponents.count<=2){rootHas=YES;break;}}}
       if(!rootHas){
        NSArray *children=[fm contentsOfDirectoryAtPath:stage error:nil]?:@[];
        NSMutableArray *dirs=[NSMutableArray array];
        for(NSString *child in children){BOOL isDir=NO;if([fm fileExistsAtPath:[stage stringByAppendingPathComponent:child] isDirectory:&isDir]&&isDir&&![child hasPrefix:@"."])[dirs addObject:child];}
        if(dirs.count==1){
         NSString *inner=[stage stringByAppendingPathComponent:dirs.firstObject];
         for(NSString *child in [fm contentsOfDirectoryAtPath:inner error:nil]?:@[]){
          NSString *dest=[stage stringByAppendingPathComponent:child];
          if(![fm fileExistsAtPath:dest])[fm moveItemAtPath:[inner stringByAppendingPathComponent:child] toPath:dest error:nil];}
         [fm removeItemAtPath:inner error:nil];}}}
      NSData *oldConfigData=[NSData dataWithContentsOfFile:[path stringByAppendingPathComponent:@"IPAProject.json"]];
      NSDictionary *oldConfig=oldConfigData?[NSJSONSerialization JSONObjectWithData:oldConfigData options:0 error:nil]:nil;
      NSString *stageConfigPath=[stage stringByAppendingPathComponent:@"IPAProject.json"];
      NSData *stageConfigData=[NSData dataWithContentsOfFile:stageConfigPath];
      id parsedStageConfig=stageConfigData?[NSJSONSerialization JSONObjectWithData:stageConfigData options:0 error:nil]:nil;
      if(stageConfigData&&![parsedStageConfig isKindOfClass:NSDictionary.class]){
       [fm removeItemAtPath:stage error:nil];
       [self ipaFinish:done ok:NO message:@"ملف IPAProject.json في المستودع غير صالح؛ لم يتغير المشروع المحلي."];
       return;
      }
      NSMutableDictionary *stageConfig=[parsedStageConfig isKindOfClass:NSDictionary.class]?[parsedStageConfig mutableCopy]:[NSMutableDictionary new];
      if([oldConfig isKindOfClass:NSDictionary.class]){
       for(NSString *key in @[@"displayName",@"bundleID",@"version",@"build",@"sdkVersion",@"sdkVersionExplicit",@"minimumIOS",@"frameworks",@"libraries",@"projectType",@"githubOwner",@"githubRepo",@"githubBranch"])if(!stageConfig[key]&&oldConfig[key])stageConfig[key]=oldConfig[key];
      }
      if(stageConfig.count){
       NSError *configError=nil;
       NSData *merged=[NSJSONSerialization dataWithJSONObject:stageConfig options:NSJSONWritingPrettyPrinted error:&configError];
       if(!merged||![merged writeToFile:stageConfigPath options:NSDataWritingAtomic error:&configError]){
        [fm removeItemAtPath:stage error:nil];
        [self ipaFinish:done ok:NO message:@"تعذر حفظ إعدادات المشروع المستوردة؛ لم يتغير المشروع المحلي."];
        return;
       }
      }
      NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
      NSDateFormatter *formatter=[NSDateFormatter new];formatter.dateFormat=@"yyyyMMdd-HHmmss";
      NSString *backup=[[docs stringByAppendingPathComponent:@"IPABackups"] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@",path.lastPathComponent,[formatter stringFromDate:NSDate.date]]];
      [fm createDirectoryAtPath:backup.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
      NSError *moveError=nil;BOOL hadOld=[fm fileExistsAtPath:path];
      if(hadOld&&![fm moveItemAtPath:path toPath:backup error:&moveError]){[fm removeItemAtPath:stage error:nil];[self ipaFinish:done ok:NO message:@"تعذر إنشاء نسخة احتياطية؛ لم يتغير المشروع المحلي."];return;}
      if(![fm moveItemAtPath:stage toPath:path error:&moveError]){
       if(hadOld)[fm moveItemAtPath:backup toPath:path error:nil];
       [fm removeItemAtPath:stage error:nil];
       [self ipaFinish:done ok:NO message:@"فشل استبدال المشروع؛ تمت استعادة النسخة السابقة."];return;}
      NSString *oldOutput=[backup stringByAppendingPathComponent:@"Output"];
      if(hadOld&&[fm fileExistsAtPath:oldOutput]) [fm moveItemAtPath:oldOutput toPath:[path stringByAppendingPathComponent:@"Output"] error:nil];
      [self ipaFinish:done ok:YES message:[NSString stringWithFormat:@"تم تنزيل التحديث بنجاح (%lu ملفاً).%@ النسخة الاحتياطية في Documents/IPABackups.",(unsigned long)(entries.count-failedLinks),(skippedDownload+failedLinks)?[NSString stringWithFormat:@" تم تخطي %lu عنصراً غير آمن أو وحدة فرعية أو رابطاً خارج المشروع.",(unsigned long)(skippedDownload+failedLinks)]:@""]];
      return;}
     NSDictionary *item=entries[index];index++;NSString *relative=item[@"path"];
     [self ipaProgress:progress message:[NSString stringWithFormat:@"جارٍ تنزيل %@ (%lu/%lu)…",relative,(unsigned long)index,(unsigned long)entries.count]];
     [self request:[NSString stringWithFormat:@"%@/git/blobs/%@",base,item[@"sha"]] method:@"GET" body:nil token:token completion:^(id blob,NSError *e4){
      NSString *content=[blob isKindOfClass:NSDictionary.class]?blob[@"content"]:nil;
      NSString *clean=[content isKindOfClass:NSString.class]?[[content componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""]:nil;
      NSData *data=nil;
      if([content isKindOfClass:NSString.class])data=clean.length?[[NSData alloc] initWithBase64EncodedString:clean options:0]:[NSData data];
      if(e4||!data){[fm removeItemAtPath:stage error:nil];[self ipaFinish:done ok:NO message:[NSString stringWithFormat:@"فشل تنزيل الملف %@؛ لم يتغير المشروع المحلي.",relative]];next=nil;return;}
      NSString *destination=[stage stringByAppendingPathComponent:relative];
      [fm createDirectoryAtPath:destination.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
      if([item[@"mode"] isEqual:@"120000"]){
       NSString *target=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
       target=[target stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
       NSString *stageRoot=stage.stringByStandardizingPath;
       NSString *resolved=target.length?([target isAbsolutePath]?target:[[destination.stringByDeletingLastPathComponent stringByAppendingPathComponent:target] stringByStandardizingPath]):nil;
       BOOL inside=resolved.length&&([resolved isEqual:stageRoot]||[resolved hasPrefix:[stageRoot stringByAppendingString:@"/"]]);
       NSDictionary *targetAttrs=inside?[fm attributesOfItemAtPath:resolved error:nil]:nil;
       BOOL copied=NO;
       if([targetAttrs[NSFileType] isEqual:NSFileTypeRegular])copied=[fm copyItemAtPath:resolved toPath:destination error:nil];
       else if([targetAttrs[NSFileType] isEqual:NSFileTypeDirectory])copied=[fm copyItemAtPath:resolved toPath:destination error:nil];
       if(!copied)failedLinks++;
       next();return;}
      if(![data writeToFile:destination atomically:YES]){[fm removeItemAtPath:stage error:nil];[self ipaFinish:done ok:NO message:@"تعذر كتابة ملف منزّل؛ لم يتغير المشروع المحلي."];next=nil;return;}
      if([item[@"mode"] isEqual:@"100755"])[fm setAttributes:@{NSFilePosixPermissions:@0755} ofItemAtPath:destination error:nil];
      next();}];
    } copy];
    next();
   }];}];}];
}
@end
