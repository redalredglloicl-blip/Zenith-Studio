#import "DocumentPresentation.h"
#import "IPAStudio.h"
#import "AI/Resources/DXAppUpdate.h"
#import "AI/Backup/DXBackup.h"
#import "AI/Attachments/TFAIDirectoryRegistry.h"
#import "AI/Sandbox/TFAIISHHub.h"
#import "AI/Registry/TFAIToolRegistry.h"
#import "AI/Agent/TFAIBuildQueue.h"
#import "AI/Tools/TFAIBuildCache.h"
#import "ArchiveImport.h"
#import "StorageSpace.h"
#import "AI/Sandbox/TFAIISHTerminal.h"
#import "AI/Sandbox/TFAIISHRuntime.h"
#import "Remote/DXRemoteService.h"
#import "SDKResources.h"
#import "AI/ClassDump/TFAIClassDump.h"
#import "AI/Attachments/TFAIArtifactInspection.h"
#import "ProjectTrash.h"
#import "RuntimeDiagnostics.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Studio.h"
#import "AI/AIContracts.h"
#import "AI/AIV2Contracts.h"
#import "AI/UI/AIUI.h"
#import "AI/UI/TFAIUsageUI.h"
extern UIViewController *TFAIOptimizationSettingsController(void);
#import "AI/UI/TFAIPersonaUI.h"
#import "AI/Persona/TFAIPersona.h"
#import "CompilerController.h"
#import "OutputNaming.h"
#import "CompatibilityRepair.h"
#import "GitUI.h"
#import "LinkSupport.h"
#import "HelpArticle.h"
#import "GitPreferences.h"
#import "GitAutomation.h"
#import "GitService.h"
#import "ProjectSafety.h"
#import "GlassSupport.h"
#import "../Vendor/MBProgressHUD/MBProgressHUD.h"
#import <objc/message.h>
#import <sys/utsname.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <objc/runtime.h>
#import "Incoming/TFIncoming.h"
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>

extern void TFAIFlushOpenSession(NSString *,NSString *);
static void OpenAISession(UINavigationController *,NSDictionary *,id);
static void AssociateAISession(UINavigationController *,NSDictionary *,NSDictionary *);
static UIColor *Gold(void) { return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t){return t.userInterfaceStyle==UIUserInterfaceStyleDark?[UIColor colorWithRed:.93 green:.77 blue:.52 alpha:1]:[UIColor colorWithRed:.43 green:.31 blue:.13 alpha:1];}]; }
static NSString *Docs(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }
static NSString *Projects(void) { NSString *p=[Docs() stringByAppendingPathComponent:@"المشاريع"]; [NSFileManager.defaultManager createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil]; return p; }
static NSDictionary *Config(NSString *p) { id v=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[p stringByAppendingPathComponent:@"MobileCompiler.json"]] ?: [NSData data] options:0 error:nil]; return [v isKindOfClass:NSDictionary.class]?v:@{}; }
static BOOL NameOK(NSString *n);
static NSString *Child(NSString *root, NSString *relative);
static NSString *ValidateProjectOptions(NSString *root, BOOL checkSources) {
    NSString *manifest=[root stringByAppendingPathComponent:@"MobileCompiler.json"];
    if (![NSFileManager.defaultManager fileExistsAtPath:manifest]) return nil;
    NSError *error=nil; id c=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:manifest] ?: [NSData data] options:0 error:&error];
    if (![c isKindOfClass:NSDictionary.class]) return error.localizedDescription ?: @"Mobile Compiler.js on should read JSON object";
    for (NSString *key in @[@"packageSchemes",@"sources",@"includeDirectories",@"defines",@"warningFlags",@"frameworks",@"libraries",@"forcedIncludes"]) {
        id value=c[key]; if (!value) continue;
        if (![value isKindOfClass:NSArray.class]) return [key stringByAppendingString:@"ينبغي تجميعها"];
        for (id item in value) if (![item isKindOfClass:NSString.class]) return [key stringByAppendingString:@"فقط يحتوي على الخيوط"];
    }
    for (NSString *key in @[@"name",@"productName",@"prefixHeader",@"optimization",@"logosGenerator",@"sdkVersion",@"deploymentTarget",@"cxxStandard",@"cStandard",@"outputPattern-deb",@"outputPattern-dylib"]) if(c[key] && ![c[key] isKindOfClass:NSString.class]) return [key stringByAppendingString:@"للسلاسل"];
    if(c[@"packageSchemes"]&&![c[@"packageSchemes"] count])return @"الكميات";
    for(NSString *scheme in c[@"packageSchemes"])if(![@[@"rootless",@"rootful",@"roothide"] containsObject:scheme])return @"نوع الطرد غير المستقر";
    if(c[@"name"] && !NameOK(c[@"name"])) return @"اسم المشروع لا ينبغي أن يحتوي على كلمات المسار";
    for (NSString *key in @[@"package",@"exportDylib",@"collectErrors",@"objcArc"]) if(c[key] && ![c[key] isKindOfClass:NSNumber.class]) return [key stringByAppendingString:@"يجب أن يقرأ (بوليان)"];
    if(checkSources)for (NSString *f in c[@"sources"]) {
        NSString *path=Child(root,f); BOOL dir=NO;
        if (!path || ![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir] || dir) return [@"الشفرة المصدرية Path غير موجود or Beyond Project:" stringByAppendingString:f];
        if (![@[@"x",@"m",@"mm",@"xm",@"c",@"cpp"] containsObject:f.pathExtension.lowercaseString]) return [@"طراز الشفرة المصدرية:" stringByAppendingString:f];
    }
    return nil;
}
static NSString *ValidateProject(NSString *root){return ValidateProjectOptions(root,YES);}
static BOOL JSONWrite(NSDictionary *d, NSString *path, NSError **error) { NSData *data=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:error]; return data && [data writeToFile:path options:NSDataWritingAtomic error:error]; }
static BOOL NameOK(NSString *n) { return n.length && n.length<100 && ![n containsString:@"/"] && ![n containsString:@"\\"] && ![n isEqual:@"."] && ![n isEqual:@".."] && [n rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location==NSNotFound; }
static NSString *Child(NSString *root, NSString *relative) { if (relative.isAbsolutePath) return nil; NSString *base=root.stringByResolvingSymlinksInPath; NSString *p=[root stringByAppendingPathComponent:relative].stringByResolvingSymlinksInPath; return [p hasPrefix:[base stringByAppendingString:@"/"]]?p:nil; }
static NSString *ControlName(NSString *root){NSString *text=[NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@"control"] encoding:NSUTF8StringEncoding error:nil];for(NSString *line in [text componentsSeparatedByString:@"\n"]){if([line hasPrefix:@"Name:"]){NSString *name=[[line substringFromIndex:5] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(name.length)return name;}}return nil;}
static NSString *ProjectName(NSString *p) { NSString *control=ControlName(p);if(control)return control;id n=Config(p)[@"name"]; return [n isKindOfClass:NSString.class]?n:[p.lastPathComponent hasPrefix:@"Imported-"]?@"导入工程":p.lastPathComponent; }
static void Message(UIViewController *vc, NSString *title, NSString *text) { UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert]; [a addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]]; [vc presentViewController:a animated:YES completion:nil]; }
@interface TMCBlankKeyboardDismiss : NSObject <UIGestureRecognizerDelegate>
@end
@implementation TMCBlankKeyboardDismiss
+ (instancetype)shared{static TMCBlankKeyboardDismiss *value;static dispatch_once_t once;dispatch_once(&once,^{value=[TMCBlankKeyboardDismiss new];});return value;}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch{UIResponder *responder=gesture.view;while(responder){if([responder isKindOfClass:NSClassFromString(@"StudioEditor")])return NO;responder=responder.nextResponder;}for(UIView *v=touch.view;v;v=v.superview){if([v isKindOfClass:UITextView.class]){UITextView *text=(id)v;if(!text.isFirstResponder)return NO;CGRect used=[text.layoutManager usedRectForTextContainer:text.textContainer];CGPoint point=[touch locationInView:text];return point.y>CGRectGetMaxY(used)+text.textContainerInset.top+18;}if([v isKindOfClass:UIControl.class])return NO;}return YES;}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b{return YES;}
- (void)tap:(UITapGestureRecognizer *)gesture{[gesture.view endEditing:YES];}
@end
static void ApplyTheme(UIViewController *vc) { if(![NSStringFromClass(vc.class) isEqual:@"StudioEditor"]){BOOL installed=NO;for(UIGestureRecognizer *gesture in vc.view.gestureRecognizers)if([gesture.name isEqual:@"TMCBlankKeyboardDismiss"])installed=YES;if(!installed){TMCBlankKeyboardDismiss *handler=[TMCBlankKeyboardDismiss shared];UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:handler action:@selector(tap:)];tap.name=@"TMCBlankKeyboardDismiss";tap.delegate=handler;tap.cancelsTouchesInView=NO;[vc.view addGestureRecognizer:tap];}}NSInteger t=[NSUserDefaults.standardUserDefaults integerForKey:@"StudioTheme"]; UIUserInterfaceStyle style=t==1?UIUserInterfaceStyleDark:t==2?UIUserInterfaceStyleLight:UIUserInterfaceStyleUnspecified;vc.view.window.overrideUserInterfaceStyle=style;if(vc.overrideUserInterfaceStyle!=style)vc.overrideUserInterfaceStyle=style;if(vc.navigationController.overrideUserInterfaceStyle!=style)vc.navigationController.overrideUserInterfaceStyle=style; }
static UILabel *Label(NSString *t, CGFloat size, BOOL bold) { UILabel *l=[UILabel new]; l.text=t; l.font=[UIFont systemFontOfSize:size weight:bold?UIFontWeightSemibold:UIFontWeightRegular]; l.numberOfLines=0; return l; }
static UIButton *Button(NSString *t, NSString *symbol, id target, SEL action, BOOL primary) { UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; UIButtonConfiguration *c=TMCButtonConfiguration(primary); c.title=t; c.image=[UIImage systemImageNamed:symbol]; c.imagePadding=10; c.cornerStyle=UIButtonConfigurationCornerStyleLarge; c.contentInsets=NSDirectionalEdgeInsetsMake(17,18,17,18); c.baseBackgroundColor=primary?Gold():UIColor.secondarySystemBackgroundColor; c.baseForegroundColor=primary?[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t){return t.userInterfaceStyle==UIUserInterfaceStyleDark?UIColor.blackColor:UIColor.whiteColor;}]:UIColor.labelColor; b.configuration=c; [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside]; return b; }
static UIStackView *Stack(UIView *parent) { UIStackView *s=[UIStackView new]; s.axis=UILayoutConstraintAxisVertical;s.spacing=16;s.translatesAutoresizingMaskIntoConstraints=NO;[parent addSubview:s]; return s; }
static UIVisualEffectView *Glass(void) {UIVisualEffect *effect=TMCGlassEffect(NO);UIVisualEffectView *v=[[UIVisualEffectView alloc] initWithEffect:effect];v.layer.cornerRadius=22;v.clipsToBounds=YES;if(!effect)v.backgroundColor=UIColor.secondarySystemBackgroundColor;return v;}
static void RecordRecent(NSString *p) { NSMutableArray *a=[[NSUserDefaults.standardUserDefaults arrayForKey:@"StudioRecent"] mutableCopy]?:[NSMutableArray new];[a removeObject:p.lastPathComponent];[a insertObject:p.lastPathComponent atIndex:0];if(a.count>20)[a removeObjectsInRange:NSMakeRange(20,a.count-20)];[NSUserDefaults.standardUserDefaults setObject:a forKey:@"StudioRecent"]; }

static void MarkSaved(NSString *root) { [[TMCGitAutomation shared] saved:root]; JSONWrite(@{@"lastSaved":@(NSDate.date.timeIntervalSince1970)},[root stringByAppendingPathComponent:@".studio-state.json"],nil); }
static NSDate *LastSaved(NSString *root,NSUInteger *count) {
 NSData *data=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@".studio-state.json"]];NSDictionary *state=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;id stamp=[state isKindOfClass:NSDictionary.class]?state[@"lastSaved"]:nil;
 NSDate *latest=[stamp isKindOfClass:NSNumber.class]?[NSDate dateWithTimeIntervalSince1970:[stamp doubleValue]]:nil;NSDirectoryEnumerator *e=[NSFileManager.defaultManager enumeratorAtPath:root];for(NSString *name in e){if([name.lastPathComponent hasPrefix:@"."]){[e skipDescendants];continue;}NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:[root stringByAppendingPathComponent:name] error:nil];if([a[NSFileType] isEqual:NSFileTypeSymbolicLink]){[e skipDescendants];continue;}if([a[NSFileType] isEqual:NSFileTypeDirectory])continue;if(count)(*count)++;NSDate *date=a[NSFileModificationDate];if(date&&(!latest||[date compare:latest]==NSOrderedDescending))latest=date;}return latest;
}
// Clang columns count UTF-8 bytes; UITextView positions count UTF-16 units.
static NSUInteger DiagnosticOffset(NSString *text,NSUInteger line,NSUInteger column) {
 NSUInteger row=1,at=0;while(at<text.length&&row<line)if([text characterAtIndex:at++]=='\n')row++;
 NSUInteger remaining=column>0?column-1:0;while(at<text.length&&remaining&&[text characterAtIndex:at]!='\n'){unichar c=[text characterAtIndex:at];NSUInteger width=1,bytes=c<0x80?1:c<0x800?2:3;if(CFStringIsSurrogateHighCharacter(c)&&at+1<text.length&&CFStringIsSurrogateLowCharacter([text characterAtIndex:at+1])){width=2;bytes=4;}if(remaining<bytes)break;remaining-=bytes;at+=width;}return at;
}
static NSString *SavedTimeLabel(NSDate *date,NSDate *now) {
 if(!date)return @"لا يوجد سجل";NSTimeInterval age=[now timeIntervalSinceDate:date];
 if(age<0){NSDateFormatter *f=[NSDateFormatter new];f.dateFormat=@"MM-dd HH:mm";return [f stringFromDate:date];}
 if(age<60)return @"الآن";
 if(age<3600)return [NSString stringWithFormat:@"%ldمنذ دقيقة",(long)floor(age/60)];
 if(age<86400)return [NSString stringWithFormat:@"%ldقبل",(long)floor(age/3600)];
 NSDateFormatter *f=[NSDateFormatter new];f.dateFormat=[NSCalendar.currentCalendar isDate:date equalToDate:now toUnitGranularity:NSCalendarUnitYear]?@"MM-dd HH:mm":@"مرحى";return [f stringFromDate:date];
}
static void SyntaxTokens(NSString *text,NSString *language,BOOL (^current)(void),void (^completion)(NSArray *)) {
 static dispatch_queue_t queue;static dispatch_once_t once;dispatch_once(&once,^{queue=dispatch_queue_create("studio.syntax",DISPATCH_QUEUE_SERIAL);});
 dispatch_async(queue,^{@autoreleasepool{if(!current())return;static NSCache *cache; if(!cache){cache=[NSCache new];cache.totalCostLimit=8*1024*1024;}NSArray *key=@[language,text];NSArray *cached=[cache objectForKey:key];if(cached){dispatch_async(dispatch_get_main_queue(),^{completion(cached);});return;}static JSContext *context;if(!context){context=[JSContext new];NSString *dir=[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Editor"];[context evaluateScript:[NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"highlight-11.11.1.min.js"] encoding:NSUTF8StringEncoding error:nil]?:@""];[context evaluateScript:[NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"tokenize.js"] encoding:NSUTF8StringEncoding error:nil]?:@""];}
 context.exception=nil;JSValue *result=[context[@"studioTokens"] callWithArguments:@[text,language]];NSArray *tokens=context.exception?nil:result.toArray;if(tokens)[cache setObject:tokens forKey:key cost:text.length*2+tokens.count*64];dispatch_async(dispatch_get_main_queue(),^{completion(tokens?:@[]);});}});
}

static void RenderBuildLog(UITextView *view, NSString *value, BOOL tail) {
 if(!view||[view.text isEqualToString:value])return;
 NSMutableAttributedString *text=[[NSMutableAttributedString alloc] initWithString:value?:@"" attributes:@{NSFontAttributeName:[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.labelColor}];
 [value enumerateSubstringsInRange:NSMakeRange(0,value.length) options:NSStringEnumerationByLines usingBlock:^(NSString *line,NSRange range,NSRange enclosing,BOOL *stop){UIColor *color=nil;if([line containsString:@"BUILD SUCCEEDED"]||[line containsString:@"构建成功"]||[line containsString:@"生成文件："])color=UIColor.systemGreenColor;else if([line containsString:@"BUILD FAILED"]||[line containsString:@"构建失败"]||[line containsString:@"error:"])color=UIColor.systemRedColor;else if([line containsString:@"warning:"])color=UIColor.systemOrangeColor;else if([line hasPrefix:@"["])color=UIColor.secondaryLabelColor;if(color)[text addAttribute:NSForegroundColorAttributeName value:color range:range];if([line containsString:@"构建成功"]||[line containsString:@"构建失败"]||[line containsString:@"生成文件："]||[line containsString:@"签名状态："])[text addAttribute:NSFontAttributeName value:[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightSemibold] range:range];}];
 BOOL nearBottom=view.contentSize.height-view.contentOffset.y-view.bounds.size.height<80;TMCEnableTextLinks(view);CGPoint offset=view.contentOffset;view.attributedText=text;if(tail&&nearBottom&&text.length)[view scrollRangeToVisible:NSMakeRange(text.length-1,1)];else [view setContentOffset:offset animated:NO];
}

// Animate only the log panel. The source editor keeps its bounds, scale and
// TextKit geometry throughout presentation and dismissal.
@interface TMCLogPresentation : UIPresentationController
@property UIView *shade;
@property BOOL expanded;
@property CGFloat panStartY;
@end
@implementation TMCLogPresentation
- (CGRect)frameOfPresentedViewInContainerView{CGRect bounds=self.containerView.bounds;CGFloat top=self.expanded?self.containerView.safeAreaInsets.top+12:bounds.size.height*.42;CGFloat width=MIN(bounds.size.width,760);return CGRectMake((bounds.size.width-width)/2,top,width,bounds.size.height-top);}
- (void)presentationTransitionWillBegin{self.shade=[[UIView alloc] initWithFrame:self.containerView.bounds];self.shade.backgroundColor=[UIColor colorWithWhite:0 alpha:.22];self.shade.alpha=0;self.shade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[self.shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];[self.containerView insertSubview:self.shade atIndex:0];[self.presentedViewController.transitionCoordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context){self.shade.alpha=1;} completion:nil];
 self.presentedView.layer.cornerRadius=22;self.presentedView.layer.maskedCorners=kCALayerMinXMinYCorner|kCALayerMaxXMinYCorner;self.presentedView.clipsToBounds=YES;
 UINavigationController *nav=(UINavigationController *)self.presentedViewController;[nav.navigationBar addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
}
- (void)containerViewWillLayoutSubviews{self.presentedView.frame=self.frameOfPresentedViewInContainerView;self.shade.frame=self.containerView.bounds;}
- (void)dismissalTransitionWillBegin{[self.presentedViewController.transitionCoordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context){self.shade.alpha=0;} completion:nil];}
- (void)dismissalTransitionDidEnd:(BOOL)completed{if(completed)[self.shade removeFromSuperview];}
- (void)close{[self.presentedViewController dismissViewControllerAnimated:YES completion:nil];}
- (void)pan:(UIPanGestureRecognizer *)gesture{CGFloat delta=[gesture translationInView:self.containerView].y;if(gesture.state==UIGestureRecognizerStateBegan)self.panStartY=self.presentedView.frame.origin.y;if(gesture.state==UIGestureRecognizerStateChanged){CGRect f=self.presentedView.frame;f.origin.y=MAX(self.containerView.safeAreaInsets.top+12,self.panStartY+delta);f.size.height=self.containerView.bounds.size.height-f.origin.y;self.presentedView.frame=f;}if(gesture.state==UIGestureRecognizerStateEnded||gesture.state==UIGestureRecognizerStateCancelled){if(delta>120){[self close];return;}if(delta < -50)self.expanded=YES;else if(delta>50)self.expanded=NO;[UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.22 animations:^{self.presentedView.frame=self.frameOfPresentedViewInContainerView;}];}}
@end
@interface TMCLogAnimator : NSObject <UIViewControllerAnimatedTransitioning>
@property BOOL presenting;
@end
@implementation TMCLogAnimator
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context{return UIAccessibilityIsReduceMotionEnabled()?0:.25;}
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context{UIViewController *controller=[context viewControllerForKey:self.presenting?UITransitionContextToViewControllerKey:UITransitionContextFromViewControllerKey];UIView *view=controller.view;CGRect frame=[context finalFrameForViewController:controller];if(self.presenting){view.frame=frame;[context.containerView addSubview:view];view.transform=CGAffineTransformMakeTranslation(0,context.containerView.bounds.size.height-frame.origin.y);} [UIView animateWithDuration:[self transitionDuration:context] delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{view.transform=self.presenting?CGAffineTransformIdentity:CGAffineTransformMakeTranslation(0,context.containerView.bounds.size.height-view.frame.origin.y);} completion:^(BOOL finished){[context completeTransition:!context.transitionWasCancelled];}];}
@end
@interface TMCLogTransition : NSObject <UIViewControllerTransitioningDelegate>
@end
@implementation TMCLogTransition
- (UIPresentationController *)presentationControllerForPresentedViewController:(UIViewController *)presented presentingViewController:(UIViewController *)presenting sourceViewController:(UIViewController *)source{return [[TMCLogPresentation alloc] initWithPresentedViewController:presented presentingViewController:presenting];}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)presented presentingController:(UIViewController *)presenting sourceController:(UIViewController *)source{TMCLogAnimator *a=[TMCLogAnimator new];a.presenting=YES;return a;}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)dismissed{TMCLogAnimator *a=[TMCLogAnimator new];return a;}
@end

@interface StudioText : UIViewController <UITextViewDelegate>
@property UITextView *text;
@property NSString *content;
@property BOOL logMode;
@property UISegmentedControl *filter;
@property UIButton *bottom;
- (void)updateLog:(NSString *)value;
@end
@implementation StudioText
- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);self.view.backgroundColor=UIColor.systemBackgroundColor;
 self.text=[UITextView new];self.text.editable=NO;self.text.selectable=YES;self.text.delegate=self;TMCEnableTextLinks(self.text);self.text.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];self.text.text=self.content;self.text.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:self.text];
 UILongPressGestureRecognizer *copy=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)];[self.text addGestureRecognizer:copy];
 NSLayoutYAxisAnchor *top=self.view.safeAreaLayoutGuide.topAnchor;
 if(self.logMode){self.filter=[[UISegmentedControl alloc] initWithItems:@[@"الكل",@"خطأ",@"تحذير"]];self.filter.selectedSegmentIndex=0;self.filter.translatesAutoresizingMaskIntoConstraints=NO;[self.filter addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];[self.view addSubview:self.filter];[NSLayoutConstraint activateConstraints:@[[self.filter.topAnchor constraintEqualToAnchor:top constant:8],[self.filter.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],[self.filter.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],[self.filter.heightAnchor constraintGreaterThanOrEqualToConstant:36]]];top=self.filter.bottomAnchor;
 self.bottom=Button(@"العودة إلى أسفل.",@"arrow.down",self,@selector(toBottom),NO);self.bottom.hidden=YES;self.bottom.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:self.bottom];[NSLayoutConstraint activateConstraints:@[[self.bottom.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],[self.bottom.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12],[self.bottom.heightAnchor constraintGreaterThanOrEqualToConstant:44]]];}
 [NSLayoutConstraint activateConstraints:@[[self.text.topAnchor constraintEqualToAnchor:top constant:6],[self.text.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[self.text.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[self.text.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]]];[self.view bringSubviewToFront:self.bottom?:self.text];
 self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"تم" style:UIBarButtonItemStyleDone target:self action:@selector(done)];
}
- (void)updateLog:(NSString *)value{self.content=value?:@"";NSString *display=self.content;NSInteger mode=self.filter.selectedSegmentIndex;if(mode>0){NSMutableArray *lines=[NSMutableArray new];NSInteger context=0;for(NSString *line in [display componentsSeparatedByString:@"\n"]){BOOL match=mode==1?([line containsString:@"error:"]||[line containsString:@"构建失败"]||[line containsString:@"BUILD FAILED"]||[line containsString:@"package error"]):[line containsString:@"warning:"];if(match)context=3;if(context>0){[lines addObject:line];context--;}}display=lines.count?[lines componentsJoinedByString:@"\n"]:@"ولا يوجد حاليا تشخيص مطابق.";}RenderBuildLog(self.text,display,YES);[self scrollViewDidScroll:self.text];}
- (void)filterChanged{self.text.text=@"";[self updateLog:self.content];}
- (void)toBottom{if(self.text.text.length)[self.text scrollRangeToVisible:NSMakeRange(self.text.text.length-1,1)];self.bottom.hidden=YES;}
- (void)scrollViewDidScroll:(UIScrollView *)scroll{self.bottom.hidden=scroll.contentSize.height-scroll.contentOffset.y-scroll.bounds.size.height<80;}
- (void)copyLog:(UILongPressGestureRecognizer *)gesture{if(gesture.state!=UIGestureRecognizerStateBegan)return;UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"السجل" message:nil preferredStyle:UIAlertControllerStyleActionSheet];[sheet addAction:[UIAlertAction actionWithTitle:@"نسخ جميع" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){UIPasteboard.generalPasteboard.string=self.text.text?:@"";}]];[sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=self.text;sheet.popoverPresentationController.sourceRect=CGRectMake(self.text.bounds.size.width/2,self.text.bounds.size.height/2,1,1);[self presentViewController:sheet animated:YES completion:nil];}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@interface StudioValueEditor : UIViewController
@property NSString *value;
@property NSString *helpText;
@property UITextView *input;
@property(copy) void (^completion)(NSString *);
@end
@implementation StudioValueEditor
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.view.backgroundColor=UIColor.systemBackgroundColor;self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"إلغاء" style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"تم" style:UIBarButtonItemStyleDone target:self action:@selector(done)];UILabel *help=Label(self.helpText?:@"(إديت) في وقت لاحق، مكتملة، مثقلة آلياً بالمصادقة.",12,NO);help.numberOfLines=0;help.textColor=UIColor.secondaryLabelColor;self.input=[UITextView new];self.input.text=self.value;self.input.font=[UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];self.input.autocapitalizationType=UITextAutocapitalizationTypeNone;self.input.autocorrectionType=UITextAutocorrectionTypeNo;self.input.smartQuotesType=UITextSmartQuotesTypeNo;self.input.accessibilityLabel=self.title;self.input.backgroundColor=UIColor.secondarySystemBackgroundColor;self.input.layer.cornerRadius=12;self.input.layer.borderWidth=1;self.input.layer.borderColor=UIColor.separatorColor.CGColor;self.input.textContainerInset=UIEdgeInsetsMake(14,12,14,12);for(UIView *v in @[help,self.input]){v.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:v];}[NSLayoutConstraint activateConstraints:@[[help.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],[help.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],[help.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],[self.input.topAnchor constraintEqualToAnchor:help.bottomAnchor constant:12],[self.input.leadingAnchor constraintEqualToAnchor:help.leadingAnchor],[self.input.trailingAnchor constraintEqualToAnchor:help.trailingAnchor],[self.input.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12]]];}
- (void)cancel{[self dismissViewControllerAnimated:YES completion:nil];}
- (void)done{NSString *value=self.input.text?:@"";void (^completion)(NSString *)=self.completion;[self dismissViewControllerAnimated:YES completion:^{if(completion)completion(value);}];}
@end


// Shared global defaults / per-project overrides. Legacy explicit project values remain overrides.
@interface StudioBuildPreferences : UITableViewController
@property NSString *root;
@property BOOL exportDylib;
@property BOOL exportDeb;
@property BOOL inheritOutput;
@property BOOL inheritSchemes;
@property NSArray<UISwitch *> *schemeSwitches;
@property NSArray<UITextField *> *patterns;
@property NSArray<UILabel *> *previews;
@property NSDictionary *original;
@property NSDate *previewDate;
@property NSMutableDictionary<NSIndexPath *, UITableViewCell *> *settingCells;
@property NSDictionary *acceptedState;
@end
@implementation StudioBuildPreferences
- (void)viewDidLoad{[super viewDidLoad];self.settingCells=[NSMutableDictionary new];ApplyTheme(self);self.title=self.root?@"بناء المشاريع":@"البناء الافتراضي";self.previewDate=NSDate.date;self.original=self.root?Config(self.root):@{};NSDictionary *effective=TMCEffectiveBuildOptions(self.original,NSUserDefaults.standardUserDefaults);self.exportDeb=[effective[@"package"] boolValue];self.exportDylib=[effective[@"exportDylib"] boolValue];self.inheritOutput=self.root&&!self.original[@"package"]&&!self.original[@"exportDylib"];self.inheritSchemes=self.root&&!self.original[@"packageSchemes"]&&!self.original[@"packageScheme"];
 NSMutableArray *toggles=[NSMutableArray new];for(NSString *scheme in @[@"rootless",@"rootful",@"roothide"]){UISwitch *toggle=[UISwitch new];toggle.accessibilityLabel=[@"نوع الطرد" stringByAppendingString:scheme];toggle.on=self.exportDeb&&[effective[@"packageSchemes"] containsObject:scheme];toggle.enabled=self.exportDeb;[toggle addTarget:self action:@selector(schemeChanged) forControlEvents:UIControlEventValueChanged];[toggles addObject:toggle];}self.schemeSwitches=toggles;
 NSMutableArray *fields=[NSMutableArray new],*previews=[NSMutableArray new];for(NSString *ext in @[@"deb",@"dylib"]){UITextField *field=[UITextField new];NSString *key=[@"outputPattern-" stringByAppendingString:ext];field.accessibilityLabel=[ext stringByAppendingString:@"لقب الإنتاج أو نموذج لإسم الملف"];field.text=self.root?self.original[key]:effective[key];if([ext isEqual:@"deb"]&&[field.text isEqual:@"{name}_{version}_{architecture}"])field.text=TMCDefaultOutputPattern(ext);field.placeholder=self.root?[@"المتابعة العالمية:" stringByAppendingString:TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults)[key]]:TMCDefaultOutputPattern(ext);field.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;field.clearButtonMode=UITextFieldViewModeWhileEditing;[field addTarget:self action:@selector(updatePreviews) forControlEvents:UIControlEventEditingChanged];[fields addObject:field];UILabel *preview=Label(@"",11,NO);preview.numberOfLines=0;[previews addObject:preview];}self.patterns=fields;self.previews=previews;[self updatePreviews];self.acceptedState=[self preferenceState];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table{return 4;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return section==0?3:section==1?(self.root?3:2):section==2?(self.root?4:3):section==3?2:2;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section{return @[@"SDK Compatibility",@"منتجات البناء",@"DEB Type Multiple Select",@"اسم مستعار المنتجات العرفية/الملف النموذجي"][section];}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{if(section==0)return @"SDK يحدد الوصلة البينية المتاحة؛ تحدد صيغة الحد الأدنى للنظام الاحتياجات التشغيلية للمنتج. وفّر تلقائيا بعد الاختيار. New API, please judge by @available. الحد الأدنى من الدعم؛ C+++ for SDK 26 using Clang 14 compatible standard library head files.";return section==1?@"dylib is a separately exported dynamic Library؛ deb هو مجموعة تركيب مع مكتبة دينامية. اختيار واحد على الأقل.":section==2?@"نوع من الطرود الصالحة بعد فتح deb، بدءاً بعدم التخلف عن الدفع. يمكنك بناء حزم متعددة في نفس الوقت.":section==3?(self.root?@"إتركوا الفضاء ليتبعوا العالم. Preview the time to use the project metadata and this opening settings. الدعم {name}، {product}، {version}، {platform}（iphoneos）، {packageArch}（arm / arm64 / arm64e）، {scheme}（rootless / rootful / roothide）، {arch}（CPU）، {date}، {time}، {package}، {author}. {architecture}حفظ النماذج القديمة المتوافقة. التمديد؛ أضف رقماً إلى اسم دي بي؛ جمهورية كوريا الشعبية الديمقراطية.":@"Preview with Example Item \"My Plugin / MyTweak / 1.2.3\". الدعم {name}، {product}، {version}، {platform}（iphoneos）، {packageArch}（arm / arm64 / arm64e）، {scheme}（rootless / rootful / roothide）، {arch}（CPU）، {date}، {time}، {package}، {author}. {architecture}حفظ النماذج القديمة المتوافقة. التمديد؛ أضف رقماً إلى اسم دي بي؛ جمهورية كوريا الشعبية الديمقراطية."):nil;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index{UITableViewCell *cached=self.settingCells[index];if(cached)return cached;UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];self.settingCells[index]=cell;cell.textLabel.font=[UIFont systemFontOfSize:13];cell.detailTextLabel.numberOfLines=0;
 if(index.section==0){NSString *key=index.row==0?@"sdkVersion":index.row==1?@"deploymentTarget":@"cxxStandard";NSDictionary *config=self.root?Config(self.root):@{};NSError *error=nil;NSDictionary *effective=TMCSDKBuildSettings(config,NSUserDefaults.standardUserDefaults,&error);NSString *value=index.row==2?TMCEffectiveBuildOptions(config,NSUserDefaults.standardUserDefaults)[key]:effective[key];BOOL inherit=self.root&&!config[key];cell.textLabel.text=[NSString stringWithFormat:@"%@：%@%@",@[@"Compile SDK",@"الحد الأدنى للنظام",@"جيم ++ المعيار"][index.row],inherit?@"اتبع العالم":@"",value?:@"الخرق"];if(index.row==0&&value&&![self sdkReady:value])cell.textLabel.text=[cell.textLabel.text stringByAppendingString:@"(غير مركب)"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;}
 if(index.section==1){if(self.root&&index.row==0){cell.textLabel.text=@"الناتج";cell.accessoryType=self.inheritOutput?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;}else{NSUInteger row=index.row-(self.root?1:0);cell.textLabel.text=row?@"عبوة ديبيان (deb)":@"المكتبة الديناميكية (dylib)";UISwitch *toggle=[UISwitch new];toggle.on=row?self.exportDeb:self.exportDylib;toggle.tag=row;toggle.accessibilityLabel=cell.textLabel.text;[toggle addTarget:self action:@selector(outputChanged:) forControlEvents:UIControlEventValueChanged];[self installSwitch:toggle inCell:cell];cell.selectionStyle=UITableViewCellSelectionStyleNone;}}
 if(index.section==2){if(self.root&&index.row==0){cell.textLabel.text=@"نوع التعبئة:";cell.accessoryType=self.inheritSchemes?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;cell.userInteractionEnabled=self.exportDeb;cell.textLabel.enabled=self.exportDeb;}else{NSUInteger row=index.row-(self.root?1:0);cell.textLabel.text=@[@"لا جذور iphoneos-arm64",@"الروت...",@"(إمبريست) طراز iphoneos-arm64e"][row];cell.textLabel.enabled=self.exportDeb;[self installSwitch:self.schemeSwitches[row] inCell:cell];}}
 if(index.section==3){
 UILabel *label=Label(index.row?@"المكتبة الديناميكية (dylib)":@"عبوة ديبيان (deb)",13,YES);
 UIControl *box=[UIControl new];box.tag=index.row;[box addTarget:self action:@selector(editPattern:) forControlEvents:UIControlEventTouchUpInside];box.isAccessibilityElement=YES;box.accessibilityLabel=label.text;box.accessibilityValue=self.patterns[index.row].text;box.accessibilityHint=@"أشعل محرر النافذة";box.accessibilityTraits=UIAccessibilityTraitButton;box.backgroundColor=UIColor.tertiarySystemFillColor;box.layer.cornerRadius=11;box.layer.borderWidth=1;box.layer.borderColor=UIColor.separatorColor.CGColor;
 UILabel *summary=Label(self.patterns[index.row].text.length?self.patterns[index.row].text:self.patterns[index.row].placeholder,14,NO);summary.font=[UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];summary.numberOfLines=2;summary.lineBreakMode=NSLineBreakByTruncatingTail;summary.textColor=self.patterns[index.row].text.length?UIColor.labelColor:UIColor.secondaryLabelColor;summary.translatesAutoresizingMaskIntoConstraints=NO;[box addSubview:summary];
 UIImageView *pencil=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"pencil"]];pencil.tintColor=Gold();pencil.contentMode=UIViewContentModeScaleAspectFit;pencil.translatesAutoresizingMaskIntoConstraints=NO;[box addSubview:pencil];
 [NSLayoutConstraint activateConstraints:@[[box.heightAnchor constraintGreaterThanOrEqualToConstant:50],[summary.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],[summary.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],[summary.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-12],[summary.trailingAnchor constraintEqualToAnchor:pencil.leadingAnchor constant:-10],[pencil.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12],[pencil.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],[pencil.widthAnchor constraintEqualToConstant:18],[pencil.heightAnchor constraintEqualToConstant:18]]];
 UILabel *hint=Label(@"صندوق مدخلات كليك لنموذجات تسجيل الملفات",11,NO);hint.textColor=UIColor.secondaryLabelColor;
 UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[label,box,self.previews[index.row],hint]];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=9;stack.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:stack];
 [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],[stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14],[stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14]]];
 cell.selectionStyle=UITableViewCellSelectionStyleNone;cell.isAccessibilityElement=NO;
 }

 return cell;}
// Keep controls in stable content views: reparenting accessory switches during a
// section reload can make UIKit repeatedly invalidate its accessory layout.
- (void)installSwitch:(UISwitch *)toggle inCell:(UITableViewCell *)cell{
 toggle.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:toggle];
 [NSLayoutConstraint activateConstraints:@[[toggle.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],[toggle.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],[toggle.topAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.topAnchor constant:6],[toggle.bottomAnchor constraintLessThanOrEqualToAnchor:cell.contentView.bottomAnchor constant:-6]]];
}
- (void)refreshChoices{
 for(UISwitch *toggle in self.schemeSwitches)toggle.enabled=self.exportDeb;
 for(NSIndexPath *path in self.settingCells){UITableViewCell *cell=self.settingCells[path];if(path.section<1||path.section>2)continue;
  if(self.root&&path.row==0){cell.accessoryType=(path.section==1?self.inheritOutput:self.inheritSchemes)?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;if(path.section==2)cell.userInteractionEnabled=self.exportDeb;}
  else if(path.section==1){for(UIView *view in cell.contentView.subviews)if([view isKindOfClass:UISwitch.class])((UISwitch *)view).on=((UISwitch *)view).tag?self.exportDeb:self.exportDylib;}
  if(path.section==2)cell.textLabel.enabled=self.exportDeb;
 }
 [self updatePreviews];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index{[table deselectRowAtIndexPath:index animated:YES];if(index.section==0){if(index.row==2)[self editCxxStandard];else [self editSDKSetting:index.row];return;}if(index.section==3)return;if(index.section==1){if(self.root&&index.row==0){NSDictionary *global=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults);self.exportDeb=[global[@"package"] boolValue];self.exportDylib=[global[@"exportDylib"] boolValue];self.inheritOutput=YES;NSArray *schemes=global[@"packageSchemes"];for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&[schemes containsObject:@[@"rootless",@"rootful",@"roothide"][i]];}else{NSUInteger row=index.row-(self.root?1:0);self.inheritOutput=NO;if(row){self.exportDeb=!self.exportDeb;self.inheritSchemes=NO;for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&i==0;}else self.exportDylib=!self.exportDylib;}[self refreshChoices];}
 if(self.root&&index.section==2&&index.row==0&&self.exportDeb){self.inheritSchemes=YES;NSArray *defaults=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults)[@"packageSchemes"];for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=[defaults containsObject:@[@"rootless",@"rootful",@"roothide"][i]];[self refreshChoices];}[self saveOrRestore];}
- (BOOL)saveSDKValue:(NSString *)value key:(NSString *)key {
 if([key isEqual:@"sdkVersion"]&&value&&![self sdkReady:value]){[self showMissingSDK:value];return NO;}
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"يرجى تغيير أماكن البناء في وقت لاحق.");return NO;}
 NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;NSMutableDictionary *config=[(self.root?Config(self.root):@{}) mutableCopy];if(value)config[key]=value;else[config removeObjectForKey:key];
 // Validate prospective global defaults without mutating preferences on failure.
 NSMutableDictionary *candidate=[config mutableCopy];if(!self.root){for(NSString *other in @[@"sdkVersion",@"deploymentTarget"]){if([other isEqual:key])continue;NSString *defaultKey=[other isEqual:@"sdkVersion"]?@"StudioSDKVersion":@"StudioDeploymentTarget";candidate[other]=[defaults objectForKey:defaultKey]?:([other isEqual:@"sdkVersion"]?@"16.4":@"15.0");}}
 NSError *error=nil;if(!TMCSDKBuildSettings(candidate,defaults,&error)){Message(self,@"Build Configuration Error",error.localizedDescription);return NO;}
 if([key isEqual:@"cxxStandard"]&&value&&![@[@"c++98",@"gnu++98",@"c++11",@"gnu++11",@"c++14",@"gnu++14",@"c++17",@"gnu++17",@"c++20",@"gnu++20"] containsObject:value]){Message(self,@"جيم ++ Invalid",@"Standard in يرجى الاختيار list.");return NO;}
 if(self.root){if(!JSONWrite(config,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&error)){Message(self,@"أنقذوا فشل",error.localizedDescription);return NO;}MarkSaved(self.root);}else [defaults setObject:value forKey:[key isEqual:@"sdkVersion"]?@"StudioSDKVersion":[key isEqual:@"deploymentTarget"]?@"StudioDeploymentTarget":@"StudioCxxStandard"];
 self.original=self.root?Config(self.root):@{};for(NSUInteger row=0;row<2;row++)[self.settingCells removeObjectForKey:[NSIndexPath indexPathForRow:row inSection:0]];[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];return YES;
}
- (BOOL)sdkReady:(NSString *)version{return TMCSDKIsInstalled(NSBundle.mainBundle,NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject,version);}
- (void)showMissingSDK:(NSString *)version{UIAlertController *a=[UIAlertController alertControllerWithTitle:@"SDK" message:[NSString stringWithFormat:@"iOS %@ SDK is not currently installed and the build formation has not been changed. من فضلك تحميل و تركيب الأدوات قبل أن تختار.",version] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"Go to installation tool" style:UIAlertActionStyleDefault handler:^(id action){[self.navigationController pushViewController:TFAIISHToolsController(nil) animated:YES];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)editSDKSetting:(NSUInteger)row {
 NSString *key=row?@"deploymentTarget":@"sdkVersion";UIAlertController *sheet=[UIAlertController alertControllerWithTitle:row?@"الحد الأدنى للنظام Version":@"Compile SDK" message:row?@"تغيير صيغة التشغيل الدنيا لمنتج البلوغين فقط وليس نظام الهواتف النقالة.":@"16-4 الحفاظ على التوافق القائم؛ 26.0 Provide new API declarations such as liquid glass." preferredStyle:UIAlertControllerStyleActionSheet];
 if(self.root)[sheet addAction:[UIAlertAction actionWithTitle:@"المتابعة العالمية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:nil key:key];}]];
 NSArray *values=row?@[@"15.0",@"16.0",@"16.4",@"17.0",@"18.0",@"26.0"]:@[@"16.4",@"26.0"];
 NSString *selectedSDK=TMCSDKBuildSettings(self.root?Config(self.root):@{},NSUserDefaults.standardUserDefaults,nil)[@"sdkVersion"]?:@"16.4";
 for(NSString *value in values)if(!row||[value compare:selectedSDK options:NSNumericSearch]!=NSOrderedDescending)[sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"iOS %@%@",value,(!row&&![self sdkReady:value])?@"لم يتم تركيبها، اذهب إلى الحمولة":@""] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:value key:key];}]];
 if(row)[sheet addAction:[UIAlertAction actionWithTitle:@"...." style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){UIAlertController *input=[UIAlertController alertControllerWithTitle:@"الحد الأدنى للنظام Version" message:@"مثل 15.0، 16.4، 18.6 أو 26.0؛ No higher than SDK." preferredStyle:UIAlertControllerStyleAlert];[input addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"15.0";f.keyboardType=UIKeyboardTypeDecimalPad;}];[input addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[input addAction:[UIAlertAction actionWithTitle:@"تم" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self saveSDKValue:[input.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] key:key];}]];[self presentViewController:input animated:YES completion:nil];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=self.tableView;sheet.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];[self presentViewController:sheet animated:YES completion:nil];
}
- (void)editCxxStandard{NSString *key=@"cxxStandard";UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"جيم ++ المعيار" message:@"نظام غونايت يدعم نوع التمديدات وغيرها؛ تفضيل الواردات ذات الأولوية القصوى على الأصناف الظاهرة." preferredStyle:UIAlertControllerStyleActionSheet];if(self.root)[sheet addAction:[UIAlertAction actionWithTitle:@"Follow Global (gnu+17)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:nil key:key];}]];for(NSString *standard in @[@"c++14",@"gnu++14",@"c++17",@"gnu++17",@"c++20",@"gnu++20"])[sheet addAction:[UIAlertAction actionWithTitle:standard style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:standard key:key];}]];[sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=self.tableView;sheet.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:0]];[self presentViewController:sheet animated:YES completion:nil];}
- (void)editPattern:(UIControl *)sender{NSIndexPath *index=[NSIndexPath indexPathForRow:sender.tag inSection:3];StudioValueEditor *editor=[StudioValueEditor new];editor.title=index.row?@"اسم ملف المكتبة الديناميكية":@"DEB filename";editor.value=self.patterns[index.row].text;editor.helpText=self.root?@"إتركوا الفضاء ليتبعوا العالم. الدعم {name}، {version}، {platform}، {packageArch}، {scheme} etc. بارامترات النموذج؛ النقل الآلي بعد انتهاء المرحلة.":@"النموذج الفارغ للاسترداد. الدعم {name}، {version}، {platform}، {packageArch}، {scheme} etc.. عمليات الإنقاذ والتحديث الأولي بعد انتهاء المرحلة.";__weak typeof(self) weak=self;editor.completion=^(NSString *value){weak.patterns[index.row].text=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];[weak.settingCells removeObjectForKey:index];[weak updatePreviews];[weak saveOrRestore];[weak.tableView reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];};UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:editor];nav.modalPresentationStyle=UIModalPresentationPageSheet;nav.sheetPresentationController.detents=@[UISheetPresentationControllerDetent.mediumDetent,UISheetPresentationControllerDetent.largeDetent];nav.sheetPresentationController.prefersGrabberVisible=YES;[self presentViewController:nav animated:YES completion:nil];}
- (void)outputChanged:(UISwitch *)toggle{NSDictionary *previous=[self preferenceState];self.inheritOutput=NO;if(toggle.tag){self.exportDeb=toggle.on;self.inheritSchemes=NO;for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&i==0;}else self.exportDylib=toggle.on;[self refreshChoices];if(![self persistSettings])[self restoreState:previous];else self.acceptedState=[self preferenceState];}
- (void)schemeChanged{self.inheritSchemes=NO;[self refreshChoices];[self saveOrRestore];}
- (void)updatePreviews{NSMutableDictionary *sample=[TMCOutputContext(self.root?:Docs(),self.root?(Config(self.root)[@"productName"]?:@"MyTweak"):@"MyTweak",self.previewDate) mutableCopy];if(!self.root){[sample addEntriesFromDictionary:@{@"name":@"بلدي Plugin",@"product":@"MyTweak",@"version":@"1.2.3",@"arch":@"arm64",@"package":@"com.example.mytweak",@"author":@"المطور"}];}NSMutableArray *schemes=[NSMutableArray new];for(NSUInteger i=0;i<3;i++)if(self.schemeSwitches[i].on)[schemes addObject:@[@"rootless",@"rootful",@"roothide"][i]];if(!schemes.count)[schemes addObject:@"rootless"];NSDictionary *global=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults);for(NSUInteger i=0;i<2;i++){NSString *ext=i?@"dylib":@"deb",*text=self.patterns[i].text;NSString *pattern=text.length?text:global[[@"outputPattern-" stringByAppendingString:ext]];NSMutableArray *names=[NSMutableArray new];NSError *error=nil;for(NSString *scheme in schemes){NSString *name=i?TMCOutputFilename(pattern,ext,TMCNamingContextForScheme(sample,schemes.firstObject),&error):TMCVariantOutputFilename(pattern,ext,sample,self.exportDeb?schemes:@[@"rootless"],self.exportDeb?scheme:@"rootless",&error);if(!name)break;[names addObject:name];if(i||!self.exportDeb)break;}BOOL enabled=i?self.exportDylib:self.exportDeb;self.previews[i].text=error&&enabled?error.localizedDescription:enabled?[@"معاينة: \n" stringByAppendingString:[names componentsJoinedByString:@"\n"]]:@"هذا المنتج لا يُفتح حالياً";self.previews[i].textColor=error&&enabled?UIColor.systemRedColor:enabled?Gold():UIColor.secondaryLabelColor;}for(NSIndexPath *path in self.settingCells)if(path.section==3){UITableViewCell *cell=self.settingCells[path];NSString *value=self.patterns[path.row].text.length?self.patterns[path.row].text:self.patterns[path.row].placeholder;for(UIView *view in cell.contentView.subviews)if([view isKindOfClass:UIStackView.class])for(UIView *entry in ((UIStackView *)view).arrangedSubviews)if([entry isKindOfClass:UIControl.class])entry.accessibilityValue=value;}
 if(self.tableView.window)[UIView performWithoutAnimation:^{[self.tableView beginUpdates];[self.tableView endUpdates];}];}
- (BOOL)persistSettings{if(self.root){NSString *invalid=ValidateProject(self.root);if(invalid){Message(self,@"يرجى تعديل تشكيلة المشروع أولا.",invalid);return NO;}}TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"الرجاء توفير أماكن البناء في وقت لاحق.");return NO;}if(!self.exportDylib&&!self.exportDeb){Message(self,@"منتجات البناء المختارة",@"يرجى فتح على الأقل dylib أو deb.");return NO;}NSMutableArray *schemes=[NSMutableArray new];for(NSUInteger i=0;i<3;i++)if(self.schemeSwitches[i].on)[schemes addObject:@[@"rootless",@"rootful",@"roothide"][i]];if(self.exportDeb&&!schemes.count){Message(self,@"نوع الحزمة المختارة",@"يرجى اختيار نوع واحد على الأقل من الطرد.");return NO;}if(!schemes.count)[schemes addObject:@"rootless"];NSDictionary *sample=TMCOutputContext(self.root?:Docs(),@"MyTweak",NSDate.date);for(NSUInteger i=0;i<2;i++){NSString *text=self.patterns[i].text;if(text.length){NSError *error=nil;if(!TMCOutputFilename(text,i?@"dylib":@"deb",sample,&error)){Message(self,@"خطأ في الشكل",error.localizedDescription);return NO;}}}
 NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;if(self.root){NSMutableDictionary *config=[Config(self.root) mutableCopy];if(self.inheritOutput){[config removeObjectForKey:@"package"];[config removeObjectForKey:@"exportDylib"];}else{config[@"package"]=@(self.exportDeb);config[@"exportDylib"]=@(self.exportDylib);}[config removeObjectForKey:@"packageScheme"];if(self.inheritSchemes)[config removeObjectForKey:@"packageSchemes"];else config[@"packageSchemes"]=schemes;
 for(NSUInteger i=0;i<2;i++){NSString *key=i?@"outputPattern-dylib":@"outputPattern-deb";if(self.patterns[i].text.length)config[key]=self.patterns[i].text;else[config removeObjectForKey:key];}NSError *error=nil;if(!JSONWrite(config,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&error)){Message(self,@"أنقذوا فشل",error.localizedDescription);return NO;}MarkSaved(self.root);
 }else{[defaults setBool:self.exportDeb forKey:@"StudioPackageEnabled"];[defaults setBool:self.exportDylib forKey:@"StudioExportDylib"];[defaults setObject:schemes forKey:@"StudioPackageSchemes"];for(NSUInteger i=0;i<2;i++){NSString *ext=i?@"dylib":@"deb";NSString *key=[@"StudioOutputPattern-" stringByAppendingString:ext];if(self.patterns[i].text.length)[defaults setObject:self.patterns[i].text forKey:key];else[defaults removeObjectForKey:key];}}
 return YES;}
- (void)commit{[self persistSettings];}
- (NSDictionary *)preferenceState{NSMutableArray *schemes=[NSMutableArray new];for(UISwitch *v in self.schemeSwitches)[schemes addObject:@(v.on)];return @{@"deb":@(self.exportDeb),@"dylib":@(self.exportDylib),@"output":@(self.inheritOutput),@"inherit":@(self.inheritSchemes),@"schemes":schemes,@"patterns":@[self.patterns[0].text?:@"",self.patterns[1].text?:@""]};}
- (void)restoreState:(NSDictionary *)state{if(!state)return;self.exportDeb=[state[@"deb"] boolValue];self.exportDylib=[state[@"dylib"] boolValue];self.inheritOutput=[state[@"output"] boolValue];self.inheritSchemes=[state[@"inherit"] boolValue];for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=[state[@"schemes"][i] boolValue];for(NSUInteger i=0;i<2;i++){self.patterns[i].text=state[@"patterns"][i];[self.settingCells removeObjectForKey:[NSIndexPath indexPathForRow:i inSection:3]];}[self refreshChoices];[self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:3],[NSIndexPath indexPathForRow:1 inSection:3]] withRowAnimation:UITableViewRowAnimationNone];}
- (void)saveOrRestore{if([self persistSettings])self.acceptedState=[self preferenceState];else [self restoreState:self.acceptedState];}

@end

static NSString *RuleCatalogText(void){NSMutableString *text=[NSMutableString stringWithString:@"LLVM 14 \n؛ والباقي هو البرامج أو التوصيات. \n\n"];for(NSDictionary *rule in TMCCompatibilityRules()){NSString *category=rule[@"handling"][@"category"];[text appendFormat:@"%@ · %@\n%@ · %@\n%@\nالتطبيق: %@\nالمصدر: %@\n\n",rule[@"id"],rule[@"name"],[category isEqual:@"repairable"]?@"الوظائف الثابتة":[category isEqual:@"choice"]?@"الخيارات اللازمة":@"التوصيات التشخيصية فقط",[rule[@"validation"][@"status"] isEqual:@"verified"]?@"مختوم":@"يجب التصديق عليها",rule[@"explanation"],rule[@"applicableVersions"][@"compiler"],[rule[@"sources"] componentsJoinedByString:@"\n"]];}return text;}
static NSArray *ThirdPartyComponents(void){NSString *path=[NSBundle.mainBundle pathForResource:@"components" ofType:@"json" inDirectory:@"ThirdPartyNotices"];NSData *data=path?[NSData dataWithContentsOfFile:path]:nil;id json=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;return [json isKindOfClass:NSArray.class]?json:@[];}

@interface StudioAbout : UITableViewController
@end
@implementation StudioAbout
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path{TMCEnableLinksInView(cell);}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];TMCEnableLinksInView(self.view);}
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"بشأن Dylix";self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=60;}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 5;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return s==0?2:s==1?3:s==2?2:s==3?3:ThirdPartyComponents().count;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return @[@"Dylix",@"الوظائف والاستخدامات",@"التشخيص والملاءمة",@"Tool Chain &apos; Home",@"عناصر المصدر المفتوح وتراخيصه"][s];}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return s==4?@"جميع حقوق المؤلف الأساسية تعود إلى المؤلف الأصلي. نقر لرؤية المصدر والرخصة الكاملة. SDK applies the Apple clause to the system framework؛ ولا يُعتبر هذا العنصر مصدراً مفتوحاً.":nil;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];c.textLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];c.detailTextLabel.font=[UIFont systemFontOfSize:12];c.detailTextLabel.numberOfLines=0;
 if(i.section==0){c.textLabel.text=@[@"الإصدار",@"المؤلف",@"هذه سلسلة أدوات"][i.row];NSDictionary *info=NSBundle.mainBundle.infoDictionary;c.detailTextLabel.text=i.row==0?[NSString stringWithFormat:@"%@（%@）",info[@"CFBundleShortVersionString"],info[@"CFBundleVersion"]]:i.row==1?@"Xuegao":@"Clang / LLD 14 · Perl 5.34.0 · SDK 16.4 / 26.0";c.selectionStyle=i.row==0?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;if(i.row==0){c.detailTextLabel.text=[c.detailTextLabel.text stringByAppendingString:@"• Open-source version"];c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;c.accessibilityIdentifier=@"about.checkUpdate";}}
 else if(i.section==1){c.textLabel.text=@[@"الوصف الوظيفي للبرمجيات",@"تعليمات التجميع والاستخدام",@"الخصوصية and Local Storage"][i.row];c.detailTextLabel.text=@[@"الهندسة، محرر، Build &apos; Product",@"نطاق الدعم، التوقيع وبيئة التشغيل",@"القواعد العامة، سجلات المشاريع والتشخيص"][i.row];}
 else if(i.section==2){c.textLabel.text=i.row==0?@"تشخيص شامل وكتاب قواعد متوافق":@"سجلات التشخيص السابقة للتبديل وبعده";c.detailTextLabel.text=i.row==0?@"شروط سيادة القانون، حالة التحقق والمصدر":@"فحص سجلات ما قبل الاسترداد وما بعده حسب المشروع";}
 else if(i.section==3){c.textLabel.text=@[@"Clang / LLD",@"SDK / Perl",@"جهاز/جهاز"][i.row];struct utsname n;uname(&n);c.detailTextLabel.text=i.row==0?@"14 / 14":i.row==1?@"16.4、26.0 / 5.34.0":[NSString stringWithFormat:@"%s / %@",n.machine,UIDevice.currentDevice.systemVersion];c.selectionStyle=UITableViewCellSelectionStyleNone;}
 else {NSDictionary *component=ThirdPartyComponents()[i.row];c.textLabel.text=component[@"name"];c.detailTextLabel.text=component[@"license"];}
 if(i.section&&i.section!=3)c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
- (void)showText:(NSString *)text title:(NSString *)title{[self.navigationController pushViewController:TMCHelpTextArticle(title,text) animated:YES];}
- (void)historyForProject:(NSString *)root{NSString *folder=[root stringByAppendingPathComponent:@".studio-repair-history"];NSArray *names=[[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] sortedArrayUsingSelector:@selector(compare:)];NSMutableString *text=[NSMutableString new];for(NSString *name in names)if([name.pathExtension isEqual:@"json"]){NSString *record=[NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];[text appendFormat:@"%@\n%@\n\n",name,record?:@""];}[self showText:text.length?text:@"The project is not properly documented." title:[NSString stringWithFormat:@"%@",ProjectName(root)]];}
- (void)chooseHistory{NSMutableArray *projects=[NSMutableArray new];for(NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:Projects() error:nil]){NSString *root=[Projects() stringByAppendingPathComponent:name];if([[NSFileManager.defaultManager contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:@".studio-repair-history"] error:nil] count])[projects addObject:root];}if(!projects.count){Message(self,@"لا سجلات مطابقة في هذا الوقت",@"وبمجرد إصلاح تطبيق المشروع، سيتم الحفاظ على التشخيص الأصلي.؛ إضافة تشخيص جديد بعد الانتهاء من إعادة البناء.");return;}UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"البند المختارة" message:nil preferredStyle:UIAlertControllerStyleActionSheet];for(NSString *root in projects)[alert addAction:[UIAlertAction actionWithTitle:ProjectName(root) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self historyForProject:root];}]];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];alert.popoverPresentationController.sourceView=self.view;alert.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);[self presentViewController:alert animated:YES completion:nil];}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{[t deselectRowAtIndexPath:i animated:YES];
 if(i.section==3)return;if(!i.section){if(i.row==0)DXAppUpdatePresent(self,YES);return;}
 if(i.section==1){NSArray *texts=@[@"Dylix is a plugin development tool for iPhone. \n \n. Create، مفتوح مع الأرشيف استيراد مشروع لإدارة المشروع الأخير والحالي. \n. Document Editor، ترجمة:، العدد، يستعاض عن عبارة:، موقع الرعب. \n &quot; Makefile Common Static Configuration Recognation، Objective-C / C / C++ / Objective-C++، Multi-Logos المصدر. \n. \n • Live Build Log، الصادرات، إعادة تأهيل التشخيص والتوافق. \n • Git Local Save، Submit، الفرق، السجل، فرع رقيب، إعادة الإصدار والسحب. \n • HTTPS clone، الوصول، اسحب، أرسل؛ معالجة كل حالة على حدة؛ الخيط الأساسي المكسور.",@"تنفيذ مجموعة الأدوات المحلية في التطبيق. الدعم له جذور، لا جذور و مخطط سري؛ تصميم الحزمة وهيكل وحدة التصوير المقطعي هما إطاران مختلفان. \n \n is currently arm64 as the main compilationr. المركب، الحاجة إلى فحص الاعتماد الخارجي الحقيقي والخصائص اللغوية الجديدة على أساس كل حالة على حدة؛ لا تحتوي على Xcode/ MonkeyDev importer. توقيع منتج \n \n، ويتطلب تركيبها وتحميلها الأدوات المناسبة وبيئات التشغيل.",@"القواعد متطابقة ومتوافقة من خارج الخط، لا تربط أي آي أو غيوم. مساعد مساعد مساعد يربط خدماتك النموذجية؛ سيتم إرسال عملية اختيار واضحة لنتائج قراءة السياقات والأداة إلى الدائرة، وستوافق هذه الآلية على التغييرات التي يجري إدخالها على نظام الشفرة المصدرية.. \n \n Project، السجل، المساندة والتاريخ المناسب لإنقاذ دليل التطبيقات الداخلية. تم تصديرها فقط عندما تكون نشطاً. \n \n Git Local Operation Offline؛ الاستنساخ، الوصول، اسحب، أرسله إلى المستودع البعيد الذي حددته. حفظ اسم المستخدم والوصول إلى المكسورين في الخيط الرئيسي للجهاز دون كتابة إلى الشفرة المصدرية أو عنوان مستودع. خدمات الدعم الحالية، حمولة العجلات المتحركة واللون الخفيف. عند استخدام حذف المشروع، يحذف تاريخ المشروع الاحتياطي والتكييف."];
 [self showText:texts[i.row] title:@[@"الوصف الوظيفي للبرمجيات",@"تعليمات التجميع والاستخدام",@"الخصوصية and Local Storage"][i.row]];
 }else if(i.section==2){if(i.row==0)[self showText:RuleCatalogText() title:@"تشخيص شامل وكتاب قواعد متوافق"];else[self chooseHistory];}
 else {NSDictionary *component=ThirdPartyComponents()[i.row];NSString *path=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:[@"ThirdPartyNotices" stringByAppendingPathComponent:component[@"file"]]];NSString *license=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];[self showText:[NSString stringWithFormat:@"%@ \n: %@ \n: %@\n\n%@",component[@"name"],component[@"license"],component[@"source"],license?:@"السماح بقراءة النص الفاشل، انظر المصدر المكون."] title:component[@"name"]];}}
@end

static NSArray<NSString *> *OptimizationLevels(void){return @[@"debug",@"release-size",@"release-speed",@"-O0",@"-O1",@"-O2",@"-O3",@"-Os",@"-Oz"];}
static NSString *GlobalOptimization(void){NSString *value=[NSUserDefaults.standardUserDefaults stringForKey:@"StudioOptimization"];return [OptimizationLevels() containsObject:value]?value:@"release-speed";}
static NSArray<NSString *> *OptimizationPresets(void){return @[@"release-speed",@"release-size",@"debug"];}
static NSArray<NSString *> *OptimizationAdvanced(void){return @[@"-O1",@"-O3",@"-Oz"];}
static NSString *OptimizationPreset(NSString *value){return @{@"-O0":@"debug",@"-O2":@"release-speed",@"-Os":@"release-size"}[value]?:value;}
static NSString *OptimizationName(NSString *value){return @{@"release-speed":@"التوازن الافتراضي",@"release-size":@"أولوية الحجم",@"debug":@"الاضطرابات الناشئة",@"-O1":@"التفاؤل الأساسي",@"-O3":@"الاستخدام الأمثل التدريجي",@"-Oz":@"أكبر حجم"}[OptimizationPreset(value)]?:value;}
@interface StudioOptimizationPicker : UITableViewController
@property NSString *selected;
@property BOOL project;
@property BOOL advancedExpanded;
@property NSString *symbolPolicy;
@property(copy) BOOL(^symbolCompletion)(NSString *value);
@property(copy) void (^completion)(NSString *value);
@end
@implementation StudioOptimizationPicker
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"تحقيق الاستخدام الأمثل للبرامج";self.advancedExpanded=[OptimizationAdvanced() containsObject:self.selected];self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=76;}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table{return self.project?4:3;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{if(self.project&&section==0)return 1;NSInteger group=section-(self.project?1:0);return group==0?OptimizationPresets().count:group==2?(self.project?3:2):1+(self.advancedExpanded?OptimizationAdvanced().count:0);}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section{if(self.project&&section==0)return @"المصدر";NSInteger group=section-(self.project?1:0);return group==0?@"البرامج المشتركة":group==2?@"عملية الرمز":nil;}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{
 if(self.project&&section==0)return @"برامج المتابعة في أماكن البرمجيات عندما لا يحدد كل منها على حدة.";
 if(section-(self.project?1:0)==2)return @"تحمل رمزاً كاملاً في خطأ تطهير السيارات؛ نُسخ أخرى من سيناريوهات إطلاق المحاصيل مع الاحتفاظ بنسخ وأرقام قياسية كاملة.";
 if(section-(self.project?1:0)==0)return self.project?@"يحفظ تلقائيا البند الحالي بعد الاختيار.":@"الاستخدام الافتراضي؛ الأولويات البرنامجية المحددة للمشاريع.";
 return self.advancedExpanded?@"اختيار البارامترات المتقدمة حسب قياس المشاريع. يبدأ نفاذ التجميع على الوجه الأمثل بشكل منفصل عن التجهيز الرمزي الوارد أدناه.":nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path{
 UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];cell.textLabel.numberOfLines=0;cell.detailTextLabel.numberOfLines=0;cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
 if(self.project&&path.section==0){cell.textLabel.text=@"المتابعة العالمية";cell.detailTextLabel.text=OptimizationName(GlobalOptimization());cell.imageView.image=[UIImage systemImageNamed:@"arrow.triangle.branch"];cell.accessoryType=!self.selected.length?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;}
 NSInteger group=path.section-(self.project?1:0);
 if(group==2){NSArray *values=self.project?@[@"",@"auto",@"keep"]:@[@"auto",@"keep"];NSString *value=values[path.row];cell.textLabel.text=!value.length?@"المتابعة العالمية":[value isEqual:@"auto"]?@"أوكروب الموصى بها":@"احتفظ برمز كامل";cell.detailTextLabel.text=!value.length?([[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"] isEqual:@"keep"]?@"当前全局：保留完整符号":@"Global: Autocrop"):[value isEqual:@"auto"]?@"الإطلاق أصغر تم توفير نسخة كاملة.":@"تصدير dylib و deb إلى منتج غير مكتمل.";cell.imageView.image=[UIImage systemImageNamed:[value isEqual:@"auto"]?@"scissors":@"doc.text.magnifyingglass"];cell.accessoryType=[(self.symbolPolicy?:@"") isEqual:value]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;}
 if(group==1&&path.row==0){cell.textLabel.text=@"الخيارات المتقدمة";cell.detailTextLabel.text=self.advancedExpanded?@"البارامترات المركبة الأخرى":@"-O1、-O3、-Oz";cell.imageView.image=[UIImage systemImageNamed:self.advancedExpanded?@"chevron.up":@"chevron.down"];cell.accessibilityValue=self.advancedExpanded?@"موسعة":@"منظمات أخرى";return cell;}
 NSString *value=group==0?OptimizationPresets()[path.row]:OptimizationAdvanced()[path.row-1];
 NSDictionary *details=@{@"release-speed":@"التوصيات اليومية، تحقيق التوازن بين كفاءة التشغيل وحجم الرموز.",@"release-size":@"مزيد من التركيز على الحجم، بالقرب من المستوى الافتراضي لل Theos.",@"debug":@"إيقاف التشغيل الأمثل الروتيني لتسهيل مشاكل تحديد المواقع.",@"-O1":@"الاستفادة المثلى الأساسية المناسبة للاختبار الوظيفي.",@"-O3":@"إنه أكثر تطرفاً، من المحتمل أن يزيد حجمه، ويجب قياسه..",@"-Oz":@"زيادة التصعيد، ربما على حساب الكفاءة."};
 NSDictionary *icons=@{@"release-speed":@"slider.horizontal.3",@"release-size":@"arrow.down.right.and.arrow.up.left",@"debug":@"ladybug",@"-O1":@"dial.low",@"-O3":@"bolt",@"-Oz":@"arrow.down.to.line"};
 cell.textLabel.text=OptimizationName(value);cell.detailTextLabel.text=details[value];cell.imageView.image=[UIImage systemImageNamed:icons[value]];cell.accessoryType=[OptimizationPreset(self.selected) isEqual:value]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path{
 [table deselectRowAtIndexPath:path animated:YES];BOOL inherit=self.project&&path.section==0;NSInteger group=path.section-(self.project?1:0);
 if(!inherit&&group==2){NSArray *values=self.project?@[@"",@"auto",@"keep"]:@[@"auto",@"keep"];NSString *value=values[path.row];if(self.symbolCompletion&&!self.symbolCompletion(value))return;self.symbolPolicy=value;[table reloadSections:[NSIndexSet indexSetWithIndex:path.section] withRowAnimation:UITableViewRowAnimationNone];return;}
 if(!inherit&&group==1&&path.row==0){self.advancedExpanded=!self.advancedExpanded;[table reloadSections:[NSIndexSet indexSetWithIndex:path.section] withRowAnimation:UITableViewRowAnimationFade];return;}
 NSString *value=inherit?@"":group==0?OptimizationPresets()[path.row]:OptimizationAdvanced()[path.row-1];if(self.completion)self.completion(value);[self.navigationController popViewControllerAnimated:YES];
}
@end

@interface StudioCrashTools : UITableViewController <UIDocumentPickerDelegate>
@end
@implementation StudioCrashTools
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"تحليل تحطم الطائرات";}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return 1;}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{return @"يُختارُ. يَقُولُ لتَحليل الخطأِ خيطِ؛ يمكنكِ أيضاً أن تستوردي (زكس كيز) المقابل، ثم تستوردي التقرير. فقط تطابق مع نفس الـ (أود) جميعهم مجهزون على هذه الآلة. التشييد والتحليل التاريخيين لمختلف المشاريع.";}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path{UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];cell.textLabel.text=@"الواردات/الملفات الرمزية";cell.imageView.image=[UIImage systemImageNamed:@"waveform.path.ecg"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path{[table deselectRowAtIndexPath:path animated:YES];[self importCrash];}
- (void)importCrash{UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{NSURL *url=urls.firstObject;if(!url)return;[url startAccessingSecurityScopedResource];NSNumber *size=nil;[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];if(!size||size.unsignedLongLongValue>20*1024*1024){[url stopAccessingSecurityScopedResource];Message(self,@"الحجم الخاطئ",@"تقرير أو symbols.js عن المحفوظات الرمزية في يرجى الاختيار.");return;}NSData *data=[NSData dataWithContentsOfURL:url];[url stopAccessingSecurityScopedResource];dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSString *result=nil;if([value isKindOfClass:NSDictionary.class]&&[value[@"schema"] isEqual:@1]&&[value[@"images"] isKindOfClass:NSArray.class]){NSString *dir=[Docs() stringByAppendingPathComponent:[@"Build-ImportedSymbols-" stringByAppendingString:NSUUID.UUID.UUIDString]];NSError *error=nil;BOOL ok=[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error]&&[data writeToFile:[dir stringByAppendingPathComponent:@"symbols.json"] options:NSDataWritingAtomic error:&error];result=ok?@"المحفوظات الرمزية المستوردة. الواردات مرة أخرى لمطابقة UUID. محفوظات رمزية فقط للبحث، لا تنفذ أي شيء.":error.localizedDescription;}else result=TFCrashAnalysis(data,Docs());dispatch_async(dispatch_get_main_queue(),^{StudioText *v=[StudioText new];v.title=@"Collapse Analysis";v.content=result;[self.navigationController pushViewController:v animated:YES];});});}
@end


@interface StudioSettings : UITableViewController
@end
static NSArray *StudioSettingSections(void){return @[
 @{@"title":@"الحوار",@"rows":@[@[@"ai",@"النماذج والارتباطات",@"sparkles",@"مقدم الخدمات، وضع النماذج واختبار الكفاءة"],@[@"persona",@"Man-made and hints",@"person.crop.square",@"المواقع المحلية والتلميحات"],@[@"answer",@"التنفيذ والاستجابة",@"slider.horizontal.3",@"الرد على صفيحة، Tool Load &apos; Cache"],@[@"usage",@"إحصاءات الاستخدام",@"chart.bar",@"في الوقت المناسب، الدورة النموذجية"]]},
 @{@"title":@"Plugin Development",@"rows":@[@[@"build",@"البناء الافتراضي",@"hammer",@"SDK، الحد الأدنى للنظام and products"],@[@"optimization",@"تحقيق الاستخدام الأمثل للبرامج",@"speedometer",@""],@[@"git",@"Git and الشفرة المصدرية Management",@"point.3.connected.trianglepath.dotted",@"الهوية، حساب الخدمات والمحفوظات التلقائية"],@[@"remote",@"الشبكة المحلية Remote",@"network",@"مصانع الحشد المرتبطة بالسكن"]]},
 @{@"title":@"النهاية العكسية",@"rows":@[@[@"terminal",@"الطرفية",@"terminal",@"صندوق رمل من طراز Linux"],@[@"tools",@"Install Tool",@"shippingbox",@"تركيب على الطلب، View Status &apos; Unmount"],@[@"headers",@"تصدير من طراز IPA",@"doc.text.magnifyingglass",@"Analysis shared with ZIP"],@[@"crash",@"تحليل تحطم الطائرات",@"waveform.path.ecg",@"ملفات الواردات والرموز"]]},
 @{@"title":@"البيانات والأدوات",@"rows":@[@[@"mounts",@"Mount Folder",@"externaldrive",@"إدارة أذون الملفات الخارجية"],@[@"backup",@"الدعم والاستعادة",@"archivebox",@"المشاريع، المحادثات، الملاحق والبرمجيات"],@[@"storage",@"مساحة التخزين",@"internaldrive",@"View occupation with تنظيف ذاكرة التخزين المؤقت"]]},
 @{@"title":@"الحضور والمحرر",@"rows":@[@[@"theme",@"الوجه",@"circle.lefthalf.filled",@""],@[@"font",@"الرمز",@"textformat.size",@""],@[@"tabs",@"دائمًا ما تظهر في حانة الملاحة",@"rectangle.bottomthird.inset.filled",@""]]},
 @{@"title":@"الدعم",@"rows":@[@[@"about",@"بشأن Dylix",@"info.circle",@"تحديث الصيغة، استخدام التعليمات وسلاسل الأدوات"],@[@"feedback",@"التغذية والتوصيات",@"bubble.left.and.bubble.right",@""],@[@"website",@"الموقع الرسمي",@"globe",@""],@[@"source",@"المصدر المفتوح عنوان المشروع",@"chevron.left.forwardslash.chevron.right",@""],@[@"license",@"ترخيص البرنامج",@"doc.text",@""]]}
 ];}
@implementation StudioSettings
- (NSArray *)rowAt:(NSIndexPath *)i{return StudioSettingSections()[i.section][@"rows"][i.row];}
- (void)viewDidLoad{[super viewDidLoad];self.title=@"الإعدادات";ApplyTheme(self);self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=60;}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];[self.tableView reloadData];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return StudioSettingSections().count;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return [StudioSettingSections()[s][@"rows"] count];}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return StudioSettingSections()[s][@"title"];}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return s==4?@"أوتوماتايف دائما. اغلقوا قاع الملاحه واختبئوا تلقائيا على الصفحة الداخلية.":nil;}
- (void)tabBarPreferenceChanged:(UISwitch *)sender{[NSUserDefaults.standardUserDefaults setBool:sender.on forKey:@"StudioAlwaysShowTabBar"];}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{
 NSArray *r=[self rowAt:i];NSString *key=r[0];NSUserDefaults *u=NSUserDefaults.standardUserDefaults;
 UITableViewCell *c=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];c.textLabel.text=r[1];c.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];c.textLabel.numberOfLines=0;c.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];c.detailTextLabel.textColor=UIColor.secondaryLabelColor;c.detailTextLabel.numberOfLines=0;c.detailTextLabel.text=r[3];c.imageView.image=[UIImage systemImageNamed:r[2]];c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;c.accessibilityIdentifier=[@"settings." stringByAppendingString:key];
 if([key isEqual:@"optimization"])c.detailTextLabel.text=OptimizationName(GlobalOptimization());
 if([key isEqual:@"theme"]){NSInteger n=[u integerForKey:@"StudioTheme"];c.detailTextLabel.text=@[@"حسب النظام",@"مظلم",@"ضوء"][(n>=0&&n<3)?n:0];}
 if([key isEqual:@"font"])c.detailTextLabel.text=[NSString stringWithFormat:@"%ld pt",(long)([u integerForKey:@"StudioFont"]?:14)];
 if([key isEqual:@"tabs"]){UISwitch *v=[UISwitch new];v.on=[u boolForKey:@"StudioAlwaysShowTabBar"];v.accessibilityLabel=r[1];v.accessibilityIdentifier=@"studio.alwaysShowTabBar";[v addTarget:self action:@selector(tabBarPreferenceChanged:) forControlEvents:UIControlEventValueChanged];c.accessoryView=v;c.accessoryType=UITableViewCellAccessoryNone;c.selectionStyle=UITableViewCellSelectionStyleNone;}
 return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{
 [t deselectRowAtIndexPath:i animated:YES];NSString *key=[self rowAt:i][0];UIViewController *page=nil;
 if([key isEqual:@"feedback"]){[UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://github.com/yangokok886/dylix/issues"] options:@{} completionHandler:nil];return;}
 NSDictionary *links=@{@"telegram":@"https://t.me/xxuegao6",@"website":@"https://dylib.cn",@"source":@"https://github.com/yangokok886/dylix"};
 if(links[key]){[UIApplication.sharedApplication openURL:[NSURL URLWithString:links[key]] options:@{} completionHandler:^(BOOL ok){if(!ok)dispatch_async(dispatch_get_main_queue(),^{Message(self,@"فشل في فتح",@"من فضلك تحقق من وضع المصفح وحاول مرة أخرى.");});}];return;}
 if([key isEqual:@"license"]){NSString *file=[NSBundle.mainBundle pathForResource:@"Dylix-LICENSE" ofType:@"txt"];page=TMCHelpTextArticle(@"ترخيص البرنامج",[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil]?:@"GPL-3.0-or-later؛ انظر عنوان المصدر المفتوح للمشروع.");[self.navigationController pushViewController:page animated:YES];return;}

 if([key isEqual:@"ai"])page=TFAISettingsController(nil);
 else if([key isEqual:@"persona"])page=TFAIPersonaController();
 else if([key isEqual:@"answer"])page=TFAIOptimizationSettingsController();
 else if([key isEqual:@"usage"])page=TFAIUsageController(nil,nil);
 else if([key isEqual:@"build"])page=[[StudioBuildPreferences alloc]initWithStyle:UITableViewStyleInsetGrouped];
 else if([key isEqual:@"git"])page=TMCGitSettingsController(nil);
 else if([key isEqual:@"remote"])page=DXRemoteSettingsController();
 else if([key isEqual:@"terminal"])page=TFAIISHTerminalController(nil);
 else if([key isEqual:@"tools"])page=TFAIISHToolsController(nil);
 else if([key isEqual:@"headers"])page=TFAIClassDumpController();
 else if([key isEqual:@"crash"])page=[[StudioCrashTools alloc]initWithStyle:UITableViewStyleInsetGrouped];
 else if([key isEqual:@"mounts"])page=TFAIDirectoryRegistryController(nil);
 else if([key isEqual:@"backup"])page=DXBackupController();
 else if([key isEqual:@"storage"])page=TMCStorageController();
 else if([key isEqual:@"about"])page=[[StudioAbout alloc]initWithStyle:UITableViewStyleInsetGrouped];
 else if([key isEqual:@"optimization"]){StudioOptimizationPicker *picker=[[StudioOptimizationPicker alloc]initWithStyle:UITableViewStyleInsetGrouped];picker.selected=GlobalOptimization();picker.symbolPolicy=[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"]?:@"auto";picker.symbolCompletion=^(NSString *value){[NSUserDefaults.standardUserDefaults setObject:value forKey:@"StudioSymbolPolicy"];return YES;};__weak typeof(self) weak=self;picker.completion=^(NSString *value){[NSUserDefaults.standardUserDefaults setObject:value forKey:@"StudioOptimization"];[weak.tableView reloadData];};page=picker;}
 if(page){[self.navigationController pushViewController:page animated:YES];return;}
 NSArray *choices=nil;NSString *preference=nil;if([key isEqual:@"theme"]){choices=@[@"حسب النظام",@"مظلم",@"ضوء"];preference=@"StudioTheme";}else if([key isEqual:@"font"]){choices=@[@"12",@"14",@"16",@"18",@"20"];preference=@"StudioFont";}if(!choices)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"الأفضليات المختارة" message:nil preferredStyle:UIAlertControllerStyleActionSheet];for(NSUInteger n=0;n<choices.count;n++){NSString *value=choices[n];[a addAction:[UIAlertAction actionWithTitle:value style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[NSUserDefaults.standardUserDefaults setInteger:[preference isEqual:@"StudioTheme"]?n:value.integerValue forKey:preference];ApplyTheme(self);[self.tableView reloadData];}]];}[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=[t cellForRowAtIndexPath:i];a.popoverPresentationController.sourceRect=[t cellForRowAtIndexPath:i].bounds;[self presentViewController:a animated:YES completion:nil];
}

@end
UIViewController *TMCStudioSettingsController(void){return [[StudioSettings alloc]initWithStyle:UITableViewStyleInsetGrouped];}


@class StudioEditor;
static UIColor *FileColor(NSString *path) {
 NSString *ext=path.pathExtension.lowercaseString;
 if([@[@"m",@"mm"] containsObject:ext])return UIColor.systemBlueColor;
 if([@[@"h",@"hpp"] containsObject:ext])return UIColor.systemTealColor;
 if([@[@"xm",@"x"] containsObject:ext])return UIColor.systemPurpleColor;
 if([@[@"c",@"cpp",@"cc"] containsObject:ext])return UIColor.systemIndigoColor;
 if([@[@"json",@"plist",@"xml"] containsObject:ext])return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t){return t.userInterfaceStyle==UIUserInterfaceStyleDark?UIColor.systemOrangeColor:[UIColor colorWithRed:.62 green:.30 blue:.04 alpha:1];}];
 if([path.lastPathComponent isEqual:@"control"]||[path.lastPathComponent isEqual:@"Makefile"])return UIColor.systemGreenColor;
 return UIColor.labelColor;
}
static NSString *FileSymbol(NSString *path) {
 NSString *ext=path.pathExtension.lowercaseString;
 if([@[@"m",@"mm",@"c",@"cpp",@"xm",@"h",@"hpp"] containsObject:ext])return @"chevron.left.forwardslash.chevron.right";
 if([@[@"json",@"plist",@"xml"] containsObject:ext])return @"slider.horizontal.3";
 return @"doc.text";
}
static NSString *BuildDate(NSDate *date){if(!date)return @"لا يوجد سجل";NSDateFormatter *f=[NSDateFormatter new];f.dateFormat=@"مرحى";return [f stringFromDate:date];}
@interface StudioBuildResults : UITableViewController
@property NSString *directory;
@property NSString *projectName;
@property NSArray<NSDictionary *> *files;
@property NSArray<NSArray<NSString *> *> *summary;
@end
@implementation StudioBuildResults
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];TMCEnableLinksInView(self.view);}
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"نتائج البناء";self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=78;self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"] style:UIBarButtonItemStylePlain target:self action:@selector(shareAll)];[self reloadResults];}
- (void)reloadResults{
 NSMutableArray *files=[NSMutableArray new];NSFileManager *fm=NSFileManager.defaultManager;
 if(self.directory){NSDirectoryEnumerator *enumerator=[fm enumeratorAtPath:self.directory];for(NSString *name in enumerator){if([name.lastPathComponent hasPrefix:@"."]){[enumerator skipDescendants];continue;}if([name.pathExtension.lowercaseString isEqual:@"o"])continue;NSString *path=Child(self.directory,name);NSDictionary *a=path?[fm attributesOfItemAtPath:path error:nil]:nil;if(![a[NSFileType] isEqual:NSFileTypeRegular]){if([a[NSFileType] isEqual:NSFileTypeSymbolicLink])[enumerator skipDescendants];continue;}[files addObject:@{@"name":name,@"bytes":a[NSFileSize]?:@0,@"date":a[NSFileModificationDate]?:NSDate.distantPast}];}}
 [files sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){NSArray *types=@[@"dylib",@"deb"];NSUInteger left=[types indexOfObject:[a[@"name"] pathExtension].lowercaseString],right=[types indexOfObject:[b[@"name"] pathExtension].lowercaseString];if(left!=right)return left<right?NSOrderedAscending:NSOrderedDescending;return [a[@"name"] localizedStandardCompare:b[@"name"]];}];self.files=files;
 NSData *data=self.directory?[NSData dataWithContentsOfFile:[self.directory stringByAppendingPathComponent:@"report.json"]]:nil;id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSDictionary *report=[value isKindOfClass:NSDictionary.class]?value:nil;
 NSMutableArray *rows=[NSMutableArray arrayWithObjects:@[@"المشاريع",self.projectName?:@"—"],@[@"الحالة",report?([report[@"success"] boolValue]?@"تمريرة البناء تشغيل للتحقق":@"فشل البناء, check logs and reports"):(files.count?@"تقرير البناء مفقود":@"نتيجة البناء غير متاحة")],nil];
 NSDictionary *provenance=[report[@"provenance"] isKindOfClass:NSDictionary.class]?report[@"provenance"]:@{};if(provenance.count){[rows addObject:@[@"البرنامج/التحسين الأمثل",[NSString stringWithFormat:@"%@ · %@",provenance[@"profile"],provenance[@"optimization"]]]];[rows addObject:@[@"Compiler / SDK",[NSString stringWithFormat:@"%@ · %@",provenance[@"compiler"],provenance[@"sdk"]]]];}
 for(NSString *key in @[@"startedAt",@"finishedAt"]){id stamp=report[key];if([stamp isKindOfClass:NSNumber.class])[rows addObject:@[[key isEqual:@"startedAt"]?@"بدء":@"وقت الإنجاز",BuildDate([NSDate dateWithTimeIntervalSince1970:[stamp doubleValue]])]];}
 if([report[@"durationSeconds"] isKindOfClass:NSNumber.class])[rows addObject:@[@"التشييد المستهلك للوقت",[NSString stringWithFormat:@"%.2f sec",[report[@"durationSeconds"] doubleValue]]]];
 else if(report){NSDictionary *a=[fm attributesOfItemAtPath:[self.directory stringByAppendingPathComponent:@"report.json"] error:nil];[rows addObject:@[@"وقت تنقيح التقرير",BuildDate(a[NSFileModificationDate])]];}
 unsigned long long bytes=0;for(NSDictionary *file in files)bytes+=[file[@"bytes"] unsignedLongLongValue];[rows addObject:@[@"مجموع الوثائق",[NSString stringWithFormat:@"%lu....%@",(unsigned long)files.count,[NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]]]];self.summary=rows;self.navigationItem.rightBarButtonItem.enabled=files.count>0;[self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView{return 2;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return section==0?self.summary.count:self.files.count;}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section{return section==0?@"هذا البناء":@"سجلات الإنتاج والتشييد";}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section{return section==1?(self.files.count?@"منتجات العرض، السجل، الإبلاغ عن التنقيح وتوقيته. يمكن فتح النص للقراءة وتبادل الملفات الطويلة؛ بناء التنظيف يزيل هذه النتائج في نفس الوقت.":@"وبمجرد الانتهاء من البناء، سيدرج المنتج هنا.، القروض والتقارير."):nil;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{
 UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];cell.textLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightMedium];cell.detailTextLabel.font=[UIFont systemFontOfSize:12];cell.detailTextLabel.numberOfLines=0;
 if(indexPath.section==0){cell.textLabel.text=self.summary[indexPath.row][0];cell.detailTextLabel.text=self.summary[indexPath.row][1];cell.selectionStyle=UITableViewCellSelectionStyleNone;return cell;}
 NSDictionary *file=self.files[indexPath.row];NSString *name=file[@"name"];cell.textLabel.text=name;cell.textLabel.numberOfLines=2;cell.imageView.image=[UIImage systemImageNamed:[@[@"dylib",@"deb",@"o"] containsObject:name.pathExtension]?@"shippingbox":FileSymbol(name)];cell.imageView.tintColor=FileColor(name);NSString *type=name.pathExtension.length?name.pathExtension.uppercaseString:@"الثقة";cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ %@ \n modified by %@",type,[NSByteCountFormatter stringFromByteCount:[file[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile],BuildDate(file[@"date"])];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;
}
- (void)shareFiles:(NSArray<NSDictionary *> *)files anchor:(NSIndexPath *)indexPath{
 NSMutableArray *urls=[NSMutableArray new];for(NSDictionary *file in files){NSString *path=Child(self.directory,file[@"name"]);if(path&&[NSFileManager.defaultManager fileExistsAtPath:path])[urls addObject:[NSURL fileURLWithPath:path]];}if(!urls.count){Message(self,@"أزيلت الوثيقة",@"يرجى إعادة البناء ورؤية النتائج.");return;}UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];if(indexPath){UITableViewCell *cell=[self.tableView cellForRowAtIndexPath:indexPath];sheet.popoverPresentationController.sourceView=cell;sheet.popoverPresentationController.sourceRect=cell.bounds;}else sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItem;[self presentViewController:sheet animated:YES completion:nil];
}
- (void)shareAll{[self shareFiles:self.files anchor:nil];}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{
 [tableView deselectRowAtIndexPath:indexPath animated:YES];if(indexPath.section==0)return;NSDictionary *file=self.files[indexPath.row];NSString *name=file[@"name"],*path=Child(self.directory,name);NSSet *types=[NSSet setWithArray:@[@"log",@"json",@"m",@"mm",@"xm",@"h",@"c",@"cpp",@"plist",@"txt"]];BOOL text=[types containsObject:name.pathExtension.lowercaseString]||[name.lastPathComponent isEqual:@"control"];if(text&&[file[@"bytes"] unsignedLongLongValue]<=2*1024*1024){NSError *error=nil;NSString *content=path?[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error]:nil;if(content){StudioText *preview=[StudioText new];preview.title=name;preview.content=content;[self presentViewController:[[TMCNavigationController alloc] initWithRootViewController:preview] animated:YES completion:nil];return;}if(error){Message(self,@"ملف قراءة الأخطاء",error.localizedDescription);return;}}[self shareFiles:@[file] anchor:indexPath];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point{if(indexPath.section==0)return nil;NSDictionary *file=self.files[indexPath.row];return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested){return [UIMenu menuWithTitle:file[@"name"] children:@[[UIAction actionWithTitle:@"Share File" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *action){[self shareFiles:@[file] anchor:indexPath];}]]];}];}
@end

// File changes and explicit manifest references are committed together, with rollback on failure.
static BOOL ChangeProjectFile(NSString *root,NSString *old,NSString *replacement,NSError **error){TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){if(error)*error=[NSError errorWithDomain:@"TweakForge.Git" code:2 userInfo:@{NSLocalizedDescriptionKey:@"(جيت) في العملية يرجى تعديل الملف في وقت لاحق"}];return NO;}
 NSFileManager *fm=NSFileManager.defaultManager;NSString *source=Child(root,old),*dest=replacement?Child(root,replacement):[NSTemporaryDirectory() stringByAppendingPathComponent:[@"DeletedFile-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 NSString *reason=nil;NSDictionary *attributes=source?[fm attributesOfItemAtPath:source error:error]:nil;
 if(![attributes[NSFileType] isEqual:NSFileTypeRegular])reason=@"لقد تغير الملف من فضلك أعيد فتح قائمة الملفات.";
 else if(!dest)reason=@"المسار المستهدف الذي يتجاوز دليل المشروع.";
 else if(replacement&&[fm fileExistsAtPath:dest])reason=@"نفس ملف الاسم موجود بالفعل، استخدام اسم آخر.";
 else if(replacement&&[@[@"MobileCompiler.json",@"control"] containsObject:old])reason=@"هذه التشكيلة تستخدم اسم ملف ثابت، وحافظ على الاسم وحرر المحتوى.";
 if(reason){if(error)*error=[NSError errorWithDomain:@"TweakForge.Files" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];return NO;}
 NSString *manifest=[root stringByAppendingPathComponent:@"MobileCompiler.json"];NSData *data=[NSData dataWithContentsOfFile:manifest];NSMutableDictionary *config=nil;BOOL changed=NO;
 if(data&&![old isEqual:@"MobileCompiler.json"]){id value=[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error];if(![value isKindOfClass:NSDictionary.class]){if(error&&!*error)*error=[NSError errorWithDomain:@"TweakForge.Files" code:2 userInfo:@{NSLocalizedDescriptionKey:@"يرجى تعديل استمارة MobileCompiler.js ل JSON على."}];return NO;}config=value;
  for(NSString *key in @[@"sources",@"forcedIncludes"]){if(![config[key] isKindOfClass:NSArray.class])continue;NSMutableArray *paths=[NSMutableArray new];for(id path in config[key]){if([path isEqual:old]){changed=YES;if(replacement)[paths addObject:replacement];}else[paths addObject:path];}config[key]=paths;}
  if([config[@"prefixHeader"] isEqual:old]){changed=YES;if(replacement)config[@"prefixHeader"]=replacement;else[config removeObjectForKey:@"prefixHeader"];}
 }
 if(![fm moveItemAtPath:source toPath:dest error:error])return NO;
 if(changed&&!JSONWrite(config,manifest,error)){[fm moveItemAtPath:dest toPath:source error:nil];return NO;}
 if(!replacement)[fm removeItemAtPath:dest error:nil];MarkSaved(root);return YES;
}

@interface StudioFiles : UITableViewController <UISearchResultsUpdating,UISearchControllerDelegate>
@property NSString *root; @property(copy) void (^selection)(NSString *); @property(copy) void (^changed)(NSString *,NSString *); @property BOOL readOnly; @property UILabel *fileTitle; @property NSLayoutConstraint *titleWidth; @property NSArray *files; @property NSArray *visibleFiles; @property NSDictionary *modificationDates; @property UISegmentedControl *sortControl; @property UISearchController *fileSearch; @property NSString *pendingFile;
@end
@implementation StudioFiles
- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);self.files=@[];self.visibleFiles=@[];self.fileTitle=Label(@"",17,YES);self.fileTitle.numberOfLines=1;self.fileTitle.lineBreakMode=NSLineBreakByTruncatingTail;self.fileTitle.adjustsFontSizeToFitWidth=NO;self.titleWidth=[self.fileTitle.widthAnchor constraintLessThanOrEqualToConstant:220];self.titleWidth.active=YES;self.navigationItem.titleView=self.fileTitle;[self updateFileTitle];
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSMutableArray *files=[NSMutableArray new];NSMutableDictionary *dates=[NSMutableDictionary new];NSDirectoryEnumerator *enumerator=[NSFileManager.defaultManager enumeratorAtPath:self.root];
 for(NSString *path in enumerator){if([path.lastPathComponent hasPrefix:@"."]){[enumerator skipDescendants];continue;}NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:[self.root stringByAppendingPathComponent:path] error:nil];if([attributes[NSFileType] isEqual:NSFileTypeSymbolicLink]){[enumerator skipDescendants];continue;}if([attributes[NSFileType] isEqual:NSFileTypeDirectory])continue;if(Child(self.root,path)){[files addObject:path];dates[path]=attributes[NSFileModificationDate]?:NSDate.distantPast;}}
dispatch_async(dispatch_get_main_queue(),^{self.modificationDates=dates;self.files=files;[self sortChanged];[self updateFileTitle];});});
 [self updateFileTitle];self.sortControl=[[UISegmentedControl alloc] initWithItems:@[@"التغيرات الأخيرة",@"الاسم A-Z"]];self.sortControl.selectedSegmentIndex=0;[self.sortControl addTarget:self action:@selector(sortChanged) forControlEvents:UIControlEventValueChanged];UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,320,50)];self.sortControl.translatesAutoresizingMaskIntoConstraints=NO;[header addSubview:self.sortControl];[NSLayoutConstraint activateConstraints:@[[self.sortControl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],[self.sortControl.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],[self.sortControl.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],[self.sortControl.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-6]]];self.tableView.tableHeaderView=header;
 self.fileSearch=[[UISearchController alloc] initWithSearchResultsController:nil];self.fileSearch.searchResultsUpdater=self;self.fileSearch.delegate=self;self.fileSearch.obscuresBackgroundDuringPresentation=NO;self.fileSearch.searchBar.placeholder=@"البحث عن اسم الملف أو المسار";self.fileSearch.searchBar.autocapitalizationType=UITextAutocapitalizationTypeNone;self.fileSearch.searchBar.autocorrectionType=UITextAutocorrectionTypeNo;self.navigationItem.searchController=self.fileSearch;self.navigationItem.hidesSearchBarWhenScrolling=NO;self.definesPresentationContext=YES;self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
}
- (void)sortFilesByModification{self.files=[self.files sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){NSComparisonResult result=[self.modificationDates[b] compare:self.modificationDates[a]];return result==NSOrderedSame?[a localizedStandardCompare:b]:result;}];}
- (void)sortChanged{if(self.sortControl.selectedSegmentIndex==0)[self sortFilesByModification];else self.files=[self.files sortedArrayUsingSelector:@selector(localizedStandardCompare:)];[self updateSearchResultsForSearchController:self.fileSearch];}
- (void)updateSearchResultsForSearchController:(UISearchController *)search {NSString *query=[search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];self.visibleFiles=query.length?[self.files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *name,NSDictionary *bindings){return [name rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound;}]]:self.files;[self.tableView reloadData];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.visibleFiles.count;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];NSString *path=self.visibleFiles[indexPath.row];cell.textLabel.text=path.lastPathComponent;cell.textLabel.numberOfLines=1;cell.textLabel.lineBreakMode=NSLineBreakByTruncatingTail;cell.detailTextLabel.lineBreakMode=NSLineBreakByTruncatingTail;cell.accessibilityLabel=path;cell.textLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightMedium];cell.textLabel.textColor=FileColor(path);NSDate *modified=self.modificationDates[path];NSString *time=modified?SavedTimeLabel(modified,NSDate.date):@"غير معروف";NSString *type=path.pathExtension.length?path.pathExtension.uppercaseString:@"الثقة";NSString *folder=path.stringByDeletingLastPathComponent;cell.detailTextLabel.text=[NSString stringWithFormat:@"%@... modified to %@ %@",type,time,folder.length?folder:@"Project Root Director"];cell.detailTextLabel.font=[UIFont systemFontOfSize:10];cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;cell.imageView.image=[UIImage systemImageNamed:FileSymbol(path)];cell.imageView.tintColor=FileColor(path);return cell;}
- (void)finishSelection:(NSString *)path{[self.navigationController popViewControllerAnimated:YES];if(self.selection)self.selection(path);}
- (void)didDismissSearchController:(UISearchController *)search{if(self.pendingFile){NSString *path=self.pendingFile;self.pendingFile=nil;[self finishSelection:path];}}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{NSString *path=self.visibleFiles[indexPath.row];if(self.fileSearch.active){self.pendingFile=path;self.fileSearch.active=NO;}else[self finishSelection:path];}
- (void)updateFileTitle{self.title=[NSString stringWithFormat:@"%@（%lu）",ProjectName(self.root),(unsigned long)self.files.count];self.fileTitle.text=self.title;self.fileTitle.accessibilityLabel=self.title;}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];self.titleWidth.constant=MAX(80,MIN(280,self.view.bounds.size.width-150));}
- (void)fileChanged:(NSString *)old replacement:(NSString *)replacement{
 NSMutableArray *files=[self.files mutableCopy];NSUInteger index=[files indexOfObject:old];if(index!=NSNotFound){if(replacement)files[index]=replacement;else[files removeObjectAtIndex:index];}self.files=files;
 NSMutableDictionary *dates=[self.modificationDates mutableCopy];NSDate *date=dates[old];[dates removeObjectForKey:old];if(replacement)dates[replacement]=date?:NSDate.date;self.modificationDates=dates;
 if(self.changed)self.changed(old,replacement);[self updateFileTitle];[self sortChanged];
}
- (void)shareFile:(NSString *)path{
 NSString *file=Child(self.root,path);if(!file||![NSFileManager.defaultManager fileExistsAtPath:file]){Message(self,@"أزيلت الوثيقة",@"يرجى إعادة فتح قائمة الملفات.");return;}
 UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:file]] applicationActivities:nil];sheet.popoverPresentationController.sourceView=self.view;sheet.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);[self presentViewController:sheet animated:YES completion:nil];
}
- (void)renameFile:(NSString *)path{
 if(self.readOnly)return;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Rename File" message:@"وسيجري في وقت واحد استكمال مسار التكوين الواضح والتقديم المفتوح. يرجى التحقق من أسماء الملفات في الشفرة المصدرية تشمل كويتي و Makefile." preferredStyle:UIAlertControllerStyleAlert];
 [a addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=path.lastPathComponent;field.accessibilityLabel=@"اسم الملف";field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;}];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(id action){NSString *name=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!NameOK(name)){Message(self,@"اسم خاطئ",@"من فضلك املأ اسم ملف واحد ولا تتضمن كلمة \"سيمبول\".");return;}NSString *next=[path.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];if([next isEqual:path])return;NSError *error=nil;if(!ChangeProjectFile(self.root,path,next,&error)){Message(self,@"الاسم غير مكتمل",error.localizedDescription);return;}[self fileChanged:path replacement:next];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)deleteFile:(NSString *)path{
 if(self.readOnly)return;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Confirm Delete File؟" message:[NSString stringWithFormat:@"تحذف من البند الحالي%@(ب) وحذف الإشارة المرجعية للتشكيل التجميعي الصريح. هذا الإجراءغير قابلة للاسترداد.",path] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive handler:^(id action){NSError *error=nil;if(!ChangeProjectFile(self.root,path,nil,&error)){Message(self,@"تحذف ناقصة",error.localizedDescription);return;}[self fileChanged:path replacement:nil];}]];[self presentViewController:a animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)index{
 if(index.row>=self.visibleFiles.count)return nil;NSString *path=self.visibleFiles[index.row];__weak typeof(self) weak=self;
 UIContextualAction *share=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"مشاركة" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak shareFile:path];}];share.image=[UIImage systemImageNamed:@"square.and.arrow.up"];share.backgroundColor=UIColor.systemGreenColor;
 UIContextualAction *rename=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"إعادة تسمية" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak renameFile:path];}];rename.image=[UIImage systemImageNamed:@"pencil"];rename.backgroundColor=UIColor.systemYellowColor;
 UIContextualAction *remove=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"حذف" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak deleteFile:path];}];remove.image=[UIImage systemImageNamed:@"trash"];
 UISwipeActionsConfiguration *actions=[UISwipeActionsConfiguration configurationWithActions:self.readOnly?@[share]:@[remove,rename,share]];actions.performsFirstActionWithFullSwipe=NO;return actions;
}
@end

@interface StudioRepairPreview : UIViewController
@property NSString *root;
@property NSArray *diagnostics;
@property NSString *logText;
@property NSArray *findings;
@property NSMutableSet *selected;
@property NSMutableArray *editChoices;
@property UIStackView *content;
@property NSArray *plan;
@property(copy) void (^completion)(void);
@end
@implementation StudioRepairPreview
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];TMCEnableLinksInView(self.view);}
- (UIView *)diffBlock:(NSString *)source added:(BOOL)added {
 UIColor *color=added?[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){return traits.userInterfaceStyle==UIUserInterfaceStyleDark?[UIColor colorWithRed:.40 green:.88 blue:.57 alpha:1]:[UIColor colorWithRed:.10 green:.42 blue:.23 alpha:1];}]:[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){return traits.userInterfaceStyle==UIUserInterfaceStyleDark?[UIColor colorWithRed:1 green:.53 blue:.54 alpha:1]:[UIColor colorWithRed:.68 green:.16 blue:.20 alpha:1];}];
 UILabel *caption=Label(added?@"معدلة":@"- قبل التعديل",12,YES);caption.textColor=color;
 UILabel *code=Label(source.length?source:(added?@"(لا محتوى جديد)":@"(جديد هنا، لا أصلي)"),13,NO);code.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];code.numberOfLines=0;code.textColor=color;code.lineBreakMode=NSLineBreakByCharWrapping;code.accessibilityLabel=[NSString stringWithFormat:@"%@，%@",added?@"معدلة":@"قبل تعديل",code.text];
 UIStackView *block=[[UIStackView alloc] initWithArrangedSubviews:@[caption,code]];block.axis=UILayoutConstraintAxisVertical;block.spacing=8;block.layoutMargins=UIEdgeInsetsMake(12,12,12,12);block.layoutMarginsRelativeArrangement=YES;block.backgroundColor=[color colorWithAlphaComponent:.09];block.layer.cornerRadius=10;block.layer.borderWidth=1;block.layer.borderColor=[color colorWithAlphaComponent:.18].CGColor;return block;
}
- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);self.title=@"التغييرات الإيجابية";self.view.backgroundColor=UIColor.systemBackgroundColor;
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"إلغاء" style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"إصلاحات التطبيقات" style:UIBarButtonItemStyleDone target:self action:@selector(apply)];
 UIScrollView *scroll=[UIScrollView new];scroll.alwaysBounceVertical=YES;scroll.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:scroll];
 self.content=[UIStackView new];self.content.axis=UILayoutConstraintAxisVertical;self.content.spacing=16;self.content.translatesAutoresizingMaskIntoConstraints=NO;[scroll addSubview:self.content];
 self.selected=[NSMutableSet new];self.editChoices=[NSMutableArray new];for(NSDictionary *entry in self.plan)for(NSDictionary *edit in entry[@"edits"])[self.selected addObject:edit[@"id"]];
 [self renderChanges];
 [NSLayoutConstraint activateConstraints:@[[scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],[self.content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],[self.content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],[self.content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],[self.content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],[self.content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]]];
}
- (void)toggleChange:(UIButton *)sender{NSDictionary *edit=self.editChoices[sender.tag];NSString *identifier=edit[@"id"];if([self.selected containsObject:identifier])[self.selected removeObject:identifier];else[self.selected addObject:identifier];[sender setImage:[UIImage systemImageNamed:[self.selected containsObject:identifier]?@"checkmark.circle.fill":@"circle"] forState:UIControlStateNormal];self.navigationItem.rightBarButtonItem.enabled=self.selected.count>0;}
- (void)renderChanges {
 UIStackView *content=self.content;
 UILabel *summary=Label([NSString stringWithFormat:@"قابلة للتعويض%luFile",(unsigned long)self.plan.count],15,YES);[content addArrangedSubview:summary];
 UILabel *help=Label(@"التطبيق بعد التدقيق. الأحمر إلى الأصلي، الأخضر إلى المحتوى المعدل. توفير الدعم قبل التغييرات؛ إعادة البناء بعد الإصلاح.",12,NO);help.numberOfLines=0;help.textColor=UIColor.secondaryLabelColor;[content addArrangedSubview:help];
 for(NSDictionary *entry in self.plan){
  UIStackView *file=[UIStackView new];file.axis=UILayoutConstraintAxisVertical;file.spacing=12;file.layoutMargins=UIEdgeInsetsMake(14,12,14,12);file.layoutMarginsRelativeArrangement=YES;file.backgroundColor=UIColor.secondarySystemBackgroundColor;file.layer.cornerRadius=14;
  BOOL config=[entry[@"file"] isEqual:@"MobileCompiler.json"];UILabel *name=Label([NSString stringWithFormat:@"%@ · %@",config?@"التغييرات في تشكيل المشاريع":@"الشفرة المصدرية Modify",entry[@"file"]],14,YES);name.numberOfLines=0;name.lineBreakMode=NSLineBreakByCharWrapping;[file addArrangedSubview:name];
  for(NSDictionary *edit in entry[@"edits"]){
   UIButton *choose=[UIButton buttonWithType:UIButtonTypeSystem];choose.tag=self.editChoices.count;[self.editChoices addObject:edit];[choose setImage:[UIImage systemImageNamed:@"checkmark.circle.fill"] forState:UIControlStateNormal];[choose setTitle:[NSString stringWithFormat:@"%@:: خطوط%@ · %@",edit[@"ruleID"],edit[@"line"],edit[@"ruleName"]] forState:UIControlStateNormal];choose.titleLabel.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];choose.titleLabel.numberOfLines=0;choose.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;choose.accessibilityLabel=choose.titleLabel.text;[choose.heightAnchor constraintGreaterThanOrEqualToConstant:44].active=YES;[choose addTarget:self action:@selector(toggleChange:) forControlEvents:UIControlEventTouchUpInside];[file addArrangedSubview:choose];
   UILabel *reason=Label(edit[@"reason"],12,NO);reason.numberOfLines=0;reason.textColor=UIColor.secondaryLabelColor;[file addArrangedSubview:reason];
   [file addArrangedSubview:[self diffBlock:edit[@"displayBefore"]?:edit[@"before"] added:NO]];[file addArrangedSubview:[self diffBlock:edit[@"displayAfter"]?:edit[@"after"] added:YES]];
   UILabel *source=Label([NSString stringWithFormat:@"مصدر القواعد: \n%@",[edit[@"sources"] componentsJoinedByString:@"\n"]],11,NO);source.numberOfLines=0;source.textColor=UIColor.secondaryLabelColor;source.lineBreakMode=NSLineBreakByCharWrapping;[file addArrangedSubview:source];
  }[content addArrangedSubview:file];
 }
 for(NSDictionary *finding in self.findings){BOOL choice=[finding[@"handling"][@"category"] isEqual:@"choice"];UILabel *advice=Label([NSString stringWithFormat:@"%@ · %@ %@\n%@:: خطوط%@\n%@\nالتوثيق: %@\nالمصدر: %@",choice?@"الخيارات اللازمة":@"التوصيات التشخيصية فقط",finding[@"id"],finding[@"name"],finding[@"file"],finding[@"line"],finding[@"explanation"],[finding[@"validation"][@"status"] isEqual:@"verified"]?@"مختوم":@"المصادقة عليها (لا تغييرات تلقائية)",[finding[@"sources"] componentsJoinedByString:@"\n"]],12,NO);advice.numberOfLines=0;advice.textColor=UIColor.secondaryLabelColor;advice.lineBreakMode=NSLineBreakByCharWrapping;[content addArrangedSubview:advice];}
 self.navigationItem.rightBarButtonItem.enabled=self.selected.count>0;
}

- (void)cancel{[self dismissViewControllerAnimated:YES completion:nil];}
- (void)apply{NSArray *plan=TMCSelectedCompatibilityPlan(self.plan,self.selected);NSUInteger count=0;for(NSDictionary *entry in plan)count+=[entry[@"edits"] count];if(!count)return;UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"إصلاح التطبيقات؟" message:[NSString stringWithFormat:@"Apply the selected%luمنظمات أخرى%luFile. وفر الدعم قبل الطلب إعادة البناء بعد الانتهاء.",(unsigned long)count,(unsigned long)plan.count] preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"إصلاحات التطبيقات" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self applyConfirmed];}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)applyConfirmed{NSArray *selected=TMCSelectedCompatibilityPlan(self.plan,self.selected);void (^apply)(void)=^{TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"يرجى إعادة برمجة الاستعادة في وقت لاحق..");self.navigationItem.rightBarButtonItem.enabled=YES;return;}NSError *error=nil;if(!TMCRecordRepairContext(self.root,self.diagnostics,self.logText,&error)||!TMCApplyCompatibilityPlan(self.root,selected,&error)){Message(self,@"Fix Not Used",error.localizedDescription);self.navigationItem.rightBarButtonItem.enabled=YES;return;}MarkSaved(self.root);[self dismissViewControllerAnimated:YES completion:self.completion];};if([[TMCGitPreferences effective:self.root][@"protect"] boolValue]&&[NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:@".git"]]){self.navigationItem.rightBarButtonItem.enabled=NO;dispatch_async(TMCGitService.queue,^{dispatch_sync(dispatch_get_main_queue(),^{TMCGitLease *transaction __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!transaction){self.navigationItem.rightBarButtonItem.enabled=YES;Message(self,@"(جيت) يجهز",@"حاول مرة أخرى لاحقاً.");return;}TMCGitService *git=[[TMCGitService alloc] initWithRoot:self.root];NSError *error=nil;NSString *checkpoint=[git checkpoint:@"قبل إصلاح التوافق" error:&error];if(!checkpoint){self.navigationItem.rightBarButtonItem.enabled=YES;Message(self,@"نقطة التفتيش لم تُنشأ قبل الإصلاح",error.localizedDescription);return;}apply();});});}else apply();}
@end

@interface StudioDiagnostics : UITableViewController <UIDocumentPickerDelegate>
@property NSString *root;
@property(copy) void (^repairCompletion)(void);
@property NSArray *items;
@property NSString *logText;
@property UIBarButtonItem *scanButton;
@property(copy) void (^selection)(NSDictionary *);
@end
@implementation StudioDiagnostics
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path{TMCEnableLinksInView(cell);}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];TMCEnableLinksInView(self.view);}
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"عمليات تشخيص المباني";UIBarButtonItem *log=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"doc.text.magnifyingglass"] style:UIBarButtonItemStylePlain target:self action:@selector(fullLog)];log.accessibilityLabel=@"اللغم الكامل";UIBarButtonItem *repair=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"wand.and.stars"] style:UIBarButtonItemStylePlain target:self action:@selector(repair)];repair.accessibilityLabel=@"إعادة التأهيل الذاتي";repair.enabled=self.root.length>0;self.navigationItem.rightBarButtonItems=@[log,repair];UIBarButtonItem *undo=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.uturn.backward"] style:UIBarButtonItemStylePlain target:self action:@selector(undoRepair)];undo.accessibilityLabel=@"التصليحات السابقة";undo.enabled=self.root.length&&[NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:@".studio-repair-backup.json"]];self.scanButton=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.shield"] style:UIBarButtonItemStylePlain target:self action:@selector(scanRisks)];self.scanButton.accessibilityLabel=@"مسح دليلي للمخاطر الجارية";self.scanButton.enabled=self.root.length>0;self.toolbarItems=@[undo,[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],self.scanButton];if(!self.items.count){UILabel *empty=Label(@"\n لا يبني التشخيصات بعد.",14,NO);empty.textAlignment=NSTextAlignmentCenter;empty.textColor=UIColor.secondaryLabelColor;self.tableView.backgroundView=empty;}}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];[self.navigationController setToolbarHidden:NO animated:animated];}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point{NSDictionary *diagnostic=self.items[indexPath.row];NSString *text=[NSString stringWithFormat:@"%@:%@:%@\n%@",diagnostic[@"file"]?:diagnostic[@"path"],diagnostic[@"line"],diagnostic[@"column"],diagnostic[@"message"]];return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested){return [UIMenu menuWithChildren:@[[UIAction actionWithTitle:@"لا يمكن فتح رسالة" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *action){UIPasteboard.generalPasteboard.string=text;}]]];}];}
- (void)scanRisks{self.scanButton.enabled=NO;dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSArray *risks=TFRuntimeRisks(self.root);dispatch_async(dispatch_get_main_queue(),^{self.scanButton.enabled=YES;NSMutableArray *base=[NSMutableArray new];for(NSDictionary *d in self.items)if(!d[@"automaticFix"])[base addObject:d];self.items=base;[self.tableView reloadData];if(!risks.count){Message(self,@"اكتمل المسح",@"No current three types of inspiration risks were identified؛ This result does not represent running validation pass. نطاق التفتيش: KVC block، تحويل القوة، البحث عن درجة الديناميكية. التعليق والتسلسل تجاهل؛ قد تفوت أو تفوت التعابير المعقدة. التوصيات فقط، لا تعدل تلقائيا.");return;}NSMutableArray *merged=[NSMutableArray new];for(NSDictionary *item in self.items)if(!item[@"automaticFix"])[merged addObject:item];[merged addObjectsFromArray:risks];self.items=merged;self.tableView.backgroundView=nil;[self.tableView reloadData];Message(self,@"فحص المخاطر",@"Discoveries are only manual recommendations and may be misreported؛ Click to location الشفرة المصدرية. لا تغير تلقائياً التوقيع أو منطق العمل.");});});}
- (void)repair{NSArray *plan=TMCCompatibilityPlan(self.root,self.items);NSArray *findings=TMCCompatibilityFindings(self.root,self.items);if(!plan.count&&!findings.count){Message(self,@"لا يوجد شيء محدد",@"التشخيص الحالي لا يطابق التصليح المتحقق منه أو التوصية. أُعيد بناؤها بعد تغيير الشفرة المصدرية؛ السجل الكامل لا يزال متاحا.");return;}StudioRepairPreview *preview=[StudioRepairPreview new];preview.root=self.root;preview.plan=plan;preview.findings=findings;preview.diagnostics=self.items;preview.logText=self.logText;__weak typeof(self) weak=self;preview.completion=^{if(weak.repairCompletion)weak.repairCompletion();weak.toolbarItems.firstObject.enabled=YES;Message(weak,@"التطبيق الإيجابي",@"رجوع Rebuild. وبمجرد الانتهاء من أعمال التشييد، يمكن النظر إلى ما قبل التشخيص وما بعده في السجلات المناسبة.");};UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:preview];nav.modalPresentationStyle=UIModalPresentationPageSheet;nav.sheetPresentationController.detents=@[UISheetPresentationControllerDetent.mediumDetent,UISheetPresentationControllerDetent.largeDetent];nav.sheetPresentationController.selectedDetentIdentifier=UISheetPresentationControllerDetentIdentifierLarge;nav.sheetPresentationController.prefersGrabberVisible=YES;[self presentViewController:nav animated:YES completion:nil];}
- (void)undoRepair{UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"تأكيد سحب آخر إصلاح.؟" message:@"ستعاد الوثائق المتصلة بالإصلاحات السابقة. وإذا كانت هناك أي تغييرات لاحقة في الوثيقة، سيتم تعليق الانسحاب للحفاظ على تغييرك.. إعادة البناء عند الانسحاب." preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"الاسترداد" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){[self undoRepairConfirmed];}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)undoRepairConfirmed{TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"الرجاء سحب الإصلاحات في وقت لاحق..");return;}NSError *error=nil;if(!TMCUndoCompatibilityRepair(self.root,&error)){Message(self,@"لم يكتمل الانسحاب",error.localizedDescription);return;}MarkSaved(self.root);if(self.repairCompletion)self.repairCompletion();self.toolbarItems.firstObject.enabled=NO;Message(self,@"آخر إصلاح",@"الشفرة المصدريةاستعادة،رجاء إعادة بناء.");}
- (void)fullLog{StudioText *v=[StudioText new];v.title=@"كامل قطاع البناء";v.content=self.logText?:@"لا سجل";[self presentViewController:[[TMCNavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section{return self.items.count;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)index{NSDictionary *d=self.items[index.row];UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];c.textLabel.text=d[@"message"];c.textLabel.font=[UIFont systemFontOfSize:12];c.textLabel.numberOfLines=3;c.detailTextLabel.text=[d[@"line"] integerValue]>0?[NSString stringWithFormat:@"%@ · %@:%@:%@",d[@"severity"],[(d[@"file"]?:d[@"path"]) lastPathComponent],d[@"line"],d[@"column"]]:[NSString stringWithFormat:@"%@. سجل كامل",d[@"path"]?:@"مرحلة البناء"];c.detailTextLabel.font=[UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];c.imageView.image=[UIImage systemImageNamed:[d[@"severity"] containsString:@"error"]?@"xmark.octagon.fill":@"exclamationmark.triangle.fill"];c.imageView.tintColor=[d[@"severity"] containsString:@"error"]?UIColor.systemRedColor:UIColor.systemOrangeColor;c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{NSDictionary *d=self.items[i.row];[self.navigationController popViewControllerAnimated:YES];void (^jump)(void)=^{if(self.selection)self.selection(d);};id<UIViewControllerTransitionCoordinator> transition=self.navigationController.transitionCoordinator;if(transition)[transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){if(!context.isCancelled)jump();}];else dispatch_async(dispatch_get_main_queue(),jump);}
@end

@interface StudioProjectSettings : UITableViewController
@property NSString *root;
@property NSMutableArray<UITextField *> *fields;
@property UISwitch *packageSwitch;
@property NSString *filterName;
@property NSArray *acceptedValues;
@property NSDictionary *originalFilter;
@property BOOL ambiguousFilter;
@property(copy) void (^completion)(void);
@end
@implementation StudioProjectSettings
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path{TMCEnableLinksInView(cell);}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];TMCEnableLinksInView(self.view);}
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"إعدادات المشروع";NSDictionary *config=Config(self.root);NSString *invalid=ValidateProjectOptions(self.root,NO);if(invalid){config=@{};self.navigationItem.rightBarButtonItem.enabled=NO;dispatch_async(dispatch_get_main_queue(),^{Message(self,@"يرجى تعديل تشكيلة المشروع أولا.",invalid);});}NSString *control=[NSString stringWithContentsOfFile:[self.root stringByAppendingPathComponent:@"control"] encoding:NSUTF8StringEncoding error:nil]?:@"";NSMutableDictionary *meta=[NSMutableDictionary new];for(NSString *line in [control componentsSeparatedByString:@"\n"]){NSRange colon=[line rangeOfString:@":"];if(colon.location!=NSNotFound)meta[[line substringToIndex:colon.location]]=[[line substringFromIndex:colon.location+1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];}for(NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root error:nil])if([f.pathExtension isEqual:@"plist"]){if(self.filterName){self.filterName=nil;self.ambiguousFilter=YES;break;}self.filterName=f;}
 if(self.filterName){id filter=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[self.root stringByAppendingPathComponent:self.filterName]] options:0 format:nil error:nil];if([filter isKindOfClass:NSDictionary.class])self.originalFilter=filter;}
 id filterBody=self.originalFilter[@"Filter"];id bundles=[filterBody isKindOfClass:NSDictionary.class]?filterBody[@"براندلز"]:nil;NSString *target=[bundles isKindOfClass:NSArray.class]?[bundles componentsJoinedByString:@", "]:@"";
 NSArray *values=@[ProjectName(self.root),config[@"productName"]?:@"MobileTweak",meta[@"التعبئة"]?:@"com.example.mobiletweak",meta[@"Version"]?:@"1.0.0",meta[@"صاحب البلاغ"]?:@"المطور",meta[@"الوصف"]?:@"Built on iPhone",target,[OptimizationLevels() containsObject:config[@"optimization"]]?config[@"optimization"]:@"",[config[@"frameworks"] componentsJoinedByString:@", "]?:@"Foundation, UIKit",[config[@"libraries"] componentsJoinedByString:@", "]?:@"",[config[@"includeDirectories"] componentsJoinedByString:@", "]?:@"",[config[@"defines"] componentsJoinedByString:@", "]?:@"",config[@"prefixHeader"]?:@""];
 self.fields=[NSMutableArray new];for(NSString *value in values){UITextField *field=[UITextField new];field.text=value;field.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];field.autocorrectionType=UITextAutocorrectionTypeNo;field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.clearButtonMode=UITextFieldViewModeWhileEditing;[self.fields addObject:field];}self.acceptedValues=[self.fields valueForKey:@"text"];self.packageSwitch=[UISwitch new];self.packageSwitch.on=config[@"package"]?[config[@"package"] boolValue]:YES;

}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 3;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return s==0?2:s==1?6:6;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return @[@"الهندسة والمنتجات",@"&quot; هدف الطرد &quot;",@"الخيارات التجميعية"][s];}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return s==0?@"اسم عرض المشروع؛ اسم الإنتاج بالإنكليزية، الأرقام، النقاط، العنوان، يضاف علامة أو خط قصير.":s==1?@"عدد من الأهداف؛ مفاتيح التصفية الأخرى تحتفظ الأصلية. Build Switches، نوع الحزمة واللقب للدخول إلى مشاريع البناء؛ الخيارات غير المكتشفة.":@"List separated by a commas. SDK، الحد الأدنى للنظام version and package type selected in the project build settings. يمكن للتشكيل المتقدم أن يحرر MobileCompiler.js على.";}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];if(i.section==1&&i.row==5){cell.textLabel.text=@"نوع واسم المنتج";cell.textLabel.font=[UIFont systemFontOfSize:13];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}NSInteger index=i.section==0?i.row:i.section==1?i.row+2:i.row+7;NSArray *captions=@[@"اسم المشروع",@"اسم المنتج",@"تحديد الحزمة",@"الفصل",@"صاحب البلاغ",@"الوصف",@"الهوية المستهدفة",@"تحقيق الاستخدام الأمثل للبرامج",@"الأطر",@"المكتبات",@"دليل",@"ماكروز",@"Prefix Header"];
 {cell.textLabel.text=captions[index];cell.textLabel.font=[UIFont systemFontOfSize:13 weight:UIFontWeightMedium];UILabel *summary=Label([self.fields[index].text length]?(index==7?OptimizationName(self.fields[index].text):self.fields[index].text):index==7?[@"اتبع العالم" stringByAppendingString:OptimizationName(GlobalOptimization())]:@"غير محدد",12,NO);summary.textColor=UIColor.secondaryLabelColor;summary.numberOfLines=2;summary.lineBreakMode=NSLineBreakByTruncatingTail;UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[Label(captions[index],11,YES),summary]];cell.textLabel.text=nil;stack.axis=UILayoutConstraintAxisVertical;stack.spacing=7;stack.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:stack];[NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],[stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:12],[stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-12]]];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index{[table deselectRowAtIndexPath:index animated:YES];if(!(index.section==1&&index.row==5)){NSUInteger field=index.section==0?index.row:index.section==1?index.row+2:index.row+7;if(field==7){StudioOptimizationPicker *picker=[[StudioOptimizationPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];picker.project=YES;picker.selected=self.fields[7].text;picker.symbolPolicy=Config(self.root)[@"symbolPolicy"];__weak typeof(self) weak=self;picker.symbolCompletion=^(NSString *value){NSMutableDictionary *config=[Config(weak.root) mutableCopy];if(value.length)config[@"symbolPolicy"]=value;else[config removeObjectForKey:@"symbolPolicy"];NSError *error=nil;if(!JSONWrite(config,[weak.root stringByAppendingPathComponent:@"MobileCompiler.json"],&error)){Message(weak,@"أنقذوا فشل",error.localizedDescription);return NO;}return YES;};picker.completion=^(NSString *value){weak.fields[7].text=value;[weak saveChanges];[weak.tableView reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];};[self.navigationController pushViewController:picker animated:YES];return;}StudioValueEditor *editor=[StudioValueEditor new];editor.title=@[@"اسم المشروع",@"اسم المنتج",@"تحديد الحزمة",@"الفصل",@"صاحب البلاغ",@"الوصف",@"الهوية المستهدفة",@"تحقيق الاستخدام الأمثل للبرامج",@"الأطر",@"المكتبات",@"دليل",@"ماكروز",@"Prefix Header"][field];editor.value=self.fields[field].text;editor.helpText=@"التحقق والإنقاذ الآلي بعد انتهاء المرحلة؛ يمكن استكمال القائمة حسب الخط أو فصلها عن طريق الاتصال.";__weak typeof(self) weak=self;editor.completion=^(NSString *value){NSString *clean=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(field==6||(field>=8&&field<=11))clean=[[clean componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@", "];weak.fields[field].text=clean;[weak saveChanges];[weak.tableView reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];};UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:editor];nav.modalPresentationStyle=UIModalPresentationPageSheet;nav.sheetPresentationController.detents=@[UISheetPresentationControllerDetent.mediumDetent,UISheetPresentationControllerDetent.largeDetent];nav.sheetPresentationController.prefersGrabberVisible=YES;[self presentViewController:nav animated:YES completion:nil];return;}if(index.section==1&&index.row==5){StudioBuildPreferences *settings=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];settings.root=self.root;[self.navigationController pushViewController:settings animated:YES];}}
- (BOOL)persistProject{NSString *invalid=ValidateProject(self.root);if(invalid){Message(self,@"يرجى تعديل تشكيلة المشروع أولا.",invalid);return NO;}TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"الرجاء توفير إعدادات المشروع في وقت لاحق.");return NO;}[self.view endEditing:YES];self.packageSwitch.on=[TMCEffectiveBuildOptions(Config(self.root),NSUserDefaults.standardUserDefaults)[@"package"] boolValue];NSMutableArray *values=[NSMutableArray new];for(UITextField *f in self.fields)[values addObject:[f.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]?:@""];
 NSRegularExpression *binary=[NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9_][A-Za-z0-9_.+\\-]{0,63}$" options:0 error:nil];if(!NameOK(values[0])||![binary numberOfMatchesInString:values[1] options:0 range:NSMakeRange(0,[values[1] length])]){Message(self,@"الشكل الخاطئ",@"يرجى التحقق من اسم المشروع واسم المنتج..");return NO;}
 for(NSString *v in values)if([v rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound){Message(self,@"الخطأ في الشكل الميداني",@"رجاءً أزيلي كلمة إستراحة أو سيطرة من الحقل.");return NO;}
 NSArray *(^list)(NSString *)=^NSArray *(NSString *v){NSMutableArray *result=[NSMutableArray new];for(NSString *part in [v componentsSeparatedByString:@","]){NSString *clean=[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];if(clean.length)[result addObject:clean];}return result;};
 NSMutableDictionary *c=[Config(self.root) mutableCopy];c[@"name"]=values[0];c[@"productName"]=values[1];if([values[7] length]&&![OptimizationLevels() containsObject:values[7]]){Message(self,@"المستوى الخاطئ من التفكير",@"مختارة من المستويات الأمثل.");return NO;}if([values[7] length])c[@"optimization"]=values[7];else[c removeObjectForKey:@"optimization"];for(NSUInteger i=0;i<4;i++)c[@[@"frameworks",@"libraries",@"includeDirectories",@"defines"][i]]=list(values[i+8]);if([values[12] length]){if(!Child(self.root,values[12])){Message(self,@"طريق خاطئ",@"(بريفيكس) يجب أن يكون في دليل المشروع الداخلي");return NO;}c[@"prefixHeader"]=values[12];}else[c removeObjectForKey:@"prefixHeader"];
 NSMutableDictionary<NSString *,NSData *> *writes=[NSMutableDictionary new];NSError *error=nil;writes[@"MobileCompiler.json"]=[NSJSONSerialization dataWithJSONObject:c options:NSJSONWritingPrettyPrinted error:&error];
 BOOL hasControl=[NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:@"control"]];
 if(self.packageSwitch.on||hasControl||self.filterName){if(self.ambiguousFilter){Message(self,@"تشكيلة الملفات غير واضحة",@"الدليل الجذري للمشروع يحتوي على عدة قوائم يرجى التحقق أولا في قائمة الملفات وإنقاذ قائمة مرشحين فقط قبل توفير الطرود.");return NO;}NSRegularExpression *pkg=[NSRegularExpression regularExpressionWithPattern:@"^[a-z0-9][a-z0-9+.-]+$" options:0 error:nil];if(![pkg numberOfMatchesInString:values[2] options:0 range:NSMakeRange(0,[values[2] length])]||![values[3] length]||(self.packageSwitch.on&&!list(values[6]).count)){Message(self,@"معلومات التعبئة غير كاملة",@"يرجى ملء بطاقة تعريف صحيحة.، الشكل والهوية المستهدفة.");return NO;}
 if(self.packageSwitch.on||hasControl){NSMutableDictionary *updates=[@{@"التعبئة":values[2],@"الاسم":values[0],@"Version":values[3],@"صاحب البلاغ":values[4],@"الوصف":values[5]} mutableCopy];NSString *old=[NSString stringWithContentsOfFile:[self.root stringByAppendingPathComponent:@"control"] encoding:NSUTF8StringEncoding error:nil];NSMutableArray *lines=[NSMutableArray new];BOOL replacing=NO;for(NSString *line in [old?:@"" componentsSeparatedByString:@"\n"]){if(([line hasPrefix:@" "]||[line hasPrefix:@"\t"])&&replacing)continue;NSRange colon=[line rangeOfString:@":"];NSString *key=colon.location!=NSNotFound?[line substringToIndex:colon.location]:nil;replacing=key&&updates[key];if(replacing){[lines addObject:[NSString stringWithFormat:@"%@: %@",key,updates[key]]];[updates removeObjectForKey:key];}else if(line.length)[lines addObject:line];}for(NSString *key in updates)[lines addObject:[NSString stringWithFormat:@"%@: %@",key,updates[key]]];if(!old.length){[lines addObject:@"الهندسة المعمارية"];[lines addObject:[@"متعهد:" stringByAppendingString:values[4]]];[lines addObject:@"القسم: توايك"];}writes[@"control"]=[[[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];}
 if(self.packageSwitch.on||self.filterName){NSMutableDictionary *filter=[self.originalFilter mutableCopy]?:[NSMutableDictionary new];id existing=filter[@"Filter"];NSMutableDictionary *body=[existing isKindOfClass:NSDictionary.class]?[existing mutableCopy]:[NSMutableDictionary new];body[@"براندلز"]=list(values[6]);filter[@"Filter"]=body;NSString *filename=self.filterName?:@"filter.plist";writes[filename]=[NSPropertyListSerialization dataWithPropertyList:filter format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];}}
 if(error){Message(self,@"المبيتات تنقذ",error.localizedDescription);return NO;}NSMutableDictionary *backup=[NSMutableDictionary new];NSMutableArray *written=[NSMutableArray new];for(NSString *name in writes){NSString *path=[self.root stringByAppendingPathComponent:name];backup[name]=[NSData dataWithContentsOfFile:path]?:NSNull.null;if(![writes[name] writeToFile:path options:NSDataWritingAtomic error:&error])break;[written addObject:name];}if(error){for(NSString *name in written){NSString *path=[self.root stringByAppendingPathComponent:name];if(backup[name]==NSNull.null)[NSFileManager.defaultManager removeItemAtPath:path error:nil];else[backup[name] writeToFile:path atomically:YES];}Message(self,@"المبيتات تنقذ",error.localizedDescription);return NO;}MarkSaved(self.root);if(self.completion)self.completion();return YES;}
- (void)saveChanges{NSArray *before=self.acceptedValues;if([self persistProject]){self.acceptedValues=[self.fields valueForKey:@"text"];self.title=ProjectName(self.root);}else if(before.count==self.fields.count){for(NSUInteger i=0;i<before.count;i++)self.fields[i].text=before[i];[self.tableView reloadData];}}
- (void)commit{[self saveChanges];}

@end

// Paint line numbers in the text view itself: text and numbers share one
// scrolling coordinate system and one keyboard/layout animation transaction.
@interface StudioGutter : UIView
@property(weak) UITextView *textView;
@property NSDictionary<NSNumber *,NSString *> *issues;
@property TMCLineIndex *index;
- (void)drawLineNumbers;
@end
@implementation StudioGutter
- (void)setNeedsDisplay{[super setNeedsDisplay];[self.textView setNeedsDisplay];}
- (void)setHidden:(BOOL)hidden{[super setHidden:hidden];[self.textView setNeedsDisplay];}
- (void)drawLineNumbers {
 UITextView *v=self.textView;if(!v)return;
 NSLayoutManager *lm=v.layoutManager;NSTextContainer *tc=v.textContainer;
 CGFloat left=CGRectGetMinX(v.bounds);
 [UIColor.systemBackgroundColor setFill];UIRectFill(CGRectMake(left,CGRectGetMinY(v.bounds),44,CGRectGetHeight(v.bounds)));
 CGRect visible=CGRectMake(0,MAX(0,v.contentOffset.y-v.textContainerInset.top),v.bounds.size.width,v.bounds.size.height);
 NSRange glyphs=[lm glyphRangeForBoundingRect:visible inTextContainer:tc];
 NSString *text=lm.textStorage.string;NSDictionary *attrs=@{NSFontAttributeName:[UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.secondaryLabelColor};
 __block NSUInteger line=1;
 NSUInteger start=glyphs.length?[lm characterIndexForGlyphAtIndex:glyphs.location]:0;
 if(!text.length){[@"1" drawAtPoint:CGPointMake(left+20,v.textContainerInset.top) withAttributes:attrs];return;}
 line=[self.index lineAt:start];
 [lm enumerateLineFragmentsForGlyphRange:glyphs usingBlock:^(CGRect fragment,CGRect used,NSTextContainer *container,NSRange range,BOOL *stop){
  NSUInteger c=[lm characterIndexForGlyphAtIndex:range.location];
  line=[self.index lineAt:c];
  BOOL first=c==0||(c<=text.length&&[text characterAtIndex:c-1]=='\n');
  if(first){NSString *severity=self.issues[@(line)];if(severity){UIColor *ink=[severity containsString:@"error"]?UIColor.systemRedColor:UIColor.systemOrangeColor;[ink setFill];[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(left+4,fragment.origin.y+v.textContainerInset.top+5,5,5)] fill];}NSString *n=[NSString stringWithFormat:@"%lu",(unsigned long)line];CGFloat width=[n sizeWithAttributes:attrs].width;[n drawAtPoint:CGPointMake(left+34-width,fragment.origin.y+v.textContainerInset.top+2) withAttributes:attrs];}
 }];
 NSRange visibleCharacters=[lm characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
 if(NSMaxRange(visibleCharacters)>=text.length&&[text hasSuffix:@"\n"]){CGRect extra=lm.extraLineFragmentRect;NSUInteger total=self.index.starts.count;NSString *n=[NSString stringWithFormat:@"%lu",(unsigned long)total];[n drawAtPoint:CGPointMake(left+34-[n sizeWithAttributes:attrs].width,extra.origin.y+v.textContainerInset.top+2) withAttributes:attrs];}
 [UIColor.separatorColor setStroke];UIBezierPath *b=[UIBezierPath bezierPath];[b moveToPoint:CGPointMake(left+42,CGRectGetMinY(v.bounds))];[b addLineToPoint:CGPointMake(left+42,CGRectGetMaxY(v.bounds))];b.lineWidth=.5;[b stroke];
}
@end

// Display-only diagnostic highlight: no attributed text edits or glyph reflow.
@interface StudioDiagnosticLayoutManager : NSLayoutManager
@property(nonatomic) NSRange flashRange;
@end
@implementation StudioDiagnosticLayoutManager
- (void)setFlashRange:(NSRange)range{NSRange old=_flashRange;_flashRange=range;NSUInteger length=self.textStorage.length;if(old.length&&NSMaxRange(old)<=length)[self invalidateDisplayForCharacterRange:old];if(range.length&&NSMaxRange(range)<=length)[self invalidateDisplayForCharacterRange:range];}
- (void)drawBackgroundForGlyphRange:(NSRange)glyphs atPoint:(CGPoint)origin{
 if(self.flashRange.length&&NSMaxRange(self.flashRange)<=self.textStorage.length){NSRange marked=[self glyphRangeForCharacterRange:self.flashRange actualCharacterRange:NULL];NSRange visible=NSIntersectionRange(marked,glyphs);if(visible.length){[[UIColor.systemYellowColor colorWithAlphaComponent:.30] setFill];[self enumerateLineFragmentsForGlyphRange:visible usingBlock:^(CGRect fragment,CGRect used,NSTextContainer *container,NSRange line,BOOL *stop){CGRect r=CGRectOffset(fragment,origin.x,origin.y);UIRectFill(r);}];}}
 [super drawBackgroundForGlyphRange:glyphs atPoint:origin];
}
@end

// Explicit TextKit 1 layout matches the geometry used by line numbers and
// diagnostics. Avoid UITextView's lazy switch from TextKit 2 during drawing.
@interface StudioCodeTextView : UITextView
@property StudioGutter *lineNumbers;
@property NSUInteger pasteRevision;
@end
@implementation StudioCodeTextView
// UIKit reveals the end of a multiline paste. Anchor its insertion point instead,
// then finish layout before restoring so TextKit 1 cannot apply a stale estimate.
- (void)paste:(id)sender{
 NSString *plain=UIPasteboard.generalPasteboard.string;if(!plain){[super paste:sender];return;}
 NSUInteger revision=++self.pasteRevision;NSUInteger anchor=MIN(self.selectedRange.location,self.text.length);
 UITextPosition *position=[self positionFromPosition:self.beginningOfDocument offset:anchor];
 CGRect caret=[self caretRectForPosition:position];CGPoint offset=self.contentOffset;
 [self insertText:plain];
 NSRange selection=self.selectedRange;NSString *text=self.text;
 void (^restore)(void)=^{
  if(self.pasteRevision!=revision||self.dragging||self.decelerating||self.tracking||!NSEqualRanges(self.selectedRange,selection)||![self.text isEqual:text])return;
  [self.layoutManager ensureLayoutForBoundingRect:CGRectMake(0,0,self.bounds.size.width,MAX(0,offset.y)+self.bounds.size.height) inTextContainer:self.textContainer];[self layoutIfNeeded];
  UITextPosition *at=[self positionFromPosition:self.beginningOfDocument offset:MIN(anchor,self.text.length)];
  CGRect current=[self caretRectForPosition:at];CGFloat y=offset.y+current.origin.y-caret.origin.y;
  y=MAX(-self.adjustedContentInset.top,MIN(y,MAX(-self.adjustedContentInset.top,self.contentSize.height-self.bounds.size.height+self.adjustedContentInset.bottom)));
  [self setContentOffset:CGPointMake(offset.x,y) animated:NO];
 };
 restore();dispatch_async(dispatch_get_main_queue(),restore);
}
- (CGSize)intrinsicContentSize{return CGSizeMake(UIViewNoIntrinsicMetric,UIViewNoIntrinsicMetric);}
- (void)drawRect:(CGRect)rect{[super drawRect:rect];if(!self.lineNumbers.hidden)[self.lineNumbers drawLineNumbers];}
- (void)setContentOffset:(CGPoint)offset{[super setContentOffset:offset];[self setNeedsDisplay];}
- (void)layoutSubviews{CGRect previous=self.bounds;[super layoutSubviews];if(!CGRectEqualToRect(previous,self.bounds))[self setNeedsDisplay];}
@end

@interface UIViewController (TFAIWorkspaceActions)
- (void)background;
- (BOOL)save;
@end
static void OpenLinuxProjectTerminal(UIViewController *host,NSString *root){
 NSString *scope=TFAIProjectID(root);if(!scope)return;
 NSArray *sessions=[TFAISessions sessions:scope];
 if(!sessions.count){NSMutableDictionary *fresh=[TFAISessions create:scope title:@"تطوير المشاريع"];fresh[@"projectName"]=ProjectName(root);fresh[@"projectRoot"]=root;fresh[@"storageProjectID"]=scope;NSError *error=nil;if(![TFAISessions save:fresh project:scope error:&error]){Message(host,@"الدورة التي لم تُنشأ",error.localizedDescription);return;}[TFAIISHRuntime.shared configureSessionTitle:fresh[@"title"] session:fresh[@"id"]];[host.navigationController pushViewController:TFAIISHTerminalControllerWithRoot(fresh[@"id"],root) animated:YES];return;}
 if(sessions.count==1){[TFAIISHRuntime.shared configureSessionTitle:sessions.firstObject[@"title"] session:sessions.firstObject[@"id"]];[host.navigationController pushViewController:TFAIISHTerminalControllerWithRoot(sessions.firstObject[@"id"],root) animated:YES];return;}
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"الدورة النهائية للمشاريع المختارة" message:@"Share Linux files and processes with this محادثة الذكاء الاصطناعي. The original project document is still imported and verified through a copy Write return.." preferredStyle:UIAlertControllerStyleActionSheet];
 for(NSDictionary *record in sessions){[sheet addAction:[UIAlertAction actionWithTitle:record[@"title"]?:@"الجلسة غير المسماة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[TFAIISHRuntime.shared configureSessionTitle:record[@"title"] session:record[@"id"]];[host.navigationController pushViewController:TFAIISHTerminalControllerWithRoot(record[@"id"],root) animated:YES];}]];}
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=host.view;sheet.popoverPresentationController.sourceRect=CGRectMake(host.view.bounds.size.width-50,host.view.safeAreaInsets.top,1,1);[host presentViewController:sheet animated:YES completion:nil];

}
#include "ProjectWorkspace.inc"

@interface StudioEditor : UIViewController <UITextViewDelegate>
@property NSString *root;
@property NSString *filename;
@property UITextView *editor;
@property UILabel *saved;
@property UIButton *logButton;
@property UILabel *logTitle;
@property UILabel *logDetail;
@property UIImageView *logIcon;
@property UILabel *language;
@property UILabel *position;
@property UILabel *sdkLabel;
@property StudioGutter *gutter;
@property(copy) void (^initialSyntaxReady)(void);
@property TMCLogTransition *logTransition;
@property BOOL highlighting;
@property NSUInteger syntaxRevision;
@property NSArray *fileDiagnostics;
@property NSArray *cachedDiagnostics;
@property NSString *diagnosticsStamp;
@property NSString *diagnosticSource;
@property NSRange jumpRange;
@property NSDictionary *pendingDiagnostic;
@property NSUInteger jumpRevision;
@property UILabel *diagnosticHint;
@property NSUInteger searchOffset;
@property NSString *searchQuery;
@property NSString *replacement;
@property UISegmentedControl *tabs;
@property UIScrollView *tabScroll;
@property UIStackView *tabRow;
@property NSMutableArray<NSString *> *opened;
@property UIStackView *layout;
@property UIButton *dismissKeyboardItem;
@property UIView *consolePanel;
@property UIView *statusPanel;
@property UIView *metadataPanel;
@property CompilerController *engine;
@property(weak) UINavigationController *aiNavigation;
@property NSTimer *timer;
@property BOOL dirty;
@property NSData *loadedData;
@property NSDictionary *pendingDraft;
@property BOOL conflictPending;
@property NSMutableDictionary *documentPositions;
@property NSProgress *snapshotProgress;
@property NSString *queuedBuildID;
@property UIScrollView *symbolScroll;
@property dispatch_queue_t draftQueue;
@property BOOL followingLog;
@property UIButton *logBottomButton;
@property BOOL busy;
@property BOOL fullLog;
@property BOOL keyboardVisible;
@property BOOL editorVisible;
@property BOOL syntaxDeferred;
@property BOOL logVisible;
@property UIButton *logToggleItem;
@property UIButton *closeAllButton;
@property UITextView *logView;
@property(weak) StudioText *logController;
@property NSString *snapshot;
@end
@implementation StudioEditor
- (void)viewDidLoad { [super viewDidLoad];ApplyTheme(self);self.title=ProjectName(self.root);self.view.backgroundColor=UIColor.systemBackgroundColor;self.engine=[CompilerController new];[self.engine loadViewIfNeeded];self.engine.importedProject=self.root;self.engine.lastBuild=nil;NSString *previousBuild=[NSUserDefaults.standardUserDefaults stringForKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];if(previousBuild)self.engine.lastBuild=[Docs() stringByAppendingPathComponent:previousBuild];self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"house"] style:UIBarButtonItemStylePlain target:self action:@selector(home)];self.navigationItem.rightBarButtonItems=@[[self makeBuildButton],[self makeTerminalButton],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:self action:@selector(files)],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(menu)]];
 UIStackView *s=Stack(self.view);self.layout=s;s.spacing=0;[NSLayoutConstraint activateConstraints:@[[s.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:0],[s.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:0],[s.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:0],[s.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:0]]];
 self.documentPositions=[NSMutableDictionary new];self.draftQueue=dispatch_queue_create("studio.draft",DISPATCH_QUEUE_SERIAL);self.opened=[NSMutableArray new];self.tabScroll=[UIScrollView new];self.tabScroll.showsHorizontalScrollIndicator=NO;self.tabRow=[[UIStackView alloc] initWithFrame:CGRectZero];self.tabRow.axis=UILayoutConstraintAxisHorizontal;self.tabRow.spacing=0;self.tabRow.translatesAutoresizingMaskIntoConstraints=NO;[self.tabScroll addSubview:self.tabRow];[NSLayoutConstraint activateConstraints:@[[self.tabRow.leadingAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.leadingAnchor],[self.tabRow.trailingAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.trailingAnchor],[self.tabRow.topAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.topAnchor],[self.tabRow.bottomAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.bottomAnchor],[self.tabRow.heightAnchor constraintEqualToAnchor:self.tabScroll.frameLayoutGuide.heightAnchor],[self.tabScroll.heightAnchor constraintEqualToConstant:44]]];UIView *tabBar=[UIView new];[tabBar.heightAnchor constraintEqualToConstant:44].active=YES;[s addArrangedSubview:tabBar];self.tabScroll.translatesAutoresizingMaskIntoConstraints=NO;[tabBar addSubview:self.tabScroll];self.closeAllButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.closeAllButton setImage:[UIImage systemImageNamed:@"xmark.square"] forState:UIControlStateNormal];self.closeAllButton.accessibilityLabel=@"اغلقوا جميع المتاجر";self.closeAllButton.tintColor=UIColor.secondaryLabelColor;self.closeAllButton.translatesAutoresizingMaskIntoConstraints=NO;[self.closeAllButton addTarget:self action:@selector(closeAllFiles) forControlEvents:UIControlEventTouchUpInside];[tabBar addSubview:self.closeAllButton];[NSLayoutConstraint activateConstraints:@[[self.tabScroll.leadingAnchor constraintEqualToAnchor:tabBar.leadingAnchor],[self.tabScroll.topAnchor constraintEqualToAnchor:tabBar.topAnchor],[self.tabScroll.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor],[self.tabScroll.trailingAnchor constraintEqualToAnchor:self.closeAllButton.leadingAnchor],[self.closeAllButton.trailingAnchor constraintEqualToAnchor:tabBar.trailingAnchor],[self.closeAllButton.topAnchor constraintEqualToAnchor:tabBar.topAnchor],[self.closeAllButton.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor],[self.closeAllButton.widthAnchor constraintEqualToConstant:44]]];
 self.tabScroll.backgroundColor=UIColor.secondarySystemBackgroundColor;
 UIView *meta=[UIView new];self.metadataPanel=meta;[meta.heightAnchor constraintEqualToConstant:32].active=YES;[s addArrangedSubview:meta];
 self.language=Label(@"OBJECTIVE-C",9,YES);self.language.font=[UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightMedium];self.language.textColor=UIColor.secondaryLabelColor;
 self.saved=Label(@"أنقذ هذه الآلة",10,NO);self.saved.numberOfLines=1;self.saved.textColor=UIColor.secondaryLabelColor;
 for(UIView *v in @[self.language,self.saved]){v.translatesAutoresizingMaskIntoConstraints=NO;[meta addSubview:v];}
 [NSLayoutConstraint activateConstraints:@[[self.language.leadingAnchor constraintEqualToAnchor:meta.leadingAnchor constant:16],[self.language.centerYAnchor constraintEqualToAnchor:meta.centerYAnchor],[self.saved.trailingAnchor constraintEqualToAnchor:meta.trailingAnchor constant:-16],[self.saved.centerYAnchor constraintEqualToAnchor:meta.centerYAnchor],[self.saved.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.language.trailingAnchor constant:12]]];
 UIView *code=[UIView new];[s addArrangedSubview:code];NSLayoutConstraint *codeMinimum=[code.heightAnchor constraintGreaterThanOrEqualToConstant:44];codeMinimum.priority=750;codeMinimum.active=YES;
 NSTextStorage *storage=[NSTextStorage new];NSLayoutManager *manager=[StudioDiagnosticLayoutManager new];manager.allowsNonContiguousLayout=YES;[storage addLayoutManager:manager];
 NSTextContainer *container=[[NSTextContainer alloc] initWithSize:CGSizeMake(0,CGFLOAT_MAX)];container.widthTracksTextView=YES;container.heightTracksTextView=NO;[manager addTextContainer:container];
 self.editor=[[StudioCodeTextView alloc] initWithFrame:CGRectZero textContainer:container];self.editor.scrollEnabled=YES;self.editor.alwaysBounceVertical=YES;self.editor.clipsToBounds=YES;self.editor.font=[UIFont monospacedSystemFontOfSize:[NSUserDefaults.standardUserDefaults integerForKey:@"StudioFont"]?:14 weight:UIFontWeightRegular];self.editor.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;self.editor.backgroundColor=UIColor.clearColor;self.editor.textContainerInset=UIEdgeInsetsMake(12,48,20,12);self.editor.autocorrectionType=UITextAutocorrectionTypeNo;self.editor.autocapitalizationType=UITextAutocapitalizationTypeNone;self.editor.textColor=UIColor.labelColor;self.editor.smartQuotesType=UITextSmartQuotesTypeNo;self.editor.smartDashesType=UITextSmartDashesTypeNo;self.editor.smartInsertDeleteType=UITextSmartInsertDeleteTypeNo;self.editor.delegate=self;self.editor.accessibilityLabel=@"الشفرة المصدرية Editor";self.editor.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;self.editor.translatesAutoresizingMaskIntoConstraints=NO;[code addSubview:self.editor];
 [NSLayoutConstraint activateConstraints:@[[self.editor.leadingAnchor constraintEqualToAnchor:code.leadingAnchor],[self.editor.trailingAnchor constraintEqualToAnchor:code.trailingAnchor],[self.editor.topAnchor constraintEqualToAnchor:code.topAnchor],[self.editor.bottomAnchor constraintEqualToAnchor:code.bottomAnchor]]];
 self.diagnosticHint=Label(@"",11,NO);self.diagnosticHint.numberOfLines=2;self.diagnosticHint.backgroundColor=UIColor.secondarySystemBackgroundColor;self.diagnosticHint.textColor=UIColor.systemRedColor;self.diagnosticHint.translatesAutoresizingMaskIntoConstraints=NO;self.diagnosticHint.hidden=YES;[code addSubview:self.diagnosticHint];[NSLayoutConstraint activateConstraints:@[[self.diagnosticHint.leadingAnchor constraintEqualToAnchor:code.leadingAnchor constant:48],[self.diagnosticHint.trailingAnchor constraintEqualToAnchor:code.trailingAnchor constant:-12],[self.diagnosticHint.bottomAnchor constraintEqualToAnchor:code.bottomAnchor constant:-8]]];
 self.gutter=[StudioGutter new];self.gutter.index=[TMCLineIndex new];self.gutter.textView=self.editor;((StudioCodeTextView *)self.editor).lineNumbers=self.gutter;
 UIView *accessory=[UIView new];accessory.translatesAutoresizingMaskIntoConstraints=NO;[accessory.heightAnchor constraintEqualToConstant:48].active=YES;
 self.symbolScroll=[UIScrollView new];self.symbolScroll.showsHorizontalScrollIndicator=NO;self.symbolScroll.translatesAutoresizingMaskIntoConstraints=NO;[accessory addSubview:self.symbolScroll];
 UIStackView *symbols=[UIStackView new];symbols.axis=UILayoutConstraintAxisHorizontal;symbols.translatesAutoresizingMaskIntoConstraints=NO;[self.symbolScroll addSubview:symbols];
 __weak typeof(self) symbolEditor=self;for(NSString *symbol in @[@"⇥",@"{",@"}",@"(",@")",@";",@"\"",@"#"]){UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:symbol forState:UIControlStateNormal];button.accessibilityLabel=[@"Insert" stringByAppendingString:symbol];[button.widthAnchor constraintEqualToConstant:44].active=YES;[button addAction:[UIAction actionWithHandler:^(UIAction *a){[symbolEditor.editor insertText:[symbol isEqual:@"⇥"]?@"":symbol];}] forControlEvents:UIControlEventTouchUpInside];[symbols addArrangedSubview:button];}
 // Plain buttons intentionally avoid UIToolbar's automatic iOS 26 glass groups.
 UIStackView *tools=[UIStackView new];tools.axis=UILayoutConstraintAxisHorizontal;tools.distribution=UIStackViewDistributionFillEqually;tools.translatesAutoresizingMaskIntoConstraints=NO;[accessory addSubview:tools];
 NSArray *toolSymbols=@[@"terminal",@"text.badge.plus",@"magnifyingglass",@"keyboard.chevron.compact.up"];
 NSArray *toolLabels=@[@"طراز Build Log",@"Snippets and Edit Operations",@"يستعاض عن عبارة &quot;",@"لوحة مفاتيح"];
 NSArray *toolActions=@[NSStringFromSelector(@selector(toggleLog)),NSStringFromSelector(@selector(suggestions)),NSStringFromSelector(@selector(search)),NSStringFromSelector(@selector(toggleKeyboard))];
 for(NSUInteger i=0;i<toolSymbols.count;i++){
  UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
  [button setImage:[UIImage systemImageNamed:toolSymbols[i]]?:[UIImage systemImageNamed:@"keyboard"] forState:UIControlStateNormal];
  button.tintColor=UIColor.secondaryLabelColor;button.accessibilityLabel=toolLabels[i];
  [button addTarget:self action:NSSelectorFromString(toolActions[i]) forControlEvents:UIControlEventTouchUpInside];
  [tools addArrangedSubview:button];
  if(i==0)self.logToggleItem=button;if(i==3)self.dismissKeyboardItem=button;
 }
 [NSLayoutConstraint activateConstraints:@[[self.symbolScroll.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor constant:4],[self.symbolScroll.topAnchor constraintEqualToAnchor:accessory.topAnchor],[self.symbolScroll.bottomAnchor constraintEqualToAnchor:accessory.bottomAnchor],[self.symbolScroll.trailingAnchor constraintEqualToAnchor:tools.leadingAnchor],[tools.trailingAnchor constraintEqualToAnchor:accessory.trailingAnchor],[tools.topAnchor constraintEqualToAnchor:accessory.topAnchor],[tools.bottomAnchor constraintEqualToAnchor:accessory.bottomAnchor],[tools.widthAnchor constraintEqualToConstant:176],[symbols.leadingAnchor constraintEqualToAnchor:self.symbolScroll.contentLayoutGuide.leadingAnchor],[symbols.trailingAnchor constraintEqualToAnchor:self.symbolScroll.contentLayoutGuide.trailingAnchor],[symbols.topAnchor constraintEqualToAnchor:self.symbolScroll.contentLayoutGuide.topAnchor],[symbols.bottomAnchor constraintEqualToAnchor:self.symbolScroll.contentLayoutGuide.bottomAnchor],[symbols.heightAnchor constraintEqualToAnchor:self.symbolScroll.frameLayoutGuide.heightAnchor]]];
 UIView *console=[UIView new];self.consolePanel=console;console.backgroundColor=UIColor.secondarySystemBackgroundColor;[s addArrangedSubview:console];NSLayoutConstraint *consoleHeight=[console.heightAnchor constraintEqualToConstant:66];consoleHeight.priority=999;consoleHeight.active=YES;
 self.logIcon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"terminal"]];self.logIcon.tintColor=Gold();self.logTitle=Label(@"سجل البناء",13,YES);self.logTitle.numberOfLines=1;self.logDetail=Label(@"نحن جاهزون التعليقات المجمّعة ستكون هنا.",10,NO);self.logDetail.font=[UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];self.logDetail.textColor=UIColor.secondaryLabelColor;self.logDetail.numberOfLines=1;self.logDetail.userInteractionEnabled=YES;UILongPressGestureRecognizer *copyError=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyBuildError:)];[self.logDetail addGestureRecognizer:copyError];
 UIImageView *expand=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.up"]];expand.tintColor=UIColor.secondaryLabelColor;
 for(UIView *v in @[self.logIcon,self.logTitle,self.logDetail,expand]){v.translatesAutoresizingMaskIntoConstraints=NO;[console addSubview:v];}
 [NSLayoutConstraint activateConstraints:@[[self.logIcon.leadingAnchor constraintEqualToAnchor:console.leadingAnchor constant:16],[self.logIcon.topAnchor constraintEqualToAnchor:console.topAnchor constant:12],[self.logIcon.widthAnchor constraintEqualToConstant:15],[self.logIcon.heightAnchor constraintEqualToConstant:15],[self.logTitle.leadingAnchor constraintEqualToAnchor:self.logIcon.trailingAnchor constant:8],[self.logTitle.centerYAnchor constraintEqualToAnchor:self.logIcon.centerYAnchor],[self.logTitle.trailingAnchor constraintLessThanOrEqualToAnchor:expand.leadingAnchor constant:-8],[expand.trailingAnchor constraintEqualToAnchor:console.trailingAnchor constant:-18],[expand.centerYAnchor constraintEqualToAnchor:self.logIcon.centerYAnchor],[self.logDetail.leadingAnchor constraintEqualToAnchor:console.leadingAnchor constant:16],[self.logDetail.trailingAnchor constraintEqualToAnchor:console.trailingAnchor constant:-16],[self.logDetail.topAnchor constraintEqualToAnchor:self.logTitle.bottomAnchor constant:7]]];
 self.logButton=[UIButton buttonWithType:UIButtonTypeCustom];self.logButton.accessibilityLabel=@"Expand Build Log";self.logButton.translatesAutoresizingMaskIntoConstraints=NO;[console addSubview:self.logButton];[NSLayoutConstraint activateConstraints:@[[self.logButton.leadingAnchor constraintEqualToAnchor:console.leadingAnchor],[self.logButton.trailingAnchor constraintEqualToAnchor:console.trailingAnchor],[self.logButton.topAnchor constraintEqualToAnchor:console.topAnchor],[self.logButton.bottomAnchor constraintEqualToAnchor:console.bottomAnchor]]];[self.logButton addTarget:self action:@selector(buildFeedback) forControlEvents:UIControlEventTouchUpInside];[self.logButton addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyBuildError:)]];
 [s addArrangedSubview:accessory];
 UIView *status=[UIView new];self.statusPanel=status;NSLayoutConstraint *statusHeight=[status.heightAnchor constraintEqualToConstant:26];statusHeight.priority=999;statusHeight.active=YES;[s addArrangedSubview:status];UILabel *arch=Label(@"",11,NO);self.sdkLabel=arch;arch.textColor=UIColor.secondaryLabelColor;self.position=Label(@"السطر 1",11,NO);self.position.textColor=UIColor.secondaryLabelColor;for(UIView *v in @[arch,self.position]){v.translatesAutoresizingMaskIntoConstraints=NO;[status addSubview:v];}[NSLayoutConstraint activateConstraints:@[[arch.leadingAnchor constraintEqualToAnchor:status.leadingAnchor constant:16],[arch.centerYAnchor constraintEqualToAnchor:status.centerYAnchor],[self.position.trailingAnchor constraintEqualToAnchor:status.trailingAnchor constant:-16],[self.position.centerYAnchor constraintEqualToAnchor:status.centerYAnchor]]];
 NSString *first=nil;NSArray *sources=Config(self.root)[@"sources"];if([sources isKindOfClass:NSArray.class])for(id f in sources)if([f isKindOfClass:NSString.class]&&Child(self.root,f)){first=f;break;}if(!first)for(NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root error:nil])if([@[@"x",@"m",@"xm",@"mm",@"c",@"cpp"] containsObject:f.pathExtension]){first=f;break;}NSDictionary *draft=TMCReadDraft(self.root);self.pendingDraft=draft;if([draft isKindOfClass:NSDictionary.class]&&[draft[@"file"] isKindOfClass:NSString.class]&&Child(self.root,draft[@"file"]))first=draft[@"file"];NSData *workspaceData=[NSData dataWithContentsOfFile:[self.root stringByAppendingPathComponent:@".studio-workspace.json"]];id workspace=workspaceData?[NSJSONSerialization JSONObjectWithData:workspaceData options:0 error:nil]:nil;
 if([workspace isKindOfClass:NSDictionary.class]&&[workspace[@"opened"] isKindOfClass:NSArray.class]){if([workspace[@"positions"] isKindOfClass:NSDictionary.class])for(NSString *key in workspace[@"positions"]){id v=workspace[@"positions"][key];if([v isKindOfClass:NSDictionary.class]&&[v[@"location"] isKindOfClass:NSNumber.class]&&[v[@"length"] isKindOfClass:NSNumber.class]&&[v[@"y"] isKindOfClass:NSNumber.class])self.documentPositions[key]=v;}for(id name in workspace[@"opened"]){NSString *path=[name isKindOfClass:NSString.class]?Child(self.root,name):nil;NSDictionary *attributes=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;if([attributes[NSFileType] isEqual:NSFileTypeRegular]&&[attributes[NSFileSize] unsignedLongLongValue]<=2*1024*1024&&![self.opened containsObject:name])[self.opened addObject:name];}id selected=workspace[@"selected"];first=[selected isKindOfClass:NSString.class]&&[self.opened containsObject:selected]?selected:self.opened.firstObject;}
 if([draft isKindOfClass:NSDictionary.class]&&[draft[@"file"] isKindOfClass:NSString.class]&&Child(self.root,draft[@"file"]))first=draft[@"file"];
 if(first)[self openFile:first];else[self showEmptyEditor];
 [self updateLogVisibility];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background) name:UIApplicationWillResignActiveNotification object:nil];[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(recheckDisk) name:UIApplicationDidBecomeActiveNotification object:nil];if(self.engine.lastBuild)dispatch_async(dispatch_get_main_queue(),^{[self refreshBuild];}); }
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];self.editorVisible=YES;NSDictionary *sdkInfo=TMCSDKBuildSettings(Config(self.root),NSUserDefaults.standardUserDefaults,nil);self.sdkLabel.text=[NSString stringWithFormat:@"%@ · SDK %@ · iOS %@+",Config(self.root)[@"cpuArchitecture"]?:@"arm64",sdkInfo[@"sdkVersion"]?:@"?",sdkInfo[@"deploymentTarget"]?:@"?"];self.navigationController.toolbarHidden=YES;ApplyTheme(self);UIFont *font=[UIFont monospacedSystemFontOfSize:[NSUserDefaults.standardUserDefaults integerForKey:@"StudioFont"]?:14 weight:UIFontWeightRegular];if(![self.editor.font isEqual:font]){self.editor.font=font;[self highlight];}}
- (void)viewWillDisappear:(BOOL)animated{[super viewWillDisappear:animated];self.editorVisible=NO;self.syntaxRevision++;[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(highlight) object:nil];}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];self.editorVisible=YES;[self recheckDisk];self.title=ProjectName(self.root);if(self.syntaxDeferred){self.syntaxDeferred=NO;[self highlight];}}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];BOOL compact=self.keyboardVisible&&self.view.bounds.size.width>self.view.bounds.size.height;if(self.metadataPanel.hidden!=compact)self.metadataPanel.hidden=compact;}
- (void)keyboardChanged:(NSNotification *)note {
 if(!self.isViewLoaded||!self.view.window||(!self.keyboardVisible&&!self.editor.isFirstResponder))return;
 CGRect screenFrame=[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
 CGRect frame=[self.view convertRect:screenFrame fromView:nil];
 BOOL visible=![note.name isEqual:UIKeyboardWillHideNotification]&&CGRectGetMaxY(frame)>=CGRectGetHeight(self.view.bounds)-1&&CGRectGetMinY(frame)<CGRectGetHeight(self.view.bounds)-40;
 [self updateKeyboardButton:visible];
 // keyboardLayoutGuide already follows the system keyboard. Do not animate
 // the entire stack a second time or let hidden rows interpolate the viewport.
 [UIView performWithoutAnimation:^{self.keyboardVisible=visible;[self updateLogVisibility];self.statusPanel.hidden=visible;[self.view layoutIfNeeded];[self.editor setNeedsDisplay];}];
}
- (void)background{[self flushDraft];[self save];[self persistWorkspace];}
- (void)recheckDisk{if(!self.filename||self.dirty||self.busy)return;NSData *current=[NSData dataWithContentsOfFile:Child(self.root,self.filename)];if(!current){[self showEmptyEditor];return;}if(current&&![current isEqual:self.loadedData]){NSString *file=self.filename;[self openFile:file];self.saved.text=@"أحدث نسخة من قرص محمول";}}

- (void)dealloc{[NSObject cancelPreviousPerformRequestsWithTarget:self];[self.timer invalidate];[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)updateKeyboardButton:(BOOL)visible{
 [self.dismissKeyboardItem setImage:[UIImage systemImageNamed:visible?@"keyboard.chevron.compact.down":@"keyboard.chevron.compact.up"]?:[UIImage systemImageNamed:@"keyboard"] forState:UIControlStateNormal];
 self.dismissKeyboardItem.accessibilityLabel=visible?@"اغلق لوحة المفاتيح":@"لوحة مفاتيح";
 self.dismissKeyboardItem.accessibilityValue=visible?@"موسعة":@"منظمات أخرى";
}
- (void)toggleKeyboard{
 if(self.editor.isFirstResponder){[self endEditing];}
 else if(self.filename){[self.editor becomeFirstResponder];}
 [self updateKeyboardButton:self.editor.isFirstResponder];
}
- (void)endEditing{[self.editor resignFirstResponder];[self save];}
- (void)symbol:(UIBarButtonItem *)b{if(!self.filename)return;[self.editor insertText:[b.title isEqual:@"⇥"]?@"":b.title];}
- (void)flushDraft{
 if(!self.dirty||!self.filename)return;
 NSDictionary *draft=@{@"file":self.filename,@"text":self.editor.text?:@"",@"base":self.loadedData?[self.loadedData base64EncodedStringWithOptions:0]:@""};
 NSString *path=[self.root stringByAppendingPathComponent:@".studio-draft.json"];
 dispatch_async(self.draftQueue,^{NSError *error=nil;if(!JSONWrite(draft,path,&error))dispatch_async(dispatch_get_main_queue(),^{if(self.dirty){self.saved.text=@"لا يمكن إغلاق ملف مؤقت: ٪";self.saved.textColor=UIColor.systemRedColor;}});});
}
- (void)resolveSaveConflict{
 if(self.conflictPending||self.presentedViewController)return;self.conflictPending=YES;
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"التغييرات الخارجية في الملفات" message:@"تم الاحتفاظ بنسخة التحرير والقرص الحالية. توفير المحتوى الحالي قبل إعادة التحميل لتجنب التغييرات المفقودة." preferredStyle:UIAlertControllerStyleAlert];
 [sheet addAction:[UIAlertAction actionWithTitle:@"احتفظ بتغييراتي" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){self.conflictPending=NO;NSString *path=Child(self.root,self.filename);NSData *disk=[NSData dataWithContentsOfFile:path];NSString *backup=[self.root stringByAppendingPathComponent:[NSString stringWithFormat:@".studio-conflict-%@.bak",NSUUID.UUID.UUIDString]];NSError *error=nil;if(!disk||![disk writeToFile:backup options:NSDataWritingAtomic error:&error]){Message(self,@"الدعم فشل",error.localizedDescription?:@"تغيرت نسخة القرص، أعيد تحميلها");return;}self.loadedData=disk;[self save];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"توفير المحتوى الحالي وإعادة التحميل" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){self.conflictPending=NO;NSString *copy=[NSString stringWithFormat:@"%@-conflict-%@.%@",self.filename.lastPathComponent.stringByDeletingPathExtension,NSUUID.UUID.UUIDString,self.filename.pathExtension];NSError *error=nil;if(![self.editor.text writeToFile:Child(self.root,copy) atomically:YES encoding:NSUTF8StringEncoding error:&error]){Message(self,@"أنقذوا فشل",error.localizedDescription);return;}self.dirty=NO;NSString *file=self.filename;self.filename=nil;[self openFile:file];self.saved.text=[@"مؤسسة إديت الحالية:" stringByAppendingString:copy];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"استمر بالتحقق" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a){self.conflictPending=NO;}]];[self presentViewController:sheet animated:YES completion:nil];
}
- (BOOL)save {
 if(!self.dirty)return YES;
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushDraft) object:nil];[self flushDraft];
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){self.saved.text=@"(جيت) يجري تجهيزه وسيحاول إنقاذه لاحقاً";[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];[self performSelector:@selector(save) withObject:nil afterDelay:.8];return NO;}
 NSError *error=nil;NSString *path=Child(self.root,self.filename);
 if(!TMCWriteDocument(path,self.loadedData,self.editor.text,&error)){self.saved.text=error.code==409?@"تضارب التعديلات الخارجية":@"وفّر فشلا، يرجى تصدير الشفرة المصدرية أو محاولة مرة أخرى";self.saved.textColor=UIColor.systemRedColor;if(error.code==409)[self resolveSaveConflict];return NO;}
 self.loadedData=[self.editor.text dataUsingEncoding:NSUTF8StringEncoding];self.dirty=NO;
 if([self.filename isEqual:@"control"])self.title=ProjectName(self.root);MarkSaved(self.root);self.saved.text=@"أنقذ هذه الآلة";self.saved.textColor=UIColor.secondaryLabelColor;
 NSString *draft=[self.root stringByAppendingPathComponent:@".studio-draft.json"];dispatch_async(self.draftQueue,^{[NSFileManager.defaultManager removeItemAtPath:draft error:nil];});return YES;
}
- (void)textViewDidChange:(UITextView *)textView {
 if(self.highlighting)return;self.pendingDiagnostic=nil;[self clearDiagnosticFlash];[self.gutter.index update:textView.text];[self textViewDidChangeSelection:textView];self.jumpRevision++;self.jumpRange=NSMakeRange(0,0);self.diagnosticHint.hidden=YES;self.syntaxRevision++;
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(highlight) object:nil];[self performSelector:@selector(highlight) withObject:nil afterDelay:.15];self.dirty=YES;self.saved.text=@"إنقاذ...";
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushDraft) object:nil];[self performSelector:@selector(flushDraft) withObject:nil afterDelay:.3];
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];[self performSelector:@selector(save) withObject:nil afterDelay:.8];
}
- (void)openFile:(NSString *)f{
 if(![self save])return;
 if(self.filename)self.documentPositions[self.filename]=@{@"location":@(self.editor.selectedRange.location),@"length":@(self.editor.selectedRange.length),@"y":@(self.editor.contentOffset.y)};
 NSString *path=Child(self.root,f);NSDictionary *at=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;
 if([at[NSFileSize] unsignedLongLongValue]>2*1024*1024){Message(self,@"أكبر",@"يفتتح المحرِّر الحالي نصاً يصل إلى 2 MB؛ الشفرة المصدرية ما زالت سليمة.");return;}
 NSError *error=nil;NSData *bytes=path?[NSData dataWithContentsOfFile:path options:0 error:&error]:nil;NSString *text=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
 if(!text){Message(self,@"ملف قراءة الأخطاء",error.localizedDescription?:@"يرجى الاختيار UTF-8 Text File");return;}
 [self clearDiagnosticFlash];self.pendingDiagnostic=nil;self.syntaxRevision++;self.filename=f;self.loadedData=bytes;self.gutter.hidden=NO;self.editor.editable=YES;self.jumpRevision++;self.jumpRange=NSMakeRange(0,0);self.diagnosticHint.hidden=YES;
 [self.editor.undoManager removeAllActions];self.editor.text=text;[self.editor.undoManager removeAllActions];
 if(![self.opened containsObject:f])[self.opened addObject:f];[self updateTabs];self.saved.text=@"أنقذ هذه الآلة";self.navigationItem.prompt=nil;self.searchOffset=0;
 NSDictionary *draft=self.pendingDraft;
 if([draft[@"file"] isEqual:f]){self.pendingDraft=nil;self.editor.text=draft[@"text"];self.loadedData=[[NSData alloc] initWithBase64EncodedString:draft[@"base"]?:@"" options:0];self.dirty=YES;self.saved.text=@"مشاريع مستأنفة تنتظر الإنقاذ";[self.editor.undoManager removeAllActions];}
 [self.gutter.index update:self.editor.text];NSDictionary *position=self.documentPositions[f];NSUInteger location=MIN([position[@"location"] unsignedIntegerValue],self.editor.text.length),length=MIN([position[@"length"] unsignedIntegerValue],self.editor.text.length-location);self.editor.selectedRange=NSMakeRange(location,length);
 NSUInteger revision=self.syntaxRevision;dispatch_async(dispatch_get_main_queue(),^{if(revision!=self.syntaxRevision)return;[self loadFileDiagnostics];[self highlight];[self.editor.layoutManager ensureLayoutForTextContainer:self.editor.textContainer];[self.editor setContentOffset:CGPointMake(0,MAX(-self.editor.adjustedContentInset.top,MIN([position[@"y"] doubleValue],self.editor.contentSize.height-self.editor.bounds.size.height))) animated:NO];[self persistWorkspace];});
}
- (void)persistWorkspace{if(self.filename)self.documentPositions[self.filename]=@{@"location":@(self.editor.selectedRange.location),@"length":@(self.editor.selectedRange.length),@"y":@(self.editor.contentOffset.y)};JSONWrite(@{@"opened":self.opened?:@[],@"selected":self.filename?:@"",@"positions":self.documentPositions?:@{}},[self.root stringByAppendingPathComponent:@".studio-workspace.json"],nil);}
- (void)showEmptyEditor{self.filename=nil;self.dirty=NO;self.gutter.hidden=YES;[self.editor.undoManager removeAllActions];self.editor.text=@"";[self.editor.undoManager removeAllActions];self.editor.editable=NO;self.syntaxRevision++;self.fileDiagnostics=@[];self.gutter.issues=@{};[self.gutter setNeedsDisplay];self.diagnosticHint.hidden=YES;self.language.text=@"No file opened";self.saved.text=@"نقر على الملف";self.position.text=@"السطر صفر";[self updateTabs];}
- (void)closeFile:(NSString *)name{if(![self save])return;NSUInteger index=[self.opened indexOfObject:name];if(index==NSNotFound)return;BOOL current=[self.filename isEqual:name];[self.opened removeObject:name];if(current){NSString *next=self.opened.count?self.opened[MIN(index,self.opened.count-1)]:nil;if(next)[self openFile:next];else[self showEmptyEditor];}else[self updateTabs];[self persistWorkspace];}
- (void)closeAllFiles{if(![self save])return;[self.editor resignFirstResponder];[self.opened removeAllObjects];[self showEmptyEditor];NSString *control=Child(self.root,@"control");NSDictionary *attributes=control?[NSFileManager.defaultManager attributesOfItemAtPath:control error:nil]:nil;if([attributes[NSFileType] isEqual:NSFileTypeRegular])[self openFile:@"control"];else if([NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:@"MobileCompiler.json"]]){[self openFile:@"MobileCompiler.json"];self.saved.text=@"عدم وجود رقابة، وتشكيلة مشاريع مفتوحة";}[self persistWorkspace];}
- (void)updateTabs {
 __weak typeof(self) weakSelf=self;UIView *selected=nil;
 for(UIView *v in self.tabRow.arrangedSubviews){[self.tabRow removeArrangedSubview:v];[v removeFromSuperview];}
 self.closeAllButton.enabled=self.opened.count>0;UIFont *font=[UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
 for(NSString *name in self.opened){BOOL active=[name isEqual:self.filename];UIView *tab=[UIView new];tab.backgroundColor=active?UIColor.systemBackgroundColor:UIColor.clearColor;
 UIButton *file=[UIButton buttonWithType:UIButtonTypeSystem];UIButtonConfiguration *config=UIButtonConfiguration.plainButtonConfiguration;config.attributedTitle=[[NSAttributedString alloc] initWithString:name.lastPathComponent attributes:@{NSFontAttributeName:font}];config.titleLineBreakMode=NSLineBreakByTruncatingTail;config.baseForegroundColor=active?Gold():UIColor.secondaryLabelColor;config.contentInsets=NSDirectionalEdgeInsetsMake(8,8,8,0);file.configuration=config;file.titleLabel.numberOfLines=1;file.accessibilityLabel=[@"فتحة" stringByAppendingString:name];file.accessibilityValue=active?@"الملف الحالي":@"";
 [file addAction:[UIAction actionWithHandler:^(UIAction *action){[weakSelf openFile:name];}] forControlEvents:UIControlEventTouchUpInside];
 UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem];[close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];close.tintColor=UIColor.secondaryLabelColor;close.accessibilityLabel=[@"إغلاق ملف تاب" stringByAppendingString:name];[close addAction:[UIAction actionWithHandler:^(UIAction *action){[weakSelf closeFile:name];}] forControlEvents:UIControlEventTouchUpInside];
 for(UIView *view in @[file,close]){view.translatesAutoresizingMaskIntoConstraints=NO;[tab addSubview:view];}
 CGFloat natural=ceil([name.lastPathComponent sizeWithAttributes:@{NSFontAttributeName:font}].width)+10;CGFloat width=active?MAX(64,natural):MIN(92,MAX(64,natural));
 [NSLayoutConstraint activateConstraints:@[[file.leadingAnchor constraintEqualToAnchor:tab.leadingAnchor],[file.topAnchor constraintEqualToAnchor:tab.topAnchor],[file.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[file.widthAnchor constraintEqualToConstant:width],[close.leadingAnchor constraintEqualToAnchor:file.trailingAnchor],[close.trailingAnchor constraintEqualToAnchor:tab.trailingAnchor],[close.topAnchor constraintEqualToAnchor:tab.topAnchor],[close.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[close.widthAnchor constraintEqualToConstant:44]]];
 if(active){selected=tab;UIView *line=[UIView new];line.backgroundColor=Gold();line.translatesAutoresizingMaskIntoConstraints=NO;[tab addSubview:line];[NSLayoutConstraint activateConstraints:@[[line.leadingAnchor constraintEqualToAnchor:tab.leadingAnchor constant:8],[line.trailingAnchor constraintEqualToAnchor:tab.trailingAnchor constant:-8],[line.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[line.heightAnchor constraintEqualToConstant:2]]];}[self.tabRow addArrangedSubview:tab];
 }
 [self.view layoutIfNeeded];[self.tabRow layoutIfNeeded];[self.tabScroll layoutIfNeeded];
 if(selected){CGFloat viewport=self.tabScroll.bounds.size.width;CGFloat desired=CGRectGetMidX(selected.frame)-viewport/2;CGFloat maximum=MAX(0,self.tabScroll.contentSize.width-viewport);[self.tabScroll setContentOffset:CGPointMake(MAX(0,MIN(desired,maximum)),0) animated:NO];}
}
- (void)home{if(![self save])return;[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];if(self.busy){Message(self,@"البناء الجاري",@"يرجى الانتظار إلى رجوع في نهاية البناء الحالي لتجنب وقف سجل المنتج.");return;}[self persistWorkspace];[self.navigationController popToRootViewControllerAnimated:YES];}
- (void)files{[self.editor resignFirstResponder];if(![self save])return;StudioFiles *v=[[StudioFiles alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=self.root;v.readOnly=self.busy;__weak typeof(self) w=self;v.selection=^(NSString *p){[w openFile:p];};v.changed=^(NSString *old,NSString *replacement){
 StudioEditor *editor=w;if(!editor)return;NSUInteger index=[editor.opened indexOfObject:old];if(index!=NSNotFound){if(replacement)editor.opened[index]=replacement;else[editor.opened removeObjectAtIndex:index];}
 if([editor.filename isEqual:old]){if(replacement){editor.filename=replacement;[editor loadFileDiagnostics];[editor highlight];}else{editor.dirty=NO;[editor showEmptyEditor];NSString *next=editor.opened.firstObject;if(!next&&[NSFileManager.defaultManager fileExistsAtPath:Child(editor.root,@"control")])next=@"control";if(next)[editor openFile:next];}}
 [editor updateTabs];[editor persistWorkspace];editor.title=ProjectName(editor.root);
 };[self.navigationController pushViewController:v animated:YES];}
- (void)sourceControl{if(self.busy){Message(self,@"البناء الجاري",@"يرجى الانتظار حتى الانتهاء من البناء قبل تنفيذ عمليات غيت.");return;}[self.editor resignFirstResponder];if(![self save])return;__weak typeof(self) weak=self;UIViewController *v=TMCGitController(self.root,^{StudioEditor *editor=weak;if(!editor)return;editor.diagnosticsStamp=nil;editor.cachedDiagnostics=nil;if(editor.editorVisible){if(editor.filename&&![NSFileManager.defaultManager fileExistsAtPath:Child(editor.root,editor.filename)])[editor showEmptyEditor];else[editor recheckDisk];editor.title=ProjectName(editor.root);}});[self.navigationController pushViewController:v animated:YES];}
- (UIBarButtonItem *)makeTerminalButton{UIBarButtonItem *button=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"terminal"] style:UIBarButtonItemStylePlain target:self action:@selector(openLinuxTerminal)];button.accessibilityLabel=@"محطة طرفية من طراز Linux";button.accessibilityIdentifier=@"project-linux-terminal";return button;}
- (void)openLinuxTerminal {[self endEditing];if(![self save])return;OpenLinuxProjectTerminal(self,self.root);}
- (void)aiAssistant {
 [self endEditing];if(![self save])return;NSString *scope=TFAIProjectID(self.root);if(!scope)return;
 __weak typeof(self) weak=self;
 UIViewController *home=TFAISessionHomeController(scope,^NSArray *{return TFAIInternalProjects();},^(NSDictionary *record){OpenAISession(weak.navigationController,record,weak);},^(NSDictionary *record,NSDictionary *project){AssociateAISession(weak.aiNavigation?:weak.navigationController,record,project);});
 [self.navigationController pushViewController:home animated:YES];
}
- (void)openAIRecord:(NSDictionary *)record {
 [self endEditing];if(![self save])return;
 NSString *projectID=record[@"storageProjectID"]?:TFAIProjectID(self.root);if(!projectID){Message(self,@"المشروع قيد التجهيز",@"من فضلك حاول مساعد مساعد مساعد؛ المنظمة.");return;}
 TFAIProjectWorkspace *workspace=[TFAIProjectWorkspace new];workspace.editor=self;__block __weak TFAIProjectWorkspace *weakWorkspace=workspace;
 __weak typeof(self) weak=self;
 id<TFAIRuntime> runtime=TFAICreateRuntime(self.root,projectID,^(NSString *name,NSDictionary *arguments,TFAIResult completion){
  dispatch_async(dispatch_get_main_queue(),^{StudioEditor *e=weak;if(!e){completion(nil,[NSError errorWithDomain:@"AI.Bridge" code:1 userInfo:@{NSLocalizedDescriptionKey:@"محرر مشروع مغلق"}]);return;}[e aiTool:name arguments:arguments completion:completion];});
 });
 UIViewController *chat=TFAIChatController(self.root,projectID,runtime,^(NSString *file,NSUInteger line){StudioEditor *e=weak;if(!e||!Child(e.root,file))return;[weakWorkspace showEditor];void (^jump)(void)=^{[e jumpToDiagnostic:@{@"file":file,@"line":@(MAX(1,line)),@"column":@1,@"message":@"الموقع المرجعي",@"severity":@"note"}];};id<UIViewControllerTransitionCoordinator> transition=e.navigationController.transitionCoordinator;if(transition)[transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> c){jump();}];else jump();});
 TFAISetContextProvider(chat,^(NSString *kind,TFAIResult completion){StudioEditor *e=weak;if(!e){completion(nil,[NSError errorWithDomain:@"AI.Context" code:1 userInfo:@{NSLocalizedDescriptionKey:@"إقفال المشروع"}]);return;}completion([e aiAttachmentContext:kind],nil);});
 // Opening/reopening a chat is navigation, not consent to attach the editor selection.
 // The explicit + attachment menu still offers the current selection.
 chat=TFAIConfigureChat(chat,record,NO,^(NSDictionary *project){AssociateAISession(weak.aiNavigation?:weak.navigationController,record,project);});TFAISetSessionOpener(chat,^(NSDictionary *r){OpenAISession(weak.navigationController,r,weak);});
 TFAISetProjectContext(chat,self,^(NSString *name,NSDictionary *arguments,TFAIResult completion){dispatch_async(dispatch_get_main_queue(),^{StudioEditor *e=weak;if(!e){completion(nil,[NSError errorWithDomain:@"AI.Bridge" code:1 userInfo:@{NSLocalizedDescriptionKey:@"محرر مشروع مغلق"}]);return;}[e aiTool:name arguments:arguments completion:completion];});});
 UINavigationController *navigation=self.aiNavigation?:self.navigationController;
 if([chat.parentViewController isKindOfClass:TFAIProjectWorkspace.class]){workspace=(TFAIProjectWorkspace *)chat.parentViewController;weakWorkspace=workspace;if(workspace.editor!=self){TFDetachWorkspaceEditor(self);if(workspace.editor.parentViewController==workspace){[workspace.editor willMoveToParentViewController:nil];[workspace.editor.view removeFromSuperview];[workspace.editor removeFromParentViewController];}workspace.editor=self;}workspace.switcher.selectedSegmentIndex=0;[workspace changePage];if([navigation.viewControllers containsObject:workspace]){[navigation popToViewController:workspace animated:YES];return;}}
 workspace.chat=chat;TFDetachWorkspaceEditor(self);[navigation pushViewController:workspace animated:YES];
}
// Attachment content is separate from the tool's structured build-result response.
- (NSDictionary *)aiAttachmentContext:(NSString *)kind {
 NSString *path=self.engine.lastBuild.length?[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"]:nil;
 if([kind isEqual:@"availability"]){NSDictionary *attrs=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;return @{@"selection":@(self.editor.selectedRange.length>0&&NSMaxRange(self.editor.selectedRange)<=self.editor.text.length),@"build_log":@([attrs[NSFileSize] unsignedLongLongValue]>0),@"diagnostics":@([self diagnosticItems].count>0)};}
 if([kind isEqual:@"selection"]){NSRange range=self.editor.selectedRange;BOOL available=range.length>0&&range.location!=NSNotFound&&NSMaxRange(range)<=self.editor.text.length;return @{@"available":@(available),@"title":[NSString stringWithFormat:@"Code selected for %@: %lu",self.filename?:@"ملف",(unsigned long)[self.gutter.index lineAt:MIN(range.location,self.editor.text.length)]],@"text":available?[self.editor.text substringWithRange:range]:@""};}
 if([kind isEqual:@"build_log"]){NSString *log=path?[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]:nil;return @{@"title":@"قطاع البناء الحالي",@"text":log?:@"",@"available":@(log.length>0)};}
 if([kind isEqual:@"diagnostics"]){NSArray *items=[self diagnosticItems];NSMutableString *text=[NSMutableString new];NSDictionary *labels=@{@"خطأ قاتل":@"الرعب السمين",@"error":@"خطأ",@"warning":@"تحذير",@"note":@"شرح"};for(NSDictionary *item in items){NSString *severity=item[@"severity"]?:@"note",*file=item[@"file"]?:item[@"path"]?:@"مرحلة البناء";NSUInteger line=[item[@"line"] unsignedIntegerValue],column=[item[@"column"] unsignedIntegerValue];NSString *location=line?[NSString stringWithFormat:@"%@:%lu:%lu",file,(unsigned long)line,(unsigned long)MAX(1,column)]:file;if(text.length)[text appendString:@"\n\n"];[text appendFormat:@"%@ · %@\n%@",location,labels[severity]?:severity,item[@"message"]?:@""];}
 return @{@"title":@"تشخيص التشييد الحالي",@"text":text,@"available":@(items.count>0),@"count":@(items.count)};}
 return @{@"available":@NO,@"text":@""};
}
- (NSDictionary *)aiBuildResult {
 NSString *dir=self.engine.lastBuild;if(!dir.length)return @{@"success":@NO,@"diagnostics":@[],@"artifacts":@[],@"note":@"لم يبن بعد"};
 NSData *bytes=dir?[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"report.json"]]:nil;
 NSDictionary *report=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]:nil;
 if(![report isKindOfClass:NSDictionary.class]||![report[@"success"] isKindOfClass:NSNumber.class])return @{@"error":@"تقرير البناء المفقود أو الشكل غير عادي، انظر سجل البناء الكامل",@"buildID":dir.lastPathComponent?:@"",@"artifacts":@[],@"diagnostics":@[]};
 if(![report isKindOfClass:NSDictionary.class])report=@{};
 NSMutableArray *artifacts=[NSMutableArray new];
 for(NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])if([@[@"dylib",@"deb"] containsObject:name.pathExtension]){NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:name] error:nil];[artifacts addObject:@{@"name":name,@"bytes":attrs[NSFileSize]?:@0,@"modified":@([attrs[NSFileModificationDate] timeIntervalSince1970])}];}
 NSArray *diagnostics=[self diagnosticItems];if(diagnostics.count>100)diagnostics=[diagnostics subarrayWithRange:NSMakeRange(0,100)];
 return @{@"buildID":dir.lastPathComponent?:@"",@"success":report[@"success"]?:@NO,@"diagnostics":diagnostics?:@[],@"artifacts":artifacts,@"sdkVersion":report[@"sdkSettings"][@"sdkVersion"]?:report[@"sdkVersion"]?:@"",@"deploymentTarget":report[@"sdkSettings"][@"deploymentTarget"]?:report[@"deploymentTarget"]?:@"",@"stripSymbols":report[@"stripSymbols"]?:@NO,@"symbolProcessing":report[@"symbolProcessing"]?:@[],@"runtimeValidated":@NO,@"cachePolicy":report[@"cachePolicy"]?:@"manual",@"note":@"تم تجميعها بواسطة هذه الآلة؛ الحقن والمضيف يتطلب التحقق في الوقت الحقيقي."};
}
- (void)aiTool:(NSString *)name arguments:(NSDictionary *)arguments completion:(TFAIResult)completion {
 if([name isEqual:@"list_builds"]){completion(@{@"builds":TFAIProjectBuilds(self.root,Docs()),@"scope":@"current_project"},nil);return;}
 if([name isEqual:@"clean_builds"]){if(self.busy||[TMCGitLease isBuilding:self.root]){completion(nil,[NSError errorWithDomain:@"AI.BuildCache" code:3 userInfo:@{NSLocalizedDescriptionKey:@"البناء قيد التنفيذ، نظيف بعد الانتهاء"}]);return;}NSError *error=nil;NSDictionary *result=TFAICleanProjectBuilds(self.root,Docs(),arguments[@"build_ids"],&error);if(result&&[result[@"deletedBuildIDs"] containsObject:self.engine.lastBuild.lastPathComponent?:@""]){self.engine.lastBuild=nil;self.engine.lastPackage=nil;self.logDetail.text=@"نتائج بناء مختارة";}completion(result,error);return;}
 if([name isEqual:@"read_diagnostics"]){completion([self aiBuildResult],nil);return;}
 if([name isEqual:@"list_artifacts"]){NSDictionary *base=[self aiBuildResult];NSString *dir=self.engine.lastBuild;dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSMutableArray *items=[NSMutableArray new];NSUInteger total=0;for(NSDictionary *file in base[@"artifacts"]){NSMutableDictionary *item=[file mutableCopy];NSUInteger size=[file[@"bytes"] unsignedIntegerValue];if(items.count<12&&size<=64*1024*1024&&total+size<=128*1024*1024){total+=size;NSError *error=nil;NSString *path=[dir stringByAppendingPathComponent:file[@"name"]];NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:path error:&error];NSDictionary *inspection=[attrs[NSFileType] isEqual:NSFileTypeRegular]?TFAIInspectArtifact([NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&error],file[@"name"],&error):nil;if(inspection)item[@"inspection"]=inspection;else item[@"inspectionError"]=error.localizedDescription?:@"تغير نوع المنتج إعادة البناء";}else item[@"inspectionError"]=@"هذا الشيك لديه 12 منتجاً كحد أقصى، One 64 MB، مجموع 128 ميغابايت، يمكن فحصها ببند مرفق";[items addObject:item];}NSMutableDictionary *result=[base mutableCopy];result[@"artifacts"]=items;dispatch_async(dispatch_get_main_queue(),^{completion(result,nil);});});return;}
 if([name isEqual:@"cancel_build"]){if(self.queuedBuildID)[TFAIBuildQueue.shared cancel:self.queuedBuildID];[self.snapshotProgress cancel];self.engine.cancelRequested=YES;completion(@{@"cancelRequested":@YES,@"message":@"ويُلغى هذا السؤال على الفور.؛ توقفت المركبة بعد الخطوة الحالية."},nil);return;}
 if(![name isEqual:@"build_project"]){completion(nil,[NSError errorWithDomain:@"AI.Bridge" code:2 userInfo:@{NSLocalizedDescriptionKey:@"عمليات التحرير غير المسجلة"}]);return;}
 NSString *session=[arguments[@"_dylixBuildSession"] isKindOfClass:NSString.class]?arguments[@"_dylixBuildSession"]:nil;
 [self enqueueBuild:completion session:session];
}
- (void)menu{[self endEditing];UIAlertController *a=[UIAlertController alertControllerWithTitle:@"عمليات المشروع" message:self.filename preferredStyle:UIAlertControllerStyleActionSheet];NSArray *titles=@[@"ملف جديد",@"Rename Current File",@"إعدادات المشروع",@"عمليات تشخيص المباني",@"يستعاض عن عبارة &quot;",@"Share Current الشفرة المصدرية",@"نتائج بناء الحصة",@"الشفرة المصدرية Management Git"];for(NSUInteger n=0;n<titles.count;n++)[a addAction:[UIAlertAction actionWithTitle:titles[n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){if(n<2)[self fileDialog:n==1];if(n==2)[self projectSettings];if(n==3)[self diagnostics];if(n==4)[self search];if(n==5)[self shareSource];if(n==6)[self shareBuild];if(n==7)[self sourceControl];}]];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.lastObject;[self presentViewController:a animated:YES completion:nil];}
- (void)highlight {
 if(!self.filename)return;
 if(!self.editor.font||self.highlighting||self.editor.markedTextRange)return;
 NSString *text=self.editor.text?:@"",*file=self.filename?:@"",*ext=file.pathExtension.lowercaseString;
 NSDictionary *languages=@{@"m":@"objectivec",@"mm":@"objectivec",@"xm":@"objectivec",@"x":@"objectivec",@"h":@"objectivec",@"c":@"c",@"cpp":@"cpp",@"hpp":@"cpp",@"plist":@"xml",@"xml":@"xml",@"json":@"json",@"swift":@"swift",@"js":@"javascript",@"py":@"python"};NSString *language=languages[ext]?:@"plaintext";
 self.language.text=[ext isEqual:@"xm"]?@"LOGOS / OBJECTIVE-C++":[language isEqual:@"objectivec"]?@"OBJECTIVE-C":language.uppercaseString;
 NSUInteger revision=++self.syntaxRevision;__weak typeof(self) w=self;
 SyntaxTokens(text,language,^BOOL{return w&&w.syntaxRevision==revision;},^(NSArray *tokens){StudioEditor *v=w;if(v&&!v.editorVisible){v.syntaxDeferred=YES;return;}if(!v||revision!=v.syntaxRevision||![file isEqual:v.filename]||![text isEqual:v.editor.text]||v.editor.markedTextRange)return;
 v.highlighting=YES;CGPoint offset=v.editor.contentOffset;
 BOOL dark=v.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark;
 UIColor *(^rgb)(NSInteger,NSInteger)=^UIColor *(NSInteger night,NSInteger day){NSInteger x=dark?night:day;return [UIColor colorWithRed:((x>>16)&255)/255. green:((x>>8)&255)/255. blue:(x&255)/255. alpha:1];};
 NSDictionary *palette=@{@"keyword":rgb(0xC586C0,0xAF00DB),@"type":rgb(0x4EC9B0,0x267F99),@"title":rgb(0xDCDCAA,0x795E26),@"built_in":rgb(0x4FC1FF,0x0070C1),@"string":rgb(0xCE9178,0xA31515),@"comment":rgb(0x6A9955,0x008000),@"number":rgb(0xB5CEA8,0x098658),@"literal":rgb(0x569CD6,0x0000FF),@"attr":rgb(0x9CDCFE,0x0451A5),@"attribute":rgb(0x9CDCFE,0x0451A5),@"property":rgb(0x9CDCFE,0x0451A5),@"variable":rgb(0x9CDCFE,0x001080),@"meta":rgb(0xC586C0,0xAF00DB),@"tag":rgb(0x569CD6,0x800000),@"selector-tag":rgb(0xD7BA7D,0x800000),@"symbol":rgb(0xD7BA7D,0x795E26),@"operator":rgb(0xC586C0,0x7B3FB2),@"punctuation":rgb(0xABB2BF,0x52606D)};
 [v.editor.undoManager disableUndoRegistration];[v.editor.textStorage beginEditing];[v.editor.textStorage setAttributes:@{NSFontAttributeName:v.editor.font,NSForegroundColorAttributeName:UIColor.labelColor} range:NSMakeRange(0,text.length)];
 for(NSArray *token in tokens){if(token.count!=3)continue;NSUInteger start=[token[0] unsignedIntegerValue],length=[token[1] unsignedIntegerValue];if(start>text.length||length>text.length-start)continue;UIColor *ink=nil;for(NSString *scope in [token[2] componentsSeparatedByString:@" "])if([scope hasPrefix:@"hljs-"]&&palette[[scope substringFromIndex:5]])ink=palette[[scope substringFromIndex:5]];if(ink)[v.editor.textStorage addAttribute:NSForegroundColorAttributeName value:ink range:NSMakeRange(start,length)];}
 [v paintDiagnostics];[v.editor.textStorage endEditing];[v.editor.layoutManager ensureLayoutForBoundingRect:CGRectMake(0,0,v.editor.bounds.size.width,MAX(0,offset.y)+v.editor.bounds.size.height) inTextContainer:v.editor.textContainer];[v.editor.undoManager enableUndoRegistration];
 // Attribute-only changes preserve selection. Reassigning selectedRange asks
 // UITextView to reveal the caret and can cancel a user's swipe/scroll.
 if(!v.editor.dragging&&!v.editor.decelerating&&!v.editor.tracking)[v.editor setContentOffset:offset animated:NO];v.editor.typingAttributes=@{NSFontAttributeName:v.editor.font,NSForegroundColorAttributeName:UIColor.labelColor};v.highlighting=NO;[v.gutter setNeedsDisplay];[v textViewDidChangeSelection:v.editor];if(v.pendingDiagnostic){NSDictionary *diagnostic=v.pendingDiagnostic;v.pendingDiagnostic=nil;if([diagnostic[@"file"] isEqual:v.filename])[v revealDiagnostic:diagnostic];}if(v.initialSyntaxReady){void (^ready)(void)=v.initialSyntaxReady;v.initialSyntaxReady=nil;ready();}
 });
}
- (void)paintDiagnostics {
 NSString *text=self.editor.text;NSMutableDictionary *issues=[NSMutableDictionary new];
 for(NSDictionary *d in self.fileDiagnostics){NSString *original=self.diagnosticSource;if(![original isEqual:text])continue;
 NSUInteger line=1,offset=0,target=[d[@"line"] unsignedIntegerValue];while(offset<text.length&&line<target)if([text characterAtIndex:offset++]=='\n')line++;if(line!=target||offset>=text.length)continue;NSUInteger end=offset;while(end<text.length&&[text characterAtIndex:end]!='\n')end++;
 BOOL error=[d[@"severity"] containsString:@"error"];issues[@(line)]=error?@"error":issues[@(line)]?:@"warning";
 UIColor *ink=error?UIColor.systemRedColor:UIColor.systemOrangeColor;NSUInteger at=DiagnosticOffset(text,target,[d[@"column"] unsignedIntegerValue]);
 NSUInteger length=0;while(at+length<end&&([NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:at+length]]||[text characterAtIndex:at+length]=='_'))length++;if(!length&&at<text.length)length=1;
 if(end>offset)[self.editor.textStorage addAttribute:NSBackgroundColorAttributeName value:[ink colorWithAlphaComponent:.07] range:NSMakeRange(offset,end-offset)];if(length)[self.editor.textStorage addAttributes:@{NSForegroundColorAttributeName:ink,NSUnderlineStyleAttributeName:@(NSUnderlineStyleSingle|NSUnderlinePatternDot),NSUnderlineColorAttributeName:ink} range:NSMakeRange(at,length)];
 }
 self.gutter.issues=issues;
 
}
- (void)loadFileDiagnostics{NSMutableArray *a=[NSMutableArray new];for(NSDictionary *d in [self diagnosticItems])if([d[@"file"] isEqual:self.filename])[a addObject:d];self.fileDiagnostics=a;self.diagnosticSource=a.count?[NSString stringWithContentsOfFile:a.firstObject[@"path"] encoding:NSUTF8StringEncoding error:nil]:nil;}
- (void)copyBuildError:(UILongPressGestureRecognizer *)gesture{if(gesture.state==UIGestureRecognizerStateBegan){UIPasteboard.generalPasteboard.string=self.logDetail.text?:@"";[[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,@"لا يمكن فتح رسالة");}}
- (void)buildFeedback {NSDictionary *r=self.engine.lastBuild?[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"]]?:[NSData data] options:0 error:nil]:nil;if(!self.busy&&r&&![r[@"success"] boolValue])[self diagnostics];else[self logs];}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView{[self.gutter setNeedsDisplay];}
- (void)textViewDidChangeSelection:(UITextView *)textView {if(!self.filename){self.position.text=@"السطر صفر";return;}NSUInteger offset=MIN(textView.selectedRange.location,textView.text.length),line=[self.gutter.index lineAt:offset];NSUInteger start=line<=self.gutter.index.starts.count?[self.gutter.index.starts[line-1] unsignedIntegerValue]:0;self.position.text=[NSString stringWithFormat:@"حسناً%luري%lu",(unsigned long)line,(unsigned long)(offset>=start?offset-start+1:1)];}
- (void)traitCollectionDidChange:(UITraitCollection *)previous{[super traitCollectionDidChange:previous];if(self.isViewLoaded&&[self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous])[self highlight];}
- (void)suggestions {
 if(!self.filename)return;[self.editor resignFirstResponder];UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Snippets and Edit" message:@"نموذج الاستخدام الطبيعي؛ الإبقاء على الدوائر الانتخابية، التي يمكن إعادة استخدامها عن طريق الانسحاب." preferredStyle:UIAlertControllerStyleActionSheet];
 NSDictionary *snippets=@{@"إذا":@"if (<#condition#>) {\n    <#code#>\n}",@"منظمات أخرى":@"for (NSInteger i = 0; i < <#count#>; i++) {\n    <#code#>\n}",@"Objective-C Method":@"- (void)<#method#> {\n    <#code#>\n}",@"Logos Hook":@"%hook <#ClassName#>\n- (void)<#method#> {\n    %orig;\n}\n%end",@"import":@"#import <Foundation/Foundation.h>"};
 [a addAction:[UIAlertAction actionWithTitle:@"تراجع" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){[self.editor.undoManager undo];[self highlight];[self save];}]];[a addAction:[UIAlertAction actionWithTitle:@"إعادة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){[self.editor.undoManager redo];[self highlight];[self save];}]];
 for(NSString *key in [snippets.allKeys sortedArrayUsingSelector:@selector(compare:)])[a addAction:[UIAlertAction actionWithTitle:key style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){[self.editor becomeFirstResponder];[self.editor insertText:snippets[key]];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=self.view;a.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height-110,1,1);[self presentViewController:a animated:YES completion:nil];
}
- (void)projectSettings{if(self.busy){Message(self,@"البناء الجاري",@"قابل للتعديل بعد التشييد.");return;}[self endEditing];StudioProjectSettings *v=[[StudioProjectSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=self.root;__weak typeof(self) w=self;v.completion=^{w.diagnosticsStamp=nil;w.cachedDiagnostics=nil;};[self.navigationController pushViewController:v animated:YES];}
- (void)search {
 [self.editor resignFirstResponder];UIAlertController *a=[UIAlertController alertControllerWithTitle:@"يستعاض عن عبارة &quot;" message:@"الحالة الحساسة، الرسم البياني؛ العثور على التالي سوف حلقة إلى بداية الملف. يستعاض عن عبارة &quot; محرر دعم العملية &quot;." preferredStyle:UIAlertControllerStyleAlert];
 [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"بحث";f.text=self.searchQuery;f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];
 [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"يستعاض عنه بـ (ميسر)";f.text=self.replacement;f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];
 for(NSUInteger mode=0;mode<3;mode++)[a addAction:[UIAlertAction actionWithTitle:@[@"اعثر على التالي",@"يستعاض عن العبارة التالية:",@"المجموع"][mode] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){NSString *q=a.textFields[0].text,*replacement=a.textFields[1].text?:@"";if(!q.length)return;self.searchQuery=q;self.replacement=replacement;NSString *text=self.editor.text;
 if(mode==2){NSUInteger count=[[text componentsSeparatedByString:q] count]-1;if(!count){Message(self,@"النتائج",@"No Match");return;}self.editor.selectedRange=NSMakeRange(0,text.length);[self.editor insertText:[text stringByReplacingOccurrencesOfString:q withString:replacement]];[self save];Message(self,@"مكتملة",[NSString stringWithFormat:@"يستعاض عنه%luيمكنك فكه في أداة التحرير.",(unsigned long)count]);return;}
 NSRange selected=self.editor.selectedRange;if(mode==1&&selected.location!=NSNotFound&&NSMaxRange(selected)<=text.length&&[[text substringWithRange:selected] isEqual:q]){[self.editor insertText:replacement];text=self.editor.text;}
 NSUInteger start=MIN(NSMaxRange(self.editor.selectedRange),text.length);NSRange r=[text rangeOfString:q options:0 range:NSMakeRange(start,text.length-start)];if(r.location==NSNotFound)r=[text rangeOfString:q];if(r.location==NSNotFound)Message(self,@"النتائج",@"No Match");else{[self.editor becomeFirstResponder];self.editor.selectedRange=r;[self.editor scrollRangeToVisible:r];}
 }]];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (NSArray *)diagnosticItems {
 NSString *base=self.engine.lastBuild;if(!base.length)return @[];
 NSMutableArray *fingerprint=[NSMutableArray arrayWithObjects:base,self.snapshot?:@"",nil];for(NSString *name in @[@"build.log",@"report.json"]){NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:[base stringByAppendingPathComponent:name] error:nil];[fingerprint addObject:[NSString stringWithFormat:@"%@:%@",a[NSFileModificationDate],a[NSFileSize]]];}NSString *stamp=[fingerprint componentsJoinedByString:@"|"];if([stamp isEqual:self.diagnosticsStamp]&&self.cachedDiagnostics)return self.cachedDiagnostics;
 NSData *rd=[NSData dataWithContentsOfFile:[base stringByAppendingPathComponent:@"report.json"]];NSDictionary *report=rd?[NSJSONSerialization JSONObjectWithData:rd options:0 error:nil]:nil;
 NSString *log=self.engine.lastBuild?[NSString stringWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"] encoding:NSUTF8StringEncoding error:nil]:nil;
 NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:@"^(.+?):([0-9]+):([0-9]+): (fatal error|error|warning|note): (.*)$" options:NSRegularExpressionAnchorsMatchLines error:nil];NSMutableArray *items=[NSMutableArray new];
 for(NSTextCheckingResult *m in [rx matchesInString:log?:@"" options:0 range:NSMakeRange(0,log.length)]){NSString *path=[log substringWithRange:[m rangeAtIndex:1]],*relative=nil;NSString *snapshot=self.snapshot;
 if(!snapshot){for(NSDictionary *cmd in report[@"commands"]){NSString *source=cmd[@"source"];if(source.length&&[path hasSuffix:[@"/" stringByAppendingString:source]]&&Child(self.root,source)){relative=source;break;}}}
 if(snapshot&&[path hasPrefix:[snapshot stringByAppendingString:@"/"]])relative=[path substringFromIndex:snapshot.length+1];if(!relative&&[path hasPrefix:[self.root stringByAppendingString:@"/"]])relative=[path substringFromIndex:self.root.length+1];
 NSMutableDictionary *d=[@{@"path":path,@"line":@([[log substringWithRange:[m rangeAtIndex:2]] integerValue]),@"column":@([[log substringWithRange:[m rangeAtIndex:3]] integerValue]),@"severity":[log substringWithRange:[m rangeAtIndex:4]],@"message":[log substringWithRange:[m rangeAtIndex:5]]} mutableCopy];if(relative&&Child(self.root,relative))d[@"file"]=relative;[items addObject:d];}
 BOOL hasError=NO;for(NSDictionary *d in items)if([d[@"severity"] containsString:@"error"])hasError=YES;
 if(report&&![report[@"success"] boolValue]&&!hasError){NSString *reason=report[@"outputNamingError"]?:report[@"packageError"],*stage=@"فشل البناء";if(!reason){NSArray *lines=[log componentsSeparatedByString:@"\n"];for(NSUInteger i=0;i<lines.count;i++)if([lines[i] containsString:@"error:"]||[lines[i] containsString:@"Undefined symbols"]||[lines[i] containsString:@"Can't locate"]){reason=lines[i];if(i+1<lines.count)reason=[reason stringByAppendingFormat:@"\n%@",lines[i+1]];break;}}for(NSDictionary *command in report[@"commands"])if([command[@"exit"] intValue]!=0){stage=[NSString stringWithFormat:@"%@ · exit %@",command[@"stage"],command[@"exit"]];break;}if(!reason.length)reason=@"ولا يقدم هذا البناء تقريراً ناجحاً، ويُرجى توسيع نطاق السجل الكامل للنظر إلى ناتج سلسلة الأدوات.";[items insertObject:@{@"path":stage,@"line":@0,@"column":@0,@"severity":@"error",@"message":reason} atIndex:0];}
 NSString *fixSnapshot=self.snapshot;if(!fixSnapshot)for(NSDictionary *item in items){NSString *file=item[@"file"],*path=item[@"path"];if(file.length&&[path hasSuffix:file]){fixSnapshot=[path substringToIndex:path.length-file.length];while([fixSnapshot hasSuffix:@"/"])fixSnapshot=[fixSnapshot substringToIndex:fixSnapshot.length-1];break;}}for(NSDictionary *fix in TMCParseFixIts(log?:@"",self.root,fixSnapshot)){for(NSUInteger index=0;index<items.count;index++){NSDictionary *item=items[index];if([item[@"path"] isEqual:fix[@"path"]]&&[fix[@"message"] containsString:item[@"message"]]){NSMutableDictionary *copy=[item mutableCopy];NSMutableArray *fixes=[copy[@"fixits"] mutableCopy]?:[NSMutableArray new];[fixes addObject:fix];copy[@"fixits"]=fixes;items[index]=copy;break;}}}self.diagnosticsStamp=stamp;self.cachedDiagnostics=items;return items;
}
- (void)clearDiagnosticFlash{
 ((StudioDiagnosticLayoutManager *)self.editor.layoutManager).flashRange=NSMakeRange(0,0);self.jumpRange=NSMakeRange(0,0);self.diagnosticHint.hidden=YES;
}
- (void)jumpToDiagnostic:(NSDictionary *)diagnostic{
 NSString *file=diagnostic[@"file"];if(!file.length){Message(self,@"التشخيص في الملف المولد أو SDK",diagnostic[@"message"]?:@"يرجى التحقق من السجل الكامل.");return;}
 self.pendingDiagnostic=nil;[self.editor resignFirstResponder];[self clearDiagnosticFlash];[self openFile:file];if(![self.filename isEqual:file])return;
 // openFile queues scroll restoration and syntax layout. Reveal only after
 // that syntax pass completes, when TextKit has final line geometry.
 self.pendingDiagnostic=diagnostic;
}
- (void)revealDiagnostic:(NSDictionary *)diagnostic{
 NSString *source=self.editor.text;NSUInteger offset=DiagnosticOffset(source,[diagnostic[@"line"] unsignedIntegerValue],[diagnostic[@"column"] unsignedIntegerValue]);
 NSUInteger begin=offset;while(begin>0&&[source characterAtIndex:begin-1]!='\n')begin--;NSUInteger end=offset;while(end<source.length&&[source characterAtIndex:end]!='\n')end++;
 self.editor.selectedRange=NSMakeRange(offset,0);[self.view layoutIfNeeded];NSLayoutManager *layout=self.editor.layoutManager;[layout ensureLayoutForTextContainer:self.editor.textContainer];
 NSRange lineRange=NSMakeRange(begin,end-begin);((StudioDiagnosticLayoutManager *)layout).flashRange=lineRange;self.jumpRange=lineRange;
 CGRect caret=[self.editor caretRectForPosition:[self.editor positionFromPosition:self.editor.beginningOfDocument offset:offset]];
 CGFloat target=CGRectGetMidY(caret)-self.editor.bounds.size.height*.4;CGFloat low=-self.editor.adjustedContentInset.top,high=MAX(low,self.editor.contentSize.height-self.editor.bounds.size.height+self.editor.adjustedContentInset.bottom);
 [self.editor setContentOffset:CGPointMake(self.editor.contentOffset.x,MAX(low,MIN(target,high))) animated:NO];[self textViewDidChangeSelection:self.editor];[self.gutter setNeedsDisplay];
 self.diagnosticHint.text=[@"  " stringByAppendingString:diagnostic[@"message"]?:@""];self.diagnosticHint.textColor=[diagnostic[@"severity"] containsString:@"error"]?UIColor.systemRedColor:UIColor.systemOrangeColor;self.diagnosticHint.hidden=NO;
 NSUInteger flash=++self.jumpRevision;[self persistWorkspace];UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,diagnostic[@"message"]);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.jumpRevision==flash){[self clearDiagnosticFlash];}});
}
- (void)diagnostics {
 if(self.busy){Message(self,@"البناء الجاري",@"يرجى مشاهدة التشخيص وإصلاحه بعد البناء..");return;}if(![self save])return;StudioDiagnostics *v=[[StudioDiagnostics alloc] initWithStyle:UITableViewStylePlain];v.root=self.root;__weak typeof(self) repairEditor=self;v.repairCompletion=^{StudioEditor *editor=repairEditor;editor.diagnosticsStamp=nil;editor.cachedDiagnostics=nil;editor.dirty=NO;if(editor.filename)[editor openFile:editor.filename];};v.items=[self diagnosticItems];v.logText=[NSString stringWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"] encoding:NSUTF8StringEncoding error:nil];__weak typeof(self) w=self;v.selection=^(NSDictionary *d){[w jumpToDiagnostic:d];};[self.navigationController pushViewController:v animated:YES];
}

- (void)fileDialog:(BOOL)rename{if(self.busy){Message(self,@"البناء الجاري",@"يرجى تغيير هيكل الملفات بعد الانتهاء من البناء.");return;}UIAlertController *a=[UIAlertController alertControllerWithTitle:rename?@"Rename File":@"ملف جديد" message:@"وستضاف قائمة التجميع الجديدة الشفرة المصدرية.؛ تغيير الاسم سيتزامن مسار التشكيلة الواضح. الشفرة المصدرية تشمل كويتي تفحص نفسك." preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=rename?self.filename.lastPathComponent:@"Helper.m";f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];[a addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"يرجى تعديل الوثيقة في وقت لاحق..");return;}NSString *n=a.textFields.firstObject.text;if(!NameOK(n)){Message(self,@"اسم خاطئ",@"استخدام اسم ملف واحد لتجنب الاصطدام والطرق الخاصة.");return;}NSString *relative=rename?[self.filename.stringByDeletingLastPathComponent stringByAppendingPathComponent:n]:n;NSString *dest=Child(self.root,relative);if(!dest||[NSFileManager.defaultManager fileExistsAtPath:dest]){Message(self,@"الوثيقة موجود بالفعل",@"يرجى الاختيار أسماء أخرى.");return;}if(rename && [@[@"MobileCompiler.json",@"control"] containsObject:self.filename]){Message(self,@"اسم الاتحاد الثابت",@"المجمّع يعتمد على هذا الاسمِ الملفِ، يُوفّرُ الاسمَ ويُحرّرُ المضمونَ.");return;}NSError *e=nil;NSMutableDictionary *c=[Config(self.root) mutableCopy];NSMutableArray *sources=[c[@"sources"] isKindOfClass:NSArray.class]?[c[@"sources"] mutableCopy]:[NSMutableArray new];if(!c[@"sources"])for(NSString *existing in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root error:nil])if([@[@"x",@"m",@"mm",@"xm",@"c",@"cpp"] containsObject:existing.pathExtension])[sources addObject:existing];BOOL ok=rename?ChangeProjectFile(self.root,self.filename,relative,&e):[@"" writeToFile:dest atomically:YES encoding:NSUTF8StringEncoding error:&e];if(!ok){Message(self,@"الوثيقة فشلت العملية",e.localizedDescription);return;}if(!rename&&[@[@"x",@"m",@"mm",@"xm",@"c",@"cpp"] containsObject:n.pathExtension]){NSMutableDictionary *c=[Config(self.root) mutableCopy];NSMutableArray *sources=[c[@"sources"] mutableCopy]?:[NSMutableArray new];[sources addObject:relative];c[@"sources"]=sources;if(!JSONWrite(c,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&e)){[NSFileManager.defaultManager removeItemAtPath:dest error:nil];Message(self,@"حجب الثقة",e.localizedDescription);return;}}MarkSaved(self.root);if(rename)[self.opened removeObject:self.filename];[self openFile:relative];}]];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];}
- (void)shareSource{if(![self save])return;NSString *p=Child(self.root,self.filename);if(!p)return;[self shareURLs:@[[NSURL fileURLWithPath:p]] from:self.navigationItem.rightBarButtonItems.lastObject];}
- (void)shareURLs:(NSArray *)urls from:(UIBarButtonItem *)bar{if(!urls.count){Message(self,@"ليس بعد",@"من فضلك أكمل البناء أولاً.");return;}UIActivityViewController *v=[[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];v.popoverPresentationController.barButtonItem=bar;if(!bar){v.popoverPresentationController.sourceView=self.view;v.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height-80,1,1);}[self presentViewController:v animated:YES completion:nil];}
- (void)shareBuild{if(!self.engine.lastBuild){Message(self,@"ليس بعد",@"من فضلك أكمل البناء أولاً.");return;}NSMutableArray *urls=[NSMutableArray new];NSData *rd=[NSData dataWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"]];NSDictionary *report=rd?[NSJSONSerialization JSONObjectWithData:rd options:0 error:nil]:nil;NSMutableArray *names=[@[@"report.json",@"build.log",@"symbols.json",@"provenance.json",@"filter.plist",@"control"] mutableCopy];NSArray *named=report[@"namedArtifacts"];if([named isKindOfClass:NSArray.class]&&named.count)[names addObjectsFromArray:named];else[names addObjectsFromArray:@[@"Smoke.dylib",@"MobileTweak.deb"]];for(NSString *f in names){NSString *p=[self.engine.lastBuild stringByAppendingPathComponent:f];if(p&&[NSFileManager.defaultManager fileExistsAtPath:p])[urls addObject:[NSURL fileURLWithPath:p]];}[self shareURLs:urls from:self.navigationItem.rightBarButtonItems.lastObject];}
- (UIBarButtonItem *)makeBuildButton{
 __weak typeof(self) w=self;
 UIAction *build=[UIAction actionWithTitle:@"بناء" image:[UIImage systemImageNamed:@"play.fill"] identifier:nil handler:^(UIAction *a){[w build];}];
 UIAction *clean=[UIAction actionWithTitle:@"بناء نظيف" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a){[w cleanBuildCache];}];
 UIAction *rebuild=[UIAction actionWithTitle:@"إعادة البناء بعد التنظيف" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a){if([w cleanBuildCache])[w build];}];
 UIAction *view=[UIAction actionWithTitle:@"View Build Results" image:[UIImage systemImageNamed:@"shippingbox"] identifier:nil handler:^(UIAction *a){[w viewBuildResults];}];
 UIAction *results=[UIAction actionWithTitle:@"نتائج بناء الحصة" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a){[w shareBuild];}];
 UIBarButtonItem *button=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"] style:UIBarButtonItemStylePlain target:nil action:nil];button.accessibilityLabel=@"عمليات البناء";button.menu=[UIMenu menuWithTitle:@"عمليات البناء" children:@[build,[UIAction actionWithTitle:@"بناء الاستعداد" image:[UIImage systemImageNamed:@"stop.circle"] identifier:nil handler:^(UIAction *a){[w cancelPreparingBuild];}],clean,rebuild,view,results]];return button;
}
- (void)viewBuildResults{StudioBuildResults *v=[[StudioBuildResults alloc] initWithStyle:UITableViewStyleInsetGrouped];v.directory=self.engine.lastBuild;v.projectName=ProjectName(self.root);[self.navigationController pushViewController:v animated:YES];}
- (void)updateLogVisibility{BOOL shown=self.logVisible&&!self.keyboardVisible;self.consolePanel.hidden=!shown;[self.logToggleItem setImage:[UIImage systemImageNamed:shown?@"chevron.down.square.fill":@"terminal"]?:[UIImage systemImageNamed:shown?@"terminal.fill":@"terminal"] forState:UIControlStateNormal];self.logToggleItem.tintColor=shown?Gold():UIColor.secondaryLabelColor;self.logToggleItem.accessibilityLabel=shown?@"مخبأ":@"طراز Build Log";self.logToggleItem.accessibilityValue=shown?@"مخزي":@"Hidden";}
- (void)toggleLog{
 self.logVisible=self.consolePanel.hidden;if(self.logVisible)[self endEditing];
 CGPoint offset=self.editor.contentOffset;
 // UIStackView's hidden animation used to interpolate the code area's height
 // while TextKit and the separate gutter redrew in different frames.
 [UIView performWithoutAnimation:^{[self updateLogVisibility];[self.view layoutIfNeeded];[self.editor.layoutManager ensureLayoutForTextContainer:self.editor.textContainer];[self.editor setContentOffset:offset animated:NO];[self.gutter setNeedsDisplay];[self.gutter layoutIfNeeded];}];
 if(!self.consolePanel.hidden&&!UIAccessibilityIsReduceMotionEnabled()){self.consolePanel.alpha=0;[UIView animateWithDuration:.15 animations:^{self.consolePanel.alpha=1;}];}else self.consolePanel.alpha=1;
}
- (NSString *)cacheOwner{NSString *prefix=[Docs() stringByAppendingString:@"/"];return [self.root hasPrefix:prefix]?[self.root substringFromIndex:prefix.length]:self.root;}
- (void)rememberBuildCache{
 NSString *path=[self.root stringByAppendingPathComponent:@".studio-build-cache.json"];id value=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path]?:[NSData data] options:0 error:nil];NSArray *previous=[value isKindOfClass:NSDictionary.class]&&[value[@"owner"] isEqual:[self cacheOwner]]&&[value[@"items"] isKindOfClass:NSArray.class]?value[@"items"]:@[];NSMutableArray *names=[previous mutableCopy];
 for(NSString *item in @[self.snapshot?:@"",self.engine.lastBuild?:@""]){if(![item.stringByDeletingLastPathComponent isEqual:Docs()])continue;NSString *name=item.lastPathComponent;if(![names containsObject:name])[names addObject:name];}
 JSONWrite(@{@"owner":[self cacheOwner],@"items":names},path,nil);
}
- (BOOL)cleanBuildCache{
 if(self.busy){Message(self,@"البناء الجاري",@"يرجى التنظيف بعد الانتهاء من البناء الحالي.");return NO;}if(![self save])return NO;
 NSString *history=[self.root stringByAppendingPathComponent:@".studio-build-cache.json"];id value=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:history]?:[NSData data] options:0 error:nil];NSMutableSet *names=[NSMutableSet set];if([value isKindOfClass:NSDictionary.class]&&[value[@"owner"] isEqual:[self cacheOwner]]&&[value[@"items"] isKindOfClass:NSArray.class])for(id name in value[@"items"])if([name isKindOfClass:NSString.class])[names addObject:name];
 for(NSString *item in @[self.snapshot?:@"",self.engine.lastBuild?:@""])if([item.stringByDeletingLastPathComponent isEqual:Docs()])[names addObject:item.lastPathComponent];
 NSError *error=nil;for(NSString *name in names){NSString *prefix=[name hasPrefix:@"Build-"]?@"Build-":[name hasPrefix:@"Snapshot-"]?@"Snapshot-":nil;if(!prefix||![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:prefix.length]])continue;NSString *path=Child(Docs(),name);if(path&&[NSFileManager.defaultManager fileExistsAtPath:path]&&![NSFileManager.defaultManager removeItemAtPath:path error:&error])break;}
 if(error){Message(self,@"التنظيف الجزئي",error.localizedDescription);return NO;}[NSFileManager.defaultManager removeItemAtPath:history error:nil];[NSUserDefaults.standardUserDefaults removeObjectForKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];
 self.snapshot=nil;self.engine.lastBuild=nil;self.engine.lastPackage=nil;self.engine.importedProject=self.root;self.fileDiagnostics=@[];self.diagnosticSource=nil;self.jumpRevision++;self.jumpRange=NSMakeRange(0,0);self.diagnosticHint.hidden=YES;self.logTitle.text=@"سجل البناء";self.logDetail.text=@"مجمّعة من المشروع";self.saved.text=@"تطهير المبنى Cache";self.logVisible=NO;[self updateLogVisibility];[self highlight];return YES;
}
- (void)build{[self enqueueBuild:nil];}
- (void)enqueueBuild:(TFAIResult)completion{[self enqueueBuild:completion session:nil];}
- (void)enqueueBuild:(TFAIResult)completion session:(NSString *)sessionID{
 if(![self save]){if(completion)completion(nil,[NSError errorWithDomain:@"AI.BuildQueue" code:1 userInfo:@{NSLocalizedDescriptionKey:@"لم تنقذ (إديت) و تبنّي بدون أيّة أسئلة."}]);return;}
 StudioEditor *owner=self;self.queuedBuildID=[TFAIBuildQueue.shared enqueue:self.root session:sessionID name:ProjectName(self.root) executor:^(void(^progress)(NSString *,double),TFAIResult done){NSString *previous=owner.engine.lastBuild;owner.engine.buildProgress=progress;[owner performQueuedBuild:sessionID];if(!owner.busy){done(nil,[NSError errorWithDomain:@"AI.BuildQueue" code:2 userInfo:@{NSLocalizedDescriptionKey:@"لم يبدأ البناء، أو لمهمة التدقيق أو التغيير."}]);return;}progress(sessionID.length?@"نظّف دورة المشروع هذه وإعداد صورة":@"جهزوا طلقات المشروع",0);[NSTimer scheduledTimerWithTimeInterval:.4 repeats:YES block:^(NSTimer *timer){if(owner.busy)return;[timer invalidate];owner.engine.buildProgress=nil;BOOL newBuild=owner.engine.lastBuild.length&&![owner.engine.lastBuild isEqual:previous];if(newBuild)done([owner aiBuildResult],nil);else done(nil,[NSError errorWithDomain:@"AI.BuildQueue" code:3 userInfo:@{NSLocalizedDescriptionKey:owner.logDetail.text?:@"(سيكلوبز) فشل أو ألغي."}]);}];} cancel:^{[owner.snapshotProgress cancel];owner.engine.cancelRequested=YES;} completion:^(NSDictionary *result,NSError *error){owner.queuedBuildID=nil;if(completion)completion(result,error);}];
 self.logVisible=YES;if(!self.busy&&self.queuedBuildID){self.logTitle.text=@"يضاف البناء";self.logDetail.text=@"هنا ينتهي الخط الأمامي";[self updateLogVisibility];}
}
- (void)performQueuedBuild:(NSString *)sessionID{
 if(self.busy||![self save])return;
 self.engine.cancelRequested=NO;
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"من فضلك ابدأ بالمبنى.");return;}
 if([self.root hasPrefix:[Projects() stringByAppendingString:@"/"]]&&!Config(self.root)[@"productName"]){NSMutableDictionary *c=[Config(self.root) mutableCopy];c[@"productName"]=@"MobileTweak";NSError *migration=nil;if(!JSONWrite(c,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&migration)){Message(self,@"حجب الثقة",migration.localizedDescription);return;}}
 NSString *invalid=ValidateProject(self.root);if(invalid){Message(self,@"خطأ في تشكيلة المشاريع",invalid);return;}
 [self.editor resignFirstResponder];self.keyboardVisible=NO;self.statusPanel.hidden=NO;[[TMCGitAutomation shared] buildStarted:self.root];self.busy=YES;self.logVisible=YES;self.logTitle.text=@"الاستعداد للبناء";self.logDetail.text=@"إنشاء مشروع سنابشوت";self.logIcon.image=[UIImage systemImageNamed:@"gearshape.2"];self.logIcon.tintColor=Gold();self.logTitle.textColor=UIColor.labelColor;[self updateLogVisibility];[self.view layoutIfNeeded];
 self.snapshotProgress=[NSProgress progressWithTotalUnitCount:1];self.logDetail.text=@"مسح مدخلات بناء...";
 self.editor.editable=NO;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  TMCGitLease *copyLease __attribute__((objc_precise_lifetime))=[TMCGitLease acquire];
  NSError *error=nil;NSString *snap=[Docs() stringByAppendingPathComponent:[@"Snapshot-" stringByAppendingString:NSUUID.UUID.UUIDString]];
  NSString *caches=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;BOOL cleaned=YES;
  if(sessionID.length)cleaned=TFAICleanSessionBuildCache(self.root,Docs(),sessionID,caches,&error)!=nil;
  self.engine.checkpointCacheDirectory=sessionID.length?TFAISessionCheckpointDirectory(caches,self.root,sessionID):nil;
  NSProgress *progress=self.snapshotProgress;
  __block NSTimeInterval last=0;
  BOOL copied=cleaned&&!progress.cancelled&&TMCCopyProject(self.root,snap,NO,progress,^(NSProgress *p){NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;if(now-last<.15&&p.fractionCompleted<1)return;last=now;double fraction=p.fractionCompleted;dispatch_async(dispatch_get_main_queue(),^{self.logDetail.text=[NSString stringWithFormat:@"استعدوا لبناء %.0f %%. بلايمنو لإلغاء",fraction*100];});},&error);
  if(!copied)[NSFileManager.defaultManager removeItemAtPath:snap error:nil];
  dispatch_async(dispatch_get_main_queue(),^{
   self.editor.editable=YES;self.snapshotProgress=nil;
   if(!copied||progress.cancelled||self.engine.cancelRequested){if(copied)[NSFileManager.defaultManager removeItemAtPath:snap error:nil];self.busy=NO;[[TMCGitAutomation shared] buildFinished:self.root success:NO];self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;self.logTitle.text=progress.cancelled?@"ملف متزامن":@"فشل في خلق لقطة بناء";self.logDetail.text=error.localizedDescription;self.logIcon.image=[UIImage systemImageNamed:@"xmark.circle.fill"];self.logIcon.tintColor=UIColor.systemRedColor;return;}
   TMCDocumentHide(snap);self.snapshot=snap;self.engine.importedProject=snap;__weak typeof(self) weakSelf=self;self.engine.buildCompletion=^(BOOL success){StudioEditor *v=weakSelf;if(!v)return;JSONWrite(@{@"project":v.root,@"projectKey":[v cacheOwner],@"snapshot":snap,@"sessionID":sessionID?:@""},[v.engine.lastBuild stringByAppendingPathComponent:@".studio-cache-owner.json"],nil);NSString *exportBuild=v.engine.lastBuild;dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{TMCDocumentPublishBuild(Docs(),exportBuild,nil);});[v refreshBuild];NSString *keep=v.engine.lastBuild,*root=v.root;dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{TMCPruneBuildCaches(Docs(),root,keep);});};[self.engine runProof];JSONWrite(@{@"project":self.root,@"projectKey":[self cacheOwner],@"snapshot":snap,@"sessionID":sessionID?:@""},[self.engine.lastBuild stringByAppendingPathComponent:@".studio-cache-owner.json"],nil);[self rememberBuildCache];if(self.busy)self.timer=[NSTimer scheduledTimerWithTimeInterval:.35 repeats:YES block:^(NSTimer *timer){[weakSelf refreshBuild];}];
  });
 });
}
- (void)cancelPreparingBuild{if(self.queuedBuildID)[TFAIBuildQueue.shared cancel:self.queuedBuildID];[self.snapshotProgress cancel];self.engine.cancelRequested=YES;}

- (void)refreshBuild{if(self.busy&&!self.engine.hasBuilt&&self.engine.lastBuild&&![NSFileManager.defaultManager fileExistsAtPath:[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"]]){self.busy=NO;[[TMCGitAutomation shared] buildFinished:self.root success:NO];[self.timer invalidate];self.timer=nil;self.logTitle.text=@"لم يكتمل البناء";self.logDetail.text=self.engine.console.text?:@"لم يتم حفظ تقرير البناء، تحقق من العدد المتبقي من مساحة التخزين";self.logIcon.image=[UIImage systemImageNamed:@"xmark.circle.fill"];self.logIcon.tintColor=UIColor.systemRedColor;self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;return;}NSString *report=[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"];BOOL done=!self.engine.hasBuilt&&report&&[NSFileManager.defaultManager fileExistsAtPath:report];NSString *status=self.engine.console.text?:@"البناء الجاري";if(done){NSDictionary *r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:report] options:0 error:nil];BOOL success=[r[@"success"] boolValue];BOOL finishedBuild=self.busy;if(finishedBuild)[[TMCGitAutomation shared] buildFinished:self.root success:success];self.logTitle.text=success?@"نجح البناء":@"فشل البناء";self.logIcon.image=[UIImage systemImageNamed:success?@"checkmark.circle.fill":@"xmark.circle.fill"];self.logIcon.tintColor=success?UIColor.systemGreenColor:UIColor.systemRedColor;self.busy=NO;self.logVisible=YES;self.logTitle.textColor=success?UIColor.systemGreenColor:UIColor.systemRedColor;[self updateLogVisibility];[self.timer invalidate];self.timer=nil;self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;[NSUserDefaults.standardUserDefaults setObject:self.engine.lastBuild.lastPathComponent forKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];NSArray *diagnostics=[self diagnosticItems];TMCRecordRebuildDiagnostics(self.root,self.engine.lastBuild,diagnostics);NSDictionary *first=nil;for(NSDictionary *d in diagnostics)if([d[@"severity"] containsString:@"error"]){first=d;break;}self.logDetail.text=success?[NSString stringWithFormat:@"%@الفردالشفرة المصدرية · %lu- العملية التي سيتم التحقق منها",r[@"sourceCount"]?:@"—",(unsigned long)diagnostics.count]:first[@"message"]?:@"فشل البناء، نقر لمعرفة لماذا";[self loadFileDiagnostics];[self highlight];}else{self.logTitle.text=@"مجمعة على الإنترنت";self.logIcon.image=[UIImage systemImageNamed:@"gearshape.2"];self.logIcon.tintColor=Gold();NSArray *lines=[status componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];NSString *last=@"إعداد سلاسل الأدوات...";for(NSString *line in lines)if(line.length)last=line;self.logDetail.text=last;}if(self.logView){NSString *p=[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"];[self.logController updateLog:[NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil]?:status];}}
- (void)logDiagnostics{[self dismissViewControllerAnimated:YES completion:^{[self diagnostics];}];}
- (void)logResults{self.logView=nil;[self dismissViewControllerAnimated:YES completion:^{[self viewBuildResults];}];}
- (void)logShare{NSString *path=[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"];NSData *data=path?[NSData dataWithContentsOfFile:path]:nil;if(!data.length){Message(self.presentedViewController?:self,@"لا سجل",@"الرجاء تشغيل البناء أولا.");return;}NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];NSString *copy=[dir stringByAppendingPathComponent:@"build.log"];NSError *error=nil;if(![data writeToFile:copy options:NSDataWritingAtomic error:&error]){Message(self.presentedViewController?:self,@"قطاع التصدير",error.localizedDescription);return;}UIViewController *presenter=self.presentedViewController?:self;UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:copy]] applicationActivities:nil];share.popoverPresentationController.sourceView=presenter.view;share.popoverPresentationController.sourceRect=CGRectMake(presenter.view.bounds.size.width/2,40,1,1);[presenter presentViewController:share animated:YES completion:nil];}
- (void)logs{[self endEditing];StudioText *v=[StudioText new];v.logMode=YES;v.title=self.busy?@"بناء لوغ في الوقت الحقيقي":@"سجل البناء";NSString *saved=[NSUserDefaults.standardUserDefaults stringForKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];if(!self.engine.lastBuild&&saved)self.engine.lastBuild=[Docs() stringByAppendingPathComponent:saved];v.content=(self.engine.lastBuild?[NSString stringWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"] encoding:NSUTF8StringEncoding error:nil]:nil)?:@"جاهز. بناء لمشاهدة وتبادل السجلات هنا. ينبغي تصدير المنتج من نتائج بناء فيو.";v.navigationItem.leftBarButtonItems=@[[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"exclamationmark.bubble"] style:UIBarButtonItemStylePlain target:self action:@selector(logDiagnostics)],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"] style:UIBarButtonItemStylePlain target:self action:@selector(logShare)]];UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:v];self.logTransition=[TMCLogTransition new];nav.modalPresentationStyle=UIModalPresentationCustom;nav.transitioningDelegate=self.logTransition;[self presentViewController:nav animated:YES completion:^{self.logView=v.text;self.logController=v;UIBarButtonItem *results=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"shippingbox"] style:UIBarButtonItemStylePlain target:self action:@selector(logResults)];results.accessibilityLabel=@"View Build Results";v.navigationItem.rightBarButtonItems=@[v.navigationItem.rightBarButtonItem,results];v.text.text=@"";[v updateLog:v.content];if(v.text.text.length)[v.text scrollRangeToVisible:NSMakeRange(v.text.text.length-1,1)];}];}
@end

@interface StudioCreate : UITableViewController
@property NSMutableArray<UITextField *> *fields;
@property UISegmentedControl *kind;
@end
@implementation StudioCreate
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"البند المنشأ";self.fields=[NSMutableArray new];NSArray *values=@[@"HelloPocket",@"com.example.hellopocket",@"المطور",@"1.0.0",@"com.example.target"];NSArray *labels=@[@"اسم المشروع",@"تحديد الهوية",@"المؤلف",@"الإصدار",@"الهوية المستهدفة"];for(NSUInteger i=0;i<values.count;i++){UITextField *f=[UITextField new];f.text=values[i];f.placeholder=labels[i];f.accessibilityLabel=labels[i];f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.font=[UIFont systemFontOfSize:14];[self.fields addObject:f];}self.kind=[[UISegmentedControl alloc] initWithItems:@[@"Objective-C",@"Logos",@"المكتبة الديناميكية النقية"]];self.kind.selectedSegmentIndex=0;self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"إنشاء" style:UIBarButtonItemStyleDone target:self action:@selector(createProject)];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 2;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return s==0?1:5;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return s==0?@"البند المختارة":@"معلومات المشروع والحزمة";}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return s==1?@"البلوجين سيولد الشفرة المصدرية، فيلم، السيطرة على MobileCompiler.js على. هويّة الهدف هي مالكة منزل، من فضلك ملئ اختبار المضيف الفعلي؛ تتبع صيغتا SDK و الحد الأدنى للنظام ظروف البناء الافتراضية وتعديلها في البنود.":nil;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];UIView *v=nil;if(i.section==0)v=self.kind;else{UILabel *caption=Label(@[@"اسم المشروع",@"تحديد الهوية",@"المؤلف",@"الإصدار",@"الهوية المستهدفة"][i.row],10,NO);caption.textColor=UIColor.secondaryLabelColor;UIStackView *fieldStack=[[UIStackView alloc] initWithArrangedSubviews:@[caption,self.fields[i.row]]];fieldStack.axis=UILayoutConstraintAxisVertical;fieldStack.spacing=6;v=fieldStack;}v.translatesAutoresizingMaskIntoConstraints=NO;[c.contentView addSubview:v];[NSLayoutConstraint activateConstraints:@[[v.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],[v.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],[v.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:12],[v.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-12],[v.heightAnchor constraintGreaterThanOrEqualToConstant:32]]];return c;}
- (void)createProject{[self.view endEditing:YES];NSString *name=[self.fields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];NSString *package=self.fields[1].text,*author=self.fields[2].text,*version=self.fields[3].text,*target=self.fields[4].text;if(!NameOK(name)){Message(self,@"خطأ في اسم المشروع",@"يرجى الإدخال.");return;}NSRegularExpression *idRegex=[NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" options:0 error:nil];if(![idRegex numberOfMatchesInString:package options:0 range:NSMakeRange(0,package.length)]||!author.length||!version.length||[version rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound||[author containsString:@"\n"]||![idRegex numberOfMatchesInString:target options:0 range:NSMakeRange(0,target.length)]){Message(self,@"خطأ في المعلومات",@"يرجى ملء بطاقة تعريف صحيحة.، الهدف، رقم المؤلف والنسخة غير الفضائية.");return;}NSString *root=[Projects() stringByAppendingPathComponent:name];if([NSFileManager.defaultManager fileExistsAtPath:root]){Message(self,@"البند بنفس الاسم موجود بالفعل",@"يرجى استخدام الأسماء الأخرى والملفات الموجودة.");return;}NSString *temp=[Projects() stringByAppendingPathComponent:[@".creating-" stringByAppendingString:NSUUID.UUID.UUIDString]];NSError *e=nil;BOOL ok=[NSFileManager.defaultManager createDirectoryAtPath:temp withIntermediateDirectories:YES attributes:nil error:&e];BOOL logos=self.kind.selectedSegmentIndex==1,lib=self.kind.selectedSegmentIndex==2;NSString *source=logos?@"Tweak.xm":@"Tweak.m";
 NSString *code=logos?@"#import <UIKit/UIKit.h>\n\n%hook UIViewController\n- (void)viewDidAppear:(BOOL)animated {\n    %orig;\n    NSLog(@\"Built on iPhone\");\n}\n%end\n":@"#import <Foundation/Foundation.h>\n\n@interface PocketGreeting : NSObject\n+ (NSString *)message;\n@end\n\n@implementation PocketGreeting\n+ (NSString *)message {\n    return @\"Hello from iPhone\";\n}\n@end\n";
 if(ok)ok=[code writeToFile:[temp stringByAppendingPathComponent:source] atomically:YES encoding:NSUTF8StringEncoding error:&e];NSString *product=[package componentsSeparatedByString:@"."].lastObject;
 NSMutableDictionary *config=[@{@"name":name,@"productName":product.length>24?[product substringToIndex:24]:product,@"sources":@[source],@"frameworks":logos?@[@"Foundation",@"UIKit",@"CydiaSubstrate"]:@[@"Foundation",@"UIKit"],@"package":@(!lib),@"optimization":GlobalOptimization()} mutableCopy];if(!lib)[config removeObjectForKey:@"package"];if(ok)ok=JSONWrite(config,[temp stringByAppendingPathComponent:@"MobileCompiler.json"],&e);
 if(ok&&!lib){NSDictionary *filter=@{@"Filter":@{@"براندلز":@[target]}};NSData *data=[NSPropertyListSerialization dataWithPropertyList:filter format:NSPropertyListXMLFormat_v1_0 options:0 error:&e];ok=data&&[data writeToFile:[temp stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]] options:NSDataWritingAtomic error:&e];NSString *control=[NSString stringWithFormat:@"Package: %@\nName: %@\nVersion: %@\nArchitecture: iphoneos-arm64\nDescription: Built with Pocket Studio\nMaintainer: %@\nAuthor: %@\nSection: Tweaks\n",package,name,version,author,author];if(ok)ok=[control writeToFile:[temp stringByAppendingPathComponent:@"control"] atomically:YES encoding:NSUTF8StringEncoding error:&e];}if(ok)ok=[NSFileManager.defaultManager moveItemAtPath:temp toPath:root error:&e];if(!ok){Message(self,@"فشل في خلق",e.localizedDescription?:@"يرجى التحقق من مساحة التخزين");return;}MarkSaved(root);StudioEditor *v=[StudioEditor new];v.root=root;NSMutableArray *controllers=[self.navigationController.viewControllers mutableCopy];[controllers removeLastObject];[controllers addObject:v];[self.navigationController setViewControllers:controllers animated:YES];}
@end

@interface StudioHome : UITableViewController <UISearchResultsUpdating,UISearchControllerDelegate>
@property NSUInteger reloadGeneration;
@property NSDictionary *projectFileCounts;
@property NSArray<NSString *> *recent;
@property CompilerController *importer;
@property NSDictionary *saveDates;
@property BOOL allProjects;
@property BOOL trashMode;
@property UISearchController *projectSearch;
@property NSSet<NSString *> *selectedProjects;
@property BOOL selectionMode;
@property NSArray<NSString *> *visibleProjects;
@property NSString *pendingProject;
@property StudioEditor *loadingEditor;
@property BOOL sharingProject;
@end
@implementation StudioHome
- (void)dealloc{[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadProjects) name:UIApplicationWillEnterForegroundNotification object:nil];self.tableView.rowHeight=76;self.definesPresentationContext=YES;
 if(self.allProjects||self.trashMode){self.title=self.trashMode?@"Project Wastebin":@"جميع البنود";if(!self.trashMode){self.projectSearch=[[UISearchController alloc] initWithSearchResultsController:nil];self.projectSearch.searchResultsUpdater=self;self.projectSearch.delegate=self;self.projectSearch.obscuresBackgroundDuringPresentation=NO;self.projectSearch.searchBar.placeholder=@"اسم بند البحث";self.projectSearch.searchBar.autocapitalizationType=UITextAutocapitalizationTypeNone;self.navigationItem.searchController=self.projectSearch;self.navigationItem.hidesSearchBarWhenScrolling=NO;[self updateProjectActions];}return;}
 self.title=@"Dylix";self.navigationItem.backButtonTitle=@"المشاريع";UIBarButtonItem *terminal=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"terminal"] style:UIBarButtonItemStylePlain target:self action:@selector(openProjectTerminal)];terminal.accessibilityLabel=@"بنود مختارة";terminal.accessibilityIdentifier=@"home-linux-terminal";self.navigationItem.rightBarButtonItem=terminal;self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;self.tableView.backgroundColor=UIColor.systemBackgroundColor;
 UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,320,300)];UIStackView *stack=Stack(header);stack.spacing=10;[NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:22],[stack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-22],[stack.topAnchor constraintEqualToAnchor:header.topAnchor constant:8],[stack.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-4]]];UILabel *brand=Label(@"[·]  LOCAL STUDIO",13,YES);brand.textColor=Gold();brand.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightSemibold];[stack addArrangedSubview:brand];[stack addArrangedSubview:Label(@"الفكرة التالية، \n. ابدأ من هنا.",27,YES)];UILabel *sub=Label(@"المدونة، سلسلة الأدوات ومشروعك في متناول اليد.",12,NO);sub.textColor=UIColor.secondaryLabelColor;[stack addArrangedSubview:sub];[stack addArrangedSubview:Button(@"البند المنشأ",@"plus",self,@selector(createProject),YES)];UIStackView *row=[[UIStackView alloc] initWithArrangedSubviews:@[Button(@"البند المفتوح",@"folder",self,@selector(openProject),NO)]];row.spacing=12;row.distribution=UIStackViewDistributionFillEqually;[stack addArrangedSubview:row];self.tableView.tableHeaderView=header;self.navigationController.navigationBar.prefersLargeTitles=NO;
}
- (void)openProjectTerminal{if(!self.recent.count){Message(self,@"من فضلك افتح البند أولاً",@"استخدام محطة لينكس الطرفية لمشروع عندما يتم إنشاؤه أو فتحه.");return;}UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"محطة طرفية من طراز Linux" message:@"بيع المواد، إعادة استخدامهامحادثة الذكاء الاصطناعينظام التمويل؛ المواد الأصلية التي تم استيرادها والتحقق منها عن طريق كتابة النسخ تعود." preferredStyle:UIAlertControllerStyleActionSheet];for(NSString *root in self.recent)[sheet addAction:[UIAlertAction actionWithTitle:ProjectName(root) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){OpenLinuxProjectTerminal(self,root);}]];[sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItem;[self presentViewController:sheet animated:YES completion:nil];}
- (void)updateSearchResultsForSearchController:(UISearchController *)search{[self applyProjectFilter];[self updateProjectActions];[self.tableView reloadData];}
- (void)applyProjectFilter{NSString *query=self.projectSearch.searchBar.text?:@"";self.visibleProjects=query.length?[self.recent filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *path,NSDictionary *bindings){return [ProjectName(path) rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound;}]]:self.recent;}
- (void)updateProjectActions{
 if(!self.allProjects||self.trashMode)return;
 self.title=[NSString stringWithFormat:@"جميع البنود%lu）",(unsigned long)self.recent.count];
 UIBarButtonItem *select=[[UIBarButtonItem alloc] initWithTitle:self.selectionMode?@"إلغاء":@"الاختيار المتعدد" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelection)];
 if(self.selectionMode){
  self.navigationItem.rightBarButtonItems=@[select];
  UIBarButtonItem *all=[[UIBarButtonItem alloc] initWithTitle:@"تحديد الكل" style:UIBarButtonItemStylePlain target:self action:@selector(selectAllProjects)];all.enabled=self.visibleProjects.count>0;
  UIBarButtonItem *space=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
  UIBarButtonItem *remove=[[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"تحذف%lu）",(unsigned long)self.selectedProjects.count] style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelectedProjects)];remove.enabled=self.selectedProjects.count>0;remove.tintColor=UIColor.systemRedColor;
  self.toolbarItems=@[all,space,remove];
 }else{
  UIBarButtonItem *recycle=[[UIBarButtonItem alloc] initWithTitle:@"Trash" style:UIBarButtonItemStylePlain target:self action:@selector(showTrash)];
  self.navigationItem.rightBarButtonItems=@[select,recycle];self.toolbarItems=@[];
 }
 [self.navigationController setToolbarHidden:!self.selectionMode animated:YES];
}
- (void)toggleSelection{self.selectionMode=!self.selectionMode;self.selectedProjects=[NSSet set];[self updateProjectActions];[self.tableView reloadData];}
- (void)toggleProject:(NSString *)path{NSMutableSet *items=[self.selectedProjects mutableCopy]?:[NSMutableSet new];if([items containsObject:path])[items removeObject:path];else[items addObject:path];self.selectedProjects=items;[self updateProjectActions];[self.tableView reloadData];}
- (void)selectAllProjects{self.selectedProjects=[NSSet setWithArray:self.visibleProjects];[self updateProjectActions];[self.tableView reloadData];}
- (void)deleteSelectedProjects{if(!self.selectionMode||!self.selectedProjects.count)return;NSArray *paths=self.selectedProjects.allObjects;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Confirm Delete Selected Items؟" message:[NSString stringWithFormat:@"تحذف العبارة المختارة%luالمشاريع.",(unsigned long)paths.count] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive handler:^(id action){for(NSString *path in paths)[self deleteProjectConfirmed:path];self.selectionMode=NO;self.selectedProjects=[NSSet set];[self reloadProjects];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];ApplyTheme(self);self.navigationController.toolbarHidden=YES;[self reloadProjects];}
- (void)reloadProjects {
 NSUInteger generation=++self.reloadGeneration;dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
 NSMutableArray *a=[NSMutableArray new];NSFileManager *fm=NSFileManager.defaultManager;TMCPruneProjectTrash([Docs() stringByAppendingPathComponent:@".StudioTrash"],NSDate.date);
 if(self.trashMode){NSString *trash=[Docs() stringByAppendingPathComponent:@".StudioTrash"];for(NSString *name in [fm contentsOfDirectoryAtPath:trash error:nil]){NSString *p=Child(trash,name);BOOL dir=NO;if(p&&[fm fileExistsAtPath:p isDirectory:&dir]&&dir)[a addObject:p];}}
 else {
 for(NSString *name in [NSUserDefaults.standardUserDefaults arrayForKey:@"StudioRecent"]){if(!NameOK(name))continue;NSString *root=[name hasPrefix:@"Imported-"]?[Docs() stringByAppendingPathComponent:name]:[Projects() stringByAppendingPathComponent:name];BOOL dir=NO;if([fm fileExistsAtPath:root isDirectory:&dir]&&dir&&![a containsObject:root])[a addObject:root];}
 for(NSString *parent in @[Projects(),Docs()])for(NSString *name in [[fm contentsOfDirectoryAtPath:parent error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]){if([name hasPrefix:@"."]||([parent isEqual:Docs()]&&![name hasPrefix:@"Imported-"]))continue;NSString *root=Child(parent,name);BOOL dir=NO;if(root&&[fm fileExistsAtPath:root isDirectory:&dir]&&dir&&![a containsObject:root])[a addObject:root];}
 }
 NSMutableDictionary *dates=[NSMutableDictionary new],*counts=[NSMutableDictionary new];for(NSString *root in a){NSUInteger count=0;NSDate *date=LastSaved(root,&count);counts[root]=@(count);if(date)dates[root]=date;}[a sortUsingComparator:^NSComparisonResult(NSString *left,NSString *right){NSComparisonResult order=[(dates[right]?:NSDate.distantPast) compare:(dates[left]?:NSDate.distantPast)];return order==NSOrderedSame?[left localizedStandardCompare:right]:order;}];dispatch_async(dispatch_get_main_queue(),^{if(generation!=self.reloadGeneration)return;self.projectFileCounts=counts;self.recent=a;self.saveDates=dates;NSMutableSet *valid=[self.selectedProjects mutableCopy];[valid intersectSet:[NSSet setWithArray:a]];self.selectedProjects=valid?:[NSSet set];[self applyProjectFilter];[self updateProjectActions];[self.tableView reloadData];});});
}
- (void)showAllProjects{StudioHome *v=[[StudioHome alloc] initWithStyle:UITableViewStyleInsetGrouped];v.allProjects=YES;[self.navigationController pushViewController:v animated:YES];}
- (void)showTrash{StudioHome *v=[[StudioHome alloc] initWithStyle:UITableViewStyleInsetGrouped];v.trashMode=YES;[self.navigationController pushViewController:v animated:YES];}
- (void)editProject:(NSString *)root{StudioProjectSettings *v=[[StudioProjectSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=root;__weak typeof(self) w=self;v.completion=^{[w reloadProjects];};[self.navigationController pushViewController:v animated:YES];}
- (void)renameProject:(NSString *)root {
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"البند" message:@"تعديل اسم عرض المشروع والحفاظ على القيمة الأصلية لملف المصدر واسم المنتج." preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=ProjectName(root);field.accessibilityLabel=@"البند الجديد";}];
 [a addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"يرجى إعادة تسمية البند في وقت لاحق.");return;}NSString *name=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!NameOK(name)){Message(self,@"الشكل الخاطئ",@"يرجى استكمال اسم المشروع الصحيح.");return;}NSString *invalid=ValidateProject(root);if(invalid){Message(self,@"يرجى تعديل تشكيلة المشروع أولا.",invalid);return;}NSMutableDictionary *config=[Config(root) mutableCopy];config[@"name"]=name;NSError *error=nil;
 NSString *manifest=[root stringByAppendingPathComponent:@"MobileCompiler.json"],*control=[root stringByAppendingPathComponent:@"control"];NSData *oldManifest=[NSData dataWithContentsOfFile:manifest];NSString *old=[NSString stringWithContentsOfFile:control encoding:NSUTF8StringEncoding error:nil];
 if(!JSONWrite(config,manifest,&error)){Message(self,@"الإسم فشل",error.localizedDescription);return;}
 if(old){NSMutableArray *lines=[NSMutableArray new];BOOL found=NO;for(NSString *line in [old componentsSeparatedByString:@"\n"]){if([line hasPrefix:@"Name:"]){[lines addObject:[@"Name: " stringByAppendingString:name]];found=YES;}else [lines addObject:line];}if(!found)[lines insertObject:[@"الاسم:" stringByAppendingString:name] atIndex:0];if(![[lines componentsJoinedByString:@"\n"] writeToFile:control atomically:YES encoding:NSUTF8StringEncoding error:&error]){if(oldManifest)[oldManifest writeToFile:manifest atomically:YES];else [NSFileManager.defaultManager removeItemAtPath:manifest error:nil];Message(self,@"الإسم فشل",error.localizedDescription);return;}}
 MarkSaved(root);[self reloadProjects];}]];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)deleteProject:(NSString *)root {
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Confirm حذف المشروع؟" message:[NSString stringWithFormat:@"المشروع &quot;%@\"سوف يُبقي في (فايربين) لمدة 7 أيام، يُحذف بشكل دائم بعد انتهاء الصلاحية\".",ProjectName(root)] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive handler:^(id action){[self deleteProjectConfirmed:root];}]];[self presentViewController:a animated:YES completion:nil];
}
- (void)deleteProjectConfirmed:(NSString *)root {TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"حذف المشروع، من فضلك..");return;}[[TMCGitAutomation shared] cancelPending:root];
 NSString *parent=root.stringByDeletingLastPathComponent;if(![parent isEqual:Projects()]&&![parent isEqual:Docs()])return;
 NSString *trash=[Docs() stringByAppendingPathComponent:@".StudioTrash"];NSError *e=nil;[NSFileManager.defaultManager createDirectoryAtPath:trash withIntermediateDirectories:YES attributes:nil error:&e];NSString *dest=[trash stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
 NSDictionary *entry=@{@"originalName":root.lastPathComponent,@"parent":[parent isEqual:Projects()]?@"المشاريع":@"Documents",@"deletedAt":@(NSDate.date.timeIntervalSince1970)};
 if(e||!JSONWrite(entry,[root stringByAppendingPathComponent:@".studio-trash.json"],&e)||![NSFileManager.defaultManager moveItemAtPath:root toPath:dest error:&e]){[NSFileManager.defaultManager removeItemAtPath:[root stringByAppendingPathComponent:@".studio-trash.json"] error:nil];Message(self,@"تحذف ناقصة",e.localizedDescription);return;}
 NSMutableArray *recent=[[NSUserDefaults.standardUserDefaults arrayForKey:@"StudioRecent"] mutableCopy];[recent removeObject:root.lastPathComponent];[NSUserDefaults.standardUserDefaults setObject:recent?:@[] forKey:@"StudioRecent"];if([[NSUserDefaults.standardUserDefaults stringForKey:@"ImportedProject"] isEqual:root.lastPathComponent])[NSUserDefaults.standardUserDefaults removeObjectForKey:@"ImportedProject"];[self reloadProjects];
}
- (void)restoreProject:(NSString *)root {
 NSData *data=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@".studio-trash.json"]];id entry=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSString *name=[entry isKindOfClass:NSDictionary.class]?entry[@"originalName"]:nil;if(![name isKindOfClass:NSString.class]||!NameOK(name)){Message(self,@"لا يمكن فتح رسالة",@"The project file is kept at the wastebin. يرجى تصدير نسخة والتحقق من ذلك..");return;}
 NSString *parent=[entry[@"parent"] isEqual:@"المشاريع"]?Projects():Docs();NSString *dest=[parent stringByAppendingPathComponent:name];if([NSFileManager.defaultManager fileExistsAtPath:dest])dest=[parent stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-Recovered-%@",[parent isEqual:Docs()]?@"Imported":name,NSUUID.UUID.UUIDString]];
 NSError *e=nil;if(![NSFileManager.defaultManager moveItemAtPath:root toPath:dest error:&e]){Message(self,@"Restore incomplete",e.localizedDescription);return;}[NSFileManager.defaultManager removeItemAtPath:[dest stringByAppendingPathComponent:@".studio-trash.json"] error:nil];RecordRecent(dest);[self reloadProjects];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)i {
 NSArray *rows=self.allProjects&&!self.trashMode?self.visibleProjects:self.recent;if(self.selectionMode||i.row>=rows.count)return nil;NSString *root=rows[i.row];__weak typeof(self) w=self;
 if(self.trashMode){UIContextualAction *restore=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"استعادة" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w restoreProject:root];}];restore.backgroundColor=UIColor.systemGreenColor;return [UISwipeActionsConfiguration configurationWithActions:@[restore]];}
 UIContextualAction *del=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"حذف" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w deleteProject:root];}];del.image=[UIImage systemImageNamed:@"trash"];
 UIContextualAction *share=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"مشاركة" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w shareProject:root];}];share.image=[UIImage systemImageNamed:@"square.and.arrow.up"];share.backgroundColor=UIColor.systemGreenColor;
 UIContextualAction *edit=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"تحرير" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w editProject:root];}];UIImage *editIcon=[UIImage systemImageNamed:@"pencil"];editIcon.accessibilityLabel=@"Edit إعدادات المشروع";edit.image=editIcon;edit.backgroundColor=UIColor.systemYellowColor;
 UISwipeActionsConfiguration *config=[UISwipeActionsConfiguration configurationWithActions:@[del,edit,share]];config.performsFirstActionWithFullSwipe=NO;return config;
}
- (void)shareProject:(NSString *)root{
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"حصص البنود" message:@"Share الشفرة المصدرية Default Excludes Git History، الحالة الراهنة، المفتاح المشترك وبناء المخبأ. المحفوظات الكاملة تحتوي على جميع الملفات في الدليل الجذري، يرجى تأكيد مدى التقاسم." preferredStyle:UIAlertControllerStyleAlert];
 [sheet addAction:[UIAlertAction actionWithTitle:@"Share الشفرة المصدرية ZIP" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self shareProject:root sourceOnly:YES];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"محفوظات كاملة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self shareProject:root sourceOnly:NO];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:sheet animated:YES completion:nil];
}
- (void)shareProject:(NSString *)root sourceOnly:(BOOL)sourceOnly{
 if(self.sharingProject)return;self.sharingProject=YES;
 UIAlertController *progress=[UIAlertController alertControllerWithTitle:@"شركة ضغط" message:@"فريق تقاسم النظام المفتوح بعد التعبئة." preferredStyle:UIAlertControllerStyleAlert];
 [self presentViewController:progress animated:YES completion:^{
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
   NSFileManager *fm=NSFileManager.defaultManager;NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"ProjectShare-" stringByAppendingString:NSUUID.UUID.UUIDString]];
   NSString *name=ProjectName(root);if(!NameOK(name))name=@"المشروع";NSURL *output=[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]]];
   NSError *error=nil;[fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error];
   __block NSError *copyError=nil;NSString *shareRoot=root;
   if(sourceOnly){shareRoot=[folder stringByAppendingPathComponent:@"Source"];TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease acquire];if(!TMCCopyProject(root,shareRoot,YES,[NSProgress progressWithTotalUnitCount:1],nil,&error))shareRoot=nil;}
   if(!error){NSFileCoordinator *coordinator=[[NSFileCoordinator alloc] initWithFilePresenter:nil];[coordinator coordinateReadingItemAtURL:[NSURL fileURLWithPath:shareRoot] options:NSFileCoordinatorReadingForUploading error:&error byAccessor:^(NSURL *archive){[fm copyItemAtURL:archive toURL:output error:&copyError];}];}
   NSError *failure=error?:copyError;
   dispatch_async(dispatch_get_main_queue(),^{self.sharingProject=NO;[progress dismissViewControllerAnimated:YES completion:^{
    if(failure){[fm removeItemAtPath:folder error:nil];Message(self,@"Project ضغط failed",failure.localizedDescription);return;}
    UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[output] applicationActivities:nil];sheet.popoverPresentationController.sourceView=self.view;sheet.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);
    sheet.completionWithItemsHandler=^(UIActivityType type,BOOL completed,NSArray *items,NSError *shareError){[fm removeItemAtPath:folder error:nil];};[self presentViewController:sheet animated:YES completion:nil];
   }];});
  });
 }];
}
- (void)createProject{[self.navigationController pushViewController:[[StudioCreate alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];}
- (void)settings{[self.navigationController pushViewController:[[StudioSettings alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return self.allProjects&&!self.trashMode?(self.visibleProjects.count?:1):self.recent.count?(self.trashMode?self.recent.count:MIN(3,self.recent.count)):1;}
- (void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];UIView *header=self.tableView.tableHeaderView;if(!header)return;CGFloat width=self.tableView.bounds.size.width;UIStackView *stack=header.subviews.firstObject;CGFloat height=[stack systemLayoutSizeFittingSize:CGSizeMake(MAX(1,width-44),UILayoutFittingCompressedSize.height) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height+14;if(fabs(header.bounds.size.height-height)>1||fabs(header.bounds.size.width-width)>1){header.frame=CGRectMake(0,0,width,height);self.tableView.tableHeaderView=header;}}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section{return self.allProjects&&!self.trashMode?CGFLOAT_MIN:38;}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)section {
 if(self.allProjects&&!self.trashMode)return nil;
 UIView *header=[UIView new];UILabel *label=Label(self.trashMode?@"مشروع استعادة السلالم اليسرى":@"المشاريع الأخيرة",12,YES);label.textColor=UIColor.secondaryLabelColor;label.translatesAutoresizingMaskIntoConstraints=NO;[header addSubview:label];[NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:22],[label.centerYAnchor constraintEqualToAnchor:header.centerYAnchor]]];
 if(!self.allProjects&&!self.trashMode){UIButton *all=[UIButton buttonWithType:UIButtonTypeSystem];[all setTitle:@"جميع البنود" forState:UIControlStateNormal];all.accessibilityLabel=@"جميع البنود";all.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium];all.tintColor=Gold();all.translatesAutoresizingMaskIntoConstraints=NO;[all addTarget:self action:@selector(showAllProjects) forControlEvents:UIControlEventTouchUpInside];[header addSubview:all];[NSLayoutConstraint activateConstraints:@[[all.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-22],[all.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],[all.heightAnchor constraintEqualToConstant:44],[label.trailingAnchor constraintLessThanOrEqualToAnchor:all.leadingAnchor constant:-12]]];}return header;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)section{return self.trashMode?@"أبقوا المهبل لمدة 7 أيام ونظفوه بشكل دائم عندما يكون البرنامج التالي جاهزاً. الجهة اليسرى للصحافة.":@"Llide Project Shares ZIP، Edit Settings or Delete.";}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];if(!self.recent.count){c.textLabel.text=self.trashMode?@"فارغة":@"إنشاء المشروع الأول أو المشروع القائم المفتوح";c.textLabel.font=[UIFont systemFontOfSize:13];c.textLabel.textColor=UIColor.secondaryLabelColor;return c;}NSArray *rows=self.allProjects&&!self.trashMode?self.visibleProjects:self.recent;if(i.row>=rows.count){c.textLabel.text=self.projectSearch.searchBar.text.length?@"لا تطابق":@"لا يوجد مشروع بعد";c.textLabel.textColor=UIColor.secondaryLabelColor;return c;}NSString *p=rows[i.row];c.textLabel.text=ProjectName(p);c.textLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightMedium];NSDate *date=self.saveDates[p];NSString *saved=SavedTimeLabel(date,NSDate.date);NSUInteger files=[self.projectFileCounts[p] unsignedIntegerValue];c.detailTextLabel.text=[NSString stringWithFormat:@"%@ · %luالملف - الادخار النهائي%@",[Config(p)[@"package"] isEqual:@NO]?@"المكتبة الديناميكية":@"Plugin Project",(unsigned long)files,saved];c.detailTextLabel.numberOfLines=2;c.detailTextLabel.font=[UIFont systemFontOfSize:11];if(date){NSDateFormatter *exact=[NSDateFormatter new];exact.dateFormat=@"مرحى";c.accessibilityValue=[@"آخر إنقاذ" stringByAppendingString:[exact stringFromDate:date]];}c.detailTextLabel.textColor=UIColor.secondaryLabelColor;c.imageView.image=[UIImage systemImageNamed:@"curlybraces.square"];c.imageView.tintColor=Gold();if(self.selectionMode){c.accessoryView=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:[self.selectedProjects containsObject:p]?@"checkmark.circle.fill":@"circle"]];((UIImageView *)c.accessoryView).tintColor=Gold();}c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i{return 76;}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{[t deselectRowAtIndexPath:i animated:YES];NSArray *rows=self.allProjects&&!self.trashMode?self.visibleProjects:self.recent;if(i.row>=rows.count)return;NSString *path=rows[i.row];if(self.selectionMode){[self toggleProject:path];return;}if(self.trashMode){[self restoreProject:path];return;}if(self.projectSearch.active){self.pendingProject=path;self.projectSearch.active=NO;}else[self openSelectedProject:path];}
- (void)openSelectedProject:(NSString *)path{
 UIView *host=self.navigationController.view;if([host viewWithTag:8048])return;
 MBProgressHUD *hud=[MBProgressHUD showHUDAddedTo:host animated:!UIAccessibilityIsReduceMotionEnabled()];hud.tag=8048;hud.removeFromSuperViewOnHide=YES;hud.mode=MBProgressHUDModeAnnularDeterminate;hud.contentColor=Gold();hud.margin=18;hud.minSize=CGSizeMake(92,92);hud.animationType=MBProgressHUDAnimationFade;hud.backgroundView.style=MBProgressHUDBackgroundStyleSolidColor;hud.backgroundView.color=UIColor.clearColor;hud.bezelView.style=UIAccessibilityIsReduceTransparencyEnabled()?MBProgressHUDBackgroundStyleSolidColor:MBProgressHUDBackgroundStyleBlur;hud.bezelView.color=UIColor.secondarySystemBackgroundColor;
 NSProgress *progress=[NSProgress progressWithTotalUnitCount:3];hud.progressObject=progress;hud.label.font=[UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];hud.label.text=@"مشاريع التفتيش";hud.label.numberOfLines=1;hud.isAccessibilityElement=YES;hud.accessibilityLabel=@"المشروع المفتوح";hud.accessibilityValue=@"مشاريع التفتيش";
 self.tableView.userInteractionEnabled=NO;
 // Count completed work, never advance a fake timer toward 100 percent.
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  BOOL directory=NO;BOOL exists=[NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory];
  NSDictionary *config=exists&&directory?Config(path):nil;
  dispatch_async(dispatch_get_main_queue(),^{
   if(!exists||!directory){[hud hideAnimated:NO];self.tableView.userInteractionEnabled=YES;Message(self,@"Project غير موجود",@"Re-select Project Directory.");return;}
   (void)config;progress.completedUnitCount=1;hud.label.text=@"اقرأ المفاوضة";hud.accessibilityValue=hud.label.text;
   dispatch_async(dispatch_get_main_queue(),^{
    StudioEditor *v=[StudioEditor new];v.root=path;self.loadingEditor=v;__weak StudioEditor *weakEditor=v;__weak typeof(self) weakHome=self;
    v.initialSyntaxReady=^{progress.completedUnitCount=3;hud.label.text=@"جاهز";hud.accessibilityValue=hud.label.text;
     // Let the completed state render once, then navigate without a forced delay.
     dispatch_async(dispatch_get_main_queue(),^{StudioHome *home=weakHome;StudioEditor *editor=weakEditor;[hud hideAnimated:NO];home.tableView.userInteractionEnabled=YES;if(home&&editor)[home.navigationController pushViewController:editor animated:YES];home.loadingEditor=nil;});};
    [v loadViewIfNeeded];progress.completedUnitCount=2;hud.label.text=@"فتحة";hud.accessibilityValue=hud.label.text;
    if(v.initialSyntaxReady){void (^ready)(void)=v.initialSyntaxReady;v.initialSyntaxReady=nil;if(ready)ready();}
   });
  });
 });
}
- (void)didDismissSearchController:(UISearchController *)search{if(self.pendingProject){NSString *path=self.pendingProject;self.pendingProject=nil;[self openSelectedProject:path];}}
- (void)openProject{
 if(self.presentedViewController||self.importer.importInProgress)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"البند المفتوح" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
 [a addAction:[UIAlertAction actionWithTitle:@"الوثائق الواردة" style:UIAlertActionStyleDefault handler:^(id action){UIViewController *v=TFIncomingHistory();[self.navigationController pushViewController:v animated:YES];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"Import from a file or الأرشيف" style:UIAlertActionStyleDefault handler:^(id action){[self importLocalProject];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"الاستنساخ من مستودع غيت" style:UIAlertActionStyleDefault handler:^(id action){__weak typeof(self) weak=self;UIViewController *v=TMCGitCloneController(Projects(),^(NSString *root){[weak.navigationController popToViewController:weak animated:NO];[weak openSelectedProject:root];});[self.navigationController pushViewController:v animated:YES];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=self.tableView.tableHeaderView;a.popoverPresentationController.sourceRect=CGRectMake(20,220,180,44);[self presentViewController:a animated:YES completion:nil];
}
- (void)importLocalProject{
 if(self.presentedViewController||self.importer.importInProgress)return;
 self.importer=[CompilerController new];
 self.importer.presentationHost=self;
 __weak typeof(self) weakSelf=self;
 self.importer.importCompletion=^(NSString *path){[weakSelf openSelectedProject:path];};
 [self.importer importSource];
}
@end

NSArray<NSDictionary *> *TFAIInternalProjects(void) {
 NSMutableArray *items=[NSMutableArray new];NSFileManager *fm=NSFileManager.defaultManager;
 // Match the home screen: created projects and legacy imported projects.
 for(NSString *base in @[Projects(),Docs()])for(NSString *name in [fm contentsOfDirectoryAtPath:base error:nil]){
  if([name hasPrefix:@"."]||([base isEqual:Docs()]&&![name hasPrefix:@"Imported-"]))continue;
  NSString *root=Child(base,name);NSDictionary *a=root?[fm attributesOfItemAtPath:root error:nil]:nil;
  if(![a[NSFileType] isEqual:NSFileTypeDirectory])continue;
  NSString *identifier=TFAIProjectID(root);if(!identifier)continue;
  [items addObject:@{@"id":identifier,@"name":ProjectName(root),@"root":root}];
 }
 return [items sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"name"] localizedStandardCompare:b[@"name"]];}];
}
// Conversation-owned project service. Storage remains in its original scope.
static void AIWorkspaceTool(NSMutableDictionary *owner,NSString *tool,NSDictionary *args,TFAIResult completion){
 if([tool isEqual:@"cancel_workspace"]){[(NSProgress *)owner[@"workspaceProgress"] cancel];[(TMCGitService *)owner[@"workspaceGit"] setCancelled:YES];completion(@{},nil);return;}
 if([tool isEqual:@"list_projects"]){NSMutableArray *items=[NSMutableArray new];for(NSDictionary *p in TFAIInternalProjects())[items addObject:@{@"project_id":p[@"id"],@"name":p[@"name"]}];completion(@{@"projects":items},nil);return;}
 if(![@[@"create_project",@"clone_project",@"select_project"] containsObject:tool]){StudioEditor *editor=owner[@"editor"];if(editor)[editor aiTool:tool arguments:args completion:completion];else completion(nil,[NSError errorWithDomain:@"AI.Workspace" code:1 userInfo:@{NSLocalizedDescriptionKey:@"الرجاء خلق أولا، شطب أو اختيار البنود"}]);return;}
 NSProgress *progress=[NSProgress progressWithTotalUnitCount:1];owner[@"workspaceProgress"]=progress;
 dispatch_async(TMCGitService.queue,^{NSError *error=nil;NSString *root=nil,*name=args[@"name"];
 if([tool isEqual:@"select_project"]){for(NSDictionary *p in TFAIInternalProjects())if([p[@"id"] isEqual:args[@"project_id"]]){root=p[@"root"];name=p[@"name"];}if(!root)error=[NSError errorWithDomain:@"AI.Workspace" code:2 userInfo:@{NSLocalizedDescriptionKey:@"البنود المنقولة أو غير موجود، البنود المعاد إدراجها"}];}
 else if(!NameOK(name)||name.length>80||[name hasPrefix:@"."]){error=[NSError errorWithDomain:@"AI.Workspace" code:3 userInfo:@{NSLocalizedDescriptionKey:@"يرجى الإدخال"}];}
 else {root=[Projects() stringByAppendingPathComponent:name];NSString *temp=[Projects() stringByAppendingPathComponent:[@".creating-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 if([NSFileManager.defaultManager fileExistsAtPath:root])error=[NSError errorWithDomain:@"AI.Workspace" code:4 userInfo:@{NSLocalizedDescriptionKey:@"نفس الإسم (زكس كيز) لا يكتب"}];
 else {BOOL ok=NO;if([tool isEqual:@"clone_project"]){NSURLComponents *url=[NSURLComponents componentsWithString:args[@"url"]];if([url.scheme.lowercaseString isEqual:@"https"]&&url.host.length&&!url.user&&!url.password&&!url.query&&!url.fragment){TMCGitService *git=[[TMCGitService alloc]initWithRoot:temp];dispatch_sync(dispatch_get_main_queue(),^{owner[@"workspaceGit"]=git;git.cancelled=progress.cancelled;});ok=[git cloneURL:args[@"url"] error:&error];if(ok)ok=TMCPrepareImportedProject(temp,name,&error)!=nil;}else error=[NSError errorWithDomain:@"AI.Workspace" code:5 userInfo:@{NSLocalizedDescriptionKey:@"ينبغي أن يكون عنوان المستودع هو HTTPS URL بدون وثائق داعمة"}];}
 else {NSString *kind=args[@"template"];if([@[@"logos",@"objectivec",@"dylib"] containsObject:kind]){NSString *resource=[kind isEqual:@"logos"]?@"SampleProject":@"SampleObjectiveC";ok=[NSFileManager.defaultManager copyItemAtPath:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:resource] toPath:temp error:&error];if(ok){NSMutableDictionary *config=[Config(temp) mutableCopy]?:[NSMutableDictionary new];config[@"name"]=name;config[@"productName"]=@"DylixTweak";config[@"sources"]=[kind isEqual:@"logos"]?@[@"Tweak.xm"]:@[@"Test.m"];config[@"frameworks"]=[kind isEqual:@"logos"]?@[@"Foundation",@"UIKit",@"CydiaSubstrate"]:@[@"Foundation",@"UIKit"];if([kind isEqual:@"dylib"])config[@"package"]=@NO;ok=JSONWrite(config,[temp stringByAppendingPathComponent:@"MobileCompiler.json"],&error);}}else error=[NSError errorWithDomain:@"AI.Workspace" code:6 userInfo:@{NSLocalizedDescriptionKey:@"نموذج يرجى الاختيار"}];}
 if(progress.cancelled){ok=NO;error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:@{NSLocalizedDescriptionKey:@"عملية المشروع الملغاة"}];}if(ok)ok=[NSFileManager.defaultManager moveItemAtPath:temp toPath:root error:&error];if(!ok){[NSFileManager.defaultManager removeItemAtPath:temp error:nil];if(!error)error=[NSError errorWithDomain:@"AI.Workspace" code:7 userInfo:@{NSLocalizedDescriptionKey:@"فشل إنشاء المشروع"}];}else MarkSaved(root);}}
 dispatch_async(dispatch_get_main_queue(),^{if(owner[@"workspaceProgress"]==progress){[owner removeObjectForKey:@"workspaceGit"];[owner removeObjectForKey:@"workspaceProgress"];}if(error||progress.cancelled){completion(nil,error?:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);return;}StudioEditor *editor=[StudioEditor new];editor.root=root;[editor loadViewIfNeeded];owner[@"editor"]=editor;completion(@{@"root":root,@"projectID":TFAIProjectID(root),@"name":name?:root.lastPathComponent},nil);});
 });
}
// Remote uses these adapters instead of duplicating Studio project/build behavior.
void DXStudioWorkspace(NSMutableDictionary *owner,NSString *tool,NSDictionary *arguments,TFAIResult completion){
 NSCAssert(NSThread.isMainThread,@"مكيف الفضاء الاستوديو يعمل على");AIWorkspaceTool(owner,tool,arguments,completion);
}
NSDictionary *DXStudioWorkspaceState(NSMutableDictionary *owner){
 NSCAssert(NSThread.isMainThread,@"بناء ستوديو يُديرُ الولايةَ على الرئيسِ");StudioEditor *editor=owner[@"editor"];if(!editor)return @{};
 NSString *log=editor.engine.console.text?:@"";if(log.length>24000)log=[log substringFromIndex:log.length-24000];
 return @{@"busy":@(editor.busy),@"log":log,@"buildID":editor.engine.lastBuild.lastPathComponent?:@"",@"result":[editor aiBuildResult]};
}

static void OpenAISession(UINavigationController *nav,NSDictionary *record,id sourceEditor) {
 if(!nav)return;NSString *scope=record[@"storageProjectID"]?:@"general",*identifier=record[@"id"];TFAIFlushOpenSession(scope,identifier);
 __weak UINavigationController *weakNav=nav;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSMutableDictionary *session=[TFAISessions loadSession:identifier project:scope];dispatch_async(dispatch_get_main_queue(),^{UINavigationController *n=weakNav;if(!n||!session)return;if([record[@"incomingAttachments"] isKindOfClass:NSArray.class]){NSMutableArray *pending=[session[@"pendingAttachments"] mutableCopy]?:[NSMutableArray new];for(NSDictionary *entry in record[@"incomingAttachments"])if(![pending containsObject:entry])[pending addObject:entry];session[@"pendingAttachments"]=pending;[TFAISessions saveMetadata:@{@"pendingAttachments":pending} identifier:identifier project:scope error:nil];}
  if(![scope isEqual:@"general"]){NSDictionary *project=nil;for(NSDictionary *p in TFAIInternalProjects())if([p[@"id"] isEqual:(session[@"associatedProjectID"]?:session[@"workspaceID"]?:scope)]){project=p;break;}if(!project){Message(n.topViewController,@"البنود المرتبطة بها لم تعد متاحة",@"تاريخ الدورة. يرجى إعادة ندب البنود المتاحة من قائمة الدورة؛ الطريق القديم لا يستخدم تلقائيا.");return;}StudioEditor *editor=nil;if(![editor.root isEqual:project[@"root"]]){editor=[StudioEditor new];editor.root=project[@"root"];[editor loadViewIfNeeded];}editor.aiNavigation=n;session[@"projectName"]=project[@"name"];session[@"projectRoot"]=project[@"root"];[editor openAIRecord:session];return;}
  NSMutableDictionary *owner=[NSMutableDictionary new];NSString *workspaceRoot=@"";for(NSDictionary *p in TFAIInternalProjects())if([p[@"id"] isEqual:(session[@"associatedProjectID"]?:session[@"workspaceID"])]){workspaceRoot=p[@"root"];StudioEditor *editor=[StudioEditor new];editor.root=workspaceRoot;[editor loadViewIfNeeded];owner[@"editor"]=editor;session[@"projectName"]=p[@"name"];session[@"projectRoot"]=workspaceRoot;break;}
  void (^bridge)(NSString *,NSDictionary *,TFAIResult)=^(NSString *tool,NSDictionary *arguments,TFAIResult completion){AIWorkspaceTool(owner,tool,arguments,completion);};
  id<TFAIRuntime> runtime=TFAICreateRuntime(workspaceRoot,@"general",bridge);UIViewController *chat=TFAIChatController(workspaceRoot,@"general",runtime,^(NSString *path,NSUInteger line){StudioEditor *editor=owner[@"editor"];if(editor){[weakNav pushViewController:editor animated:YES];}});chat=TFAIConfigureChat(chat,session,!workspaceRoot.length,^(NSDictionary *project){AssociateAISession(weakNav,session,project);});TFAISetProjectContext(chat,owner,bridge);TFAISetSessionOpener(chat,^(NSDictionary *r){OpenAISession(weakNav,r,nil);});if([n.viewControllers containsObject:chat])[n popToViewController:chat animated:YES];else{UINavigationController *old=chat.navigationController;if(old){NSMutableArray *stack=[old.viewControllers mutableCopy];[stack removeObject:chat];[old setViewControllers:stack animated:NO];}[n pushViewController:chat animated:YES];}
 });});
}
static void AssociateAISession(UINavigationController *nav,NSDictionary *record,NSDictionary *project) {
 if(!nav||![record isKindOfClass:NSDictionary.class]||![project isKindOfClass:NSDictionary.class])return;NSDictionary *actual=nil;for(NSDictionary *p in TFAIInternalProjects())if([p[@"id"] isEqual:project[@"id"]]){actual=p;break;}if(!actual)return;
 NSString *scope=record[@"storageProjectID"]?:@"general";
 UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"الصلة بالدورة الحالية؟" message:[NSString stringWithFormat:@"الهدف: ستستكمل %@ \n سياق الدورة الحالية ولا تنشئ دورة جديدة؛ Original Chat، المرفق، وسيُحتفظ بنتيجة ملف الطين/الرأس وسجل الأدوات..",actual[@"name"]] preferredStyle:UIAlertControllerStyleAlert];
 [confirm addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [confirm addAction:[UIAlertAction actionWithTitle:@"رابطة الدورة الحالية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){if(TFAISessionHasLiveRun(scope,record[@"id"])){Message(nav.topViewController,@"يرجى وقف المهمة الحالية.",@"وستُحتفظ ببنود الربط بعد انتهاء المهمة والدورة الحالية.");return;}TFAIFlushOpenSession(scope,record[@"id"]);dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSMutableDictionary *current=[TFAISessions loadSession:record[@"id"] project:scope];NSError *error=nil;BOOL ok=NO;if(current){NSDictionary *metadata=@{@"projectName":actual[@"name"]?:@"المشاريع",@"projectRoot":actual[@"root"]?:@"",@"associatedProjectID":actual[@"id"]?:@"",@"workspaceID":actual[@"id"]?:@""};ok=[TFAISessions saveMetadata:metadata identifier:record[@"id"] project:scope error:&error];if(ok)current=[TFAISessions loadSession:record[@"id"] project:scope];}else error=[NSError errorWithDomain:@"TFAISessions" code:404 userInfo:@{NSLocalizedDescriptionKey:@"الدورة الحالية هي بالفعل غير موجود. يرجى تجديد قائمة الدورات."}];dispatch_async(dispatch_get_main_queue(),^{if(!ok){Message(nav.topViewController,@"الرابطة فشلت",error.localizedDescription?:@"الدورة الحالية");return;}if(current)OpenAISession(nav,current,nil);else Message(nav.topViewController,@"اكتملت",@"الدورة الحالية");});});}]];
 [nav.topViewController presentViewController:confirm animated:YES completion:nil];
}
#include "WorkspaceSplit.inc"
@interface TFStudioTabs : UITabBarController <UITabBarControllerDelegate>
@property BOOL tabUpdateScheduled;
@property (weak) UIViewController *legacyInsetOwner;
@property CGFloat legacyInsetAdjustment;
@end
@implementation TFStudioTabs
- (BOOL)workspaceWantsHiddenTabBar{
 if([NSUserDefaults.standardUserDefaults boolForKey:@"StudioAlwaysShowTabBar"])return NO;
 UIViewController *selected=self.selectedViewController;
 if([selected isKindOfClass:TFWorkspaceSplit.class]){TFWorkspaceSplit *split=(id)selected;if(split.transferring)return self.tabBar.hidden;return split.listNavigation.viewControllers.count>1||(!split.collapsed&&split.detailNavigation.viewControllers.count&&split.detailNavigation.viewControllers.firstObject!=split.placeholder);}
 if([selected isKindOfClass:UINavigationController.class])return ((UINavigationController *)selected).viewControllers.count>1;
 return NO;
}
- (void)refreshWorkspaceTabBar{
 BOOL hidden=[self workspaceWantsHiddenTabBar];for(UIViewController *v in self.viewControllers)if([v isKindOfClass:TFWorkspaceSplit.class])[(TFWorkspaceSplit *)v updateReturnHomeButton:hidden&&v==self.selectedViewController];
 if(@available(iOS 18.0,*)){if(self.isTabBarHidden!=hidden)[self setTabBarHidden:hidden animated:NO];}
 else{if(self.legacyInsetOwner){UIEdgeInsets insets=self.legacyInsetOwner.additionalSafeAreaInsets;insets.bottom+=self.legacyInsetAdjustment;self.legacyInsetOwner.additionalSafeAreaInsets=insets;self.legacyInsetOwner=nil;self.legacyInsetAdjustment=0;}
 self.tabBar.hidden=hidden;if(hidden){UIViewController *owner=self.selectedViewController;CGFloat height=MAX(0,self.tabBar.bounds.size.height-self.view.safeAreaInsets.bottom);UIEdgeInsets insets=owner.additionalSafeAreaInsets;insets.bottom-=height;owner.additionalSafeAreaInsets=insets;self.legacyInsetOwner=owner;self.legacyInsetAdjustment=height;}}
}
- (void)workspaceNavigationChanged:(NSNotification *)note{if(self.tabUpdateScheduled)return;self.tabUpdateScheduled=YES;dispatch_async(dispatch_get_main_queue(),^{self.tabUpdateScheduled=NO;[self refreshWorkspaceTabBar];});}
- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController{[self workspaceNavigationChanged:nil];}
- (void)setSelectedIndex:(NSUInteger)index{[super setSelectedIndex:index];[self workspaceNavigationChanged:nil];}
- (void)setSelectedViewController:(UIViewController *)controller{[super setSelectedViewController:controller];[self workspaceNavigationChanged:nil];}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];[self refreshWorkspaceTabBar];}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];}
- (void)viewDidLoad{[super viewDidLoad];self.delegate=self;[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceNavigationChanged:) name:@"DylixWorkspaceNavigationChanged" object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceNavigationChanged:) name:NSUserDefaultsDidChangeNotification object:nil];self.tabBar.tintColor=Gold();if(@available(iOS 26.0,*)){}else{UITabBarAppearance *a=[UITabBarAppearance new];[a configureWithDefaultBackground];a.backgroundEffect=UIAccessibilityIsReduceTransparencyEnabled()?nil:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];if(UIAccessibilityIsReduceTransparencyEnabled())a.backgroundColor=UIColor.systemBackgroundColor;self.tabBar.standardAppearance=a;self.tabBar.scrollEdgeAppearance=a;}}
@end
UIViewController *TMCStudioRoot(void) {
 TFStudioTabs *tabs=[TFStudioTabs new];TFWorkspaceListNavigation *projects=[[TFWorkspaceListNavigation alloc] initWithRootViewController:[[StudioHome alloc] initWithStyle:UITableViewStyleGrouped]];
 __block __weak UINavigationController *weakAI=nil;UIViewController *home=TFAISessionHomeController(nil,^NSArray *{return TFAIInternalProjects();},^(NSDictionary *record){OpenAISession(weakAI,record,nil);},^(NSDictionary *record,NSDictionary *project){AssociateAISession(weakAI,record,project);});
 TFWorkspaceListNavigation *ai=[[TFWorkspaceListNavigation alloc] initWithRootViewController:home];weakAI=ai;TMCNavigationController *settings=[[TMCNavigationController alloc] initWithRootViewController:[[StudioSettings alloc] initWithStyle:UITableViewStyleInsetGrouped]];
 [projects.topViewController loadViewIfNeeded];[home loadViewIfNeeded];[settings.topViewController loadViewIfNeeded];projects.tabBarItem=[[UITabBarItem alloc] initWithTitle:@"المشاريع" image:[UIImage systemImageNamed:@"square.stack.3d.up"] tag:0];ai.tabBarItem=[[UITabBarItem alloc] initWithTitle:@"محادثة الذكاء الاصطناعي" image:[UIImage systemImageNamed:@"bubble.left.and.bubble.right"] tag:1];settings.tabBarItem=[[UITabBarItem alloc] initWithTitle:@"الإعدادات" image:[UIImage systemImageNamed:@"slider.horizontal.3"] tag:2];TMCNavigationController *ipa=[[TMCNavigationController alloc]initWithRootViewController:TMCIPAStudioRoot()];ipa.tabBarItem=[[UITabBarItem alloc]initWithTitle:@"بناء IPA" image:[UIImage systemImageNamed:@"shippingbox.fill"] tag:3];tabs.viewControllers=@[TFAdaptiveWorkspace(projects),ipa,settings];return tabs;
}
void TMCOpenAIConversation(UIViewController *root,NSString *sessionID,NSString *projectID){return;if(![root isKindOfClass:UITabBarController.class])return;UITabBarController *tabs=(id)root;if(tabs.viewControllers.count<2)return;tabs.selectedIndex=1;UINavigationController *nav=TFWorkspaceNavigation(tabs.viewControllers[1]);if(![nav isKindOfClass:UINavigationController.class])return;if(sessionID.length)OpenAISession(nav,@{@"id":sessionID,@"storageProjectID":projectID?:@"general"},nil);}
UIViewController *TMCStudioHome(void){return [[StudioHome alloc] initWithStyle:UITableViewStyleGrouped];}
#if TARGET_OS_SIMULATOR
#include "../tests/DataSettings237.inc"
UIViewController *TMCStudioSettingsRegression(void){StudioSettings *v=[[StudioSettings alloc]initWithStyle:UITableViewStyleInsetGrouped];
#if TARGET_OS_SIMULATOR
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSMutableArray *groups=[NSMutableArray new];for(NSInteger s=0;s<[v numberOfSectionsInTableView:v.tableView];s++){NSMutableArray *rows=[NSMutableArray new];for(NSInteger n=0;n<[v tableView:v.tableView numberOfRowsInSection:s];n++)[rows addObject:[v tableView:v.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:n inSection:s]].textLabel.text?:@""];[groups addObject:@{@"title":[v tableView:v.tableView titleForHeaderInSection:s],@"rows":rows}];}JSONWrite(@{@"groups":groups,@"localizations":NSBundle.mainBundle.localizations,@"preferred":NSBundle.mainBundle.preferredLocalizations},[Docs() stringByAppendingPathComponent:@"settings155-tests.json"],nil);});
#endif
 return v;}
UIViewController *TMCStudioFileActionsRegression(void){
 NSString *root=[Projects() stringByAppendingPathComponent:[@"FileActions-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
 NSString *source=@"ThisIsAVeryLongSourceFilenameForTruncationTesting.m";
 [@"int file_action_fixture = 1;\n" writeToFile:[root stringByAppendingPathComponent:source] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 [@"Package: com.example.filefixture\nName: File actions fixture\nVersion: 1.0\n" writeToFile:[root stringByAppendingPathComponent:@"control"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 JSONWrite(@{@"name":@"النسيج",@"sources":@[source],@"package":@NO},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 MarkSaved(root);RecordRecent(root);StudioEditor *editor=[StudioEditor new];editor.root=root;__weak StudioEditor *weak=editor;
 editor.initialSyntaxReady=^{dispatch_async(dispatch_get_main_queue(),^{[weak files];});};return editor;
}
UIViewController *TMCStudioRepairRegression(void){
 BOOL gitTest=[NSProcessInfo.processInfo.arguments containsObject:@"--repair-git-checkpoint-test"];NSString *root=[Docs() stringByAppendingPathComponent:gitTest?[@"RepairGitTest-" stringByAppendingString:NSUUID.UUID.UUIDString]:@"RepairSheetTest"];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];NSString *source=@"__weak typeof(self) weakSelf = self;\nstruct task_basic_info info;\n";NSString *path=[root stringByAppendingPathComponent:@"Tweak.xm"];[source writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];if(gitTest){TMCGitService *git=[[TMCGitService alloc] initWithRoot:root];[git initialize:nil];[git stage:@[@".gitignore",@"Tweak.xm"] remove:NO error:nil];[git commit:@"قبل الاختبار" name:@"الاختبار" email:@"test@example.com" error:nil];}StudioDiagnostics *v=[[StudioDiagnostics alloc] initWithStyle:UITableViewStylePlain];v.root=root;v.items=@[@{@"file":@"Tweak.xm",@"path":path,@"line":@1,@"column":@8,@"severity":@"error",@"message":@"متوقع غير مؤهل"},@{@"file":@"Tweak.xm",@"path":path,@"line":@2,@"column":@1,@"severity":@"error",@"message":@"variable has incomplete type 'struct task_basic_info'"}];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{[v repair];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{UINavigationController *nav=(id)v.presentedViewController;StudioRepairPreview *preview=(id)nav.topViewController;BOOL ready=[preview isKindOfClass:StudioRepairPreview.class];NSUInteger initial=preview.selected.count;UIButton *button=nil;NSMutableArray *views=[NSMutableArray arrayWithObject:preview.content];while(views.count){UIView *view=views.lastObject;[views removeLastObject];if([view isKindOfClass:UIButton.class]&&((UIButton *)view).tag==0){button=(id)view;break;}[views addObjectsFromArray:view.subviews];}if(button)[preview toggleChange:button];if([NSProcessInfo.processInfo.arguments containsObject:@"--repair-confirm-test"]){[preview apply];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.35*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIAlertController *alert=(id)preview.presentedViewController;BOOL applyPrompt=[alert isKindOfClass:UIAlertController.class]&&[alert.title isEqual:@"إصلاح التطبيقات؟"];BOOL before=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];[alert dismissViewControllerAnimated:NO completion:^{BOOL canceled=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];[preview applyConfirmed];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1.0*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIViewController *notice=v.presentedViewController;if(notice)[notice dismissViewControllerAnimated:NO completion:nil];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSString *changed=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];[v undoRepair];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIAlertController *undo=(id)v.presentedViewController;BOOL undoPrompt=[undo isKindOfClass:UIAlertController.class]&&[undo.title isEqual:@"تأكيد سحب آخر إصلاح.؟"];BOOL pending=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:changed];[undo dismissViewControllerAnimated:NO completion:^{BOOL undoCanceled=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:changed];[v undoRepairConfirmed];BOOL restored=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];JSONWrite(@{@"applyPrompt":@(applyPrompt),@"applyPromptNoWrite":@(before),@"applyCancelNoWrite":@(canceled),@"confirmedApplyChanged":@(![changed isEqual:source]),@"undoPrompt":@(undoPrompt),@"undoPromptNoWrite":@(pending),@"undoCancelNoWrite":@(undoCanceled),@"confirmedUndoRestored":@(restored),@"undoIcon":@(v.toolbarItems.firstObject.image!=nil),@"toolbarCount":@(v.toolbarItems.count),@"gitCheckpointRecorded":@(!gitTest||[[[[[TMCGitService alloc] initWithRoot:root] history:nil] valueForKey:@"message"] containsObject:@"Before compatibility repair"])},[Docs() stringByAppendingPathComponent:@"repair-confirm-test.json"],nil);}];});});});}];});return;}UIScrollView *scroll=(id)preview.content.superview;[scroll setContentOffset:CGPointMake(0,-scroll.adjustedContentInset.top) animated:NO];NSArray *chosen=TMCSelectedCompatibilityPlan(preview.plan,preview.selected);NSUInteger selected=0;for(NSDictionary *entry in chosen)selected+=[entry[@"edits"] count];JSONWrite(@{@"previewPresented":@(ready),@"planCount":@(ready?preview.plan.count:0),@"initialSelected":@(initial),@"afterToggle":@(preview.selected.count),@"selectedEdits":@(selected),@"catalogRules":@(TMCCompatibilityRules().count),@"sourceUnchanged":@([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source])},[Docs() stringByAppendingPathComponent:@"repair-sheet-test.json"],nil);});});return v;
}

UIViewController *TMCStudioAboutRegression(void){StudioAbout *about=[[StudioAbout alloc] initWithStyle:UITableViewStyleInsetGrouped];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{BOOL licenses=YES;for(NSDictionary *component in ThirdPartyComponents()){NSString *path=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:[@"ThirdPartyNotices" stringByAppendingPathComponent:component[@"file"]]];licenses=licenses&&[[NSData dataWithContentsOfFile:path] length]>100;}JSONWrite(@{@"sections":@([about numberOfSectionsInTableView:about.tableView]),@"components":@(ThirdPartyComponents().count),@"licenseFilesReadable":@(licenses),@"version":NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"],@"aboutTitle":about.title},[Docs() stringByAppendingPathComponent:@"about-test.json"],nil);});return about;}
UIViewController *TMCStudioProjectSettingsRegression(void){
 NSString *root=[Docs() stringByAppendingPathComponent:@"ProjectSettingsSheetTest"];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];JSONWrite(@{@"name":@"إعدادات المشروع الاختبار",@"package":@NO,@"frameworks":@[@"Foundation",@"UIKit",@"AVFoundation",@"CoreGraphics",@"UserNotifications",@"LocalAuthentication",@"SystemConfiguration",@"QuartzCore",@"WebKit"]},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);StudioProjectSettings *v=[[StudioProjectSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=root;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSIndexPath *path=[NSIndexPath indexPathForRow:1 inSection:2];[v.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];[v tableView:v.tableView didSelectRowAtIndexPath:path];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{UINavigationController *nav=(id)v.presentedViewController;StudioValueEditor *editor=(id)nav.topViewController;NSDictionary *result=@{@"sheetPresented":@([editor isKindOfClass:StudioValueEditor.class]),@"detents":@(nav.sheetPresentationController.detents.count),@"editableText":editor.input.text?:@"",@"originalValue":v.fields[8].text?:@""};JSONWrite(result,[Docs() stringByAppendingPathComponent:@"project-settings-sheet-test.json"],nil);});});return v;
}
UIViewController *TMCStudioBuildPreferencesRegression(void){
 StudioBuildPreferences *settings=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];
 BOOL project=[NSProcessInfo.processInfo.arguments containsObject:@"--project-build-preferences-test"];
 if(project){settings.root=[Docs() stringByAppendingPathComponent:@"BuildSwitchRegression"];[NSFileManager.defaultManager createDirectoryAtPath:settings.root withIntermediateDirectories:YES attributes:nil error:nil];JSONWrite(@{@"name":@"تراجع",@"package":@YES,@"exportDylib":@YES},[settings.root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);}
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
  [settings loadViewIfNeeded];settings.exportDylib=YES;settings.exportDeb=YES;[settings refreshChoices];
  NSIndexPath *path=[NSIndexPath indexPathForRow:project?2:1 inSection:1];UITableViewCell *cell=[settings tableView:settings.tableView cellForRowAtIndexPath:path];UISwitch *deb=nil;for(UIView *view in cell.contentView.subviews)if([view isKindOfClass:UISwitch.class])deb=(id)view;
  NSMutableDictionary *result=[NSMutableDictionary new];result[@"actualSwitchFound"]=@(deb!=nil);result[@"project"]=@(project);
  __block NSUInteger completed=0;__block BOOL states=YES,stable=YES;__block NSTimeInterval worst=0;
  for(NSUInteger i=0;i<40;i++)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(i*.05)*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;deb.on=(i%2)!=0;[deb sendActionsForControlEvents:UIControlEventValueChanged];[settings.view layoutIfNeeded];worst=MAX(worst,NSProcessInfo.processInfo.systemUptime-start);states=states&&(settings.exportDeb==deb.on);for(NSUInteger j=0;j<3;j++)states=states&&(settings.schemeSwitches[j].enabled==deb.on)&&(settings.schemeSwitches[j].on==(deb.on&&j==0));stable=stable&&cell==[settings tableView:settings.tableView cellForRowAtIndexPath:path];completed++;});
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSDictionary *stored=TMCEffectiveBuildOptions(settings.root?Config(settings.root):@{},NSUserDefaults.standardUserDefaults);result[@"savedWithoutButton"]=@([stored[@"package"] boolValue]==settings.exportDeb&&[stored[@"exportDylib"] boolValue]==settings.exportDylib);StudioBuildPreferences *reopened=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];reopened.root=settings.root;[reopened loadViewIfNeeded];result[@"reopenPreservesState"]=@(reopened.exportDeb==settings.exportDeb&&reopened.exportDylib==settings.exportDylib);result[@"noSaveButton"]=@(settings.navigationItem.rightBarButtonItem==nil);
  NSString *testRoot=[Docs() stringByAppendingPathComponent:@"AutosaveMetadataFixture"];[NSFileManager.defaultManager createDirectoryAtPath:testRoot withIntermediateDirectories:YES attributes:nil error:nil];JSONWrite(@{@"name":@"قبل",@"package":@NO},[testRoot stringByAppendingPathComponent:@"MobileCompiler.json"],nil);StudioProjectSettings *meta=[[StudioProjectSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];meta.root=testRoot;[meta loadViewIfNeeded];meta.fields[0].text=@"بعد";[meta saveChanges];result[@"metadataAutosaved"]=@([Config(testRoot)[@"name"] isEqual:@"بعد"]);result[@"metadataNoSaveButton"]=@(meta.navigationItem.rightBarButtonItem==nil);
  settings.patterns[1].text=@"{name}_saved";[settings saveOrRestore];NSDictionary *named=TMCEffectiveBuildOptions(settings.root?Config(settings.root):@{},NSUserDefaults.standardUserDefaults);result[@"namingAutosaved"]=@([named[@"outputPattern-dylib"] isEqual:@"{name}_saved"]);
  result[@"completedToggleEvents"]=@(completed);result[@"statesCorrect"]=@(states);result[@"stableCell"]=@(stable);result[@"mainRunLoopResponsive"]=@YES;result[@"worstEventMs"]=@(worst*1000);result[@"debOnDefaultsRootless"]=@(settings.exportDeb&&settings.schemeSwitches[0].on&&!settings.schemeSwitches[1].on&&!settings.schemeSwitches[2].on);JSONWrite(result,[Docs() stringByAppendingPathComponent:project?@"project-build-preferences-test.json":@"build-preferences-test.json"],nil);});
 });return settings;
}
UIViewController *TMCStudioDiagnosticJumpRegression(void){
 NSString *root=[Docs() stringByAppendingPathComponent:[@"DiagnosticJumpFixture-" stringByAppendingString:NSUUID.UUID.UUIDString]];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];NSMutableString *text=[NSMutableString new];for(NSUInteger i=1;i<=900;i++)[text appendFormat:@"int diagnostic_line_%lu = %lu;\n",(unsigned long)i,(unsigned long)i];[text writeToFile:[root stringByAppendingPathComponent:@"Long.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];[@"int first;\n" writeToFile:[root stringByAppendingPathComponent:@"First.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];JSONWrite(@{@"name":@"اختبار القفز",@"sources":@[@"First.c",@"Long.c"],@"package":@NO},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 StudioEditor *editor=[StudioEditor new];editor.root=root;__weak StudioEditor *weak=editor;
 editor.initialSyntaxReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{StudioEditor *v=weak;[v diagnostics];StudioDiagnostics *diagnostics=(id)v.navigationController.topViewController;[diagnostics loadViewIfNeeded];NSDictionary *d=@{@"file":@"Long.c",@"path":[root stringByAppendingPathComponent:@"Long.c"],@"line":@700,@"column":@5,@"severity":@"توصيات بشأن المخاطر التشغيلية",@"message":@"اقتراح ثابت"};diagnostics.items=@[d];NSMutableDictionary *result=[NSMutableDictionary new];result[@"originalTopButtonsRestored"]=@(diagnostics.navigationItem.rightBarButtonItems.count==2);result[@"scanInBottomToolbar"]=@([diagnostics.toolbarItems containsObject:diagnostics.scanButton]);[diagnostics tableView:diagnostics.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1.7*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSUInteger at=v.editor.selectedRange.location;result[@"targetFile"]=v.filename?:@"";result[@"targetLine"]=@([v.gutter.index lineAt:at]);CGRect caret=[v.editor caretRectForPosition:[v.editor positionFromPosition:v.editor.beginningOfDocument offset:at]];result[@"targetVisible"]=@(CGRectIntersectsRect(v.editor.bounds,caret));result[@"flashVisible"]=@(NSLocationInRange(at,((StudioDiagnosticLayoutManager *)v.editor.layoutManager).flashRange));[v.editor setContentOffset:CGPointMake(0,400) animated:NO];CGFloat manual=v.editor.contentOffset.y;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{result[@"flashCleared"]=@(((StudioDiagnosticLayoutManager *)v.editor.layoutManager).flashRange.length==0);result[@"manualScrollPreservedAfterExpiry"]=@(fabs(v.editor.contentOffset.y-manual)<1);result[@"offsetAfterExpiry"]=@(v.editor.contentOffset.y);JSONWrite(result,[Docs() stringByAppendingPathComponent:@"diagnostic-jump-test.json"],nil);});});});};return editor;
}
static void AfterStudioNavigation(UINavigationController *nav,void (^next)(void)){id<UIViewControllerTransitionCoordinator> transition=nav.transitionCoordinator;if(transition)[transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){dispatch_async(dispatch_get_main_queue(),next);}];else dispatch_async(dispatch_get_main_queue(),next);}
#if TARGET_OS_SIMULATOR
#include "../tests/EditorPaste155Regression.inc"
#endif
UIViewController *TMCStudioEditorRegression(void){
#if TARGET_OS_SIMULATOR
 if([NSProcessInfo.processInfo.arguments containsObject:@"--editor-paste155-test"])return StudioPaste155Regression();
#endif

 if([NSProcessInfo.processInfo.arguments containsObject:@"--editor-navigation-test"]){
 NSString *root=[Docs() stringByAppendingPathComponent:@"EditorNavigationRegression"];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];NSMutableString *source=[NSMutableString stringWithString:@"int main_value = 1;\n"];if([NSProcessInfo.processInfo.arguments containsObject:@"--large-editor-navigation-test"])for(NSUInteger n=0;n<30000;n++)[source appendFormat:@"int navigation_line_%lu = %lu; // visible gutter regression\n",(unsigned long)n,(unsigned long)n];[source writeToFile:[root stringByAppendingPathComponent:@"main.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 NSMutableArray *sources=[NSMutableArray arrayWithObject:@"main.c"];for(NSUInteger i=0;i<2000;i++)[sources addObject:[NSString stringWithFormat:@"Sources/file%lu.m",(unsigned long)i]];
 JSONWrite(@{@"name":@"اختبار الملاحة",@"sources":sources},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 StudioEditor *editor=[StudioEditor new];editor.root=root;__weak StudioEditor *weak=editor;
 editor.initialSyntaxReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
 StudioEditor *v=weak;NSMutableDictionary *result=[NSMutableDictionary new];NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;[v projectSettings];result[@"projectSettingsEntryMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*1000);
 AfterStudioNavigation(v.navigationController,^{StudioProjectSettings *settings=(id)v.navigationController.topViewController;result[@"settingsOpened"]=@([settings isKindOfClass:StudioProjectSettings.class]);result[@"fullSourceValidationStillRejectsMissingFiles"]=@(ValidateProject(root)!=nil);result[@"metadataFieldsLoaded"]=@(settings.fields.count==13);[settings tableView:settings.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:5 inSection:1]];
 AfterStudioNavigation(v.navigationController,^{[v.navigationController popViewControllerAnimated:YES];AfterStudioNavigation(v.navigationController,^{result[@"buildSettingsBackToProjectSettings"]=@(v.navigationController.topViewController==settings);[v.navigationController popViewControllerAnimated:YES];AfterStudioNavigation(v.navigationController,^{result[@"projectSettingsBackToEditor"]=@(v.navigationController.topViewController==v);JSONWrite(result,[Docs() stringByAppendingPathComponent:@"editor-navigation-test.json"],nil);});});});});});};return editor;}

 NSString *root=[Docs() stringByAppendingPathComponent:@"EditorLayoutRegression"];
 [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
 NSMutableString *text=[NSMutableString new];for(NSUInteger i=0;i<400;i++)[text appendFormat:@"int editor_line_%lu = %lu;\n",(unsigned long)i,(unsigned long)i];
 [text writeToFile:[root stringByAppendingPathComponent:@"Viewport.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 JSONWrite(@{@"name":@"محرر",@"sources":@[@"Viewport.c"],@"package":@NO},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 StudioEditor *v=[StudioEditor new];v.root=root;__weak StudioEditor *weak=v;
 v.initialSyntaxReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
  StudioEditor *editor=weak;if(!editor)return;[editor.view layoutIfNeeded];
  NSMutableDictionary *result=[NSMutableDictionary new];
  NSString *build=[Docs() stringByAppendingPathComponent:@"EditorDiagnosticBenchmark"];[NSFileManager.defaultManager createDirectoryAtPath:build withIntermediateDirectories:YES attributes:nil error:nil];NSMutableArray *commands=[NSMutableArray new];NSMutableString *log=[NSMutableString new];for(NSUInteger i=0;i<500;i++){[commands addObject:@{@"source":@"Viewport.c",@"command":[@"العشائر" stringByPaddingToLength:2500 withString:@"x" startingAtIndex:0],@"exit":@0}];[log appendFormat:@"%@/Viewport.c:%lu:1: warning: benchmark\n",root,(unsigned long)i+1];}JSONWrite(@{@"commands":commands,@"success":@YES},[build stringByAppendingPathComponent:@"report.json"],nil);[log writeToFile:[build stringByAppendingPathComponent:@"build.log"] atomically:YES encoding:NSUTF8StringEncoding error:nil];editor.engine.lastBuild=build;NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;NSArray *diags=[editor diagnosticItems];result[@"diagnosticColdMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*1000);result[@"diagnosticCount"]=@(diags.count);start=NSProcessInfo.processInfo.systemUptime;for(NSUInteger i=0;i<20;i++)[editor diagnosticItems];result[@"diagnosticWarmMeanMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*50);start=NSProcessInfo.processInfo.systemUptime;for(NSUInteger i=0;i<10;i++)[editor openFile:@"Viewport.c"];result[@"fileOpenMeanMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*100);
  result[@"scrollEnabled"]=@(editor.editor.scrollEnabled);result[@"panEnabled"]=@(editor.editor.panGestureRecognizer.enabled);
  result[@"contentHeight"]=@(editor.editor.contentSize.height);result[@"viewportHeight"]=@(editor.editor.bounds.size.height);
  editor.editor.selectedRange=NSMakeRange([editor.editor.text rangeOfString:@"int editor_line_30"].location,0);
  [editor.editor setContentOffset:CGPointMake(0,450) animated:NO];
  result[@"scrollOffset"]=@(editor.editor.contentOffset.y);result[@"sharedDrawingSurface"]=@([editor.editor isKindOfClass:StudioCodeTextView.class]&&editor.gutter.textView==editor.editor&&editor.gutter.superview==nil);
  [editor.editor becomeFirstResponder];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.8*NSEC_PER_SEC),dispatch_get_main_queue(),^{
   [editor.view layoutIfNeeded];result[@"keyboardVisible"]=@(editor.keyboardVisible);result[@"keyboardViewportHeight"]=@(editor.editor.bounds.size.height);
   CGFloat before=editor.editor.contentOffset.y;editor.logVisible=YES;[editor endEditing];
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{
    [editor.view layoutIfNeeded];[editor.editor setContentOffset:CGPointMake(0,700) animated:NO];
    result[@"scrollAfterKeyboard"]=@(editor.editor.contentOffset.y);result[@"offsetDuringKeyboard"]=@(before);result[@"lineNumberViewIsOverlay"]=@(editor.gutter.superview!=nil);
    JSONWrite(result,[Docs() stringByAppendingPathComponent:@"editor-layout-test.json"],nil);
   });
  });
 });};return v;
}
#endif

#include "../tests/MaintenanceRegression.inc"

#if TARGET_OS_SIMULATOR
#include "../tests/AIRuntimeRegression.inc"
#endif

#if TARGET_OS_SIMULATOR
#include "../tests/AIV2IntegrationRegression.inc"
#include "../tests/ChatNavigation235.inc"
#include "../tests/MountedAttachments246.inc"
#include "../tests/SessionArchive239.inc"
#include "../tests/AIComposer209Regression.inc"
#include "../tests/FlexSessionSyncRegression.inc"
#include "../tests/AIChat122Regression.inc"
#include "../tests/AIWorkspace133Regression.inc"
#include "../tests/AIFile135Regression.inc"
#include "../tests/AIAudio110Regression.inc"
UIViewController *TFAIAttachments108Regression(void){UIViewController *view=[UIViewController new];view.view.backgroundColor=UIColor.systemBackgroundColor;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{TFAIV2AttachmentsRegression(^(NSDictionary *result){JSONWrite(result,[Docs() stringByAppendingPathComponent:@"ai-attachments108.json"],nil);});});return [[TMCNavigationController alloc]initWithRootViewController:view];}
UIViewController *TFAIRecovery110Regression(void){UIViewController *v=[UIViewController new];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{TFAIRunV2RuntimeRegression(^(NSDictionary *r){JSONWrite(r,[Docs() stringByAppendingPathComponent:@"ai-recovery110.json"],nil);});});return v;}
UIViewController *TFAIV2Regression(void){UITabBarController *tabs=(id)TMCStudioRoot();dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{TFAIV2NavigationRegression(tabs,^(NSDictionary *result){JSONWrite(result,[Docs() stringByAppendingPathComponent:@"ai-v2-navigation.json"],nil);});});return tabs;}
#endif

// External reception reuses the same importer/session runtime as in-app actions.
static UINavigationController *TFReceiveNavigation(UIViewController *host){UIViewController *v=host;while(v.presentingViewController)v=v.presentingViewController;if([v isKindOfClass:UITabBarController.class])v=((UITabBarController *)v).selectedViewController;return TFWorkspaceNavigation(v);}
void TFStudioOpenReceivedProject(UIViewController *host,NSString *root){UINavigationController *nav=TFReceiveNavigation(host);StudioEditor *editor=[StudioEditor new];editor.root=root;[nav pushViewController:editor animated:YES];}
void TFStudioImportReceived(UIViewController *host,NSURL *url,BOOL archive){if(!host||!url.isFileURL)return;UIViewController *owner=host.navigationController?:host;CompilerController *active=objc_getAssociatedObject(owner,@selector(TF_receivedImporter));if(active.importInProgress){Message(host,@"البند الاستيراد",@"يرجى الانتظار حتى ينتهي الاستيراد الحالي.");return;}CompilerController *importer=[CompilerController new];importer.presentationHost=host;objc_setAssociatedObject(owner,@selector(TF_receivedImporter),importer,OBJC_ASSOCIATION_RETAIN_NONATOMIC);__weak UIViewController *weakHost=host,*weakOwner=owner;importer.importCompletion=^(NSString *root){UIViewController *target=weakHost,*anchor=weakOwner;if(target)TFStudioOpenReceivedProject(target,root);if(anchor)objc_setAssociatedObject(anchor,@selector(TF_receivedImporter),nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);};if(archive)[importer importArchiveURL:url];else[importer importURLs:@[url]];}
void TFStudioReceiveAttachments(UIViewController *host,NSArray *entries,NSDictionary *record){if(!entries.count)return;UINavigationController *nav=TFReceiveNavigation(host);NSString *scope=record[@"storageProjectID"]?:@"general";if(record)TFAIFlushOpenSession(scope,record[@"id"]);dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSMutableDictionary *session=record?[TFAISessions loadSession:record[@"id"] project:scope]:[TFAISessions create:scope title:@"الدورة الجديدة"];NSError *error=nil;BOOL ok=NO;if(session){NSMutableArray *pending=[session[@"pendingAttachments"] isKindOfClass:NSArray.class]?[session[@"pendingAttachments"] mutableCopy]:[NSMutableArray new];if(pending.count+entries.count<=80){[pending addObjectsFromArray:entries];ok=[TFAISessions saveMetadata:@{@"pendingAttachments":pending} identifier:session[@"id"] project:scope error:&error];}else error=[NSError errorWithDomain:@"Incoming" code:1 userInfo:@{NSLocalizedDescriptionKey:@"يرجى توضيح بعض الملحقات قبل إرسال أكثر من 80 مرفقا."}];}dispatch_async(dispatch_get_main_queue(),^{if(!ok){Message(host,@"لم تُحفظ",error.localizedDescription?:@"تم حذف الجلسة.");return;}UIViewController *presenter=host;while(presenter.parentViewController)presenter=presenter.parentViewController;void(^open)(void)=^{NSMutableDictionary *target=[session mutableCopy];target[@"incomingAttachments"]=entries;OpenAISession(nav,target,nil);};if(presenter.presentingViewController)[presenter dismissViewControllerAnimated:YES completion:open];else open();});});}

#if TARGET_OS_SIMULATOR
#include "../tests/AIShare114Regression.inc"
#include "../tests/AIShare144Regression.inc"
#endif

UIViewController *TMCStudioSDKRegression(void){
 StudioBuildPreferences *global=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
 NSUserDefaults *u=NSUserDefaults.standardUserDefaults;id oldSDK=[u objectForKey:@"StudioSDKVersion"],oldMin=[u objectForKey:@"StudioDeploymentTarget"];
 [u setObject:@"16.4" forKey:@"StudioSDKVersion"];[u setObject:@"15.0" forKey:@"StudioDeploymentTarget"];
 NSMutableDictionary *r=[NSMutableDictionary new];
 r[@"globalSDKSave"]=@([global saveSDKValue:@"26.0" key:@"sdkVersion"]);
 r[@"globalMinimumSave"]=@([global saveSDKValue:@"18.6" key:@"deploymentTarget"]);
 r[@"globalReopen"]=@([TMCSDKBuildSettings(@{},u,nil)[@"deploymentTarget"] isEqual:@"18.6"]);
 StudioBuildPreferences *project=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];project.root=[Docs() stringByAppendingPathComponent:[@"SDK118Fixture-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 [NSFileManager.defaultManager createDirectoryAtPath:project.root withIntermediateDirectories:YES attributes:nil error:nil];JSONWrite(@{@"name":@"SDK test",@"package":@NO},[project.root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);[project loadViewIfNeeded];
 r[@"projectMinimumSave"]=@([project saveSDKValue:@"15.0" key:@"deploymentTarget"]);r[@"projectSDKSave"]=@([project saveSDKValue:@"16.4" key:@"sdkVersion"]);
 StudioBuildPreferences *reopened=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];reopened.root=project.root;[reopened loadViewIfNeeded];
 r[@"projectReopen"]=@([TMCSDKBuildSettings(Config(reopened.root),u,nil)[@"sdkVersion"] isEqual:@"16.4"]);
 r[@"projectInherit"]=@([project saveSDKValue:nil key:@"sdkVersion"]&&[project saveSDKValue:nil key:@"deploymentTarget"]&&[TMCSDKBuildSettings(Config(project.root),u,nil)[@"sdkVersion"] isEqual:@"26.0"]);
 r[@"unrelatedConfigPreserved"]=@([Config(project.root)[@"package"] isEqual:@NO]&&[Config(project.root)[@"name"] isEqual:@"SDK test"]);
 JSONWrite(r,[Docs() stringByAppendingPathComponent:@"sdk118-ui-test.json"],nil);
 if(oldSDK)[u setObject:oldSDK forKey:@"StudioSDKVersion"];else[u removeObjectForKey:@"StudioSDKVersion"];if(oldMin)[u setObject:oldMin forKey:@"StudioDeploymentTarget"];else[u removeObjectForKey:@"StudioDeploymentTarget"];
 [NSFileManager.defaultManager removeItemAtPath:project.root error:nil];
 [global.settingCells removeAllObjects];[global.tableView reloadData];[global.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
 });return global;
}

BOOL TMCStudioResumeBuild(NSString *root,UINavigationController *navigation){if(![root isKindOfClass:NSString.class]||!navigation)return NO;BOOL valid=NO;for(NSDictionary *project in TFAIInternalProjects())if([project[@"root"] isEqual:root])valid=YES;if(!valid)return NO;StudioEditor *editor=[StudioEditor new];editor.root=root;[editor loadViewIfNeeded];[navigation pushViewController:editor animated:YES];[editor build];return YES;}

#if TARGET_OS_SIMULATOR
#include "../tests/StorageBackup258UI.inc"
#endif
