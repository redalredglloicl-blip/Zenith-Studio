#import "ZSTerminalISHPackageCatalog.h"
#import "ZSTerminalISHHub.h"
#import "DXLinuxToolBatch.h"
#import "../DXResourceStore.h"
#import "../../SDKResources.h"
#import "ZSTerminalISHRuntime.h"
#import "ZSTerminalISHTerminal.h"
#import "ZSTerminalISHMirrors.h"
#import "ZSTerminalISHRootCatalog.h"
#import "ZSTerminalISHEnvironmentUI.h"
#import "../ZSTerminalDirectoryRegistry.h"
#import "../TerminalUIHelpers.h"
@interface DXLinuxSettingsPage : UITableViewController
@property NSString *session,*root;
@property BOOL tools,busy,sdkBusy;
@property NSDictionary *toolInventory;
@property NSTimer *statusTimer;
@property NSString *sdkError;
@end
@implementation DXLinuxSettingsPage
- (void)viewDidLoad{[super viewDidLoad];self.title=self.tools?@"تثبيت الأدوات":@"إعدادات المحطة";self.tableView.accessibilityIdentifier=self.tools?@"linux.tools":@"linux.settings";self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=60;if(self.tools){self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"تثبيت الكل" style:UIBarButtonItemStylePlain target:self action:@selector(installAllTapped)];self.navigationItem.rightBarButtonItem.accessibilityIdentifier=@"linux.installAll";}}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];if(self.tools){[self refreshTools];self.statusTimer=[NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(refreshTools) userInfo:nil repeats:YES];}}
- (void)viewDidDisappear:(BOOL)animated{[super viewDidDisappear:animated];[self.statusTimer invalidate];self.statusTimer=nil;}
- (void)refreshTools{if(self.busy)return;self.busy=YES;__weak typeof(self) weak=self;[ZSTerminalISHRuntime.shared toolInventory:self.session completion:^(NSDictionary *inventory){dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{BOOL sdkCached=[DXResourceStore verifiedPath:@"sdk26" error:nil]!=nil;dispatch_async(dispatch_get_main_queue(),^{typeof(self) page=weak;if(!page)return;NSMutableDictionary *all=[inventory mutableCopy];all[@"sdkCached"]=@(sdkCached);page.toolInventory=all;page.busy=NO;[page updateBatchButton];[page.tableView reloadData];});});}];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table{return self.tools?3:1;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return self.tools?(s==0?DXLinuxPackages().count:2):4;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return self.tools?@[@"أدوات التطوير · التثبيت بشكل منفصل",@"حزمة كاملة دون اتصال",@"iOS تجميع SDK"][s]:nil;}
- (BOOL)sdkInstalled{return TMCSDKIsInstalled(NSBundle.mainBundle,NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject,@"26.0");}
- (void)updateBatchButton{NSDictionary *s=[DXLinuxToolBatch.shared status:self.session];BOOL active=[s[@"running"] boolValue];self.navigationItem.rightBarButtonItem.title=active?[NSString stringWithFormat:@"تثبيت %lu/%lu",(unsigned long)([s[@"index"] unsignedIntegerValue]+1),(unsigned long)[s[@"items"] count]]:@"تثبيت الكل";self.navigationItem.rightBarButtonItem.enabled=active||self.toolInventory!=nil;if(active){self.navigationItem.prompt=[NSString stringWithFormat:@"%@ · %@",[s[@"cancelled"] boolValue]?@"توقف عن انتظار اكتمال المهمة الحالية":@"التثبيت بالتسلسل",s[@"current"]?:@""];}else self.navigationItem.prompt=[s[@"failed"] unsignedIntegerValue]?[NSString stringWithFormat:@"اكتمل التثبيت · فشل عنصر %@، يمكنك النقر فوق العنصر المقابل للمحاولة مرة أخرى",s[@"failed"]]:[s[@"cancelled"] boolValue]?@"تم إيقاف التثبيت اللاحق":s[@"items"]?@"تم الانتهاء من جميع مهام التثبيت":nil;}
- (void)installAllTapped{
 NSDictionary *state=[DXLinuxToolBatch.shared status:self.session];if([state[@"running"] boolValue]){UIAlertController *a=[UIAlertController alertControllerWithTitle:@"أدوات التثبيت" message:@"وسوف يستمر حتى لو تركت الصفحة. سيؤدي إيقاف عمليات التثبيت اللاحقة إلى انتظار اكتمال المهمة الحالية دون تعطيل عمليات التثبيت الجارية." preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"متابعة التثبيت" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"إيقاف عمليات التثبيت اللاحقة" style:UIAlertActionStyleDefault handler:^(id action){[DXLinuxToolBatch.shared cancelPending:self.session];[self updateBatchButton];}]];[self presentViewController:a animated:YES completion:nil];return;}
 if(!self.toolInventory){ZSTerminalAlert(self,@"التحقق",@"يرجى الانتظار حتى اكتمال قراءة حالة التثبيت.");return;}
 NSArray *pending=[DXLinuxToolBatch.shared pending:self.toolInventory sdkInstalled:[self sdkInstalled]];if(!pending.count){ZSTerminalAlert(self,@"تم تثبيت كافة",@"لا توجد أدوات أو حزم SDK للتثبيت.");return;}
 uint64_t bytes=0;for(NSString *key in pending)bytes+=[[DXResourceStore entry:key][@"bytes"] unsignedLongLongValue];
 NSString *detail=[NSString stringWithFormat:@"سيتم تثبيت عنصر %lu بشكل تسلسلي دون تثبيت الأدوات (يحتوي على المجموعة الكاملة المفقودة مع SDK 26). الموارد الثابتة تدور حول %@، وتحتاج إلى تنزيل حزمة برامج Alpine؛ يرجى حجز مساحة القرص. يتم تخطي العناصر المثبتة، وتحتفظ العناصر الفاشلة بالأخطاء وتستمر مع العناصر اللاحقة.",(unsigned long)pending.count,[NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"تثبيت كافة الأدوات" message:detail preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"ابدأ التثبيت" style:UIAlertActionStyleDefault handler:^(id action){[DXLinuxToolBatch.shared start:pending session:self.session];[self updateBatchButton];}]];[self presentViewController:a animated:YES completion:nil];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{
 if(!self.tools){NSArray *titles=@[@"المجلدات المصرح بها",@"مصادر الحزم",@"إصدارات Linux",@"صيانة بيئة الطرفية"],*details=@[@"إدارة المجلدات المتاحة للقراءة من الطرفية",@"apk وpip وnpm",@"عرض إصدارات البيئة وتثبيتها",@"إدارة ملفات بيئة الطرفية"];UITableViewCell *c=ZSTerminalCell(titles[i.row],details[i.row],@"folder");c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
 if(i.section==0){NSDictionary *p=DXLinuxPackages()[i.row],*row=self.toolInventory[p[@"id"]];NSString *state=row[@"state"]?:@"checking";BOOL active=[@[@"checking",@"installing",@"uninstalling"] containsObject:state];NSString *label=[state isEqual:@"failed"]?@"فشل · انقر للعرض أو حاول مرة أخرى":[state isEqual:@"uninstalling"]?@"جارٍ إلغاء التثبيت…":[state isEqual:@"installing"]?@"جارٍ التثبيت…":[row[@"installed"] boolValue]?([row[@"managed"] boolValue]?@"تم التثبيت · انقر للإدارة":@"المثبتة (الحزمة أو التبعية) · انقر للإدارة"):@"غير مثبت · انقر للتثبيت";UITableViewCell *c=ZSTerminalCell(p[@"title"],[NSString stringWithFormat:@"%@ · %@\n%@",p[@"detail"],p[@"package"],label],@"terminal");c.accessibilityIdentifier=[@"linux.resource." stringByAppendingString:p[@"id"]];c.accessibilityValue=state;if(active){UIActivityIndicatorView *v=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];[v startAnimating];c.accessoryView=v;}else c.accessoryView=[[UIImageView alloc]initWithImage:[UIImage systemImageNamed:[row[@"installed"] boolValue]?@"checkmark.circle.fill":@"arrow.down.circle"]];return c;}
 BOOL sdk=i.section==2;NSString *identifier=sdk?@"sdk26":i.row==0?@"developer-tools":@"reverse-tools";
 if(sdk&&i.row==0){UITableViewCell *c=ZSTerminalCell(@"iOS 16.4 SDK",@"مدمج · يمكن استخدام التجميع الأساسي في وضع عدم الاتصال",@"shippingbox");c.selectionStyle=UITableViewCellSelectionStyleNone;return c;}
 NSDictionary *row=self.toolInventory[identifier],*download=[DXResourceStore.shared status:identifier],*entry=[DXResourceStore entry:identifier];NSString *state=sdk?(self.sdkBusy?@"installing":[self sdkInstalled]?@"installed":@"notInstalled"):row[@"state"]?:@"checking";
 if(sdk&&[@[@"checking",@"downloading",@"verifying"] containsObject:download[@"state"]])state=@"downloading";
 BOOL active=[@[@"checking",@"downloading",@"installing",@"uninstalling"] containsObject:state],installed=sdk?[self sdkInstalled]:[row[@"installed"] boolValue];
 NSString *downloadState=download[@"state"],*label=installed?@"تم التثبيت · انقر للإدارة":[state isEqual:@"uninstalling"]?@"جارٍ إلغاء التثبيت…":[state isEqual:@"installing"]?@"جارٍ التثبيت…":[state isEqual:@"failed"]?@"فشل · انقر للمحاولة مرة أخرى":@"غير مثبت · انقر للتحميل";
 if(active&&[@[@"downloading",@"verifying",@"checking"] containsObject:downloadState])label=[downloadState isEqual:@"downloading"]?[NSString stringWithFormat:@"جاري التحميل %.0f%%",[download[@"progress"] doubleValue]*100]:[downloadState isEqual:@"verifying"]?@"جارٍ التحقق من SHA-256...":@"التحقق من الموارد المحلية...";
 if(!installed&&!active&&[row[@"cached"] boolValue]&&![state isEqual:@"failed"])label=@"تم التنزيل · انقر للتثبيت";
 NSString *details=sdk?@"ملفات رأس النظام الأساسي وكعب الارتباط":i.row==0?@"Python · Node/npm · Git · curl · dpkg · LLVM · ldid":@"Radare2 · محرك فك غيدرا";
 NSString *failure=sdk?self.sdkError:row[@"error"];if(failure.length&&!active)label=[@"يفشل ·" stringByAppendingString:failure.length>100?[[failure substringToIndex:100] stringByAppendingString:@"…"]:failure];
 UITableViewCell *c=ZSTerminalCell(entry[@"title"]?:identifier,[NSString stringWithFormat:@"%@\n%@ · %@",details,label,[NSByteCountFormatter stringFromByteCount:[entry[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]],sdk?@"shippingbox":@"terminal");
 c.accessibilityIdentifier=[NSString stringWithFormat:@"linux.resource.%@",identifier];c.accessibilityValue=state;
 if(active){UIActivityIndicatorView *spinner=[[UIActivityIndicatorView alloc]initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];[spinner startAnimating];c.accessoryView=spinner;}else c.accessoryView=[[UIImageView alloc]initWithImage:[UIImage systemImageNamed:installed?@"checkmark.circle.fill":@"arrow.down.circle"]];return c;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{if(!self.tools)return @"يمكن أيضًا الوصول إلى النسخ الاحتياطي لبيانات الدليل والتطبيق مباشرة من إعدادات البرنامج.";if(s==0)return @"قم بالتثبيت قطعة تلو الأخرى في بيئة Linux العالمية المستمرة، والتي تتم مشاركتها مباشرة بواسطة جميع الجلسات والمحطات الطرفية، باستخدام مصادر البرامج المحددة والموقعة عن طريق التحقق من APK، ويلزم الاتصال بالإنترنت للتثبيت لأول مرة. يؤدي إلغاء التثبيت إلى إزالة سجل التثبيت لهذه الصفحة فقط، وسيتم الاحتفاظ بالتبعيات التي لا تزال مطلوبة بواسطة الأدوات الأخرى؛ لن يتم حذف الحزم المثبتة يدويًا أو بواسطة مجموعات على الجهاز مباشرة.";return s==1?@"قم بتنزيله والتحقق منه من dylib.cn ثم قم بتثبيته على هذه الصفحة دون الانتقال تلقائيًا إلى الجهاز. تتم مشاركة الأدوات وذاكرة التخزين المؤقت للتنزيل عالميًا. لن يؤدي إغلاق الجلسة أو حذفها إلى حذف الأدوات؛ سيؤدي الاحتفاظ بنفس حاوية بيانات التطبيق للكتابة فوق التثبيت إلى الاحتفاظ بها أيضًا. يؤثر إلغاء تثبيت الحزمة على كافة الجلسات.":@"يتم تنزيل iOS 26.0 SDK عند الطلب ويستمر، كما يتم إعداده تلقائيًا في المرة الأولى التي تقوم فيها بالإنشاء باستخدام SDK هذا. يتم تثبيت مكونات التوقيع مثل Clang/LLVM الأصلي مع التطبيق.";}
- (void)installIdentifier:(NSString *)identifier{
 if([identifier isEqual:@"sdk26"]){
  self.sdkBusy=YES;self.sdkError=nil;[self.tableView reloadData];__weak typeof(self) weak=self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
   NSError *failure=nil;TMCPrepareSelectedSDK(NSBundle.mainBundle,NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject,@"26.0",&failure);
   dispatch_async(dispatch_get_main_queue(),^{weak.sdkBusy=NO;weak.sdkError=failure.localizedDescription;[weak refreshTools];});
  });return;
 }
 __weak typeof(self) weak=self;
 void(^done)(NSDictionary *,NSError *)=^(NSDictionary *r,NSError *error){if(error)ZSTerminalAlert(weak,@"التثبيت لم يكتمل",error.localizedDescription);[weak refreshTools];};
 if(DXLinuxPackage(identifier))[ZSTerminalISHRuntime.shared installPackage:identifier session:self.session completion:done];else if([identifier isEqual:@"developer-tools"])[ZSTerminalISHRuntime.shared installDeveloperTools:self.session completion:done];else[ZSTerminalISHRuntime.shared installReverseTools:self.session completion:done];[self refreshTools];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{
 [t deselectRowAtIndexPath:i animated:YES];
 if(!self.tools){UIViewController *page=i.row==0?ZSTerminalDirectoryRegistryController(self.session):i.row==1?ZSTerminalISHMirrorController(self.session):i.row==2?ZSTerminalISHRootCatalogController(self.session):ZSTerminalISHEnvironmentController(self.session,self.root);[self.navigationController pushViewController:page animated:YES];return;}
 if([[DXLinuxToolBatch.shared status:self.session][@"running"] boolValue]){ZSTerminalAlert(self,@"التثبيت على دفعات",@"يرجى الانتظار حتى تكتمل جميع عمليات التثبيت، أو انقر على الزاوية اليمنى العليا لإيقاف عمليات التثبيت اللاحقة.");return;}
 if(i.section==0){NSDictionary *p=DXLinuxPackages()[i.row],*row=self.toolInventory[p[@"id"]];if([@[@"installing",@"uninstalling",@"checking"] containsObject:row[@"state"]]){if([row[@"process_id"] length])[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,row[@"process_id"]) animated:YES];return;}
 UIAlertController *a=[UIAlertController alertControllerWithTitle:p[@"title"] message:row[@"error"]?:@"تُحفظ الأدوات في بيئة Linux المشتركة. يزيل إلغاء التثبيت الحزم التي أُديرت من هذه الصفحة فقط، وتبقى التبعيات التي تحتاجها أدوات أخرى." preferredStyle:UIAlertControllerStyleActionSheet];
 [a addAction:[UIAlertAction actionWithTitle:[row[@"installed"] boolValue]?@"تحقق من التثبيت":@"ثَبَّتَ" style:UIAlertActionStyleDefault handler:^(id action){[self installIdentifier:p[@"id"]];}]];
 if([row[@"managed"] boolValue])[a addAction:[UIAlertAction actionWithTitle:@"إلغاء التثبيت" style:UIAlertActionStyleDefault handler:^(id action){[ZSTerminalISHRuntime.shared uninstallTool:p[@"id"] session:self.session completion:^(NSDictionary *r,NSError *e){if(e)ZSTerminalAlert(self,@"لم تكتمل عملية إلغاء التثبيت",e.localizedDescription);[self refreshTools];}];}]];
 if([row[@"process_id"] length])[a addAction:[UIAlertAction actionWithTitle:@"عرض إخراج المهمة" style:UIAlertActionStyleDefault handler:^(id action){[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,row[@"process_id"]) animated:YES];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=[t cellForRowAtIndexPath:i];a.popoverPresentationController.sourceRect=[t cellForRowAtIndexPath:i].bounds;[self presentViewController:a animated:YES completion:nil];return;}
 if(i.section==2&&i.row==0)return;
 NSString *identifier=i.section==2?@"sdk26":i.row==0?@"developer-tools":@"reverse-tools";NSDictionary *row=self.toolInventory[identifier];BOOL installed=i.section==2?[self sdkInstalled]:[row[@"installed"] boolValue];NSString *state=row[@"state"];
 if((i.section==2&&self.sdkBusy)||[@[@"checking",@"downloading",@"installing",@"uninstalling"] containsObject:state]){
  NSString *downloadState=[DXResourceStore.shared status:identifier][@"state"];
  if([@[@"checking",@"downloading",@"verifying"] containsObject:downloadState]){UIAlertController *cancel=[UIAlertController alertControllerWithTitle:@"إعداد الموارد" message:@"يمكنك إلغاء التنزيل والنقر للمحاولة مرة أخرى لاحقًا." preferredStyle:UIAlertControllerStyleAlert];[cancel addAction:[UIAlertAction actionWithTitle:@"استمر في الانتظار" style:UIAlertActionStyleCancel handler:nil]];[cancel addAction:[UIAlertAction actionWithTitle:@"إلغاء التنزيل" style:UIAlertActionStyleDefault handler:^(id action){[DXResourceStore.shared cancel:identifier];}]];[self presentViewController:cancel animated:YES completion:nil];}
  else if([row[@"process_id"] length])[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,row[@"process_id"]) animated:YES];return;
 }
 if(!installed){[self installIdentifier:identifier];return;}
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:[DXResourceStore entry:identifier][@"title"] message:i.section==2?@"سيُحذف SDK وملف التنزيل المؤقت؛ يمكن تنزيله مجدداً عند الحاجة.":@"ستُحذف الحزمة من بيئة الطرفية المشتركة، وقد تتأثر الأدوات التي تعتمد عليها." preferredStyle:UIAlertControllerStyleActionSheet];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء التثبيت" style:UIAlertActionStyleDefault handler:^(id action){
  if(i.section==2){extern BOOL TMCBuildIsRunning(void) __attribute__((weak_import));if(TMCBuildIsRunning&&TMCBuildIsRunning()){ZSTerminalAlert(self,@"مبنى",@"يرجى الانتظار حتى اكتمال الإنشاء لإلغاء تثبيت SDK.");return;}NSError *error=nil;@synchronized(NSBundle.class){if([DXResourceStore.shared remove:identifier error:&error])[NSFileManager.defaultManager removeItemAtPath:[DXResourceStore.directory stringByAppendingPathComponent:@"SDK26Installed"] error:&error];}if(error)ZSTerminalAlert(self,@"لم تكتمل عملية إلغاء التثبيت",error.localizedDescription);[self refreshTools];}
  else[ZSTerminalISHRuntime.shared uninstallTool:identifier session:self.session completion:^(NSDictionary *r,NSError *e){if(e)ZSTerminalAlert(self,@"لم تكتمل عملية إلغاء التثبيت",e.localizedDescription);[self refreshTools];}];
 }]];
 if(i.section==1)[sheet addAction:[UIAlertAction actionWithTitle:@"حذف ذاكرة التخزين المؤقت للتنزيل (احتفظ بالأدوات المثبتة)" style:UIAlertActionStyleDefault handler:^(id action){NSError *error=nil;if(![DXResourceStore.shared remove:identifier error:&error])ZSTerminalAlert(self,@"لم يتم حذف ذاكرة التخزين المؤقت",error.localizedDescription);[self refreshTools];}]];
 if([row[@"process_id"] length])[sheet addAction:[UIAlertAction actionWithTitle:@"عرض إخراج المهمة" style:UIAlertActionStyleDefault handler:^(id action){[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,row[@"process_id"]) animated:YES];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=[t cellForRowAtIndexPath:i];sheet.popoverPresentationController.sourceRect=[t cellForRowAtIndexPath:i].bounds;[self presentViewController:sheet animated:YES completion:nil];
}
@end
UIViewController *ZSTerminalISHToolsController(NSString *session){DXLinuxSettingsPage *p=[[DXLinuxSettingsPage alloc]initWithStyle:UITableViewStyleInsetGrouped];p.session=session.length?session:@"tools-setup";p.tools=YES;return p;}
UIViewController *ZSTerminalISHSettingsController(NSString *session,NSString *root){DXLinuxSettingsPage *p=[[DXLinuxSettingsPage alloc]initWithStyle:UITableViewStyleInsetGrouped];p.session=session.length?session:@"local-terminal";p.root=root;return p;}
