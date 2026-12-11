#import "ZSTerminalDirectoryRegistry.h"
#import "ZSTerminalDirectoryPickerDiagnostics.h"
#import "ZSTerminalDirectoryAccess.h"
#import "TerminalUIHelpers.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
static char FolderDelegateLifetime;
@interface ZSTerminalDirectoryPage : UITableViewController <UIDocumentPickerDelegate>
@property NSString *session,*relative;
@property NSDictionary *entry;
@property NSArray *rows;
@property BOOL busy,authorizing;
@property BOOL signingEntryChecked,checkingSigning;
@property(strong) UIDocumentPickerViewController *folderPicker;
@property(strong) UIWindow *pickerWindow;
@property(weak) UIWindow *previousKeyWindow;
@property NSError *pendingError;
@property NSString *authorizationMessage;
@property NSUInteger generation,errorAttempts;
@end
@implementation ZSTerminalDirectoryPage
- (void)viewDidLoad{[super viewDidLoad];
 // Remove only the temporary diagnostics produced during folder-picker triage.
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
  NSString *root=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"DylixDiagnostics"];
  for(NSString *name in @[@"FolderPicker",@"file-ui.log"])[NSFileManager.defaultManager removeItemAtPath:[root stringByAppendingPathComponent:name] error:nil];
 });
self.title=self.entry?(self.relative.length?self.relative.lastPathComponent:self.entry[@"path"]):@"مجلد";self.tableView.accessibilityIdentifier=@"authorized-directories";self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=60;if(!self.entry){
 __weak typeof(self) weakSelf=self;UIBarButtonItem *more=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[UIMenu menuWithTitle:@"ملف متزامن" children:@[
 [UIAction actionWithTitle:@"وحيد من طراز Window Solder" image:[UIImage systemImageNamed:@"checkmark.circle"] identifier:nil handler:^(UIAction *a){[weakSelf chooseFolderCompatible:YES];}],
 [UIAction actionWithTitle:@"الإذن بالتشخيص" image:[UIImage systemImageNamed:@"doc.text.magnifyingglass"] identifier:nil handler:^(UIAction *a){[weakSelf showFolderDiagnostics];}]]]];
 more.accessibilityLabel=@"ملف متزامن";self.navigationItem.rightBarButtonItems=@[ZSTerminalBar(@"plus",@"مضافا إليه:",self,@selector(addFolder)),more];}

}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];[self reload];}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];[self presentPendingError];if(!self.entry&&!self.signingEntryChecked){self.signingEntryChecked=YES;[self checkSigningForFolderWithCompletion:nil];}UIDocumentPickerViewController *picker=self.folderPicker;if(picker)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.folderPicker==picker&&!self.authorizing&&!picker.presentingViewController&&!picker.view.window){self.folderPicker=nil;objc_setAssociatedObject(picker,&FolderDelegateLifetime,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);NSError *e=[NSError errorWithDomain:@"Dylix.DirectoryPicker" code:2 userInfo:@{NSLocalizedDescriptionKey:@"مصمم نظام انطفأ ولكن ليس ملف رجوع. حاول اختيار النافذة من الزاوية اليمنى؛ إذا كان لا يزال يفشل، انظر التشخيص المأذون به.."}];[self showError:e];}});}
- (void)checkSigningForFolderWithCompletion:(void(^)(void))completion{
 if(self.checkingSigning||self.authorizing||self.folderPicker||self.presentedViewController||!self.view.window)return;
 self.checkingSigning=YES;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  NSDictionary *checks=ZSTerminalDirectoryPickerDiagnostics();
  NSString *warning=ZSTerminalDirectorySigningWarning(checks);
  NSString *copyID=checks[@"suggestedBundleIdentifier"];
  dispatch_async(dispatch_get_main_queue(),^{
   self.checkingSigning=NO;
   if(!self.view.window||self.presentedViewController||self.folderPicker||self.authorizing)return;
   if(!warning.length){if(completion)completion();return;}
   UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"عدم الاتساق في وضع العلامات" message:warning preferredStyle:UIAlertControllerStyleAlert];
   alert.view.accessibilityIdentifier=@"folder-signing-mismatch";
   if(copyID.length)[alert addAction:[UIAlertAction actionWithTitle:@"هوية ملفوفة للنسخ" style:UIAlertActionStyleDefault handler:^(id action){UIPasteboard.generalPasteboard.string=copyID;}]];
   [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleCancel handler:nil]];
   if(completion)[alert addAction:[UIAlertAction actionWithTitle:@"المنظمة" style:UIAlertActionStyleDefault handler:^(id action){
    [alert dismissViewControllerAnimated:YES completion:completion];
   }]];
   [self presentViewController:alert animated:YES completion:nil];
  });
 });
}
- (void)showFolderDiagnostics{
 if(self.presentedViewController)return;
 BOOL choosing=self.folderPicker!=nil,saving=self.authorizing;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  NSData *data=[NSJSONSerialization dataWithJSONObject:ZSTerminalDirectoryPickerDiagnostics() options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
  NSString *identity=data?[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:@"لا يمكن Read Identification Relationships";
  NSString *text=[NSString stringWithFormat:@"Dylix %@ (%@): %@ \n: %@ \n يوفر الإذن: %@ \n Only check the current application of the signature ident and do not collect or save the authorized log. \n\n%@",NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]?:@"",NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"]?:@"",NSProcessInfo.processInfo.operatingSystemVersionString,choosing?@"نعم":@"نعم",saving?@"نعم":@"نعم",identity];
  dispatch_async(dispatch_get_main_queue(),^{
   if(!self.view.window||self.presentedViewController)return;
   UIAlertController *a=[UIAlertController alertControllerWithTitle:@"ملف متزامن" message:text preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إغلاق" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"تشخيص النسخ" style:UIAlertActionStyleDefault handler:^(id x){UIPasteboard.generalPasteboard.string=text;}]];[self presentViewController:a animated:YES completion:nil];
  });
 });
}
- (void)presentPendingError{
 if(!self.pendingError||!self.view.window)return;
 if(self.presentedViewController||self.navigationController.presentedViewController||self.transitionCoordinator||self.navigationController.transitionCoordinator){if(self.errorAttempts++<60)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self presentPendingError];});return;}
 NSError *error=self.pendingError;self.pendingError=nil;ZSTerminalAlert(self,@"ملف متزامن",error.localizedDescription);
}
- (void)showError:(NSError *)error{if(!error)return;dispatch_async(dispatch_get_main_queue(),^{self.pendingError=error;self.errorAttempts=0;self.authorizationMessage=error.localizedDescription;[self.tableView reloadData];[self presentPendingError];});}
- (void)updateAuthorizationUI{self.navigationItem.rightBarButtonItem.enabled=!self.authorizing;if(self.authorizing){UIActivityIndicatorView *spinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];[spinner startAnimating];self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithCustomView:spinner];}else self.navigationItem.leftBarButtonItem=nil;[self.tableView reloadData];}
- (void)reload{
 self.busy=YES;NSUInteger generation=++self.generation;NSDictionary *entry=self.entry;NSString *relative=self.relative?:@"";
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSError *error=nil;NSDictionary *result=entry?ZSTerminalReadDirectoryReference(entry,@{@"action":@"list",@"path":relative},&error):nil;NSMutableArray *rows=[(entry?result[@"items"]:ZSTerminalDirectoryRegistry.entries) mutableCopy]?:[NSMutableArray new];if(result[@"next_offset"]&&result[@"next_offset"]!=NSNull.null)[rows addObject:@{@"kind":@"more",@"offset":result[@"next_offset"]}];dispatch_async(dispatch_get_main_queue(),^{if(generation!=self.generation)return;self.busy=NO;self.rows=rows;[self.tableView reloadData];UILabel *empty=[UILabel new];empty.numberOfLines=0;empty.textAlignment=NSTextAlignmentCenter;empty.textColor=UIColor.secondaryLabelColor;empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];empty.text=error?error.localizedDescription:self.entry?@"ملف متزامن":@"ليس بعد ملف \n dot top right + Select from 'File'";self.tableView.backgroundView=rows.count?nil:empty;[self showError:error];});});
}
- (void)addFolder{
 [self chooseFolderCompatible:NO];
}
- (void)chooseFolderCompatible:(BOOL)compatible{
 [self checkSigningForFolderWithCompletion:^{[self presentFolderPickerCompatible:compatible];}];
}
- (void)presentFolderPickerCompatible:(BOOL)compatible{
 if(self.authorizing||self.folderPicker||self.presentedViewController||!self.view.window){return;}[self.view endEditing:YES];
 // Keep identical folder/in-place semantics in both modes. The alternate
 // changes only the presenting window, to isolate app view/gesture interaction.
 UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];picker.delegate=self;picker.allowsMultipleSelection=NO;picker.modalPresentationStyle=UIModalPresentationFullScreen;self.folderPicker=picker;objc_setAssociatedObject(picker,&FolderDelegateLifetime,self,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 
 self.authorizationMessage=compatible?@"One Window Mode: أدخلوا ملف الهدف ونقر النظام. هذا الطريق للوصول إلى الدليل الأصلي.":@"إن لم يستجيب النظام، حاول أن تختار أو ترى تشخيصاً مأذوناً به من الزاوية اليمنى.";[self.tableView reloadData];
 if(compatible){
  UIWindow *previous=self.view.window;self.previousKeyWindow=previous;
  UIWindow *window=previous.windowScene?[[UIWindow alloc]initWithWindowScene:previous.windowScene]:[[UIWindow alloc]initWithFrame:previous.bounds];
  window.frame=previous.bounds;window.windowLevel=previous.windowLevel+1;window.tintColor=previous.tintColor;
  UIViewController *host=[UIViewController new];host.view.backgroundColor=UIColor.systemBackgroundColor;window.rootViewController=host;self.pickerWindow=window;
  [window makeKeyAndVisible];
  dispatch_async(dispatch_get_main_queue(),^{if(self.folderPicker==picker)[host presentViewController:picker animated:YES completion:^{}];});
 }else [self presentViewController:picker animated:YES completion:^{}];
}
// Saving the selected URL must never depend on UIKit's sheet transition callback.
// Files starts dismissing itself before the delegate fires on some iOS versions.
- (void)afterPickerDismisses:(UIDocumentPickerViewController *)picker completion:(void(^)(void))completion{
 UIWindow *window=self.pickerWindow,*previous=self.previousKeyWindow;__block BOOL done=NO;
 void(^finish)(void)=^{
  if(done)return;done=YES;
  if(window&&self.pickerWindow==window){window.hidden=YES;window.rootViewController=nil;self.pickerWindow=nil;self.previousKeyWindow=nil;if(previous&&!previous.hidden)[previous makeKeyWindow];}
  completion();
 };
 if(picker.presentingViewController&&!picker.isBeingDismissed)[picker dismissViewControllerAnimated:YES completion:finish];
 else dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),finish);
 // URL registration is already running independently; a missing UIKit
 // transition completion must not keep an extra key window alive indefinitely.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),finish);
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{
 if(self.authorizing||picker!=self.folderPicker){return;}NSURL *url=urls.firstObject;
 if(!url){[self documentPickerWasCancelled:picker];return;}
 if(urls.count!=1){[self afterPickerDismisses:picker completion:^{self.folderPicker=nil;objc_setAssociatedObject(picker,&FolderDelegateLifetime,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);[self showError:[NSError errorWithDomain:@"Dylix.DirectoryPicker" code:3 userInfo:@{NSLocalizedDescriptionKey:@"يرجى دغدغة ملف واحد في وقت واحد ثم النقر للتأكيد.."}]];}];return;}
 self.authorizing=YES;self.authorizationMessage=@"انقذوا الرخصة";[self updateAuthorizationUI];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.authorizing){self.authorizationMessage=@"في انتظار الحصول على إذن من شركة رجوع. يمكنك رؤية التشخيص المأذون به من الزاوية اليمنى؛ لا يمكن الحصول على الملف: ٪:٪.";[self.tableView reloadData];}});
 // Keep the selected URL and picker alive in this worker. Start immediately;
 // neither a missing transition completion nor a slow provider may trap Files.
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
 BOOL scoped=[url startAccessingSecurityScopedResource];NSError *error=nil;
 NSDictionary *entry=[ZSTerminalDirectoryRegistry add:url error:&error];
 if(scoped)[url stopAccessingSecurityScopedResource];
 if(!entry&&!error)error=[NSError errorWithDomain:@"Dylix.DirectoryPicker" code:1 userInfo:@{NSLocalizedDescriptionKey:@"لا يمكن إغلاق ملف مؤقت: ٪."}];
 dispatch_async(dispatch_get_main_queue(),^{self.authorizing=NO;self.authorizationMessage=entry?[@"Mounted:" stringByAppendingString:entry[@"path"]?:@"مجلد"]:error.localizedDescription;[self updateAuthorizationUI];[self reload];if(error)[self showError:error];});
 });
 [self afterPickerDismisses:picker completion:^{if(self.folderPicker==picker)self.folderPicker=nil;objc_setAssociatedObject(picker,&FolderDelegateLifetime,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentAtURL:(NSURL *)url{[self documentPicker:picker didPickDocumentsAtURLs:url?@[url]:@[]];}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)picker{if(self.authorizing||picker!=self.folderPicker)return;[self afterPickerDismisses:picker completion:^{self.folderPicker=nil;objc_setAssociatedObject(picker,&FolderDelegateLifetime,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);self.authorizationMessage=@"ملف متزامن";[self updateAuthorizationUI];}];}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return self.rows.count;}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return self.entry?@"تُعرض الملفات من المجلد المصرح به للقراءة فقط.":@"أضف مجلداً لاستخدامه من الطرفية. يمكن إلغاء الإذن في أي وقت.";}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{NSDictionary *row=self.rows[i.row];BOOL more=[row[@"kind"] isEqual:@"more"];NSString *detail=self.entry?( [row[@"kind"] isEqual:@"directory"]?@"مجلد":@"ملف"):[row[@"available"] boolValue]?@"متاح في الطرفية":@"انتهى الإذن؛ أضف المجلد مجدداً";UITableViewCell *cell=ZSTerminalCell(more?@"تحميل المزيد":[row[@"path"] lastPathComponent],detail,@"folder");cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}
- (void)openPage:(UIViewController *)page{if(self.navigationController)[self.navigationController pushViewController:page animated:YES];else[self presentViewController:[[UINavigationController alloc]initWithRootViewController:page] animated:YES completion:nil];}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{
 [t deselectRowAtIndexPath:i animated:YES];if(self.busy)return;NSDictionary *row=self.rows[i.row];
 if([row[@"kind"] isEqual:@"more"]){self.busy=YES;dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSError *error=nil;NSDictionary *r=ZSTerminalReadDirectoryReference(self.entry,@{@"action":@"list",@"path":self.relative?:@"",@"offset":row[@"offset"]},&error);dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;if(!r){[self showError:error];return;}NSMutableArray *next=[self.rows mutableCopy];[next removeLastObject];[next addObjectsFromArray:r[@"items"]];if(r[@"next_offset"]&&r[@"next_offset"]!=NSNull.null)[next addObject:@{@"kind":@"more",@"offset":r[@"next_offset"]}];self.rows=next;[t reloadData];});});return;}
 if(!self.entry||[row[@"kind"] isEqual:@"directory"]){ZSTerminalDirectoryPage *page=[[ZSTerminalDirectoryPage alloc]initWithStyle:UITableViewStyleInsetGrouped];page.session=self.session;page.entry=self.entry?:row;page.relative=self.entry?row[@"path"]:@"";[self openPage:page];return;}
 UIAlertController *info=[UIAlertController alertControllerWithTitle:@"مجلد للقراءة فقط" message:[NSString stringWithFormat:@"الملف متاح عبر /mounts/%@/%@ داخل الطرفية.",self.entry[@"directoryGrant"],row[@"path"]] preferredStyle:UIAlertControllerStyleAlert];[info addAction:[UIAlertAction actionWithTitle:@"تم" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:info animated:YES completion:nil];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)i{return !self.entry;}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)i{NSDictionary *row=self.rows[i.row];NSError *error=nil;if(![ZSTerminalDirectoryRegistry remove:row[@"directoryGrant"] error:&error])[self showError:error];[self reload];}
@end
#import "Sandbox/ZSTerminalISHRuntime.h"
UIViewController *ZSTerminalDirectoryRegistryController(NSString *session){ZSTerminalDirectoryPage *page=[[ZSTerminalDirectoryPage alloc]initWithStyle:UITableViewStyleInsetGrouped];page.session=session;return page;}

