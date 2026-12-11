#import "ZSTerminalISHHub.h"
#import "ZSTerminalISHMirrors.h"
#import "ZSTerminalISHRootCatalog.h"
#import "../ZSTerminalDirectoryRegistry.h"
#import "ZSTerminalISHPreview.h"
#import "ZSTerminalISHFiles.h"
#import "ZSTerminalISHEnvironmentUI.h"
#import "ZSTerminalISHTerminal.h"
#import "ZSTerminalISHRuntime.h"
#import "ZSTerminalISHExports.h"
#import "../TerminalUIHelpers.h"
#import <WebKit/WebKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ZSTerminalWebPage : UIViewController <WKScriptMessageHandler,WKNavigationDelegate,UIDocumentPickerDelegate>
@property NSString *session,*processID,*projectRoot;
@property uint64_t outputOffset;
@property NSUInteger pollGeneration;
@property WKWebView *web;
@property UILabel *status,*bindingLabel,*directoryLabel;
@property NSDictionary *bindingContext;
@property NSTimer *contextTimer;
@property NSLayoutConstraint *bottom;
@property BOOL ready,keyboardVisible;
@property UIButton *keyboardButton,*ctrlButton,*altButton;
@property NSMutableData *pending;
@end
// WKUserContentController retains its handler. Use a weak forwarding object.
@interface ZSTerminalWebMessageHandler : NSObject <WKScriptMessageHandler>
@property(weak) ZSTerminalWebPage *owner;
@end
@implementation ZSTerminalWebMessageHandler
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m{[self.owner userContentController:c didReceiveScriptMessage:m];}
@end
@implementation ZSTerminalWebPage
- (void)viewDidLoad{
 [super viewDidLoad];if(self.projectRoot!=nil)[ZSTerminalISHRuntime.shared configureProject:self.projectRoot session:self.session];self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;self.title=self.processID?[NSString stringWithFormat:@"عملية Linux · %@",[self.processID substringToIndex:MIN(8,self.processID.length)]]:@"طرفية Linux";self.view.backgroundColor=[UIColor colorWithRed:16/255.0 green:20/255.0 blue:28/255.0 alpha:1];self.pending=[NSMutableData new];
 UINavigationBarAppearance *bar=[UINavigationBarAppearance new];[bar configureWithOpaqueBackground];bar.backgroundColor=self.view.backgroundColor;bar.titleTextAttributes=@{NSForegroundColorAttributeName:UIColor.whiteColor};self.navigationItem.standardAppearance=bar;self.navigationItem.scrollEdgeAppearance=bar;self.navigationItem.compactAppearance=bar;
 self.navigationItem.rightBarButtonItems=@[ZSTerminalBar(@"ellipsis.circle",@"خيارات الطرفية",self,@selector(menu))];
 self.status=[UILabel new];self.status.text=@"Alpine Linux · جارٍ التجهيز";self.status.textColor=UIColor.secondaryLabelColor;self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];self.status.adjustsFontForContentSizeCategory=YES;self.status.numberOfLines=2;
 self.bindingLabel=[UILabel new];self.bindingLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];self.bindingLabel.textColor=UIColor.labelColor;self.bindingLabel.numberOfLines=2;self.bindingLabel.adjustsFontForContentSizeCategory=YES;self.bindingLabel.accessibilityIdentifier=@"terminal.binding";
 self.directoryLabel=[UILabel new];self.directoryLabel.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];self.directoryLabel.textColor=UIColor.secondaryLabelColor;self.directoryLabel.lineBreakMode=NSLineBreakByTruncatingMiddle;self.directoryLabel.accessibilityIdentifier=@"terminal.cwd";
 UIStackView *context=[[UIStackView alloc]initWithArrangedSubviews:@[self.bindingLabel,self.directoryLabel]];context.axis=UILayoutConstraintAxisVertical;context.spacing=3;context.accessibilityIdentifier=@"terminal.context";context.userInteractionEnabled=YES;[context addGestureRecognizer:[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(bindingInfo)]];
 WKWebViewConfiguration *configuration=[WKWebViewConfiguration new];configuration.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;ZSTerminalWebMessageHandler *handler=[ZSTerminalWebMessageHandler new];handler.owner=self;[configuration.userContentController addScriptMessageHandler:handler name:@"zenithTerminal"];
 self.web=[[WKWebView alloc]initWithFrame:CGRectZero configuration:configuration];self.web.navigationDelegate=self;self.web.opaque=NO;self.web.backgroundColor=self.view.backgroundColor;self.web.scrollView.scrollEnabled=NO;
 UIView *keys=[UIView new];keys.backgroundColor=[UIColor colorWithWhite:0.09 alpha:1];
 UIScrollView *scroll=[UIScrollView new];scroll.showsHorizontalScrollIndicator=YES;scroll.alwaysBounceHorizontal=YES;scroll.accessibilityLabel=@"اختصارات الطرفية؛ مرّر أفقياً لعرض المزيد";
 UIStackView *row=[UIStackView new];row.axis=UILayoutConstraintAxisHorizontal;row.spacing=5;row.alignment=UIStackViewAlignmentCenter;
 [keys addSubview:scroll];[scroll addSubview:row];scroll.translatesAutoresizingMaskIntoConstraints=NO;row.translatesAutoresizingMaskIntoConstraints=NO;
 NSArray *labels=@[@"Esc",@"Tab",@"Ctrl",@"Alt",@"↑",@"↓",@"←",@"→",@"إدخال",@"لصق",@"نسخ",@"Ctrl-C",@"Ctrl-D",@"Ctrl-Z",@"Ctrl-L",@"Home",@"End",@"PgUp",@"PgDn",@"Del",@"حذف للخلف",@"/",@"|",@"-",@"~",@"الملفات",@"البيئة"];
 NSArray *names=@[@"escape",@"tab",@"ctrl",@"alt",@"up",@"down",@"left",@"right",@"enter",@"paste",@"copy",@"interrupt",@"eof",@"suspend",@"clear",@"home",@"end",@"pageUp",@"pageDown",@"delete",@"backspace",@"/",@"|",@"-",@"~",@"files",@"environment"];
 for(NSUInteger i=0;i<labels.count;i++){
  UIButton *button=[self shortcutButton:labels[i] key:names[i]];[row addArrangedSubview:button];
  if([names[i] isEqual:@"ctrl"])self.ctrlButton=button;if([names[i] isEqual:@"alt"])self.altButton=button;
 }
 self.keyboardButton=[self shortcutButton:@"لوحة المفاتيح" key:@"keyboard"];[keys addSubview:self.keyboardButton];self.keyboardButton.translatesAutoresizingMaskIntoConstraints=NO;
 [NSLayoutConstraint activateConstraints:@[[scroll.leadingAnchor constraintEqualToAnchor:keys.leadingAnchor constant:6],[scroll.trailingAnchor constraintEqualToAnchor:self.keyboardButton.leadingAnchor constant:-6],[scroll.topAnchor constraintEqualToAnchor:keys.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:keys.bottomAnchor],[row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],[row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-6],[row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],[row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],[row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],[self.keyboardButton.trailingAnchor constraintEqualToAnchor:keys.trailingAnchor constant:-6],[self.keyboardButton.centerYAnchor constraintEqualToAnchor:keys.centerYAnchor]]];
 for(UIView *v in @[context,self.status,self.web,keys]){v.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:v];}
 UILayoutGuide *safe=self.view.safeAreaLayoutGuide;self.bottom=[keys.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
 [NSLayoutConstraint activateConstraints:@[[context.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],[context.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],[context.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],[self.status.topAnchor constraintEqualToAnchor:context.bottomAnchor constant:4],[self.status.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],[self.status.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],[self.status.heightAnchor constraintGreaterThanOrEqualToConstant:26],[self.web.topAnchor constraintEqualToAnchor:self.status.bottomAnchor constant:4],[self.web.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],[self.web.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],[self.web.bottomAnchor constraintEqualToAnchor:keys.topAnchor],[keys.heightAnchor constraintEqualToConstant:52],[keys.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],[keys.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],self.bottom]];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(bytes:) name:ZSTerminalISHTerminalOutput object:self.session];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(state:) name:ZSTerminalISHStatusChanged object:self.session];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
 NSURL *url=[NSBundle.mainBundle URLForResource:@"index" withExtension:@"html" subdirectory:@"Terminal"];
 if(![ZSTerminalISHRuntime available]||!url){self.status.text=@"بيئة Linux المضمنة غير متاحة في هذا الإصدار.";return;}
 if(!self.processID)[self.pending appendData:[ZSTerminalISHRuntime.shared terminalReplay:self.session]];
 [self.web loadFileURL:url allowingReadAccessToURL:url.URLByDeletingLastPathComponent];
}
- (UIButton *)shortcutButton:(NSString *)title key:(NSString *)key{
 UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];b.accessibilityIdentifier=[@"terminal.key." stringByAppendingString:key];b.accessibilityLabel=title;b.titleLabel.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightMedium];b.layer.cornerRadius=7;b.backgroundColor=[UIColor colorWithWhite:0.16 alpha:1];[b setTitle:title forState:UIControlStateNormal];[b setTitleColor:[UIColor colorWithWhite:0.92 alpha:1] forState:UIControlStateNormal];b.translatesAutoresizingMaskIntoConstraints=NO;[NSLayoutConstraint activateConstraints:@[[b.widthAnchor constraintGreaterThanOrEqualToConstant:48],[b.heightAnchor constraintEqualToConstant:44]]];b.contentEdgeInsets=UIEdgeInsetsMake(0,9,0,9);
 __weak typeof(self) weak=self;[b addAction:[UIAction actionWithHandler:^(UIAction *a){[weak shortcut:key];}] forControlEvents:UIControlEventTouchUpInside];return b;
}
- (void)shortcut:(NSString *)key{
 if([key isEqual:@"keyboard"]){if(self.keyboardVisible)[self.web endEditing:YES];else[self.web evaluateJavaScript:@"window.zenithFocus()" completionHandler:nil];return;}
 if([key isEqual:@"files"]){[self.navigationController pushViewController:ZSTerminalISHFilesController(self.session,self.projectRoot) animated:YES];return;}
 if([key isEqual:@"environment"]){[self.navigationController pushViewController:ZSTerminalISHEnvironmentController(self.session,self.projectRoot) animated:YES];return;}
 if([key isEqual:@"copy"]){[self.web evaluateJavaScript:@"terminal.getSelection()" completionHandler:^(id value,NSError *error){if([value isKindOfClass:NSString.class]&&[value length]){UIPasteboard.generalPasteboard.string=value;self.status.text=@"نُسخ النص المحدد.";}else self.status.text=@"حدّد نصاً في الطرفية أولاً.";}];return;}
 NSString *text=[key isEqual:@"paste"]?UIPasteboard.generalPasteboard.string:key;if(!text.length)return;
 NSData *json=[NSJSONSerialization dataWithJSONObject:@[text] options:0 error:nil];NSString *arg=[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding];NSString *method=[key isEqual:@"paste"]?@"zenithPaste":@"zenithKey";
 [self.web evaluateJavaScript:[NSString stringWithFormat:@"window.%@(%@[0])",method,arg] completionHandler:nil];
}
- (void)updateModifiers:(NSDictionary *)value{
 for(NSArray *pair in @[@[self.ctrlButton,@"ctrl"],@[self.altButton,@"alt"]]){UIButton *b=pair[0];BOOL active=[value[pair[1]] boolValue];b.selected=active;b.accessibilityValue=active?@"فُعّل؛ سيُطبّق عند الضغط على المفتاح التالي.":@"إغلاق";b.accessibilityTraits=UIAccessibilityTraitButton|(active?UIAccessibilityTraitSelected:0);b.backgroundColor=active?[UIColor colorWithWhite:0.55 alpha:1]:[UIColor colorWithWhite:0.16 alpha:1];}
}
- (UIStatusBarStyle)preferredStatusBarStyle{return UIStatusBarStyleLightContent;}
- (void)dealloc{[self.contextTimer invalidate];[NSNotificationCenter.defaultCenter removeObserver:self];[self.web.configuration.userContentController removeScriptMessageHandlerForName:@"zenithTerminal"];}
- (void)bytes:(NSNotification *)n{if(self.processID)return;NSData *data=n.userInfo[@"data"];if(self.ready)[self display:data];else{[self.pending appendData:data];if(self.pending.length>256*1024)[self.pending replaceBytesInRange:NSMakeRange(0,self.pending.length-256*1024) withBytes:NULL length:0];}}
- (void)display:(NSData *)data{if(!data.length)return;NSString *script=[NSString stringWithFormat:@"window.zenithWrite('%@')",[data base64EncodedStringWithOptions:0]];[self.web evaluateJavaScript:script completionHandler:nil];}
- (void)state:(NSNotification *)n{if(self.processID)return;self.status.text=[@"Alpine Linux · " stringByAppendingString:n.userInfo[@"state"]?:@""];}
- (void)keyboard:(NSNotification *)n{CGRect screen=[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];CGRect frame=[self.view convertRect:screen fromView:nil];CGFloat overlap=MAX(0,CGRectGetMaxY(self.view.bounds)-CGRectGetMinY(frame)-self.view.safeAreaInsets.bottom);self.keyboardVisible=overlap>0;[self.keyboardButton setTitle:self.keyboardVisible?@"طيّ":@"لوحة المفاتيح" forState:UIControlStateNormal];self.keyboardButton.accessibilityLabel=self.keyboardVisible?@"طيّلوحة المفاتيح":@"إظهار لوحة المفاتيح";self.bottom.constant=-overlap;[UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{[self.view layoutIfNeeded];}];}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message{
 if(!message.frameInfo.mainFrame||!message.frameInfo.request.URL.isFileURL||![message.body isKindOfClass:NSDictionary.class])return;
 NSDictionary *body=message.body;NSString *type=body[@"type"];id value=body[@"value"];
 if([type isEqual:@"ready"]&&[value isKindOfClass:NSDictionary.class]){self.ready=YES;[self display:self.pending];[self.pending setLength:0];__weak typeof(self) weak=self;if(self.processID){[self poll:++self.pollGeneration];}else{BOOL existing=[[ZSTerminalISHRuntime.shared status:self.session][@"terminalRunning"] boolValue];[ZSTerminalISHRuntime.shared openTerminal:self.session columns:[value[@"cols"] intValue] rows:[value[@"rows"] intValue] completion:^(NSError *e){weak.status.text=e.localizedDescription?:(existing?@"اتصلت بالطرفية الحالية؛ حُفظ المجلد والمتغيرات.":@"بدأت طرفية الجلسة؛ الأدوات مشتركة.");[weak refreshContext];}];}}
 else if([type isEqual:@"modifiers"]&&[value isKindOfClass:NSDictionary.class])[self updateModifiers:value];
 else if([type isEqual:@"input"]&&[value isKindOfClass:NSString.class])[self input:[value dataUsingEncoding:NSUTF8StringEncoding]];
 else if([type isEqual:@"resize"]&&[value isKindOfClass:NSDictionary.class]){if(self.processID)[ZSTerminalISHRuntime.shared performProcess:@"resize" arguments:@{@"process_id":self.processID,@"columns":value[@"cols"],@"rows":value[@"rows"]} session:self.session completion:^(NSDictionary *r,NSError *e){}];else[ZSTerminalISHRuntime.shared resizeTerminal:self.session columns:[value[@"cols"] intValue] rows:[value[@"rows"] intValue]];}
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler{NSString *root=[[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Terminal"] stringByAppendingString:@"/"];NSURL *url=action.request.URL;decisionHandler(url.isFileURL&&[url.path hasPrefix:root]?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];[self refreshContext];[self.contextTimer invalidate];__weak typeof(self) weak=self;self.contextTimer=[NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer){[weak refreshContext];}];[ZSTerminalISHRuntime.shared prepareSession:self.session completion:^(NSError *error){if(error)self.status.text=error.localizedDescription;}];if(self.processID&&self.ready)[self poll:++self.pollGeneration];}
- (void)viewDidDisappear:(BOOL)animated{[super viewDidDisappear:animated];[self.contextTimer invalidate];self.contextTimer=nil;self.pollGeneration++;}
- (void)input:(NSData *)data{if(!self.processID){[ZSTerminalISHRuntime.shared writeTerminal:self.session data:data];return;}NSString *text=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];if(text)[ZSTerminalISHRuntime.shared performProcess:@"write" arguments:@{@"process_id":self.processID,@"input":text} session:self.session completion:^(NSDictionary *r,NSError *e){if(e)self.status.text=e.localizedDescription;}];}
- (void)poll:(NSUInteger)generation{
 if(generation!=self.pollGeneration||!self.view.window)return;__weak typeof(self) weak=self;
 [ZSTerminalISHRuntime.shared performProcess:@"read" arguments:@{@"process_id":self.processID,@"offset":@(self.outputOffset),@"max_bytes":@16384,@"wait_seconds":@0.4} session:self.session completion:^(NSDictionary *r,NSError *e){if(!weak||generation!=weak.pollGeneration)return;if(e){weak.status.text=e.localizedDescription;return;}
  if([r[@"missed_bytes"] unsignedLongLongValue])[weak display:[@"\r\n[Zenith Studio] أُزيلت المخرجات الأقدم من الذاكرة المؤقتة؛ المعروض هو الجزء المحفوظ.\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
  NSData *bytes=[r[@"encoding"] isEqual:@"base64"]?[[NSData alloc]initWithBase64EncodedString:r[@"output"] options:0]:[r[@"output"] dataUsingEncoding:NSUTF8StringEncoding];[weak display:bytes];weak.outputOffset=[r[@"next_offset"] unsignedLongLongValue];weak.status.text=[r[@"running"] boolValue]?@"Alpine Linux · العملية قيد التشغيل": [NSString stringWithFormat:@"انتهت العملية · رمز الخروج %@",r[@"exit_code"]];
  if([r[@"running"] boolValue]||[r[@"has_more"] boolValue])dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[weak poll:generation];});
 }];
}
- (void)refreshContext{__weak typeof(self) weak=self;[ZSTerminalISHRuntime.shared terminalDetails:self.session process:self.processID completion:^(NSDictionary *details){if(!weak)return;weak.bindingContext=details;NSString *project=[details[@"project_name"] length]?details[@"project_name"]:@"غير مرتبط بمشروع";weak.bindingLabel.text=[NSString stringWithFormat:@"الطرفية المحلية · %@\n%@",project,weak.processID?@"مهمة Linux":@"جلسة الطرفية"];NSString *cwd=details[@"current_directory"];weak.directoryLabel.text=cwd.length?[@"المجلد الحالي  " stringByAppendingString:cwd]:[NSString stringWithFormat:@"المجلد الافتراضي  %@%@",details[@"default_directory"],[details[@"running"] boolValue]?@" · غير متاح حالياً":@" · لم يبدأ"];weak.directoryLabel.accessibilityLabel=weak.directoryLabel.text;}];}
- (void)connectTerminal{
 if(!self.processID){[ZSTerminalISHRuntime.shared openTerminal:self.session columns:80 rows:24 completion:^(NSError *e){self.status.text=e.localizedDescription?:@"اتصلت بطرفية الجلسة الحالية؛ حُفظ المجلد والمتغيرات.";[self refreshContext];}];return;}
 for(UIViewController *controller in self.navigationController.viewControllers)if([controller isKindOfClass:ZSTerminalWebPage.class]&&![((ZSTerminalWebPage *)controller).processID length]&&[((ZSTerminalWebPage *)controller).session isEqual:self.session]){[self.navigationController popToViewController:controller animated:YES];return;}
 [self.navigationController pushViewController:ZSTerminalISHTerminalControllerWithRoot(self.session,self.projectRoot) animated:YES];
}
- (void)bindingInfo{
 NSDictionary *details=self.bindingContext?:@{};NSString *cwd=[details[@"current_directory"] length]?details[@"current_directory"]:@"غير متاح حالياً";NSString *message=[NSString stringWithFormat:@"المشروع: %@\nالمجلد الحالي: %@\nمجلد الأوامر الجديدة: %@\n\nالاتصال بالطرفية الحالية يحافظ على المجلد والمتغيرات.\nتبدأ المهمة الجديدة بيئة أوامر مستقلة.\n\nتُحفظ الملفات والأدوات محلياً؛ تتوقف العمليات عند إغلاق التطبيق.",details[@"project_name"]?:@"غير مرتبط بمشروع",cwd,details[@"default_directory"]?:@"لم يُجهّز بعد"];
 UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"معلومات الطرفية" message:message preferredStyle:UIAlertControllerStyleAlert];if([details[@"current_directory"] length])[alert addAction:[UIAlertAction actionWithTitle:@"نسخ المجلد الحالي" style:UIAlertActionStyleDefault handler:^(id action){UIPasteboard.generalPasteboard.string=cwd;}]];[alert addAction:[UIAlertAction actionWithTitle:@"تم" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:alert animated:YES completion:nil];
}
- (void)chooseProcess:(BOOL)preview{
 NSArray *rows=[ZSTerminalISHRuntime.shared processes:self.session];UIAlertController *sheet=[UIAlertController alertControllerWithTitle:preview?@"اختيار خادم ويب":@"عمليات جلسة Linux" message:preview?@"تُعرض العمليات الجارية التي تستمع فعلياً إلى منافذ محلية فقط.":@"التبديل بين العرض لا يوقف العملية؛ وبعد إعادة تشغيل التطبيق تُحفظ الحالة السابقة فقط." preferredStyle:UIAlertControllerStyleActionSheet];NSUInteger count=0;
 for(NSDictionary *row in rows){if([row[@"restored_history"] boolValue]){if(!preview){count++;NSString *title=[NSString stringWithFormat:@"%@ · %@",[row[@"process_id"] substringToIndex:MIN(8,[row[@"process_id"] length])],row[@"state"]];[sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ZSTerminalAlert(self,@"سجل عملية سابقة",@"تُحفظ حالة الإنهاء أو الانقطاع فقط. لا تُعاد العملية تلقائياً ولا تُحفظ الأوامر أو المخرجات؛ تبقى ملفات جلسة Linux محفوظة." );}]];}continue;}if(preview&&(![row[@"running"] boolValue]||![row[@"ports"] count]))continue;count++;NSString *identifier=row[@"process_id"];NSString *title=[NSString stringWithFormat:@"%@ · %@ · %@%@",[row[@"manual_terminal"] boolValue]?@"طرفية تفاعلية":@"مهمة أمر",[identifier substringToIndex:MIN(8,identifier.length)],row[@"state"],preview?[@" · " stringByAppendingString:[row[@"ports"] description]]:@""];
  [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){if(!preview){[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,identifier) animated:YES];return;}[ZSTerminalISHRuntime.shared preview:identifier port:0 path:@"/" session:self.session completion:^(NSDictionary *r,NSError *e){if(e)ZSTerminalAlert(self,@"المعاينة غير متاحة",e.localizedDescription);else[self.navigationController pushViewController:ZSTerminalISHPreviewController(r,self.session) animated:YES];}];}]];
 }
 if(!count){ZSTerminalAlert(self,preview?@"لا يوجد خادم ويب":@"لا توجد عمليات",preview?@"ابدأ خادم HTTP محلياً ثم افتح هذه الصفحة.":@"ابدأ مهمة جديدة لعرض عمليات الطرفية.");return;}
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.firstObject;[self presentViewController:sheet animated:YES completion:nil];
}
- (void)newProcess:(NSString *)command{
 UIAlertController *prompt=[UIAlertController alertControllerWithTitle:@"إنشاء مهمة أمر" message:@"تشغيل Shell مستقل في بيئة Linux المشتركة لهذه الجلسة. يبدأ من مجلد العمل الافتراضي ولا يرث cd أو export أو المتغيرات المؤقتة من الطرفية الحالية. يتوقف عند إغلاق التطبيق." preferredStyle:UIAlertControllerStyleAlert];[prompt addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=command?:@"/bin/sh -i";f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];[prompt addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[prompt addAction:[UIAlertAction actionWithTitle:@"تشغيل" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[ZSTerminalISHRuntime.shared performProcess:@"start" arguments:@{@"command":prompt.textFields.firstObject.text?:@""} session:self.session completion:^(NSDictionary *r,NSError *e){if(e)ZSTerminalAlert(self,@"لم تبدأ العملية",e.localizedDescription);else[self.navigationController pushViewController:ZSTerminalISHProcessController(self.session,r[@"process_id"]) animated:YES];}];}]];[self presentViewController:prompt animated:YES completion:nil];
}
- (void)importProjectCopy{UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"نسخ ملفات المشروع المصدرية إلى Linux؟" message:@"تُنسخ ملفات المصدر UTF-8 والإعدادات إلى مجلد Linux جديد دون استبدال ملفات أو تعديل المشروع. الحد الأقصى 24 ملفاً، و256 KiB للملف، و1 MiB إجمالاً. تُتجاوز الملفات المخفية ونواتج البناء والروابط والملفات الثنائية. يتوقف النسخ إذا وُجدت مفاتيح محتملة. راجع التغييرات قبل إعادتها." preferredStyle:UIAlertControllerStyleAlert];[confirm addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[confirm addAction:[UIAlertAction actionWithTitle:@"نسخ الملفات المصدرية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[ZSTerminalISHRuntime.shared importProjectCopy:self.projectRoot session:self.session completion:^(NSDictionary *r,NSError *e){if(e){ZSTerminalAlert(self,@"لم يُستورد",e.localizedDescription);return;}self.status.text=[NSString stringWithFormat:@"نُسخ %@ ملفاً · تم تجاوز %@ عناصر",r[@"files"],r[@"skipped"]];[self display:[[NSString stringWithFormat:@"\r\n[Zenith Studio] نسخة المشروع: %@\r\n",r[@"path"]] dataUsingEncoding:NSUTF8StringEncoding]];ZSTerminalAlert(self,@"استُوردت نسخة الملفات المصدرية",r[@"path"]);}];}]];[self presentViewController:confirm animated:YES completion:nil];}
- (void)menu{
 [self.view endEditing:YES];
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"طرفية الجلسة الحالية" message:@"الأدوات مشتركة، والعملية مرتبطة بهذه الجلسة." preferredStyle:UIAlertControllerStyleActionSheet];
 [sheet addAction:[UIAlertAction actionWithTitle:@"الاتصال بطرفية الجلسة" style:UIAlertActionStyleDefault handler:^(id a){[self connectTerminal];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إنشاء مهمة أمر" style:UIAlertActionStyleDefault handler:^(id a){[self newProcess:nil];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"الارتباط ومجلد العمل" style:UIAlertActionStyleDefault handler:^(id a){[self bindingInfo];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"الملفات" style:UIAlertActionStyleDefault handler:^(id a){[self.navigationController pushViewController:ZSTerminalISHFilesController(self.session,self.projectRoot) animated:YES];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"العمليات ومخرجات التشغيل" style:UIAlertActionStyleDefault handler:^(id a){[self chooseProcess:NO];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"تثبيت الأدوات" style:UIAlertActionStyleDefault handler:^(id a){[self.navigationController pushViewController:ZSTerminalISHToolsController(self.session) animated:YES];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"خيارات إضافية" style:UIAlertActionStyleDefault handler:^(id a){[self moreMenu];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.firstObject;[self presentViewController:sheet animated:YES completion:nil];
}
- (void)moreMenu{
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"خيارات الطرفية" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إعدادات الطرفية" style:UIAlertActionStyleDefault handler:^(id a){[self.navigationController pushViewController:ZSTerminalISHSettingsController(self.session,self.projectRoot) animated:YES];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"استيراد ملف" style:UIAlertActionStyleDefault handler:^(id a){UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"تصديرالملفات" style:UIAlertActionStyleDefault handler:^(id a){[self exportFile];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"معاينة صفحة ويب" style:UIAlertActionStyleDefault handler:^(id a){[self chooseProcess:YES];}]];
 if(self.projectRoot.length)[sheet addAction:[UIAlertAction actionWithTitle:@"نسخ ملفات المشروع المصدرية إلى Linux" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self importProjectCopy];}]];
 if(self.processID)[sheet addAction:[UIAlertAction actionWithTitle:@"إيقاف العملية الحالية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[ZSTerminalISHRuntime.shared performProcess:@"stop" arguments:@{@"process_id":self.processID} session:self.session completion:^(NSDictionary *r,NSError *e){self.status.text=e.localizedDescription?:@"أُوقفت العملية";}];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"مسح الشاشة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self.web evaluateJavaScript:@"window.zenithClear()" completionHandler:nil];}]];
 if(!self.processID)[sheet addAction:[UIAlertAction actionWithTitle:@"إعادة تشغيل Shell (مع الاحتفاظ بالملفات)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[ZSTerminalISHRuntime.shared closeTerminal:self.session];[ZSTerminalISHRuntime.shared openTerminal:self.session columns:80 rows:24 completion:^(NSError *e){if(e)ZSTerminalAlert(self,@"لم تبدأ الطرفية",e.localizedDescription);}];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.firstObject;[self presentViewController:sheet animated:YES completion:nil];
}
- (void)exportFile{
 UIAlertController *prompt=[UIAlertController alertControllerWithTitle:@"تصدير ملف Linux" message:@"أدخل المسار المطلق لملف عادي في Linux. تُحفظ نسخة للمشاركة دون تعديل الملف الأصلي." preferredStyle:UIAlertControllerStyleAlert];
 [prompt addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=@"/workspace/result.txt";field.autocorrectionType=UITextAutocorrectionTypeNo;field.autocapitalizationType=UITextAutocapitalizationTypeNone;}];
 [prompt addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [prompt addAction:[UIAlertAction actionWithTitle:@"تصدير" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){self.status.text=@"جارٍ تصدير ملف Linux";[ZSTerminalISHRuntime.shared exportFile:prompt.textFields.firstObject.text session:self.session completion:^(NSDictionary *result,NSError *error){
  NSURL *url=result?ZSTerminalISHExportURL(result,self.session):nil;if(!url){ZSTerminalAlert(self,@"لم يكتمل التصدير",error.localizedDescription?:@"ملف التصدير غير موجود");return;}
  self.status.text=[@"حُفظت النسخة: " stringByAppendingString:result[@"name"]];UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[url] applicationActivities:nil];share.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.firstObject;[self presentViewController:share animated:YES completion:nil];
 }];}]];[self presentViewController:prompt animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{NSURL *url=urls.firstObject;if(!url)return;BOOL scope=[url startAccessingSecurityScopedResource];self.status.text=@"جارٍ نسخ الملف إلى Linux";[ZSTerminalISHRuntime.shared importFile:url name:url.lastPathComponent session:self.session completion:^(NSDictionary *r,NSError *e){if(scope)[url stopAccessingSecurityScopedResource];self.status.text=e.localizedDescription?:[@"استُورد إلى: " stringByAppendingString:r[@"path"]];if(r){NSString *line=[NSString stringWithFormat:@"\r\n[Zenith Studio] نسخة الملف: %@\r\n",r[@"path"]];[self display:[line dataUsingEncoding:NSUTF8StringEncoding]];}}];}
@end
UIViewController *ZSTerminalISHProcessController(NSString *sessionID,NSString *processID){ZSTerminalWebPage *page=[ZSTerminalWebPage new];page.session=sessionID;page.processID=processID;return page;}
UIViewController *ZSTerminalISHTerminalController(NSString *sessionID){ZSTerminalWebPage *p=[ZSTerminalWebPage new];p.session=sessionID.length?sessionID:@"local-terminal";return p;}

UIViewController *ZSTerminalISHTerminalControllerWithRoot(NSString *sessionID,NSString *root){ZSTerminalWebPage *p=(id)ZSTerminalISHTerminalController(sessionID);p.projectRoot=root;return p;}
