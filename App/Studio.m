#import "DocumentPresentation.h"
#import "IPAStudio.h"
#import "IPATools.h"
#import "IPAProEditor.h"
#import "Terminal/Sandbox/ZSTerminalISHHub.h"
#import "ArchiveImport.h"
#import "Terminal/Sandbox/ZSTerminalISHTerminal.h"
#import "SDKResources.h"
#import "Terminal/Analysis/ClassDump/ZSTerminalClassDump.h"
#import "Terminal/Analysis/Binary/ZSTerminalBinary.h"
#import "ProjectTrash.h"
#import "RuntimeDiagnostics.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Studio.h"
#import "StudioLanguage.h"
#import "ZSCertificate.h"
#import "ZSCertificateUI.h"
#import "ZSPreview.h"
#import "ZSSigner.h"
#import "RemotePatch.h"
#import "Build/ZSBuildBackground.h"
#import "CompilerController.h"
#import "OutputNaming.h"
#import "CompatibilityRepair.h"
#import "GitUI.h"
#import "LinkSupport.h"
#import "GitPreferences.h"
#import "GitAutomation.h"
#import "GitService.h"
#import "ProjectSafety.h"
#import "GlassSupport.h"
#import "../Vendor/MBProgressHUD/MBProgressHUD.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "Incoming/TFIncoming.h"
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#include "WorkspaceSplit.inc"

static UIColor *PrimaryTint(void) { return UIColor.labelColor; }

static void ZenithFillPolygon(CGContextRef ctx, const CGPoint *pts, NSUInteger count){CGContextBeginPath(ctx);CGContextMoveToPoint(ctx,pts[0].x,pts[0].y);for(NSUInteger i=1;i<count;i++)CGContextAddLineToPoint(ctx,pts[i].x,pts[i].y);CGContextClosePath(ctx);CGContextFillPath(ctx);}
static UIImage *TabIcon(NSString *name, BOOL inject, BOOL tools){UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(28,28)];UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){CGContextRef ctx=context.CGContext;[UIColor.whiteColor setFill];[UIColor.whiteColor setStroke];if(inject){CGContextSaveGState(ctx);CGContextTranslateCTM(ctx,14,14);CGContextRotateCTM(ctx,-M_PI_4);CGContextFillRect(ctx,CGRectMake(-12.5,-4.5,2.2,9));CGContextFillRect(ctx,CGRectMake(-10.3,-1.4,3.3,2.8));CGContextFillRect(ctx,CGRectMake(-7,-6,1.8,12));UIBezierPath *barrel=[UIBezierPath bezierPathWithRoundedRect:CGRectMake(-5.2,-4.3,11.4,8.6) cornerRadius:1.6];[barrel fill];CGPoint hub[]={{6.2,-3},{9,-1.2},{9,1.2},{6.2,3}};ZenithFillPolygon(ctx,hub,4);CGContextSetLineWidth(ctx,2);CGContextSetLineCap(ctx,kCGLineCapRound);CGContextBeginPath(ctx);CGContextMoveToPoint(ctx,9,0);CGContextAddLineToPoint(ctx,13,0);CGContextStrokePath(ctx);CGContextSetBlendMode(ctx,kCGBlendModeClear);UIBezierPath *window=[UIBezierPath bezierPathWithRoundedRect:CGRectMake(-3.4,-2.1,7.8,4.2) cornerRadius:1];[window fill];CGContextSetBlendMode(ctx,kCGBlendModeNormal);CGContextFillRect(ctx,CGRectMake(-3.4,-2.1,1.8,4.2));CGContextRestoreGState(ctx);return;}if(tools){CGPoint wrenchHandle[]={{19.2,8.2},{22,11},{10.2,24.6},{6.4,23.2}};ZenithFillPolygon(ctx,wrenchHandle,4);CGContextFillEllipseInRect(ctx,CGRectMake(15.5,2.5,10,10));CGContextSetBlendMode(ctx,kCGBlendModeClear);CGPoint jaw[]={{20.5,7.5},{26,2},{26,9}};ZenithFillPolygon(ctx,jaw,3);CGPoint hammerHalo[]={{4.2,7.2},{8,4.8},{23.8,20.6},{20.8,24.8},{17.8,23.8},{5.4,11}};ZenithFillPolygon(ctx,hammerHalo,6);CGContextSetBlendMode(ctx,kCGBlendModeNormal);CGPoint hammerHandle[]={{8.8,8.2},{11.6,10.6},{21.8,22.4},{18.6,24.6}};ZenithFillPolygon(ctx,hammerHandle,4);CGPoint hammerHead[]={{2.8,7.8},{6.4,3.2},{13.2,7.4},{10.8,12.2},{7.2,10.4},{5,12.6}};ZenithFillPolygon(ctx,hammerHead,6);return;}UIImage *symbol=[UIImage systemImageNamed:name];[symbol drawInRect:CGRectMake(2,2,24,24)];}];return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];}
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
static NSString *ProjectName(NSString *p) { NSString *control=ControlName(p);if(control)return control;id n=Config(p)[@"name"]; return [n isKindOfClass:NSString.class]?n:[p.lastPathComponent hasPrefix:@"Imported-"]?@"مشروع مستورد":p.lastPathComponent; }
static void Message(UIViewController *vc, NSString *title, NSString *text) { UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert]; [a addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]]; [vc presentViewController:a animated:YES completion:nil]; }
@interface TMCBlankKeyboardDismiss : NSObject <UIGestureRecognizerDelegate>
@end
@implementation TMCBlankKeyboardDismiss
+ (instancetype)shared{static TMCBlankKeyboardDismiss *value;static dispatch_once_t once;dispatch_once(&once,^{value=[TMCBlankKeyboardDismiss new];});return value;}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch{UIResponder *responder=gesture.view;while(responder){if([responder isKindOfClass:NSClassFromString(@"StudioEditor")])return NO;responder=responder.nextResponder;}for(UIView *v=touch.view;v;v=v.superview){if([v isKindOfClass:UITextView.class]){UITextView *text=(id)v;if(!text.isFirstResponder)return NO;CGRect used=[text.layoutManager usedRectForTextContainer:text.textContainer];CGPoint point=[touch locationInView:text];return point.y>CGRectGetMaxY(used)+text.textContainerInset.top+18;}if([v isKindOfClass:UIControl.class])return NO;}return YES;}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b{return YES;}
- (void)tap:(UITapGestureRecognizer *)gesture{[gesture.view endEditing:YES];}
@end
static void ApplyTheme(UIViewController *vc) { if(![NSStringFromClass(vc.class) isEqual:@"StudioEditor"]){BOOL installed=NO;for(UIGestureRecognizer *gesture in vc.view.gestureRecognizers)if([gesture.name isEqual:@"TMCBlankKeyboardDismiss"])installed=YES;if(!installed){TMCBlankKeyboardDismiss *handler=[TMCBlankKeyboardDismiss shared];UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:handler action:@selector(tap:)];tap.name=@"TMCBlankKeyboardDismiss";tap.delegate=handler;tap.cancelsTouchesInView=NO;[vc.view addGestureRecognizer:tap];}}UIUserInterfaceStyle style=UIUserInterfaceStyleDark;vc.view.window.overrideUserInterfaceStyle=style;if(vc.overrideUserInterfaceStyle!=style)vc.overrideUserInterfaceStyle=style;if(vc.navigationController.overrideUserInterfaceStyle!=style)vc.navigationController.overrideUserInterfaceStyle=style; }
static UILabel *Label(NSString *t, CGFloat size, BOOL bold) { UILabel *l=[UILabel new]; l.text=t; l.font=[UIFont systemFontOfSize:size weight:bold?UIFontWeightSemibold:UIFontWeightRegular]; l.numberOfLines=0; return l; }
static UIButton *Button(NSString *t, NSString *symbol, id target, SEL action, BOOL primary) { UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; UIButtonConfiguration *c=TMCButtonConfiguration(primary); c.title=ZSStudioLocalized(t); c.image=[UIImage systemImageNamed:symbol]; c.imagePadding=10; c.cornerStyle=UIButtonConfigurationCornerStyleLarge; c.contentInsets=NSDirectionalEdgeInsetsMake(17,18,17,18); c.baseBackgroundColor=primary?PrimaryTint():UIColor.secondarySystemBackgroundColor; c.baseForegroundColor=primary?[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t){return t.userInterfaceStyle==UIUserInterfaceStyleDark?UIColor.blackColor:UIColor.whiteColor;}]:UIColor.labelColor; b.configuration=c; [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside]; return b; }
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
static void RenderBuildLog(UITextView *view, NSString *value, BOOL tail) {
 if(!view||[view.text isEqualToString:value])return;
 NSMutableAttributedString *text=[[NSMutableAttributedString alloc] initWithString:value?:@"" attributes:@{NSFontAttributeName:[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.labelColor}];
 [value enumerateSubstringsInRange:NSMakeRange(0,value.length) options:NSStringEnumerationByLines usingBlock:^(NSString *line,NSRange range,NSRange enclosing,BOOL *stop){UIColor *color=nil;if(ZSBuildLogLineIsError(line))color=UIColor.systemRedColor;else if([line containsString:@"BUILD SUCCEEDED"]||[line containsString:@"نجح البناء"]||[line containsString:@"الملف الناتج:"])color=UIColor.systemGrayColor;else if([line containsString:@"warning:"]||[line hasPrefix:@"["])color=UIColor.secondaryLabelColor;if(color)[text addAttribute:NSForegroundColorAttributeName value:color range:range];if([line containsString:@"نجح البناء"]||[line containsString:@"فشل البناء"]||[line containsString:@"الملف الناتج:"]||[line containsString:@"حالة التوقيع:"])[text addAttribute:NSFontAttributeName value:[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightSemibold] range:range];}];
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


static NSString *StudioDisplayLogTail(NSString *text){NSUInteger cap=120000;if(text.length<=cap)return text?:@"";NSString *tail=[text substringFromIndex:text.length-cap];NSRange nl=[tail rangeOfString:@"\n"];if(nl.location!=NSNotFound)tail=[tail substringFromIndex:nl.location+1];return [@"… تم اختصار بداية السجل للعرض فقط؛ السجل الكامل محفوظ ويمكن تصديره.\n" stringByAppendingString:tail];}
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
- (void)updateLog:(NSString *)value{self.content=value?:@"";NSString *display=StudioDisplayLogTail(self.content);NSInteger mode=self.filter.selectedSegmentIndex;if(mode>0){NSMutableArray *lines=[NSMutableArray new];NSInteger context=0;for(NSString *line in [display componentsSeparatedByString:@"\n"]){BOOL match=mode==1?ZSBuildLogLineIsError(line):[line containsString:@"warning:"];if(match)context=3;if(context>0){[lines addObject:line];context--;}}display=lines.count?[lines componentsJoinedByString:@"\n"]:@"لا توجد رسائل مطابقة.";}RenderBuildLog(self.text,display,YES);[self scrollViewDidScroll:self.text];}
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
- (void)viewDidLoad{[super viewDidLoad];self.settingCells=[NSMutableDictionary new];ApplyTheme(self);self.title=self.root?@"إعدادات البناء":@"إعدادات البناء الافتراضية";self.previewDate=NSDate.date;self.original=self.root?Config(self.root):@{};NSDictionary *effective=TMCEffectiveBuildOptions(self.original,NSUserDefaults.standardUserDefaults);self.exportDeb=[effective[@"package"] boolValue];self.exportDylib=[effective[@"exportDylib"] boolValue];self.inheritOutput=self.root&&!self.original[@"package"]&&!self.original[@"exportDylib"];self.inheritSchemes=self.root&&!self.original[@"packageSchemes"]&&!self.original[@"packageScheme"];
 NSMutableArray *toggles=[NSMutableArray new];NSArray *schemeNames=@[@"بدون جيلبريك (iphoneos-arm64)",@"جيلبريك",@"iphoneos-arm64e"];for(NSUInteger i=0;i<3;i++){NSString *scheme=@[@"rootless",@"rootful",@"roothide"][i];UISwitch *toggle=[UISwitch new];toggle.accessibilityLabel=schemeNames[i];toggle.on=self.exportDeb&&[effective[@"packageSchemes"] containsObject:scheme];toggle.enabled=self.exportDeb;[toggle addTarget:self action:@selector(schemeChanged) forControlEvents:UIControlEventValueChanged];[toggles addObject:toggle];}self.schemeSwitches=toggles;
 NSMutableArray *fields=[NSMutableArray new],*previews=[NSMutableArray new];for(NSString *ext in @[@"deb",@"dylib"]){UITextField *field=[UITextField new];NSString *key=[@"outputPattern-" stringByAppendingString:ext];field.accessibilityLabel=[ext stringByAppendingString:@"لقب الإنتاج أو نموذج لإسم الملف"];field.text=self.root?self.original[key]:effective[key];if([ext isEqual:@"deb"]&&[field.text isEqual:@"{name}_{version}_{architecture}"])field.text=TMCDefaultOutputPattern(ext);field.placeholder=self.root?[@"المتابعة العالمية:" stringByAppendingString:TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults)[key]]:TMCDefaultOutputPattern(ext);field.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;field.clearButtonMode=UITextFieldViewModeWhileEditing;[field addTarget:self action:@selector(updatePreviews) forControlEvents:UIControlEventEditingChanged];[fields addObject:field];UILabel *preview=Label(@"",11,NO);preview.numberOfLines=0;[previews addObject:preview];}self.patterns=fields;self.previews=previews;[self updatePreviews];self.acceptedState=[self preferenceState];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table{return 4;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return section==0?2:section==1?(self.root?3:2):section==2?(self.root?4:3):section==3?2:2;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section{return ZSStudioLocalized(@[@"إعدادات البناء",@"ناتج البناء",@"نوع الحزمة",@"أسماء النواتج"][section]);}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{return nil;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index{UITableViewCell *cached=self.settingCells[index];if(cached)return cached;UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];self.settingCells[index]=cell;cell.textLabel.font=[UIFont systemFontOfSize:13];cell.detailTextLabel.numberOfLines=0;
 if(index.section==0){NSString *key=index.row==0?@"deploymentTarget":@"cxxStandard";NSDictionary *config=self.root?Config(self.root):@{};NSError *error=nil;NSDictionary *effective=TMCSDKBuildSettings(config,NSUserDefaults.standardUserDefaults,&error);NSString *value=index.row==1?TMCEffectiveBuildOptions(config,NSUserDefaults.standardUserDefaults)[key]:effective[key];BOOL inherit=self.root&&!config[key];cell.textLabel.text=[NSString stringWithFormat:@"%@：%@%@",@[@"أقل إصدار iOS",@"معيار C++"][index.row],inherit?@"اتبع الإعداد العام":@"",value?:@"غير محدد"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;}
 if(index.section==1){if(self.root&&index.row==0){cell.textLabel.text=@"الناتج";cell.accessoryType=self.inheritOutput?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;}else{NSUInteger row=index.row-(self.root?1:0);cell.textLabel.text=row?@"عبوة ديبيان (deb)":@"المكتبة الديناميكية (dylib)";UISwitch *toggle=[UISwitch new];toggle.on=row?self.exportDeb:self.exportDylib;toggle.tag=row;toggle.accessibilityLabel=cell.textLabel.text;[toggle addTarget:self action:@selector(outputChanged:) forControlEvents:UIControlEventValueChanged];[self installSwitch:toggle inCell:cell];cell.selectionStyle=UITableViewCellSelectionStyleNone;}}
 if(index.section==2){if(self.root&&index.row==0){cell.textLabel.text=@"نوع الحزمة الافتراضي";cell.accessoryType=self.inheritSchemes?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;cell.userInteractionEnabled=self.exportDeb;cell.textLabel.enabled=self.exportDeb;}else{NSUInteger row=index.row-(self.root?1:0);cell.textLabel.text=@[@"بدون جيلبريك (iphoneos-arm64)",@"جيلبريك",@"iphoneos-arm64e"][row];cell.textLabel.enabled=self.exportDeb;[self installSwitch:self.schemeSwitches[row] inCell:cell];}}
 if(index.section==3){
 UILabel *label=Label(index.row?@"المكتبة الديناميكية (dylib)":@"عبوة ديبيان (deb)",13,YES);
 UIControl *box=[UIControl new];box.tag=index.row;[box addTarget:self action:@selector(editPattern:) forControlEvents:UIControlEventTouchUpInside];box.isAccessibilityElement=YES;box.accessibilityLabel=label.text;box.accessibilityValue=self.patterns[index.row].text;box.accessibilityTraits=UIAccessibilityTraitButton;box.backgroundColor=UIColor.tertiarySystemFillColor;box.layer.cornerRadius=11;box.layer.borderWidth=1;box.layer.borderColor=UIColor.separatorColor.CGColor;
 UILabel *summary=Label(self.patterns[index.row].text.length?self.patterns[index.row].text:self.patterns[index.row].placeholder,14,NO);summary.font=[UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];summary.numberOfLines=2;summary.lineBreakMode=NSLineBreakByTruncatingTail;summary.textColor=self.patterns[index.row].text.length?UIColor.labelColor:UIColor.secondaryLabelColor;summary.translatesAutoresizingMaskIntoConstraints=NO;[box addSubview:summary];
 UIImageView *pencil=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"pencil"]];pencil.tintColor=PrimaryTint();pencil.contentMode=UIViewContentModeScaleAspectFit;pencil.translatesAutoresizingMaskIntoConstraints=NO;[box addSubview:pencil];
 [NSLayoutConstraint activateConstraints:@[[box.heightAnchor constraintGreaterThanOrEqualToConstant:50],[summary.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],[summary.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],[summary.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-12],[summary.trailingAnchor constraintEqualToAnchor:pencil.leadingAnchor constant:-10],[pencil.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12],[pencil.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],[pencil.widthAnchor constraintEqualToConstant:18],[pencil.heightAnchor constraintEqualToConstant:18]]];
 UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[label,box,self.previews[index.row]]];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=9;stack.translatesAutoresizingMaskIntoConstraints=NO;[cell.contentView addSubview:stack];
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
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index{[table deselectRowAtIndexPath:index animated:YES];if(index.section==0){if(index.row==1)[self editCxxStandard];else [self editSDKSetting:index.row];return;}if(index.section==3)return;if(index.section==1){if(self.root&&index.row==0){NSDictionary *global=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults);self.exportDeb=[global[@"package"] boolValue];self.exportDylib=[global[@"exportDylib"] boolValue];self.inheritOutput=YES;NSArray *schemes=global[@"packageSchemes"];for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&[schemes containsObject:@[@"rootless",@"rootful",@"roothide"][i]];}else{NSUInteger row=index.row-(self.root?1:0);self.inheritOutput=NO;if(row){self.exportDeb=!self.exportDeb;self.inheritSchemes=NO;for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&i==0;}else self.exportDylib=!self.exportDylib;}[self refreshChoices];}
 if(self.root&&index.section==2&&index.row==0&&self.exportDeb){self.inheritSchemes=YES;NSArray *defaults=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults)[@"packageSchemes"];for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=[defaults containsObject:@[@"rootless",@"rootful",@"roothide"][i]];[self refreshChoices];}[self saveOrRestore];}
- (BOOL)saveSDKValue:(NSString *)value key:(NSString *)key {
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"تعذر حفظ الإعداد",@"حاول مرة أخرى بعد انتهاء العملية الحالية.");return NO;}
 NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;NSMutableDictionary *config=[(self.root?Config(self.root):@{}) mutableCopy];if(value)config[key]=value;else[config removeObjectForKey:key];if([key isEqual:@"sdkVersion"]){if(self.root){if(value)config[@"sdkVersionExplicit"]=@YES;else[config removeObjectForKey:@"sdkVersionExplicit"];}else[defaults setBool:value!=nil forKey:@"StudioSDKVersionExplicit"];}
 // Validate prospective global defaults without mutating preferences on failure.
 NSMutableDictionary *candidate=[config mutableCopy];if(!self.root){for(NSString *other in @[@"sdkVersion",@"deploymentTarget"]){if([other isEqual:key])continue;NSString *defaultKey=[other isEqual:@"sdkVersion"]?@"StudioSDKVersion":@"StudioDeploymentTarget";candidate[other]=[defaults objectForKey:defaultKey]?:([other isEqual:@"sdkVersion"]?@"16.4":@"15.0");}}
 NSError *error=nil;if(!TMCSDKBuildSettings(candidate,defaults,&error)){Message(self,@"إعدادات البناء غير صالحة",error.localizedDescription);return NO;}
 if([key isEqual:@"cxxStandard"]&&value&&![@[@"c++98",@"gnu++98",@"c++11",@"gnu++11",@"c++14",@"gnu++14",@"c++17",@"gnu++17",@"c++20",@"gnu++20"] containsObject:value]){Message(self,@"معيار C++ غير صالح",@"اختر معياراً من القائمة.");return NO;}
 if(self.root){if(!JSONWrite(config,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&error)){Message(self,@"تعذر حفظ الإعدادات",error.localizedDescription);return NO;}MarkSaved(self.root);}else [defaults setObject:value forKey:[key isEqual:@"sdkVersion"]?@"StudioSDKVersion":[key isEqual:@"deploymentTarget"]?@"StudioDeploymentTarget":@"StudioCxxStandard"];
 self.original=self.root?Config(self.root):@{};for(NSUInteger row=0;row<2;row++)[self.settingCells removeObjectForKey:[NSIndexPath indexPathForRow:row inSection:0]];[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];return YES;
}
- (void)editSDKSetting:(NSUInteger)row {
 NSString *key=@"deploymentTarget";UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"أقل إصدار iOS" message:@"الأساس الوحيد SDK Zenith المطوّر 16.4 مع أساسيات iOS 26." preferredStyle:UIAlertControllerStyleActionSheet];
 if(self.root)[sheet addAction:[UIAlertAction actionWithTitle:@"المتابعة العالمية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:nil key:key];}]];
 for(NSString *value in @[@"12.0",@"13.0",@"14.0",@"15.0",@"16.0",@"16.4",@"17.0",@"18.0",@"26.0"])[sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"iOS %@",value] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:value key:key];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=self.tableView;sheet.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];[self presentViewController:sheet animated:YES completion:nil];
}
- (void)editCxxStandard{NSString *key=@"cxxStandard";UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"معيار C++" message:nil preferredStyle:UIAlertControllerStyleActionSheet];if(self.root)[sheet addAction:[UIAlertAction actionWithTitle:@"استخدام الإعداد العام (gnu++17)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:nil key:key];}]];for(NSString *standard in @[@"c++14",@"gnu++14",@"c++17",@"gnu++17",@"c++20",@"gnu++20"])[sheet addAction:[UIAlertAction actionWithTitle:standard style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self saveSDKValue:standard key:key];}]];[sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.sourceView=self.tableView;sheet.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:0]];[self presentViewController:sheet animated:YES completion:nil];}
- (void)editPattern:(UIControl *)sender{NSIndexPath *index=[NSIndexPath indexPathForRow:sender.tag inSection:3];StudioValueEditor *editor=[StudioValueEditor new];editor.title=index.row?@"اسم ملف المكتبة الديناميكية":@"DEB filename";editor.value=self.patterns[index.row].text;editor.helpText=self.root?@"إتركوا الفضاء ليتبعوا العالم. الدعم {name}، {version}، {platform}، {packageArch}، {scheme} etc. بارامترات النموذج؛ النقل الآلي بعد انتهاء المرحلة.":@"النموذج الفارغ للاسترداد. الدعم {name}، {version}، {platform}، {packageArch}، {scheme} etc.. عمليات الإنقاذ والتحديث الأولي بعد انتهاء المرحلة.";__weak typeof(self) weak=self;editor.completion=^(NSString *value){weak.patterns[index.row].text=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];[weak.settingCells removeObjectForKey:index];[weak updatePreviews];[weak saveOrRestore];[weak.tableView reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];};UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:editor];nav.modalPresentationStyle=UIModalPresentationPageSheet;nav.sheetPresentationController.detents=@[UISheetPresentationControllerDetent.mediumDetent,UISheetPresentationControllerDetent.largeDetent];nav.sheetPresentationController.prefersGrabberVisible=YES;[self presentViewController:nav animated:YES completion:nil];}
- (void)outputChanged:(UISwitch *)toggle{NSDictionary *previous=[self preferenceState];self.inheritOutput=NO;if(toggle.tag){self.exportDeb=toggle.on;self.inheritSchemes=NO;for(NSUInteger i=0;i<3;i++)self.schemeSwitches[i].on=self.exportDeb&&i==0;}else self.exportDylib=toggle.on;[self refreshChoices];if(![self persistSettings])[self restoreState:previous];else self.acceptedState=[self preferenceState];}
- (void)schemeChanged{self.inheritSchemes=NO;[self refreshChoices];[self saveOrRestore];}
- (void)updatePreviews{NSMutableDictionary *sample=[TMCOutputContext(self.root?:Docs(),self.root?(Config(self.root)[@"productName"]?:@"MyTweak"):@"MyTweak",self.previewDate) mutableCopy];if(!self.root){[sample addEntriesFromDictionary:@{@"name":@"بلدي Plugin",@"product":@"MyTweak",@"version":@"1.2.3",@"arch":@"arm64",@"package":@"com.example.mytweak",@"author":@"المطور"}];}NSMutableArray *schemes=[NSMutableArray new];for(NSUInteger i=0;i<3;i++)if(self.schemeSwitches[i].on)[schemes addObject:@[@"rootless",@"rootful",@"roothide"][i]];if(!schemes.count)[schemes addObject:@"rootless"];NSDictionary *global=TMCEffectiveBuildOptions(@{},NSUserDefaults.standardUserDefaults);for(NSUInteger i=0;i<2;i++){NSString *ext=i?@"dylib":@"deb",*text=self.patterns[i].text;NSString *pattern=text.length?text:global[[@"outputPattern-" stringByAppendingString:ext]];NSMutableArray *names=[NSMutableArray new];NSError *error=nil;for(NSString *scheme in schemes){NSString *name=i?TMCOutputFilename(pattern,ext,TMCNamingContextForScheme(sample,schemes.firstObject),&error):TMCVariantOutputFilename(pattern,ext,sample,self.exportDeb?schemes:@[@"rootless"],self.exportDeb?scheme:@"rootless",&error);if(!name)break;[names addObject:name];if(i||!self.exportDeb)break;}BOOL enabled=i?self.exportDylib:self.exportDeb;self.previews[i].text=error&&enabled?error.localizedDescription:enabled?[@"معاينة: \n" stringByAppendingString:[names componentsJoinedByString:@"\n"]]:@"هذا المنتج لا يُفتح حالياً";self.previews[i].textColor=error&&enabled?UIColor.secondaryLabelColor:enabled?PrimaryTint():UIColor.secondaryLabelColor;}for(NSIndexPath *path in self.settingCells)if(path.section==3){UITableViewCell *cell=self.settingCells[path];NSString *value=self.patterns[path.row].text.length?self.patterns[path.row].text:self.patterns[path.row].placeholder;for(UIView *view in cell.contentView.subviews)if([view isKindOfClass:UIStackView.class])for(UIView *entry in ((UIStackView *)view).arrangedSubviews)if([entry isKindOfClass:UIControl.class])entry.accessibilityValue=value;}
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

static NSArray<NSString *> *OptimizationLevels(void){return @[@"debug",@"release-size",@"release-speed",@"-O0",@"-O1",@"-O2",@"-O3",@"-Os",@"-Oz"];}
static NSString *GlobalOptimization(void){NSString *value=[NSUserDefaults.standardUserDefaults stringForKey:@"StudioOptimization"];return [OptimizationLevels() containsObject:value]?value:@"release-speed";}
static NSArray<NSString *> *OptimizationPresets(void){return @[@"release-speed",@"release-size",@"debug"];}
static NSArray<NSString *> *OptimizationAdvanced(void){return @[@"-O1",@"-O3",@"-Oz"];}
static NSString *OptimizationPreset(NSString *value){return @{@"-O0":@"debug",@"-O2":@"release-speed",@"-Os":@"release-size"}[value]?:value;}
static NSString *OptimizationName(NSString *value){return @{@"release-speed":@"متوازن",@"release-size":@"أصغر حجم",@"debug":@"تصحيح الأخطاء",@"-O1":@"تحسين أساسي",@"-O3":@"تحسين مكثف",@"-Oz":@"أصغر حجم ممكن"}[OptimizationPreset(value)]?:value;}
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
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section{if(self.project&&section==0)return ZSStudioLocalized(@"المصدر");NSInteger group=section-(self.project?1:0);return group==0?ZSStudioLocalized(@"البرامج المشتركة"):group==2?ZSStudioLocalized(@"عملية الرمز"):nil;}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{
 if(self.project&&section==0)return ZSStudioLocalized(@"برامج المتابعة في أماكن البرمجيات عندما لا يحدد كل منها على حدة.");
 if(section-(self.project?1:0)==2)return @"تحمل رمزاً كاملاً في خطأ تطهير السيارات؛ نُسخ أخرى من سيناريوهات إطلاق المحاصيل مع الاحتفاظ بنسخ وأرقام قياسية كاملة.";
 if(section-(self.project?1:0)==0)return self.project?@"يحفظ تلقائيا البند الحالي بعد الاختيار.":@"الاستخدام الافتراضي؛ الأولويات البرنامجية المحددة للمشاريع.";
 return self.advancedExpanded?@"اختيار البارامترات المتقدمة حسب قياس المشاريع. يبدأ نفاذ التجميع على الوجه الأمثل بشكل منفصل عن التجهيز الرمزي الوارد أدناه.":nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path{
 UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];cell.textLabel.numberOfLines=0;cell.detailTextLabel.numberOfLines=0;cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
 if(self.project&&path.section==0){cell.textLabel.text=@"المتابعة العالمية";cell.detailTextLabel.text=OptimizationName(GlobalOptimization());cell.imageView.image=[UIImage systemImageNamed:@"arrow.triangle.branch"];cell.accessoryType=!self.selected.length?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;}
 NSInteger group=path.section-(self.project?1:0);
 if(group==2){NSArray *values=self.project?@[@"",@"auto",@"keep"]:@[@"auto",@"keep"];NSString *value=values[path.row];cell.textLabel.text=!value.length?@"الإعداد العام":[value isEqual:@"auto"]?@"تحسين حجم الملف":@"الاحتفاظ بالرموز كاملة";cell.detailTextLabel.text=!value.length?([[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"] isEqual:@"keep"]?@"الإعداد العام: الاحتفاظ بالرموز كاملة":@"الإعداد العام: تحسين حجم الملف"):[value isEqual:@"auto"]?@"ملف أصغر مع إزالة الرموز غير المستخدمة.":@"الاحتفاظ بالرموز كاملة في الناتج.";cell.imageView.image=[UIImage systemImageNamed:[value isEqual:@"auto"]?@"scissors":@"doc.text.magnifyingglass"];cell.accessoryType=[(self.symbolPolicy?:@"") isEqual:value]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;return cell;}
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
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"تحليل الأعطال";}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return 1;}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section{return nil;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path{UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];cell.textLabel.text=@"تقارير الأعطال والرموز";cell.imageView.image=[UIImage systemImageNamed:@"waveform.path.ecg"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path{[table deselectRowAtIndexPath:path animated:YES];[self importCrash];}
- (void)importCrash{UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{NSURL *url=urls.firstObject;if(!url)return;[url startAccessingSecurityScopedResource];NSNumber *size=nil;[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];if(!size||size.unsignedLongLongValue>20*1024*1024){[url stopAccessingSecurityScopedResource];Message(self,@"ملف غير صالح",@"اختر تقرير أعطال أو ملف رموز لا يتجاوز حجمه 20 MB.");return;}NSData *data=[NSData dataWithContentsOfURL:url];[url stopAccessingSecurityScopedResource];dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;NSString *result=nil;if([value isKindOfClass:NSDictionary.class]&&[value[@"schema"] isEqual:@1]&&[value[@"images"] isKindOfClass:NSArray.class]){NSString *dir=[Docs() stringByAppendingPathComponent:[@"Build-ImportedSymbols-" stringByAppendingString:NSUUID.UUID.UUIDString]];NSError *error=nil;BOOL ok=[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error]&&[data writeToFile:[dir stringByAppendingPathComponent:@"symbols.json"] options:NSDataWritingAtomic error:&error];result=ok?@"استُورد تقرير الرموز. أعد استيراده لمقارنة النتائج؛ يُستخدم للبحث فقط ولا يُنفّذ.":error.localizedDescription;}else result=TFCrashAnalysis(data,Docs());dispatch_async(dispatch_get_main_queue(),^{StudioText *v=[StudioText new];v.title=@"نتائج التحليل";v.content=result;[self.navigationController pushViewController:v animated:YES];});});}
@end


@interface StudioSettings : UITableViewController
@end
static NSArray *StudioSettingSections(void){return @[
 @{@"title":@"البناء",@"rows":@[@[@"build",@"إعدادات البناء الافتراضية",@"hammer",@""],@[@"optimization",@"تحسين البناء",@"speedometer",@""],@[@"git",@"Git",@"point.3.connected.trianglepath.dotted",@""]]},
 @{@"title":@"الطرفية",@"rows":@[@[@"terminal",@"الطرفية",@"terminal",@""],@[@"tools",@"تثبيت الأدوات",@"shippingbox",@""]]},
 @{@"title":@"التقارير",@"rows":@[@[@"headers",@"ملفات ترويسة IPA",@"doc.text.magnifyingglass",@""],@[@"crash",@"تحليل الأعطال",@"waveform.path.ecg",@""]]},
 @{@"title":@"اللغة",@"rows":@[@[@"language",@"اللغة",@"globe",@""],@[@"remotePatch",@"التحديثات الداخلية وإصلاحات للأخطاء",@"arrow.triangle.2.circlepath",@""]]},
 @{@"title":@"الشهادة",@"rows":@[@[@"certificate",@"الشهادة",@"checkmark.seal",@""]]},
 @{@"title":@"حول",@"rows":@[@[@"developer",@"المطور",@"person.crop.circle",@"@Rosia1Q"]]},
 ];}
@implementation StudioSettings
- (NSArray *)rowAt:(NSIndexPath *)i{return StudioSettingSections()[i.section][@"rows"][i.row];}
- (void)viewDidLoad{[super viewDidLoad];self.title=@"الإعدادات";ApplyTheme(self);self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=60;}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];[self.tableView reloadData];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return StudioSettingSections().count;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return [StudioSettingSections()[s][@"rows"] count];}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return ZSStudioLocalized(StudioSettingSections()[s][@"title"]);} 
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return nil;}
 
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{
 NSArray *r=[self rowAt:i];NSString *key=r[0];NSUserDefaults *u=NSUserDefaults.standardUserDefaults;
 UITableViewCell *c=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];c.textLabel.text=r[1];c.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];c.textLabel.numberOfLines=0;c.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];c.detailTextLabel.textColor=UIColor.secondaryLabelColor;c.detailTextLabel.numberOfLines=0;c.detailTextLabel.text=r[3];c.imageView.image=[UIImage systemImageNamed:r[2]];c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;c.accessibilityIdentifier=[@"settings." stringByAppendingString:key];
 if([key isEqual:@"optimization"])c.detailTextLabel.text=OptimizationName(GlobalOptimization());
 if([key isEqual:@"language"])c.detailTextLabel.text=ZSStudioLanguageIsEnglish()?@"English":@"العربية";
 if([key isEqual:@"developer"])c.detailTextLabel.text=@"@Rosia1Q";
 if([key isEqual:@"certificate"])c.detailTextLabel.text=ZSCertificateStore.sharedStore.hasCertificate?(ZSCertificateStore.sharedStore.isExpired?@"منتهية":(ZSCertificateStore.sharedStore.certificateName?:@"مستوردة")):@"غير مستوردة";
 if([key isEqual:@"remotePatch"])c.detailTextLabel.text=[ZSRemotePatch statusTextEnglish:ZSStudioLanguageIsEnglish()];
 
 
 
 return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{
 [t deselectRowAtIndexPath:i animated:YES];NSString *key=[self rowAt:i][0];UIViewController *page=nil;
 if([key isEqual:@"build"])page=[[StudioBuildPreferences alloc]initWithStyle:UITableViewStyleInsetGrouped];
 else if([key isEqual:@"git"])page=TMCGitSettingsController(nil);
 else if([key isEqual:@"terminal"])page=ZSTerminalISHTerminalController(nil);
 else if([key isEqual:@"tools"])page=ZSTerminalISHToolsController(nil);
 else if([key isEqual:@"headers"])page=ZSTerminalClassDumpController();
 else if([key isEqual:@"crash"])page=[[StudioCrashTools alloc]initWithStyle:UITableViewStyleInsetGrouped];
 else if([key isEqual:@"language"])page=ZSStudioLanguageController();
 else if([key isEqual:@"certificate"])page=ZSCertificateSettingsController();
 else if([key isEqual:@"developer"]){[UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://t.me/Rosia1Q"] options:@{} completionHandler:nil];return;}
 else if([key isEqual:@"remotePatch"]){
  __weak typeof(self) weak=self;
  [ZSRemotePatch refreshWithCompletion:^(__unused BOOL success, NSString *message){
   [weak.tableView reloadData]; Message(weak,@"التحديثات الداخلية وإصلاحات للأخطاء",message);
  }];
  return;
 }
 else if([key isEqual:@"optimization"]){StudioOptimizationPicker *picker=[[StudioOptimizationPicker alloc]initWithStyle:UITableViewStyleInsetGrouped];picker.selected=GlobalOptimization();picker.symbolPolicy=[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"]?:@"auto";picker.symbolCompletion=^(NSString *value){[NSUserDefaults.standardUserDefaults setObject:value forKey:@"StudioSymbolPolicy"];return YES;};__weak typeof(self) weak=self;picker.completion=^(NSString *value){[NSUserDefaults.standardUserDefaults setObject:value forKey:@"StudioOptimization"];[weak.tableView reloadData];};page=picker;}
 if(page){[self.navigationController pushViewController:page animated:YES];return;}
 
 
}

@end
UIViewController *TMCStudioSettingsController(void){return [[StudioSettings alloc]initWithStyle:UITableViewStyleInsetGrouped];}


@class StudioEditor;
static UIColor *FileColor(NSString *path) {
 NSString *ext=path.pathExtension.lowercaseString;
 if([@[@"m",@"mm",@"h",@"hpp",@"xm",@"x",@"c",@"cpp",@"cc",@"json",@"plist",@"xml"] containsObject:ext])return UIColor.secondaryLabelColor;
 if([path.lastPathComponent isEqual:@"control"]||[path.lastPathComponent isEqual:@"Makefile"])return UIColor.systemGrayColor;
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
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section{return ZSStudioLocalized(section==0?@"هذا البناء":@"سجلات الإنتاج والتشييد");}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section{return section==1?ZSStudioLocalized(self.files.count?@"منتجات العرض، السجل، الإبلاغ عن التنقيح وتوقيته. يمكن فتح النص للقراءة وتبادل الملفات الطويلة؛ بناء التنظيف يزيل هذه النتائج في نفس الوقت.":@"وبمجرد الانتهاء من البناء، سيدرج المنتج هنا.، القروض والتقارير."):nil;}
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
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point{if(indexPath.section==0)return nil;NSDictionary *file=self.files[indexPath.row];NSMutableArray *actions=[NSMutableArray arrayWithObject:[UIAction actionWithTitle:@"فتح" image:[UIImage systemImageNamed:@"doc.text"] identifier:nil handler:^(__unused UIAction *action){[self tableView:self.tableView didSelectRowAtIndexPath:indexPath];}]];[actions addObject:[UIAction actionWithTitle:@"مشاركة" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__unused UIAction *action){[self shareFiles:@[file] anchor:indexPath];}]];return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested){return [UIMenu menuWithTitle:file[@"name"] children:actions];}];}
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

@interface StudioFiles : UITableViewController <UISearchResultsUpdating,UISearchControllerDelegate,UIDocumentPickerDelegate>
@property NSString *root;@property NSString *currentFolder; @property(copy) void (^selection)(NSString *); @property(copy) void (^changed)(NSString *,NSString *); @property BOOL readOnly; @property UILabel *fileTitle; @property NSLayoutConstraint *titleWidth; @property NSArray *files; @property NSArray *visibleFiles; @property NSDictionary *modificationDates; @property UISegmentedControl *sortControl; @property UISearchController *fileSearch; @property NSString *pendingFile; @property BOOL selectionMode; @property NSMutableSet<NSString *> *selectedFiles; @property UIBarButtonItem *addButton;
@end
@implementation StudioFiles
- (void)showFileAlert:(NSString *)title message:(NSString *)message{UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];[self presentViewController:alert animated:YES completion:nil];}

- (NSString *)currentDirectoryPath{return self.currentFolder.length?[self.root stringByAppendingPathComponent:self.currentFolder]:self.root;}
- (BOOL)validEntryName:(NSString *)name{return name.length&&![name containsString:@"/"]&&![name isEqualToString:@"."]&&![name isEqualToString:@".."]&&[name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\:*?<>|"]].location==NSNotFound&&![name containsString:[NSString stringWithFormat:@"%c",34]];}
- (void)reloadFiles{[self viewDidLoad];}
- (void)viewWillDisappear:(BOOL)animated{[super viewWillDisappear:animated];if(self.selectionMode)[self.navigationController setToolbarHidden:YES animated:animated];}
- (void)updateSelectionActions{
 if(self.readOnly)return;
 UIBarButtonItem *select=[[UIBarButtonItem alloc] initWithTitle:self.selectionMode?@"إلغاء":@"تحديد متعدد" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelectionMode)];
 if(self.selectionMode){
  self.navigationItem.rightBarButtonItems=@[select];
  UIBarButtonItem *all=[[UIBarButtonItem alloc] initWithTitle:@"تحديد الكل" style:UIBarButtonItemStylePlain target:self action:@selector(selectAllFiles)];all.enabled=self.visibleFiles.count>0;
  UIBarButtonItem *deleteAll=[[UIBarButtonItem alloc] initWithTitle:@"حذف الكل" style:UIBarButtonItemStylePlain target:self action:@selector(confirmDeleteAllFiles)];deleteAll.enabled=self.visibleFiles.count>0;deleteAll.tintColor=UIColor.secondaryLabelColor;
  UIBarButtonItem *space=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
  UIBarButtonItem *remove=[[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"حذف (%lu)",(unsigned long)self.selectedFiles.count] style:UIBarButtonItemStylePlain target:self action:@selector(confirmDeleteSelectedFiles)];remove.enabled=self.selectedFiles.count>0;remove.tintColor=UIColor.secondaryLabelColor;
  self.toolbarItems=@[all,space,deleteAll,space,remove];
 }else{
  self.navigationItem.rightBarButtonItems=self.addButton?@[select,self.addButton]:@[select];
  self.toolbarItems=@[];
 }
 [self.navigationController setToolbarHidden:!self.selectionMode animated:YES];
}
- (void)toggleSelectionMode{self.selectionMode=!self.selectionMode;[self.selectedFiles removeAllObjects];[self updateSelectionActions];[self.tableView reloadData];}
- (void)selectAllFiles{[self.selectedFiles addObjectsFromArray:self.visibleFiles?:@[]];[self updateSelectionActions];[self.tableView reloadData];}
// Project identity files keep the project buildable; delete-all leaves
// them in place (single-file delete keeps its existing behavior).
- (BOOL)isProtectedProjectFile:(NSString *)path{return !self.currentFolder.length&&[@[@"MobileCompiler.json",@"control"] containsObject:path];}
- (void)deleteFilesAtPaths:(NSArray<NSString *> *)paths{
 NSMutableArray<NSString *> *failed=[NSMutableArray array];
 NSMutableArray<NSString *> *deletedFolders=[NSMutableArray array];
 for(NSString *path in paths){
  NSString *full=Child(self.root,path);BOOL isDir=NO;
  if(!full||![NSFileManager.defaultManager fileExistsAtPath:full isDirectory:&isDir]){continue;}
  NSError *error=nil;BOOL ok;
  if(isDir){ok=[NSFileManager.defaultManager removeItemAtPath:full error:&error];if(ok)[deletedFolders addObject:path];}
  else ok=ChangeProjectFile(self.root,path,nil,&error);
  if(ok){if(self.changed)self.changed(path,nil);}
  else [failed addObject:path.lastPathComponent];
 }
 if(deletedFolders.count){
  // Purge manifest references into deleted folders so the build does
  // not keep pointing at sources that no longer exist.
  NSString *manifest=[self.root stringByAppendingPathComponent:@"MobileCompiler.json"];
  id value=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:manifest]?:[NSData data] options:NSJSONReadingMutableContainers error:nil];
  if([value isKindOfClass:NSMutableDictionary.class]){
   NSMutableDictionary *config=value;BOOL changed=NO;
   for(NSString *key in @[@"sources",@"forcedIncludes"]){
    if(![config[key] isKindOfClass:NSArray.class])continue;
    NSMutableArray *kept=[NSMutableArray new];
    for(id entry in config[key]){
     BOOL inside=NO;
     if([entry isKindOfClass:NSString.class])for(NSString *folder in deletedFolders)if([entry isEqual:folder]||[entry hasPrefix:[folder stringByAppendingString:@"/"]])inside=YES;
     if(inside)changed=YES;else[kept addObject:entry];
    }
    config[key]=kept;
   }
   NSString *prefix=config[@"prefixHeader"];
   if([prefix isKindOfClass:NSString.class])for(NSString *folder in deletedFolders)if([prefix isEqual:folder]||[prefix hasPrefix:[folder stringByAppendingString:@"/"]]){[config removeObjectForKey:@"prefixHeader"];changed=YES;break;}
   if(changed)JSONWrite(config,manifest,nil);
  }
 }
 MarkSaved(self.root);
 self.selectionMode=NO;[self.selectedFiles removeAllObjects];
 [self reloadFiles];
 if(failed.count)[self showFileAlert:@"تعذر حذف بعض العناصر" message:[failed componentsJoinedByString:@"\n"]];
}
- (void)confirmDeleteSelectedFiles{
 if(!self.selectionMode||!self.selectedFiles.count)return;
 NSArray<NSString *> *paths=self.selectedFiles.allObjects;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"حذف العناصر المحددة؟" message:[NSString stringWithFormat:@"سيُحذف %lu عنصراً نهائياً.",(unsigned long)paths.count] preferredStyle:UIAlertControllerStyleAlert];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 __weak typeof(self) weak=self;
 [a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive handler:^(id action){[weak deleteFilesAtPaths:paths];}]];
 [self presentViewController:a animated:YES completion:nil];
}
- (void)confirmDeleteAllFiles{
 NSMutableArray<NSString *> *paths=[NSMutableArray array];
 for(NSString *path in self.visibleFiles)if(![self isProtectedProjectFile:path])[paths addObject:path];
 if(!paths.count)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"حذف كل العناصر؟" message:[NSString stringWithFormat:@"سيُحذف كل ما في هذا المجلد (%lu عنصراً) نهائياً، عدا ملفي إعدادات المشروع.",(unsigned long)paths.count] preferredStyle:UIAlertControllerStyleAlert];
 [a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 __weak typeof(self) weak=self;
 [a addAction:[UIAlertAction actionWithTitle:@"حذف الكل" style:UIAlertActionStyleDestructive handler:^(id action){[weak deleteFilesAtPaths:paths];}]];
 [self presentViewController:a animated:YES completion:nil];
}
- (void)createEntryFolder:(BOOL)folder{UIAlertController *alert=[UIAlertController alertControllerWithTitle:folder?@"إنشاء مجلد":@"إنشاء ملف" message:@"اكتب الاسم داخل المجلد الحالي." preferredStyle:UIAlertControllerStyleAlert];[alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=folder?@"Sources":@"Tweak.x";field.autocapitalizationType=UITextAutocapitalizationTypeNone;}];__weak typeof(self) weakSelf=self;[alert addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){NSString *name=[alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(![weakSelf validEntryName:name]){[weakSelf showFileAlert:@"اسم غير صالح" message:@"استخدم اسماً واحداً بلا / أو رموز ممنوعة."];return;}NSString *path=[[weakSelf currentDirectoryPath] stringByAppendingPathComponent:name];if([NSFileManager.defaultManager fileExistsAtPath:path]){[weakSelf showFileAlert:@"موجود مسبقاً" message:@"يوجد ملف أو مجلد بهذا الاسم."];return;}NSError *error=nil;BOOL ok=folder?[NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:&error]:[@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];if(!ok)[weakSelf showFileAlert:@"تعذر الإنشاء" message:error.localizedDescription?:@""];[weakSelf reloadFiles];}]];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:alert animated:YES completion:nil];}
- (void)createFile{ [self createEntryFolder:NO]; }
- (void)createFolder{ [self createEntryFolder:YES]; }
- (void)importFile{UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];picker.delegate=self;picker.allowsMultipleSelection=YES;[self presentViewController:picker animated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{for(NSURL *url in urls){NSString *name=url.lastPathComponent;if(![self validEntryName:name])continue;NSString *dest=[[self currentDirectoryPath] stringByAppendingPathComponent:name];if([NSFileManager.defaultManager fileExistsAtPath:dest]){[self showFileAlert:@"موجود مسبقاً" message:[NSString stringWithFormat:@"%@ موجود في المجلد الحالي.",name]];continue;}NSError *error=nil;if(![NSFileManager.defaultManager copyItemAtURL:url toURL:[NSURL fileURLWithPath:dest] error:&error])[self showFileAlert:@"تعذر الاستيراد" message:error.localizedDescription?:@""];}[self reloadFiles];}

- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);self.files=@[];self.visibleFiles=@[];self.fileTitle=Label(@"",17,YES);self.fileTitle.numberOfLines=1;self.fileTitle.lineBreakMode=NSLineBreakByTruncatingTail;self.fileTitle.adjustsFontSizeToFitWidth=NO;self.titleWidth=[self.fileTitle.widthAnchor constraintLessThanOrEqualToConstant:220];self.titleWidth.active=YES;self.navigationItem.titleView=self.fileTitle;[self updateFileTitle];
 if(!self.readOnly){UIMenu *menu=[UIMenu menuWithTitle:@"" children:@[[UIAction actionWithTitle:@"إنشاء ملف" image:[UIImage systemImageNamed:@"doc.badge.plus"] identifier:nil handler:^(__kindof UIAction *action){[self createFile];}],[UIAction actionWithTitle:@"إنشاء مجلد" image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(__kindof UIAction *action){[self createFolder];}],[UIAction actionWithTitle:@"استيراد" image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil handler:^(__kindof UIAction *action){[self importFile];}]]];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAdd menu:menu];self.navigationItem.rightBarButtonItem.accessibilityLabel=@"إنشاء ملف أو مجلد أو استيراد";self.addButton=self.navigationItem.rightBarButtonItem;}if(!self.selectedFiles)self.selectedFiles=[NSMutableSet set];[self updateSelectionActions];if(self.currentFolder.length)self.title=self.currentFolder.lastPathComponent;dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSFileManager *fm=NSFileManager.defaultManager;NSArray<NSString *> *names=[fm contentsOfDirectoryAtPath:[self currentDirectoryPath] error:nil]?:@[];NSMutableArray *folders=[NSMutableArray array];NSMutableArray *files=[NSMutableArray array];NSMutableDictionary *dates=[NSMutableDictionary dictionary];for(NSString *name in names){if([name hasPrefix:@"."])continue;NSString *relative=self.currentFolder.length?[self.currentFolder stringByAppendingPathComponent:name]:name;NSString *full=[self.root stringByAppendingPathComponent:relative];BOOL isDir=NO;if(![fm fileExistsAtPath:full isDirectory:&isDir])continue;if(isDir)[folders addObject:relative];else[files addObject:relative];NSDate *date=[fm attributesOfItemAtPath:full error:nil].fileModificationDate;if(date)dates[relative]=date;}[folders sortUsingSelector:@selector(localizedStandardCompare:)];[files sortUsingSelector:@selector(localizedStandardCompare:)];dispatch_async(dispatch_get_main_queue(),^{self.files=[folders arrayByAddingObjectsFromArray:files];self.modificationDates=dates;[self updateFileTitle];[self sortChanged];});});

 [self updateFileTitle];self.sortControl=[[UISegmentedControl alloc] initWithItems:@[@"التغيرات الأخيرة",@"الاسم A-Z"]];self.sortControl.selectedSegmentIndex=0;[self.sortControl addTarget:self action:@selector(sortChanged) forControlEvents:UIControlEventValueChanged];UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,320,50)];self.sortControl.translatesAutoresizingMaskIntoConstraints=NO;[header addSubview:self.sortControl];[NSLayoutConstraint activateConstraints:@[[self.sortControl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],[self.sortControl.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],[self.sortControl.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],[self.sortControl.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-6]]];self.tableView.tableHeaderView=header;
 self.fileSearch=[[UISearchController alloc] initWithSearchResultsController:nil];self.fileSearch.searchResultsUpdater=self;self.fileSearch.delegate=self;self.fileSearch.obscuresBackgroundDuringPresentation=NO;self.fileSearch.searchBar.placeholder=@"البحث عن اسم الملف أو المسار";self.fileSearch.searchBar.autocapitalizationType=UITextAutocapitalizationTypeNone;self.fileSearch.searchBar.autocorrectionType=UITextAutocorrectionTypeNo;self.navigationItem.searchController=self.fileSearch;self.navigationItem.hidesSearchBarWhenScrolling=NO;self.definesPresentationContext=YES;self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
}
- (void)sortFilesByModification{self.files=[self.files sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){NSComparisonResult result=[self.modificationDates[b] compare:self.modificationDates[a]];return result==NSOrderedSame?[a localizedStandardCompare:b]:result;}];}
- (void)sortChanged{if(self.sortControl.selectedSegmentIndex==0)[self sortFilesByModification];else self.files=[self.files sortedArrayUsingSelector:@selector(localizedStandardCompare:)];[self updateSearchResultsForSearchController:self.fileSearch];}
- (void)updateSearchResultsForSearchController:(UISearchController *)search {NSString *query=[search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];self.visibleFiles=query.length?[self.files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *name,NSDictionary *bindings){return [name rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound;}]]:self.files;[self.selectedFiles intersectSet:[NSSet setWithArray:self.files?:@[]]];if(self.selectionMode)[self updateSelectionActions];[self.tableView reloadData];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.visibleFiles.count;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];NSString *path=self.visibleFiles[indexPath.row];cell.textLabel.text=path.lastPathComponent;cell.textLabel.numberOfLines=1;cell.textLabel.lineBreakMode=NSLineBreakByTruncatingTail;cell.detailTextLabel.lineBreakMode=NSLineBreakByTruncatingTail;cell.accessibilityLabel=path;cell.textLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightMedium];cell.textLabel.textColor=FileColor(path);NSDate *modified=self.modificationDates[path];NSString *time=modified?SavedTimeLabel(modified,NSDate.date):@"غير معروف";NSString *type=path.pathExtension.length?path.pathExtension.uppercaseString:@"الثقة";NSString *folder=path.stringByDeletingLastPathComponent;cell.detailTextLabel.text=[NSString stringWithFormat:@"%@... modified to %@ %@",type,time,folder.length?folder:@"Project Root Director"];cell.detailTextLabel.font=[UIFont systemFontOfSize:10];cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;cell.imageView.image=[UIImage systemImageNamed:FileSymbol(path)];cell.imageView.tintColor=FileColor(path);cell.accessoryType=self.selectionMode?([self.selectedFiles containsObject:path]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone):UITableViewCellAccessoryNone;return cell;}
- (void)finishSelection:(NSString *)path{[self.navigationController popViewControllerAnimated:YES];if(self.selection)self.selection(path);}
- (void)didDismissSearchController:(UISearchController *)search{if(self.pendingFile){NSString *path=self.pendingFile;self.pendingFile=nil;[self finishSelection:path];}}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{[tableView deselectRowAtIndexPath:indexPath animated:YES];NSString *path=self.visibleFiles[indexPath.row];if(self.selectionMode){if([self.selectedFiles containsObject:path])[self.selectedFiles removeObject:path];else[self.selectedFiles addObject:path];[self updateSelectionActions];[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];return;}BOOL isDir=NO;[NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:path] isDirectory:&isDir];if(isDir){StudioFiles *next=[StudioFiles new];next.root=self.root;next.currentFolder=path;next.readOnly=self.readOnly;next.selection=self.selection;[self.navigationController pushViewController:next animated:YES];return;}if(self.fileSearch.active){self.pendingFile=path;self.fileSearch.active=NO;}else[self finishSelection:path];}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point{if(self.selectionMode||indexPath.row>=self.visibleFiles.count)return nil;NSString *path=self.visibleFiles[indexPath.row];__weak typeof(self) weak=self;NSMutableArray *actions=[NSMutableArray arrayWithObject:[UIAction actionWithTitle:@"فتح" image:[UIImage systemImageNamed:@"doc.text"] identifier:nil handler:^(__unused UIAction *action){[weak finishSelection:path];}]];[actions addObject:[UIAction actionWithTitle:@"مشاركة" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__unused UIAction *action){[weak shareFile:path];}]];if(!self.readOnly){[actions addObject:[UIAction actionWithTitle:@"إعادة تسمية" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__unused UIAction *action){[weak renameFile:path];}]];[actions addObject:[UIAction actionWithTitle:@"حذف" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__unused UIAction *action){[weak deleteFile:path];}]];}return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested){return [UIMenu menuWithTitle:path.lastPathComponent children:actions];}];}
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
 if(self.readOnly)return;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Confirm Delete File؟" message:[NSString stringWithFormat:@"تحذف من البند الحالي%@(ب) وحذف الإشارة المرجعية للتشكيل التجميعي الصريح. هذا الإجراءغير قابلة للاسترداد.",path] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDefault handler:^(id action){NSError *error=nil;if(!ChangeProjectFile(self.root,path,nil,&error)){Message(self,@"تحذف ناقصة",error.localizedDescription);return;}[self fileChanged:path replacement:nil];}]];[self presentViewController:a animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)index{
 if(self.selectionMode||index.row>=self.visibleFiles.count)return nil;NSString *path=self.visibleFiles[index.row];__weak typeof(self) weak=self;
 UIContextualAction *share=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"مشاركة" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak shareFile:path];}];share.image=[UIImage systemImageNamed:@"square.and.arrow.up"];share.backgroundColor=UIColor.systemGrayColor;
 UIContextualAction *rename=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"إعادة تسمية" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak renameFile:path];}];rename.image=[UIImage systemImageNamed:@"pencil"];rename.backgroundColor=UIColor.secondaryLabelColor;
 UIContextualAction *remove=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"حذف" handler:^(id action,UIView *view,void(^done)(BOOL)){done(YES);[weak deleteFile:path];}];remove.image=[UIImage systemImageNamed:@"trash"];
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
 UIColor *color=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits){return traits.userInterfaceStyle==UIUserInterfaceStyleDark?[UIColor colorWithRed:.72 green:.72 blue:.72 alpha:1]:[UIColor colorWithRed:.28 green:.28 blue:.28 alpha:1];}];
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
- (void)undoRepair{UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"تأكيد سحب آخر إصلاح.؟" message:@"ستعاد الوثائق المتصلة بالإصلاحات السابقة. وإذا كانت هناك أي تغييرات لاحقة في الوثيقة، سيتم تعليق الانسحاب للحفاظ على تغييرك.. إعادة البناء عند الانسحاب." preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"الاسترداد" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self undoRepairConfirmed];}]];[self presentViewController:alert animated:YES completion:nil];}
- (void)undoRepairConfirmed{TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"الرجاء سحب الإصلاحات في وقت لاحق..");return;}NSError *error=nil;if(!TMCUndoCompatibilityRepair(self.root,&error)){Message(self,@"لم يكتمل الانسحاب",error.localizedDescription);return;}MarkSaved(self.root);if(self.repairCompletion)self.repairCompletion();self.toolbarItems.firstObject.enabled=NO;Message(self,@"آخر إصلاح",@"الشفرة المصدريةاستعادة،رجاء إعادة بناء.");}
- (void)fullLog{StudioText *v=[StudioText new];v.title=@"كامل قطاع البناء";v.content=self.logText?:@"لا سجل";[self presentViewController:[[TMCNavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section{return self.items.count;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)index{NSDictionary *d=self.items[index.row];UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];c.textLabel.text=d[@"message"];c.textLabel.font=[UIFont systemFontOfSize:12];c.textLabel.numberOfLines=3;c.detailTextLabel.text=[d[@"line"] integerValue]>0?[NSString stringWithFormat:@"%@ · %@:%@:%@",d[@"severity"],[(d[@"file"]?:d[@"path"]) lastPathComponent],d[@"line"],d[@"column"]]:[NSString stringWithFormat:@"%@. سجل كامل",d[@"path"]?:@"مرحلة البناء"];c.detailTextLabel.font=[UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];c.imageView.image=[UIImage systemImageNamed:[d[@"severity"] containsString:@"error"]?@"xmark.octagon.fill":@"exclamationmark.triangle.fill"];c.imageView.tintColor=[d[@"severity"] containsString:@"error"]?UIColor.secondaryLabelColor:UIColor.secondaryLabelColor;c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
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
 id filterBody=self.originalFilter[@"Filter"];id bundles=[filterBody isKindOfClass:NSDictionary.class]?filterBody[@"Bundles"]?:filterBody[@"براندلز"]:nil;NSString *target=[bundles isKindOfClass:NSArray.class]?[bundles componentsJoinedByString:@", "]:@"";
 NSArray *values=@[ProjectName(self.root),config[@"productName"]?:@"MobileTweak",meta[@"التعبئة"]?:@"com.example.mobiletweak",meta[@"Version"]?:@"1.0.0",meta[@"صاحب البلاغ"]?:@"المطور",meta[@"الوصف"]?:@"Built on iPhone",target,[OptimizationLevels() containsObject:config[@"optimization"]]?config[@"optimization"]:@"",[config[@"frameworks"] componentsJoinedByString:@", "]?:@"Foundation, UIKit",[config[@"libraries"] componentsJoinedByString:@", "]?:@"",[config[@"includeDirectories"] componentsJoinedByString:@", "]?:@"",[config[@"defines"] componentsJoinedByString:@", "]?:@"",config[@"prefixHeader"]?:@""];
 self.fields=[NSMutableArray new];for(NSString *value in values){UITextField *field=[UITextField new];field.text=value;field.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];field.autocorrectionType=UITextAutocorrectionTypeNo;field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.clearButtonMode=UITextFieldViewModeWhileEditing;[self.fields addObject:field];}self.acceptedValues=[self.fields valueForKey:@"text"];self.packageSwitch=[UISwitch new];self.packageSwitch.on=config[@"package"]?[config[@"package"] boolValue]:YES;

}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 3;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return s==0?2:s==1?6:6;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return ZSStudioLocalized(@[@"الهندسة والمنتجات",@"&quot; هدف الطرد &quot;",@"الخيارات التجميعية"][s]);}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return ZSStudioLocalized(s==0?@"اسم عرض المشروع؛ اسم الإنتاج بالإنكليزية، الأرقام، النقاط، العنوان، يضاف علامة أو خط قصير.":s==1?@"عدد من الأهداف؛ مفاتيح التصفية الأخرى تحتفظ الأصلية. Build Switches، نوع الحزمة واللقب للدخول إلى مشاريع البناء؛ الخيارات غير المكتشفة.":@"List separated by a commas. SDK، الحد الأدنى للنظام version and package type selected in the project build settings. يمكن للتشكيل المتقدم أن يحرر MobileCompiler.js على.");}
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
 if(self.packageSwitch.on||self.filterName){NSMutableDictionary *filter=[self.originalFilter mutableCopy]?:[NSMutableDictionary new];id existing=filter[@"Filter"];NSMutableDictionary *body=[existing isKindOfClass:NSDictionary.class]?[existing mutableCopy]:[NSMutableDictionary new];body[@"Bundles"]=list(values[6]);[body removeObjectForKey:@"براندلز"];filter[@"Filter"]=body;NSString *filename=self.filterName?:@"filter.plist";writes[filename]=[NSPropertyListSerialization dataWithPropertyList:filter format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];}}
 if(error){Message(self,@"المبيتات تنقذ",error.localizedDescription);return NO;}NSMutableDictionary *backup=[NSMutableDictionary new];NSMutableArray *written=[NSMutableArray new];for(NSString *name in writes){NSString *path=[self.root stringByAppendingPathComponent:name];backup[name]=[NSData dataWithContentsOfFile:path]?:NSNull.null;if(![writes[name] writeToFile:path options:NSDataWritingAtomic error:&error])break;[written addObject:name];}if(error){for(NSString *name in written){NSString *path=[self.root stringByAppendingPathComponent:name];if(backup[name]==NSNull.null)[NSFileManager.defaultManager removeItemAtPath:path error:nil];else[backup[name] writeToFile:path atomically:YES];}Message(self,@"المبيتات تنقذ",error.localizedDescription);return NO;}MarkSaved(self.root);if(self.completion)self.completion();return YES;}
- (void)saveChanges{NSArray *before=self.acceptedValues;if([self persistProject]){self.acceptedValues=[self.fields valueForKey:@"text"];self.title=ProjectName(self.root);}else if(before.count==self.fields.count){for(NSUInteger i=0;i<before.count;i++)self.fields[i].text=before[i];[self.tableView reloadData];}}
- (void)commit{[self saveChanges];}

@end

static void OpenLinuxProjectTerminal(UIViewController *host,NSString *root){
 [host.navigationController pushViewController:ZSTerminalISHTerminalControllerWithRoot(@"local-terminal",root) animated:YES];
}

@interface StudioEditor : UIViewController
@property NSString *root;
@property NSString *filename;
@property IPAProEditorViewController *proEditor;
@property UIView *editorContainer;
@property UILabel *emptyLabel;
@property UILabel *saved;
@property UIButton *logButton;
@property UILabel *logTitle;
@property UILabel *logDetail;
@property UIImageView *logIcon;
@property UILabel *language;
@property(copy) void (^initialEditorReady)(void);
@property TMCLogTransition *logTransition;
@property NSArray *cachedDiagnostics;
@property NSString *diagnosticsStamp;
@property NSDictionary *pendingDiagnostic;
@property NSUInteger jumpRevision;
@property UILabel *diagnosticHint;
@property UISegmentedControl *tabs;
@property UIScrollView *tabScroll;
@property UIStackView *tabRow;
@property NSMutableArray<NSString *> *opened;
@property UIStackView *layout;
@property UIButton *dismissKeyboardItem;
@property UIView *consolePanel;
@property ZSBuildProgressView *buildProgress;
@property UIBackgroundTaskIdentifier buildBackgroundTask;
@property CompilerController *engine;
@property NSTimer *timer;
@property BOOL dirty;
@property NSData *loadedData;
@property NSDictionary *pendingDraft;
@property BOOL conflictPending;
@property NSMutableDictionary *documentPositions;
@property NSProgress *snapshotProgress;
@property dispatch_queue_t draftQueue;
@property BOOL followingLog;
@property UIButton *logBottomButton;
@property BOOL busy;
@property BOOL fullLog;
@property BOOL keyboardVisible;
@property BOOL editorVisible;
@property BOOL logVisible;
@property UIButton *logToggleItem;
@property UIButton *closeAllButton;
@property UITextView *logView;
@property(weak) StudioText *logController;
@property NSString *snapshot;
@property BOOL previewAfterBuild;
@end
@implementation StudioEditor
- (void)viewDidLoad { [super viewDidLoad];ApplyTheme(self);self.title=ProjectName(self.root);self.view.backgroundColor=UIColor.systemBackgroundColor;self.engine=[CompilerController new];[self.engine loadViewIfNeeded];self.engine.importedProject=self.root;self.engine.lastBuild=nil;NSString *previousBuild=[NSUserDefaults.standardUserDefaults stringForKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];if(previousBuild)self.engine.lastBuild=[Docs() stringByAppendingPathComponent:previousBuild];self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"house"] style:UIBarButtonItemStylePlain target:self action:@selector(home)];self.navigationItem.rightBarButtonItems=@[[self makeBuildButton],[self makeTerminalButton],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:self action:@selector(files)],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(menu)]];
 UIStackView *s=Stack(self.view);self.layout=s;s.spacing=0;[NSLayoutConstraint activateConstraints:@[[s.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:0],[s.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:0],[s.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:0],[s.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:0]]];
 self.documentPositions=[NSMutableDictionary new];self.draftQueue=dispatch_queue_create("studio.draft",DISPATCH_QUEUE_SERIAL);self.opened=[NSMutableArray new];self.tabScroll=[UIScrollView new];self.tabScroll.showsHorizontalScrollIndicator=NO;self.tabRow=[[UIStackView alloc] initWithFrame:CGRectZero];self.tabRow.axis=UILayoutConstraintAxisHorizontal;self.tabRow.spacing=0;self.tabRow.translatesAutoresizingMaskIntoConstraints=NO;[self.tabScroll addSubview:self.tabRow];[NSLayoutConstraint activateConstraints:@[[self.tabRow.leadingAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.leadingAnchor],[self.tabRow.trailingAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.trailingAnchor],[self.tabRow.topAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.topAnchor],[self.tabRow.bottomAnchor constraintEqualToAnchor:self.tabScroll.contentLayoutGuide.bottomAnchor],[self.tabRow.heightAnchor constraintEqualToAnchor:self.tabScroll.frameLayoutGuide.heightAnchor],[self.tabScroll.heightAnchor constraintEqualToConstant:44]]];UIView *tabBar=[UIView new];[tabBar.heightAnchor constraintEqualToConstant:44].active=YES;[s addArrangedSubview:tabBar];self.tabScroll.translatesAutoresizingMaskIntoConstraints=NO;[tabBar addSubview:self.tabScroll];self.closeAllButton=[UIButton buttonWithType:UIButtonTypeSystem];[self.closeAllButton setImage:[UIImage systemImageNamed:@"xmark.square"] forState:UIControlStateNormal];self.closeAllButton.accessibilityLabel=@"اغلقوا جميع المتاجر";self.closeAllButton.tintColor=UIColor.secondaryLabelColor;self.closeAllButton.translatesAutoresizingMaskIntoConstraints=NO;[self.closeAllButton addTarget:self action:@selector(closeAllFiles) forControlEvents:UIControlEventTouchUpInside];[tabBar addSubview:self.closeAllButton];[NSLayoutConstraint activateConstraints:@[[self.tabScroll.leadingAnchor constraintEqualToAnchor:tabBar.leadingAnchor],[self.tabScroll.topAnchor constraintEqualToAnchor:tabBar.topAnchor],[self.tabScroll.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor],[self.tabScroll.trailingAnchor constraintEqualToAnchor:self.closeAllButton.leadingAnchor],[self.closeAllButton.trailingAnchor constraintEqualToAnchor:tabBar.trailingAnchor],[self.closeAllButton.topAnchor constraintEqualToAnchor:tabBar.topAnchor],[self.closeAllButton.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor],[self.closeAllButton.widthAnchor constraintEqualToConstant:44]]];
 self.tabScroll.backgroundColor=UIColor.secondarySystemBackgroundColor;
 UIView *meta=[UIView new];[meta.heightAnchor constraintEqualToConstant:32].active=YES;[s addArrangedSubview:meta];
 self.language=Label(@"OBJECTIVE-C",9,YES);self.language.font=[UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightMedium];self.language.textColor=UIColor.secondaryLabelColor;
 self.saved=Label(@"محفوظ",10,NO);self.saved.numberOfLines=1;self.saved.textColor=UIColor.secondaryLabelColor;
 for(UIView *v in @[self.language,self.saved]){v.translatesAutoresizingMaskIntoConstraints=NO;[meta addSubview:v];}
 [NSLayoutConstraint activateConstraints:@[[self.language.leadingAnchor constraintEqualToAnchor:meta.leadingAnchor constant:16],[self.language.centerYAnchor constraintEqualToAnchor:meta.centerYAnchor],[self.saved.trailingAnchor constraintEqualToAnchor:meta.trailingAnchor constant:-16],[self.saved.centerYAnchor constraintEqualToAnchor:meta.centerYAnchor],[self.saved.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.language.trailingAnchor constant:12]]];
 UIView *code=[UIView new];self.editorContainer=code;[s addArrangedSubview:code];NSLayoutConstraint *codeMinimum=[code.heightAnchor constraintGreaterThanOrEqualToConstant:44];codeMinimum.priority=750;codeMinimum.active=YES;
 self.emptyLabel=Label(@"اختر ملفاً للتحرير",14,NO);self.emptyLabel.textColor=UIColor.secondaryLabelColor;self.emptyLabel.textAlignment=NSTextAlignmentCenter;self.emptyLabel.translatesAutoresizingMaskIntoConstraints=NO;[code addSubview:self.emptyLabel];
 [NSLayoutConstraint activateConstraints:@[[self.emptyLabel.centerXAnchor constraintEqualToAnchor:code.centerXAnchor],[self.emptyLabel.centerYAnchor constraintEqualToAnchor:code.centerYAnchor]]];
 self.diagnosticHint=Label(@"",11,NO);self.diagnosticHint.numberOfLines=2;self.diagnosticHint.backgroundColor=UIColor.secondarySystemBackgroundColor;self.diagnosticHint.textColor=UIColor.secondaryLabelColor;self.diagnosticHint.translatesAutoresizingMaskIntoConstraints=NO;self.diagnosticHint.hidden=YES;[code addSubview:self.diagnosticHint];[NSLayoutConstraint activateConstraints:@[[self.diagnosticHint.leadingAnchor constraintEqualToAnchor:code.leadingAnchor constant:12],[self.diagnosticHint.trailingAnchor constraintEqualToAnchor:code.trailingAnchor constant:-12],[self.diagnosticHint.bottomAnchor constraintEqualToAnchor:code.bottomAnchor constant:-8]]];
 UIView *accessory=[UIView new];accessory.translatesAutoresizingMaskIntoConstraints=NO;[accessory.heightAnchor constraintEqualToConstant:48].active=YES;
 UIStackView *tools=[UIStackView new];tools.axis=UILayoutConstraintAxisHorizontal;tools.distribution=UIStackViewDistributionFillEqually;tools.translatesAutoresizingMaskIntoConstraints=NO;[accessory addSubview:tools];
 NSArray *toolSymbols=@[@"terminal",@"magnifyingglass",@"keyboard.chevron.compact.up"];
 NSArray *toolLabels=@[@"سجل البناء",@"بحث واستبدال",@"لوحة المفاتيح"];
 NSArray *toolActions=@[NSStringFromSelector(@selector(toggleLog)),NSStringFromSelector(@selector(search)),NSStringFromSelector(@selector(toggleKeyboard))];
 for(NSUInteger i=0;i<toolSymbols.count;i++){
  UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
  [button setImage:[UIImage systemImageNamed:toolSymbols[i]]?:[UIImage systemImageNamed:@"keyboard"] forState:UIControlStateNormal];
  button.tintColor=UIColor.secondaryLabelColor;button.accessibilityLabel=toolLabels[i];
  [button addTarget:self action:NSSelectorFromString(toolActions[i]) forControlEvents:UIControlEventTouchUpInside];
  [tools addArrangedSubview:button];
  if(i==0)self.logToggleItem=button;if(i==2)self.dismissKeyboardItem=button;
 }
 [NSLayoutConstraint activateConstraints:@[[tools.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],[tools.trailingAnchor constraintEqualToAnchor:accessory.trailingAnchor],[tools.topAnchor constraintEqualToAnchor:accessory.topAnchor],[tools.bottomAnchor constraintEqualToAnchor:accessory.bottomAnchor]]];
 UIView *console=[UIView new];self.consolePanel=console;console.backgroundColor=UIColor.secondarySystemBackgroundColor;[s addArrangedSubview:console];NSLayoutConstraint *consoleHeight=[console.heightAnchor constraintEqualToConstant:104];consoleHeight.priority=999;consoleHeight.active=YES;
 self.logIcon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"terminal"]];self.logIcon.tintColor=PrimaryTint();self.logTitle=Label(@"سجل البناء",13,YES);self.logTitle.numberOfLines=1;self.logDetail=Label(@"نحن جاهزون التعليقات المجمّعة ستكون هنا.",10,NO);self.logDetail.font=[UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];self.logDetail.textColor=UIColor.secondaryLabelColor;self.logDetail.numberOfLines=1;self.logDetail.userInteractionEnabled=YES;UILongPressGestureRecognizer *copyError=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyBuildError:)];[self.logDetail addGestureRecognizer:copyError];
 UIImageView *expand=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.up"]];expand.tintColor=UIColor.secondaryLabelColor;
 for(UIView *v in @[self.logIcon,self.logTitle,self.logDetail,expand]){v.translatesAutoresizingMaskIntoConstraints=NO;[console addSubview:v];}
 [NSLayoutConstraint activateConstraints:@[[self.logIcon.leadingAnchor constraintEqualToAnchor:console.leadingAnchor constant:16],[self.logIcon.topAnchor constraintEqualToAnchor:console.topAnchor constant:12],[self.logIcon.widthAnchor constraintEqualToConstant:15],[self.logIcon.heightAnchor constraintEqualToConstant:15],[self.logTitle.leadingAnchor constraintEqualToAnchor:self.logIcon.trailingAnchor constant:8],[self.logTitle.centerYAnchor constraintEqualToAnchor:self.logIcon.centerYAnchor],[self.logTitle.trailingAnchor constraintLessThanOrEqualToAnchor:expand.leadingAnchor constant:-8],[expand.trailingAnchor constraintEqualToAnchor:console.trailingAnchor constant:-18],[expand.centerYAnchor constraintEqualToAnchor:self.logIcon.centerYAnchor],[self.logDetail.leadingAnchor constraintEqualToAnchor:console.leadingAnchor constant:16],[self.logDetail.trailingAnchor constraintEqualToAnchor:console.trailingAnchor constant:-16],[self.logDetail.topAnchor constraintEqualToAnchor:self.logTitle.bottomAnchor constant:7]]];
 self.buildProgress=[ZSBuildProgressView new];self.buildProgress.translatesAutoresizingMaskIntoConstraints=NO;[console addSubview:self.buildProgress];[NSLayoutConstraint activateConstraints:@[[self.buildProgress.leadingAnchor constraintEqualToAnchor:console.leadingAnchor constant:16],[self.buildProgress.trailingAnchor constraintEqualToAnchor:console.trailingAnchor constant:-16],[self.buildProgress.topAnchor constraintEqualToAnchor:self.logDetail.bottomAnchor constant:8]]];
 self.logButton=[UIButton buttonWithType:UIButtonTypeCustom];self.logButton.accessibilityLabel=@"Expand Build Log";self.logButton.translatesAutoresizingMaskIntoConstraints=NO;[console addSubview:self.logButton];[NSLayoutConstraint activateConstraints:@[[self.logButton.leadingAnchor constraintEqualToAnchor:console.leadingAnchor],[self.logButton.trailingAnchor constraintEqualToAnchor:console.trailingAnchor],[self.logButton.topAnchor constraintEqualToAnchor:console.topAnchor],[self.logButton.bottomAnchor constraintEqualToAnchor:console.bottomAnchor]]];[self.logButton addTarget:self action:@selector(buildFeedback) forControlEvents:UIControlEventTouchUpInside];[self.logButton addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyBuildError:)]];
 [s addArrangedSubview:accessory];
 NSString *first=nil;NSArray *sources=Config(self.root)[@"sources"];if([sources isKindOfClass:NSArray.class])for(id f in sources)if([f isKindOfClass:NSString.class]&&Child(self.root,f)){first=f;break;}if(!first)for(NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root error:nil])if([@[@"x",@"m",@"xm",@"mm",@"c",@"cpp"] containsObject:f.pathExtension]){first=f;break;}NSDictionary *draft=TMCReadDraft(self.root);self.pendingDraft=draft;if([draft isKindOfClass:NSDictionary.class]&&[draft[@"file"] isKindOfClass:NSString.class]&&Child(self.root,draft[@"file"]))first=draft[@"file"];NSData *workspaceData=[NSData dataWithContentsOfFile:[self.root stringByAppendingPathComponent:@".studio-workspace.json"]];id workspace=workspaceData?[NSJSONSerialization JSONObjectWithData:workspaceData options:0 error:nil]:nil;
 if([workspace isKindOfClass:NSDictionary.class]&&[workspace[@"opened"] isKindOfClass:NSArray.class]){if([workspace[@"positions"] isKindOfClass:NSDictionary.class])for(NSString *key in workspace[@"positions"]){id v=workspace[@"positions"][key];if([v isKindOfClass:NSDictionary.class]&&[v[@"location"] isKindOfClass:NSNumber.class]&&[v[@"length"] isKindOfClass:NSNumber.class]&&[v[@"y"] isKindOfClass:NSNumber.class])self.documentPositions[key]=v;}for(id name in workspace[@"opened"]){NSString *path=[name isKindOfClass:NSString.class]?Child(self.root,name):nil;NSDictionary *attributes=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;if([attributes[NSFileType] isEqual:NSFileTypeRegular]&&[attributes[NSFileSize] unsignedLongLongValue]<=2*1024*1024&&![self.opened containsObject:name])[self.opened addObject:name];}id selected=workspace[@"selected"];first=[selected isKindOfClass:NSString.class]&&[self.opened containsObject:selected]?selected:self.opened.firstObject;}
 if([draft isKindOfClass:NSDictionary.class]&&[draft[@"file"] isKindOfClass:NSString.class]&&Child(self.root,draft[@"file"]))first=draft[@"file"];
 if(first)[self openFile:first];else[self showEmptyEditor];
 [self updateLogVisibility];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background) name:UIApplicationWillResignActiveNotification object:nil];[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(recheckDisk) name:UIApplicationDidBecomeActiveNotification object:nil];if(self.engine.lastBuild)dispatch_async(dispatch_get_main_queue(),^{[self refreshBuild];}); }
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];self.editorVisible=YES;self.navigationController.toolbarHidden=YES;ApplyTheme(self);}
- (void)viewWillDisappear:(BOOL)animated{[super viewWillDisappear:animated];self.editorVisible=NO;[self save];[self persistWorkspace];}
- (void)viewDidAppear:(BOOL)animated{[super viewDidAppear:animated];self.editorVisible=YES;[self recheckDisk];self.title=ProjectName(self.root);}
- (void)keyboardChanged:(NSNotification *)note {
 if(!self.isViewLoaded||!self.view.window||(!self.keyboardVisible&&!self.proEditor.isEditing))return;
 CGRect screenFrame=[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
 CGRect frame=[self.view convertRect:screenFrame fromView:nil];
 BOOL visible=![note.name isEqual:UIKeyboardWillHideNotification]&&CGRectGetMaxY(frame)>=CGRectGetHeight(self.view.bounds)-1&&CGRectGetMinY(frame)<CGRectGetHeight(self.view.bounds)-40;
 [self updateKeyboardButton:visible];
 // keyboardLayoutGuide already follows the system keyboard. Do not animate
 // the entire stack a second time or let hidden rows interpolate the viewport.
 [UIView performWithoutAnimation:^{self.keyboardVisible=visible;[self updateLogVisibility];[self.view layoutIfNeeded];}];
}
- (void)background{[self flushDraft];[self save];[self persistWorkspace];}
- (void)recheckDisk{if(!self.filename||self.busy)return;
 // The embedded editor's dirty flag is authoritative: never reload from
 // disk over unsaved edits just because this controller's flag lagged.
 if(self.proEditor.dirty){self.dirty=YES;return;}
 if(self.dirty)return;
 NSData *current=[NSData dataWithContentsOfFile:Child(self.root,self.filename)];if(!current){[self showEmptyEditor];return;}
 if([current isEqual:[self.proEditor.currentText dataUsingEncoding:NSUTF8StringEncoding]]){self.loadedData=current;return;}
 if(![current isEqual:self.loadedData]){NSString *file=self.filename;[self openFile:file];self.saved.text=@"أحدث نسخة من قرص محمول";}}

- (void)dealloc{[NSObject cancelPreviousPerformRequestsWithTarget:self];[self.timer invalidate];[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)updateKeyboardButton:(BOOL)visible{
 [self.dismissKeyboardItem setImage:[UIImage systemImageNamed:visible?@"keyboard.chevron.compact.down":@"keyboard.chevron.compact.up"]?:[UIImage systemImageNamed:@"keyboard"] forState:UIControlStateNormal];
 self.dismissKeyboardItem.accessibilityLabel=visible?@"اغلق لوحة المفاتيح":@"لوحة مفاتيح";
 self.dismissKeyboardItem.accessibilityValue=visible?@"موسعة":@"منظمات أخرى";
}
- (void)toggleKeyboard{
 if(self.proEditor.isEditing){[self endEditing];}
 else if(self.filename){[self.proEditor focusEditor];}
 [self updateKeyboardButton:self.proEditor.isEditing];
}
- (void)endEditing{[self.proEditor resignEditor];[self save];}
- (void)removeProEditor{
 if(!self.proEditor)return;
 [self.proEditor willMoveToParentViewController:nil];
 [self.proEditor.view removeFromSuperview];
 [self.proEditor removeFromParentViewController];
 self.proEditor=nil;
}
- (void)flushDraft{
 if(self.proEditor.dirty)self.dirty=YES;
 if(!self.dirty||!self.filename||!self.proEditor)return;
 NSDictionary *draft=@{@"file":self.filename,@"text":self.proEditor.currentText?:@"",@"base":self.loadedData?[self.loadedData base64EncodedStringWithOptions:0]:@""};
 NSString *path=[self.root stringByAppendingPathComponent:@".studio-draft.json"];
 dispatch_async(self.draftQueue,^{NSError *error=nil;if(!JSONWrite(draft,path,&error))dispatch_async(dispatch_get_main_queue(),^{if(self.dirty)self.saved.text=@"تعذر حفظ المسودة";});});
}
- (void)resolveSaveConflict{
 if(self.conflictPending||self.presentedViewController)return;self.conflictPending=YES;
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"تغيّر الملف خارج المحرر" message:@"اختر الاحتفاظ بتعديلاتك أو حفظها في نسخة ثم إعادة تحميل الملف." preferredStyle:UIAlertControllerStyleAlert];
 [sheet addAction:[UIAlertAction actionWithTitle:@"احتفظ بتعديلاتي" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){self.conflictPending=NO;NSString *path=Child(self.root,self.filename);NSData *disk=[NSData dataWithContentsOfFile:path];NSString *backup=[self.root stringByAppendingPathComponent:[NSString stringWithFormat:@".studio-conflict-%@.bak",NSUUID.UUID.UUIDString]];NSError *error=nil;if(!disk||![disk writeToFile:backup options:NSDataWritingAtomic error:&error]){Message(self,@"تعذر حفظ النسخة الاحتياطية",error.localizedDescription?:@"تغيّرت نسخة القرص");return;}self.loadedData=disk;[self save];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"حفظ نسخة وإعادة التحميل" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){self.conflictPending=NO;NSString *copy=[NSString stringWithFormat:@"%@-conflict-%@.%@",self.filename.lastPathComponent.stringByDeletingPathExtension,NSUUID.UUID.UUIDString,self.filename.pathExtension];NSError *error=nil;if(![self.proEditor.currentText writeToFile:Child(self.root,copy) atomically:YES encoding:NSUTF8StringEncoding error:&error]){Message(self,@"تعذر حفظ النسخة",error.localizedDescription);return;}NSString *file=self.filename;self.dirty=NO;self.filename=nil;[self removeProEditor];[self openFile:file];self.saved.text=[@"حُفظت تعديلاتك في: " stringByAppendingString:copy];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a){self.conflictPending=NO;}]];
 [self presentViewController:sheet animated:YES completion:nil];
}
- (BOOL)save {
 if(!self.proEditor)return YES;
 // Trust the embedded editor's dirty flag over this controller's copy.
 // Toolbar paste/cut/undo used to set only the child's flag, so save
 // returned YES here without writing and the edit vanished on return.
 if(self.proEditor.dirty)self.dirty=YES;
 if(!self.dirty)return YES;
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushDraft) object:nil];[self flushDraft];
 NSString *path=Child(self.root,self.filename);NSData *disk=path?[NSData dataWithContentsOfFile:path]:nil;
 // Already on disk exactly as shown (e.g. the editor saved directly for
 // share/rename): sync bookkeeping instead of a false conflict.
 if(disk&&[disk isEqual:[self.proEditor.currentText dataUsingEncoding:NSUTF8StringEncoding]]){
  if(self.proEditor.dirty&&![self.proEditor saveFile]){self.saved.text=@"تعذر الحفظ";return NO;}
  self.loadedData=disk;self.dirty=NO;MarkSaved(self.root);self.saved.text=@"محفوظ";self.saved.textColor=UIColor.secondaryLabelColor;
  NSString *draft=[self.root stringByAppendingPathComponent:@".studio-draft.json"];
  dispatch_async(self.draftQueue,^{[NSFileManager.defaultManager removeItemAtPath:draft error:nil];});
  return YES;
 }
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];
 if(!lease){self.saved.text=@"Git يجهّز، سيُحفظ لاحقاً";[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];[self performSelector:@selector(save) withObject:nil afterDelay:.8];return NO;}
 if(self.loadedData&&disk&&![disk isEqual:self.loadedData]){self.saved.text=@"تغيّر الملف خارج المحرر";[self resolveSaveConflict];return NO;}
 if(![self.proEditor saveFile]){self.saved.text=@"تعذر الحفظ";return NO;}
 self.loadedData=[self.proEditor.currentText dataUsingEncoding:NSUTF8StringEncoding];self.dirty=NO;
 if([self.filename isEqual:@"control"])self.title=ProjectName(self.root);
 MarkSaved(self.root);self.saved.text=@"محفوظ";self.saved.textColor=UIColor.secondaryLabelColor;
 NSString *draft=[self.root stringByAppendingPathComponent:@".studio-draft.json"];
 dispatch_async(self.draftQueue,^{[NSFileManager.defaultManager removeItemAtPath:draft error:nil];});
 return YES;
}
- (void)editorTextChanged{
 self.pendingDiagnostic=nil;self.diagnosticHint.hidden=YES;self.dirty=YES;self.saved.text=@"غير محفوظ";
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushDraft) object:nil];
 [self performSelector:@selector(flushDraft) withObject:nil afterDelay:.3];
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];
 [self performSelector:@selector(save) withObject:nil afterDelay:.8];
}
- (void)openFile:(NSString *)f{
 if(![self save])return;
 if(self.filename&&self.proEditor)self.documentPositions[self.filename]=@{@"location":@(self.proEditor.selectedRange.location),@"length":@(self.proEditor.selectedRange.length),@"y":@(self.proEditor.scrollOffset.y)};
 NSString *path=Child(self.root,f);NSDictionary *at=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;
 if([at[NSFileSize] unsignedLongLongValue]>2*1024*1024){Message(self,@"الملف كبير",@"يفتح المحرر نصاً حتى 2 MB.");return;}
 NSError *error=nil;NSData *bytes=path?[NSData dataWithContentsOfFile:path options:0 error:&error]:nil;
 NSString *text=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
 if(!text){Message(self,@"تعذرت قراءة الملف",error.localizedDescription?:@"اختر ملفاً نصياً UTF-8");return;}
 [self removeProEditor];
 self.filename=f;self.loadedData=bytes;self.dirty=NO;self.diagnosticHint.hidden=YES;
 IPAProEditorViewController *editor=[[IPAProEditorViewController alloc] initWithFilePath:path projectPath:self.root];
 editor.embedded=YES;self.proEditor=editor;self.emptyLabel.hidden=YES;
 __weak typeof(self) weakSelf=self;
 editor.onTextChanged=^{[weakSelf editorTextChanged];};
 editor.onFileSaved=^(NSString *text){
  StudioEditor *studio=weakSelf;if(!studio)return;
  studio.loadedData=[text dataUsingEncoding:NSUTF8StringEncoding];studio.dirty=NO;
  studio.saved.text=@"محفوظ";studio.saved.textColor=UIColor.secondaryLabelColor;
  NSString *draft=[studio.root stringByAppendingPathComponent:@".studio-draft.json"];
  dispatch_async(studio.draftQueue,^{[NSFileManager.defaultManager removeItemAtPath:draft error:nil];});
 };
 editor.onFileRenamed=^(NSString *newPath){
  StudioEditor *studio=weakSelf;if(!studio)return;
  NSString *root=studio.root.stringByResolvingSymlinksInPath;
  NSString *resolved=newPath.stringByResolvingSymlinksInPath;
  NSString *relative=[resolved hasPrefix:[root stringByAppendingString:@"/"]]?[resolved substringFromIndex:root.length+1]:newPath.lastPathComponent;
  NSString *oldFilename=studio.filename;
  NSUInteger index=[studio.opened indexOfObject:oldFilename];
  if(index!=NSNotFound)studio.opened[index]=relative;
  NSMutableDictionary *config=[Config(studio.root) mutableCopy];
  if([config[@"sources"] isKindOfClass:NSArray.class]){
   NSMutableArray *sources=[config[@"sources"] mutableCopy];
   NSUInteger sourceIndex=[sources indexOfObject:oldFilename];
   if(sourceIndex!=NSNotFound){sources[sourceIndex]=relative;config[@"sources"]=sources;JSONWrite(config,[studio.root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);}
  }
  studio.filename=relative;studio.loadedData=[NSData dataWithContentsOfFile:newPath];
  [studio updateTabs];[studio persistWorkspace];studio.title=ProjectName(studio.root);
 };
 [self addChildViewController:editor];
 editor.view.translatesAutoresizingMaskIntoConstraints=NO;
 [self.editorContainer addSubview:editor.view];
 [NSLayoutConstraint activateConstraints:@[[editor.view.leadingAnchor constraintEqualToAnchor:self.editorContainer.leadingAnchor],[editor.view.trailingAnchor constraintEqualToAnchor:self.editorContainer.trailingAnchor],[editor.view.topAnchor constraintEqualToAnchor:self.editorContainer.topAnchor],[editor.view.bottomAnchor constraintEqualToAnchor:self.editorContainer.bottomAnchor]]];
 [editor didMoveToParentViewController:self];
 [self.editorContainer bringSubviewToFront:self.diagnosticHint];
 if(![self.opened containsObject:f])[self.opened addObject:f];
 [self updateTabs];self.saved.text=@"محفوظ";self.navigationItem.prompt=nil;
 NSString *ext=f.pathExtension.lowercaseString;
 NSDictionary *languages=@{@"m":@"OBJECTIVE-C",@"mm":@"OBJECTIVE-C++",@"xm":@"LOGOS / OBJECTIVE-C++",@"x":@"LOGOS",@"h":@"OBJECTIVE-C",@"c":@"C",@"cpp":@"C++",@"cc":@"C++",@"cxx":@"C++",@"hpp":@"C++",@"json":@"JSON",@"plist":@"PLIST",@"swift":@"SWIFT",@"js":@"JAVASCRIPT"};
 self.language.text=languages[ext]?:ext.uppercaseString;
 NSDictionary *draft=self.pendingDraft;
 if([draft[@"file"] isEqual:f]){
  self.pendingDraft=nil;
  [editor replaceAllText:draft[@"text"]?:@""];
  self.loadedData=[[NSData alloc] initWithBase64EncodedString:draft[@"base"]?:@"" options:0];
  self.dirty=YES;self.saved.text=@"مسودة مستأنفة";
 }
 NSDictionary *position=self.documentPositions[f];
 dispatch_async(dispatch_get_main_queue(),^{
  if(self.proEditor!=editor)return;
  NSUInteger location=MIN([position[@"location"] unsignedIntegerValue],editor.currentText.length);
  NSUInteger length=MIN([position[@"length"] unsignedIntegerValue],editor.currentText.length-location);
  [editor setSelectedRange:NSMakeRange(location,length)];
  [editor setScrollOffset:CGPointMake(0,[position[@"y"] doubleValue])];
  [self persistWorkspace];
  if(self.pendingDiagnostic&&[self.pendingDiagnostic[@"file"] isEqual:self.filename]){
   NSDictionary *diagnostic=self.pendingDiagnostic;self.pendingDiagnostic=nil;[self revealDiagnostic:diagnostic];
  }
  if(self.initialEditorReady){void (^ready)(void)=self.initialEditorReady;self.initialEditorReady=nil;ready();}
 });
}
- (void)persistWorkspace{
 if(self.filename&&self.proEditor)self.documentPositions[self.filename]=@{@"location":@(self.proEditor.selectedRange.location),@"length":@(self.proEditor.selectedRange.length),@"y":@(self.proEditor.scrollOffset.y)};
 JSONWrite(@{@"opened":self.opened?:@[],@"selected":self.filename?:@"",@"positions":self.documentPositions?:@{}},[self.root stringByAppendingPathComponent:@".studio-workspace.json"],nil);
}
- (void)showEmptyEditor{
 [self removeProEditor];
 self.filename=nil;self.dirty=NO;self.emptyLabel.hidden=NO;self.diagnosticHint.hidden=YES;
 self.language.text=@"لا ملف مفتوح";self.saved.text=@"اختر ملفاً";[self updateTabs];
 if(self.initialEditorReady){void (^ready)(void)=self.initialEditorReady;self.initialEditorReady=nil;dispatch_async(dispatch_get_main_queue(),^{ready();});}
}
- (void)closeFile:(NSString *)name{if(![self save])return;NSUInteger index=[self.opened indexOfObject:name];if(index==NSNotFound)return;BOOL current=[self.filename isEqual:name];[self.opened removeObject:name];if(current){NSString *next=self.opened.count?self.opened[MIN(index,self.opened.count-1)]:nil;if(next)[self openFile:next];else[self showEmptyEditor];}else[self updateTabs];[self persistWorkspace];}
- (void)closeAllFiles{if(![self save])return;[self.proEditor resignEditor];[self.opened removeAllObjects];[self showEmptyEditor];NSString *control=Child(self.root,@"control");NSDictionary *attributes=control?[NSFileManager.defaultManager attributesOfItemAtPath:control error:nil]:nil;if([attributes[NSFileType] isEqual:NSFileTypeRegular])[self openFile:@"control"];else if([NSFileManager.defaultManager fileExistsAtPath:[self.root stringByAppendingPathComponent:@"MobileCompiler.json"]]){[self openFile:@"MobileCompiler.json"];self.saved.text=@"محفوظ";}[self persistWorkspace];}
- (void)updateTabs {
 __weak typeof(self) weakSelf=self;UIView *selected=nil;
 for(UIView *v in self.tabRow.arrangedSubviews){[self.tabRow removeArrangedSubview:v];[v removeFromSuperview];}
 self.closeAllButton.enabled=self.opened.count>0;UIFont *font=[UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
 for(NSString *name in self.opened){BOOL active=[name isEqual:self.filename];UIView *tab=[UIView new];tab.backgroundColor=active?UIColor.systemBackgroundColor:UIColor.clearColor;
 UIButton *file=[UIButton buttonWithType:UIButtonTypeSystem];UIButtonConfiguration *config=UIButtonConfiguration.plainButtonConfiguration;config.attributedTitle=[[NSAttributedString alloc] initWithString:name.lastPathComponent attributes:@{NSFontAttributeName:font}];config.titleLineBreakMode=NSLineBreakByTruncatingTail;config.baseForegroundColor=active?PrimaryTint():UIColor.secondaryLabelColor;config.contentInsets=NSDirectionalEdgeInsetsMake(8,8,8,0);file.configuration=config;file.titleLabel.numberOfLines=1;file.accessibilityLabel=[@"فتحة" stringByAppendingString:name];file.accessibilityValue=active?@"الملف الحالي":@"";
 [file addAction:[UIAction actionWithHandler:^(UIAction *action){[weakSelf openFile:name];}] forControlEvents:UIControlEventTouchUpInside];
 UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem];[close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];close.tintColor=UIColor.secondaryLabelColor;close.accessibilityLabel=[@"إغلاق ملف تاب" stringByAppendingString:name];[close addAction:[UIAction actionWithHandler:^(UIAction *action){[weakSelf closeFile:name];}] forControlEvents:UIControlEventTouchUpInside];
 for(UIView *view in @[file,close]){view.translatesAutoresizingMaskIntoConstraints=NO;[tab addSubview:view];}
 CGFloat natural=ceil([name.lastPathComponent sizeWithAttributes:@{NSFontAttributeName:font}].width)+10;CGFloat width=active?MAX(64,natural):MIN(92,MAX(64,natural));
 [NSLayoutConstraint activateConstraints:@[[file.leadingAnchor constraintEqualToAnchor:tab.leadingAnchor],[file.topAnchor constraintEqualToAnchor:tab.topAnchor],[file.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[file.widthAnchor constraintEqualToConstant:width],[close.leadingAnchor constraintEqualToAnchor:file.trailingAnchor],[close.trailingAnchor constraintEqualToAnchor:tab.trailingAnchor],[close.topAnchor constraintEqualToAnchor:tab.topAnchor],[close.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[close.widthAnchor constraintEqualToConstant:44]]];
 if(active){selected=tab;UIView *line=[UIView new];line.backgroundColor=PrimaryTint();line.translatesAutoresizingMaskIntoConstraints=NO;[tab addSubview:line];[NSLayoutConstraint activateConstraints:@[[line.leadingAnchor constraintEqualToAnchor:tab.leadingAnchor constant:8],[line.trailingAnchor constraintEqualToAnchor:tab.trailingAnchor constant:-8],[line.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor],[line.heightAnchor constraintEqualToConstant:2]]];}[self.tabRow addArrangedSubview:tab];
 }
 [self.view layoutIfNeeded];[self.tabRow layoutIfNeeded];[self.tabScroll layoutIfNeeded];
 if(selected){CGFloat viewport=self.tabScroll.bounds.size.width;CGFloat desired=CGRectGetMidX(selected.frame)-viewport/2;CGFloat maximum=MAX(0,self.tabScroll.contentSize.width-viewport);[self.tabScroll setContentOffset:CGPointMake(MAX(0,MIN(desired,maximum)),0) animated:NO];}
}
- (void)home{if(![self save])return;[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(save) object:nil];if(self.busy){Message(self,@"البناء الجاري",@"يرجى الانتظار إلى رجوع في نهاية البناء الحالي لتجنب وقف سجل المنتج.");return;}[self persistWorkspace];[self.navigationController popToRootViewControllerAnimated:YES];}
- (void)files{[self.proEditor resignEditor];if(![self save])return;StudioFiles *v=[[StudioFiles alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=self.root;v.readOnly=self.busy;__weak typeof(self) w=self;v.selection=^(NSString *p){[w openFile:p];};v.changed=^(NSString *old,NSString *replacement){
 StudioEditor *editor=w;if(!editor)return;NSUInteger index=[editor.opened indexOfObject:old];if(index!=NSNotFound){if(replacement)editor.opened[index]=replacement;else[editor.opened removeObjectAtIndex:index];}
 if([editor.filename isEqual:old]){if(replacement){editor.dirty=NO;editor.filename=nil;[editor removeProEditor];[editor openFile:replacement];}else{editor.dirty=NO;[editor showEmptyEditor];NSString *next=editor.opened.firstObject;if(!next&&[NSFileManager.defaultManager fileExistsAtPath:Child(editor.root,@"control")])next=@"control";if(next)[editor openFile:next];}}
 [editor updateTabs];[editor persistWorkspace];editor.title=ProjectName(editor.root);
 };[self.navigationController pushViewController:v animated:YES];}
- (void)sourceControl{if(self.busy){Message(self,@"البناء الجاري",@"يرجى الانتظار حتى الانتهاء من البناء قبل تنفيذ عمليات غيت.");return;}[self.proEditor resignEditor];if(![self save])return;__weak typeof(self) weak=self;UIViewController *v=TMCGitController(self.root,^{StudioEditor *editor=weak;if(!editor)return;editor.diagnosticsStamp=nil;editor.cachedDiagnostics=nil;if(editor.editorVisible){if(editor.filename&&![NSFileManager.defaultManager fileExistsAtPath:Child(editor.root,editor.filename)])[editor showEmptyEditor];else[editor recheckDisk];editor.title=ProjectName(editor.root);}});[self.navigationController pushViewController:v animated:YES];}
- (UIBarButtonItem *)makeTerminalButton{UIBarButtonItem *button=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"terminal"] style:UIBarButtonItemStylePlain target:self action:@selector(openLinuxTerminal)];button.accessibilityLabel=@"محطة طرفية من طراز Linux";button.accessibilityIdentifier=@"project-linux-terminal";return button;}
- (void)openLinuxTerminal {[self endEditing];if(![self save])return;OpenLinuxProjectTerminal(self,self.root);}
- (void)menu{[self endEditing];UIAlertController *a=[UIAlertController alertControllerWithTitle:@"عمليات المشروع" message:self.filename preferredStyle:UIAlertControllerStyleActionSheet];NSArray *titles=@[@"ملف جديد",@"إعادة تسمية الملف الحالي",@"إعدادات المشروع",@"تشخيص البناء",@"بحث واستبدال",@"مشاركة الملف الحالي",@"نتائج البناء",@"Git"];for(NSUInteger n=0;n<titles.count;n++)[a addAction:[UIAlertAction actionWithTitle:titles[n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){if(n<2)[self fileDialog:n==1];if(n==2)[self projectSettings];if(n==3)[self diagnostics];if(n==4)[self search];if(n==5)[self shareSource];if(n==6)[self shareBuild];if(n==7)[self sourceControl];}]];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.lastObject;[self presentViewController:a animated:YES completion:nil];}
- (void)projectSettings{if(![self save])return;StudioProjectSettings *v=[[StudioProjectSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];v.root=self.root;__weak typeof(self) weakSelf=self;v.completion=^{StudioEditor *editor=weakSelf;if(editor)editor.title=ProjectName(editor.root);};[self.navigationController pushViewController:v animated:YES];}
- (void)search{[self.proEditor showSearch];}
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
- (void)clearDiagnosticFlash{self.diagnosticHint.hidden=YES;}
- (void)jumpToDiagnostic:(NSDictionary *)diagnostic{
 NSString *file=diagnostic[@"file"];
 if(!file.length){Message(self,@"التشخيص في الملف المولّد أو SDK",diagnostic[@"message"]?:@"تحقق من السجل الكامل.");return;}
 [self.proEditor resignEditor];[self clearDiagnosticFlash];
 self.pendingDiagnostic=diagnostic;
 [self openFile:file];
 if(![self.filename isEqual:file])self.pendingDiagnostic=nil;
}
- (void)revealDiagnostic:(NSDictionary *)diagnostic{
 NSUInteger line=[diagnostic[@"line"] unsignedIntegerValue];
 [self.proEditor goToLine:MAX(1,line)];
 self.diagnosticHint.text=[@"  " stringByAppendingString:diagnostic[@"message"]?:@""];
 self.diagnosticHint.hidden=NO;
 NSUInteger flash=++self.jumpRevision;
 [self persistWorkspace];
 UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,diagnostic[@"message"]);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.jumpRevision==flash)[self clearDiagnosticFlash];});
}
- (void)diagnostics {
 if(self.busy){Message(self,@"البناء الجاري",@"يرجى مشاهدة التشخيص وإصلاحه بعد البناء..");return;}if(![self save])return;StudioDiagnostics *v=[[StudioDiagnostics alloc] initWithStyle:UITableViewStylePlain];v.root=self.root;__weak typeof(self) repairEditor=self;v.repairCompletion=^{StudioEditor *editor=repairEditor;if(!editor)return;editor.diagnosticsStamp=nil;editor.cachedDiagnostics=nil;NSString *file=editor.filename;editor.dirty=NO;editor.filename=nil;[editor removeProEditor];if(file)[editor openFile:file];};v.items=[self diagnosticItems];v.logText=[NSString stringWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"] encoding:NSUTF8StringEncoding error:nil];__weak typeof(self) w=self;v.selection=^(NSDictionary *d){[w jumpToDiagnostic:d];};[self.navigationController pushViewController:v animated:YES];
}

- (void)fileDialog:(BOOL)rename{if(self.busy){Message(self,@"البناء الجاري",@"يرجى تغيير هيكل الملفات بعد الانتهاء من البناء.");return;}UIAlertController *a=[UIAlertController alertControllerWithTitle:rename?@"إعادة تسمية الملف":@"ملف جديد" message:@"سيُضاف ملف المصدر الجديد إلى قائمة البناء، وسيتزامن تغيير الاسم مع الإعدادات." preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=rename?self.filename.lastPathComponent:@"Helper.m";f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;}];[a addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"يرجى تعديل الوثيقة في وقت لاحق..");return;}NSString *n=a.textFields.firstObject.text;if(!NameOK(n)){Message(self,@"اسم خاطئ",@"استخدام اسم ملف واحد لتجنب الاصطدام والطرق الخاصة.");return;}NSString *relative=rename?[self.filename.stringByDeletingLastPathComponent stringByAppendingPathComponent:n]:n;NSString *dest=Child(self.root,relative);if(!dest||[NSFileManager.defaultManager fileExistsAtPath:dest]){Message(self,@"الوثيقة موجود بالفعل",@"يرجى الاختيار أسماء أخرى.");return;}if(rename && [@[@"MobileCompiler.json",@"control"] containsObject:self.filename]){Message(self,@"اسم الاتحاد الثابت",@"المجمّع يعتمد على هذا الاسمِ الملفِ، يُوفّرُ الاسمَ ويُحرّرُ المضمونَ.");return;}NSError *e=nil;NSMutableDictionary *c=[Config(self.root) mutableCopy];NSMutableArray *sources=[c[@"sources"] isKindOfClass:NSArray.class]?[c[@"sources"] mutableCopy]:[NSMutableArray new];if(!c[@"sources"])for(NSString *existing in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root error:nil])if([@[@"x",@"m",@"mm",@"xm",@"c",@"cpp"] containsObject:existing.pathExtension])[sources addObject:existing];BOOL ok=rename?ChangeProjectFile(self.root,self.filename,relative,&e):[@"" writeToFile:dest atomically:YES encoding:NSUTF8StringEncoding error:&e];if(!ok){Message(self,@"الوثيقة فشلت العملية",e.localizedDescription);return;}if(!rename&&[@[@"x",@"m",@"mm",@"xm",@"c",@"cpp"] containsObject:n.pathExtension]){NSMutableDictionary *c=[Config(self.root) mutableCopy];NSMutableArray *sources=[c[@"sources"] mutableCopy]?:[NSMutableArray new];[sources addObject:relative];c[@"sources"]=sources;if(!JSONWrite(c,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&e)){[NSFileManager.defaultManager removeItemAtPath:dest error:nil];Message(self,@"حجب الثقة",e.localizedDescription);return;}}MarkSaved(self.root);if(rename)[self.opened removeObject:self.filename];[self openFile:relative];}]];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];}
- (void)shareSource{if(![self save])return;NSString *p=Child(self.root,self.filename);if(!p)return;[self shareURLs:@[[NSURL fileURLWithPath:p]] from:self.navigationItem.rightBarButtonItems.lastObject];}
- (void)shareURLs:(NSArray *)urls from:(UIBarButtonItem *)bar{if(!urls.count){Message(self,@"ليس بعد",@"من فضلك أكمل البناء أولاً.");return;}UIActivityViewController *v=[[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];v.popoverPresentationController.barButtonItem=bar;if(!bar){v.popoverPresentationController.sourceView=self.view;v.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height-80,1,1);}[self presentViewController:v animated:YES completion:nil];}
- (void)shareBuild{if(!self.engine.lastBuild){Message(self,@"ليس بعد",@"من فضلك أكمل البناء أولاً.");return;}NSMutableArray *urls=[NSMutableArray new];NSData *rd=[NSData dataWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"]];NSDictionary *report=rd?[NSJSONSerialization JSONObjectWithData:rd options:0 error:nil]:nil;NSMutableArray *names=[@[@"report.json",@"build.log",@"symbols.json",@"provenance.json",@"filter.plist",@"control"] mutableCopy];NSArray *named=report[@"namedArtifacts"];if([named isKindOfClass:NSArray.class]&&named.count)[names addObjectsFromArray:named];else[names addObjectsFromArray:@[@"Smoke.dylib",@"MobileTweak.deb"]];for(NSString *f in names){NSString *p=[self.engine.lastBuild stringByAppendingPathComponent:f];if(p&&[NSFileManager.defaultManager fileExistsAtPath:p])[urls addObject:[NSURL fileURLWithPath:p]];}[self shareURLs:urls from:self.navigationItem.rightBarButtonItems.lastObject];}
- (UIBarButtonItem *)makeBuildButton{
 __weak typeof(self) w=self;
 UIAction *build=[UIAction actionWithTitle:@"بناء" image:[UIImage systemImageNamed:@"play.fill"] identifier:nil handler:^(UIAction *a){[w build];}];
 UIAction *preview=[UIAction actionWithTitle:@"معاينة" image:[UIImage systemImageNamed:@"eye"] identifier:nil handler:^(UIAction *a){[w previewDylib];}];
 UIAction *clean=[UIAction actionWithTitle:@"بناء نظيف" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a){[w cleanBuildCache];}];
 UIAction *rebuild=[UIAction actionWithTitle:@"إعادة البناء بعد التنظيف" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a){if([w cleanBuildCache])[w build];}];
 UIAction *view=[UIAction actionWithTitle:@"View Build Results" image:[UIImage systemImageNamed:@"shippingbox"] identifier:nil handler:^(UIAction *a){[w viewBuildResults];}];
 UIAction *results=[UIAction actionWithTitle:@"نتائج بناء الحصة" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a){[w shareBuild];}];
 UIBarButtonItem *button=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"] style:UIBarButtonItemStylePlain target:nil action:nil];button.accessibilityLabel=@"عمليات البناء";button.menu=[UIMenu menuWithTitle:@"عمليات البناء" children:@[build,preview,[UIAction actionWithTitle:@"بناء الاستعداد" image:[UIImage systemImageNamed:@"stop.circle"] identifier:nil handler:^(UIAction *a){[w cancelPreparingBuild];}],clean,rebuild,view,results]];return button;
}
- (void)viewBuildResults{StudioBuildResults *v=[[StudioBuildResults alloc] initWithStyle:UITableViewStyleInsetGrouped];v.directory=self.engine.lastBuild;v.projectName=ProjectName(self.root);[self.navigationController pushViewController:v animated:YES];}
- (void)updateLogVisibility{BOOL shown=self.logVisible&&!self.keyboardVisible;self.consolePanel.hidden=!shown;[self.logToggleItem setImage:[UIImage systemImageNamed:shown?@"chevron.down.square.fill":@"terminal"]?:[UIImage systemImageNamed:shown?@"terminal.fill":@"terminal"] forState:UIControlStateNormal];self.logToggleItem.tintColor=shown?PrimaryTint():UIColor.secondaryLabelColor;self.logToggleItem.accessibilityLabel=shown?@"مخبأ":@"طراز Build Log";self.logToggleItem.accessibilityValue=shown?@"مخزي":@"Hidden";}
- (void)toggleLog{
 self.logVisible=self.consolePanel.hidden;
 if(self.logVisible)[self endEditing];
 [UIView performWithoutAnimation:^{[self updateLogVisibility];[self.view layoutIfNeeded];}];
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
 self.snapshot=nil;self.engine.lastBuild=nil;self.engine.lastPackage=nil;self.engine.importedProject=self.root;self.jumpRevision++;self.diagnosticHint.hidden=YES;self.logTitle.text=@"سجل البناء";self.logDetail.text=@"مجمّعة من المشروع";self.logTitle.textColor=UIColor.labelColor;self.logDetail.textColor=UIColor.secondaryLabelColor;self.logIcon.tintColor=PrimaryTint();self.saved.text=@"تم تنظيف ذاكرة البناء";self.logVisible=NO;[self updateLogVisibility];return YES;
}

- (void)previewDylib{
 if(self.busy){Message(self,@"البناء الجاري",@"انتظر حتى ينتهي البناء الحالي.");return;}
 if(!ZSCertificateStore.sharedStore.hasCertificate){Message(self,@"المعاينة",@"لا توجد شهادة مستوردة. أضف الشهادة من الإعدادات أولاً: ملف .p12 وملف .mobileprovision وكلمة مرور اختيارية.");return;}
 if(ZSCertificateStore.sharedStore.isExpired){Message(self,@"المعاينة",@"الشهادة المستوردة منتهية. استبدلها من الإعدادات.");return;}
 // Build first, then sign a copy of the built dylib and preview it.
 self.previewAfterBuild=YES;
 [self build];
 if(!self.busy)self.previewAfterBuild=NO;
}
- (void)launchDylibPreview{
 NSString *dir=self.engine.lastBuild;
 if(!dir){Message(self,@"المعاينة",@"لم يُعثر على نتيجة بناء للمعاينة.");return;}
 NSData *rd=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"report.json"]];
 NSDictionary *report=rd?[NSJSONSerialization JSONObjectWithData:rd options:0 error:nil]:nil;
 NSMutableArray *names=[NSMutableArray new];
 id named=report[@"namedArtifacts"];
 if([named isKindOfClass:NSArray.class])[names addObjectsFromArray:named];
 for(NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]?:@[])
  if([f.pathExtension.lowercaseString isEqual:@"dylib"]&&![names containsObject:f])[names addObject:f];
 NSString *built=nil;
 for(NSString *f in names)if([f.pathExtension.lowercaseString isEqual:@"dylib"]){
  NSString *candidate=[dir stringByAppendingPathComponent:f];
  if([NSFileManager.defaultManager fileExistsAtPath:candidate]){built=candidate;break;}
 }
 if(!built){Message(self,@"المعاينة",@"لم يُنتج البناء ملف dylib للمعاينة. راجع سجل البناء.");return;}
 // Sign a copy so the build artifact itself is never modified. A unique
 // name per preview avoids dyld returning the previously loaded image.
 NSString *previewDir=[NSTemporaryDirectory() stringByAppendingPathComponent:@"ZenithPreview"];
 [NSFileManager.defaultManager createDirectoryAtPath:previewDir withIntermediateDirectories:YES attributes:nil error:nil];
 NSString *copy=[previewDir stringByAppendingPathComponent:
  [NSString stringWithFormat:@"Preview-%@.dylib",NSUUID.UUID.UUIDString]];
 NSError *error=nil;
 if(![NSFileManager.defaultManager copyItemAtPath:built toPath:copy error:&error]){
  Message(self,@"المعاينة",error.localizedDescription?:@"تعذر نسخ ملف المعاينة.");return;}
 if(![ZSSigner signMachOAtPath:copy ident:built.lastPathComponent entitlements:nil infoPlistData:nil error:&error]){
  Message(self,@"المعاينة",error.localizedDescription?:@"تعذر توقيع ملف المعاينة بالشهادة المستوردة.");return;}
 if(![ZSPreview presentDylibPreviewAtPath:copy from:self error:&error])
  Message(self,@"المعاينة",error.localizedDescription?:@"تعذر فتح المعاينة.");
}

- (void)build{[self performQueuedBuild];}
- (void)performQueuedBuild{
 if(self.busy||![self save])return;
 self.engine.cancelRequested=NO;
 TMCGitLease *lease __attribute__((objc_precise_lifetime))=[TMCGitLease tryWrite];if(!lease){Message(self,@"(جيت) يجهز",@"من فضلك ابدأ بالمبنى.");return;}
 if([self.root hasPrefix:[Projects() stringByAppendingString:@"/"]]&&!Config(self.root)[@"productName"]){NSMutableDictionary *c=[Config(self.root) mutableCopy];c[@"productName"]=@"MobileTweak";NSError *migration=nil;if(!JSONWrite(c,[self.root stringByAppendingPathComponent:@"MobileCompiler.json"],&migration)){Message(self,@"حجب الثقة",migration.localizedDescription);return;}}
 NSString *invalid=ValidateProject(self.root);if(invalid){Message(self,@"خطأ في تشكيلة المشاريع",invalid);return;}
 [self.proEditor resignEditor];self.keyboardVisible=NO;[[TMCGitAutomation shared] buildStarted:self.root];self.busy=YES;self.logVisible=YES;[self.buildProgress startWithTitle:@"بناء dylib" stage:@"نسخ المشروع"];self.buildBackgroundTask=ZSBuildBackgroundBegin();self.logTitle.text=@"الاستعداد للبناء";self.logDetail.text=@"إنشاء مشروع سنابشوت";self.logIcon.image=[UIImage systemImageNamed:@"gearshape.2"];self.logIcon.tintColor=PrimaryTint();self.logTitle.textColor=UIColor.labelColor;self.logDetail.textColor=UIColor.secondaryLabelColor;[self updateLogVisibility];[self.view layoutIfNeeded];
 self.snapshotProgress=[NSProgress progressWithTotalUnitCount:1];self.logDetail.text=@"مسح مدخلات بناء...";
 [self.proEditor setEditable:NO];
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  TMCGitLease *copyLease __attribute__((objc_precise_lifetime))=[TMCGitLease acquire];
  NSError *error=nil;NSString *snap=[Docs() stringByAppendingPathComponent:[@"Snapshot-" stringByAppendingString:NSUUID.UUID.UUIDString]];
  NSString *caches=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;BOOL cleaned=YES;
  NSProgress *progress=self.snapshotProgress;
  __block NSTimeInterval last=0;
  BOOL copied=cleaned&&!progress.cancelled&&TMCCopyProject(self.root,snap,NO,progress,^(NSProgress *p){NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;if(now-last<.15&&p.fractionCompleted<1)return;last=now;double fraction=p.fractionCompleted;dispatch_async(dispatch_get_main_queue(),^{self.logDetail.text=[NSString stringWithFormat:@"استعدوا لبناء %.0f %%. بلايمنو لإلغاء",fraction*100];[self.buildProgress updateFraction:0.08*fraction stage:@"نسخ المشروع"];});},&error);
  if(!copied)[NSFileManager.defaultManager removeItemAtPath:snap error:nil];
  dispatch_async(dispatch_get_main_queue(),^{
   [self.proEditor setEditable:YES];self.snapshotProgress=nil;
   if(!copied||progress.cancelled||self.engine.cancelRequested){if(copied)[NSFileManager.defaultManager removeItemAtPath:snap error:nil];self.busy=NO;[self.proEditor setEditable:YES];[self.buildProgress finishWithSuccess:NO];ZSBuildBackgroundEnd(self.buildBackgroundTask);self.buildBackgroundTask=UIBackgroundTaskInvalid;[[TMCGitAutomation shared] buildFinished:self.root success:NO];self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;self.logTitle.text=progress.cancelled?@"ملف متزامن":@"فشل في خلق لقطة بناء";self.logDetail.text=error.localizedDescription;self.logIcon.image=[UIImage systemImageNamed:@"xmark.circle.fill"];self.logIcon.tintColor=progress.cancelled?UIColor.secondaryLabelColor:UIColor.systemRedColor;self.logTitle.textColor=progress.cancelled?UIColor.labelColor:UIColor.systemRedColor;self.logDetail.textColor=progress.cancelled?UIColor.secondaryLabelColor:UIColor.systemRedColor;return;}
   TMCDocumentHide(snap);self.snapshot=snap;self.engine.importedProject=snap;__weak typeof(self) weakSelf=self;self.engine.buildCompletion=^(BOOL success){StudioEditor *v=weakSelf;if(!v)return;JSONWrite(@{@"project":v.root,@"projectKey":[v cacheOwner],@"snapshot":snap},[v.engine.lastBuild stringByAppendingPathComponent:@".studio-cache-owner.json"],nil);NSString *exportBuild=v.engine.lastBuild;dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{TMCDocumentPublishBuild(Docs(),exportBuild,nil);});[v refreshBuild];NSString *keep=v.engine.lastBuild,*root=v.root;dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{TMCPruneBuildCaches(Docs(),root,keep);});};__weak typeof(self) progressSelf=self;self.engine.buildProgress=^(NSString *stage,double fraction){[progressSelf.buildProgress updateFraction:0.10+0.88*MIN(1,MAX(0,fraction)) stage:stage];};[self.engine runProof];JSONWrite(@{@"project":self.root,@"projectKey":[self cacheOwner],@"snapshot":snap},[self.engine.lastBuild stringByAppendingPathComponent:@".studio-cache-owner.json"],nil);[self rememberBuildCache];if(self.busy)self.timer=[NSTimer scheduledTimerWithTimeInterval:.35 repeats:YES block:^(NSTimer *timer){[weakSelf refreshBuild];}];
  });
 });
}
- (void)cancelPreparingBuild{[self.snapshotProgress cancel];self.engine.cancelRequested=YES;}

- (void)refreshBuild{if(self.busy&&!self.engine.hasBuilt&&self.engine.lastBuild&&![NSFileManager.defaultManager fileExistsAtPath:[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"]]){self.busy=NO;[self.buildProgress finishWithSuccess:NO];ZSBuildBackgroundEnd(self.buildBackgroundTask);self.buildBackgroundTask=UIBackgroundTaskInvalid;[[TMCGitAutomation shared] buildFinished:self.root success:NO];[self.timer invalidate];self.timer=nil;self.logTitle.text=@"لم يكتمل البناء";self.logDetail.text=self.engine.console.text?:@"لم يتم حفظ تقرير البناء، تحقق من العدد المتبقي من مساحة التخزين";self.logIcon.image=[UIImage systemImageNamed:@"xmark.circle.fill"];self.logIcon.tintColor=UIColor.systemRedColor;self.logTitle.textColor=UIColor.systemRedColor;self.logDetail.textColor=UIColor.systemRedColor;self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;return;}NSString *report=[self.engine.lastBuild stringByAppendingPathComponent:@"report.json"];BOOL done=!self.engine.hasBuilt&&report&&[NSFileManager.defaultManager fileExistsAtPath:report];NSString *status=self.engine.console.text?:@"البناء الجاري";if(done){NSDictionary *r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:report] options:0 error:nil];BOOL success=[r[@"success"] boolValue];if(self.busy){[self.buildProgress finishWithSuccess:success];ZSBuildBackgroundEnd(self.buildBackgroundTask);self.buildBackgroundTask=UIBackgroundTaskInvalid;}BOOL finishedBuild=self.busy;if(finishedBuild)[[TMCGitAutomation shared] buildFinished:self.root success:success];self.logTitle.text=success?@"نجح البناء":@"فشل البناء";
  if(finishedBuild&&self.previewAfterBuild){self.previewAfterBuild=NO;if(success)dispatch_async(dispatch_get_main_queue(),^{[self launchDylibPreview];});}self.logIcon.image=[UIImage systemImageNamed:success?@"checkmark.circle.fill":@"xmark.circle.fill"];self.logIcon.tintColor=success?UIColor.systemGrayColor:UIColor.systemRedColor;self.busy=NO;[self.proEditor setEditable:YES];self.logVisible=YES;self.logTitle.textColor=success?UIColor.systemGrayColor:UIColor.systemRedColor;[self updateLogVisibility];[self.timer invalidate];self.timer=nil;self.navigationItem.rightBarButtonItems.firstObject.enabled=YES;[NSUserDefaults.standardUserDefaults setObject:self.engine.lastBuild.lastPathComponent forKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];NSArray *diagnostics=[self diagnosticItems];TMCRecordRebuildDiagnostics(self.root,self.engine.lastBuild,diagnostics);NSDictionary *first=nil;for(NSDictionary *d in diagnostics)if([d[@"severity"] containsString:@"error"]){first=d;break;}self.logDetail.textColor=success?UIColor.secondaryLabelColor:UIColor.systemRedColor;self.logDetail.text=success?[NSString stringWithFormat:@"%@الفردالشفرة المصدرية · %lu- العملية التي سيتم التحقق منها",r[@"sourceCount"]?:@"—",(unsigned long)diagnostics.count]:first[@"message"]?:@"فشل البناء، نقر لمعرفة لماذا";}else{self.logTitle.text=@"مجمعة على الإنترنت";self.logIcon.image=[UIImage systemImageNamed:@"gearshape.2"];self.logIcon.tintColor=PrimaryTint();NSArray *lines=[status componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];NSString *last=@"إعداد سلاسل الأدوات...";for(NSString *line in lines)if(line.length)last=line;self.logDetail.text=last;}if(self.logView){NSString *p=[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"];[self.logController updateLog:[NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil]?:status];}}
- (void)logDiagnostics{[self dismissViewControllerAnimated:YES completion:^{[self diagnostics];}];}
- (void)logResults{self.logView=nil;[self dismissViewControllerAnimated:YES completion:^{[self viewBuildResults];}];}
- (void)logShare{NSString *path=[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"];NSData *data=path?[NSData dataWithContentsOfFile:path]:nil;if(!data.length){Message(self.presentedViewController?:self,@"لا سجل",@"الرجاء تشغيل البناء أولا.");return;}NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];NSString *copy=[dir stringByAppendingPathComponent:@"ZenithStudio-BuildLog.txt"];NSError *error=nil;if(![data writeToFile:copy options:NSDataWritingAtomic error:&error]){Message(self.presentedViewController?:self,@"قطاع التصدير",error.localizedDescription);return;}UIViewController *presenter=self.presentedViewController?:self;UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:copy]] applicationActivities:nil];share.popoverPresentationController.sourceView=presenter.view;share.popoverPresentationController.sourceRect=CGRectMake(presenter.view.bounds.size.width/2,40,1,1);[presenter presentViewController:share animated:YES completion:nil];}
- (void)buildFeedback{[self logs];}
- (void)copyBuildError:(UILongPressGestureRecognizer *)gesture{if(gesture.state!=UIGestureRecognizerStateBegan)return;NSString *path=[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"];NSString *log=path?[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]:nil;NSString *text=log.length?log:self.logDetail.text;if(!text.length)return;UIPasteboard.generalPasteboard.string=text;UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,@"تم نسخ سجل البناء");}
- (void)logs{[self endEditing];StudioText *v=[StudioText new];v.logMode=YES;v.title=self.busy?@"بناء لوغ في الوقت الحقيقي":@"سجل البناء";NSString *saved=[NSUserDefaults.standardUserDefaults stringForKey:[@"StudioBuild-" stringByAppendingString:self.root.lastPathComponent]];if(!self.engine.lastBuild&&saved)self.engine.lastBuild=[Docs() stringByAppendingPathComponent:saved];v.content=(self.engine.lastBuild?[NSString stringWithContentsOfFile:[self.engine.lastBuild stringByAppendingPathComponent:@"build.log"] encoding:NSUTF8StringEncoding error:nil]:nil)?:@"جاهز. بناء لمشاهدة وتبادل السجلات هنا. ينبغي تصدير المنتج من نتائج بناء فيو.";v.navigationItem.leftBarButtonItems=@[[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"exclamationmark.bubble"] style:UIBarButtonItemStylePlain target:self action:@selector(logDiagnostics)],[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"] style:UIBarButtonItemStylePlain target:self action:@selector(logShare)]];v.navigationItem.leftBarButtonItems[1].accessibilityLabel=@"تصدير السجل";UINavigationController *nav=[[TMCNavigationController alloc] initWithRootViewController:v];self.logTransition=[TMCLogTransition new];nav.modalPresentationStyle=UIModalPresentationCustom;nav.transitioningDelegate=self.logTransition;[self presentViewController:nav animated:YES completion:^{self.logView=v.text;self.logController=v;UIBarButtonItem *results=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"shippingbox"] style:UIBarButtonItemStylePlain target:self action:@selector(logResults)];results.accessibilityLabel=@"View Build Results";v.navigationItem.rightBarButtonItems=@[v.navigationItem.rightBarButtonItem,results];v.text.text=@"";[v updateLog:v.content];if(v.text.text.length)[v.text scrollRangeToVisible:NSMakeRange(v.text.text.length-1,1)];}];}
@end

@interface StudioCreate : UITableViewController
@property NSMutableArray<UITextField *> *fields;
@property UISegmentedControl *kind;
@end
@implementation StudioCreate
- (void)viewDidLoad{[super viewDidLoad];ApplyTheme(self);self.title=@"مشروع جديد";self.fields=[NSMutableArray new];NSArray *values=@[@"HelloPocket",@"com.example.hellopocket",@"المطور",@"1.0.0",@"com.example.target"];NSArray *labels=@[@"اسم المشروع",@"معرّف الحزمة",@"المؤلف",@"الإصدار",@"معرّف التطبيق المستهدف"];for(NSUInteger i=0;i<values.count;i++){UITextField *f=[UITextField new];f.text=values[i];f.placeholder=labels[i];f.accessibilityLabel=labels[i];f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.font=[UIFont systemFontOfSize:14];[self.fields addObject:f];}self.kind=[[UISegmentedControl alloc] initWithItems:@[@"Objective-C",@"Logos",@"مكتبة ديناميكية"]];self.kind.selectedSegmentIndex=0;self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"إنشاء" style:UIBarButtonItemStyleDone target:self action:@selector(createProject)];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 2;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{return s==0?1:5;}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{return ZSStudioLocalized(s==0?@"نوع المشروع":@"معلومات المشروع");}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{return nil;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];UIView *v=nil;if(i.section==0)v=self.kind;else{UILabel *caption=Label(@[@"اسم المشروع",@"معرّف الحزمة",@"المؤلف",@"الإصدار",@"معرّف التطبيق المستهدف"][i.row],10,NO);caption.textColor=UIColor.secondaryLabelColor;UIStackView *fieldStack=[[UIStackView alloc] initWithArrangedSubviews:@[caption,self.fields[i.row]]];fieldStack.axis=UILayoutConstraintAxisVertical;fieldStack.spacing=6;v=fieldStack;}v.translatesAutoresizingMaskIntoConstraints=NO;[c.contentView addSubview:v];[NSLayoutConstraint activateConstraints:@[[v.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],[v.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],[v.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:12],[v.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-12],[v.heightAnchor constraintGreaterThanOrEqualToConstant:32]]];return c;}
- (void)createProject{[self.view endEditing:YES];NSString *name=[self.fields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];NSString *package=self.fields[1].text,*author=self.fields[2].text,*version=self.fields[3].text,*target=self.fields[4].text;if(!NameOK(name)){Message(self,@"اسم مشروع غير صالح",@"أدخل اسم المشروع.");return;}NSRegularExpression *idRegex=[NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" options:0 error:nil];if(![idRegex numberOfMatchesInString:package options:0 range:NSMakeRange(0,package.length)]||!author.length||!version.length||[version rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound||[author containsString:@"\n"]||![idRegex numberOfMatchesInString:target options:0 range:NSMakeRange(0,target.length)]){Message(self,@"معلومات المشروع غير صالحة",@"أدخل معرّف حزمة ومعرّف تطبيق مستهدف صالحين، واسم مؤلف وإصداراً.");return;}NSString *root=[Projects() stringByAppendingPathComponent:name];if([NSFileManager.defaultManager fileExistsAtPath:root]){Message(self,@"المشروع موجود بالفعل",@"اختر اسماً آخر.");return;}NSString *temp=[Projects() stringByAppendingPathComponent:[@".creating-" stringByAppendingString:NSUUID.UUID.UUIDString]];NSError *e=nil;BOOL ok=[NSFileManager.defaultManager createDirectoryAtPath:temp withIntermediateDirectories:YES attributes:nil error:&e];BOOL logos=self.kind.selectedSegmentIndex==1,lib=self.kind.selectedSegmentIndex==2;NSString *source=logos?@"Tweak.xm":@"Tweak.m";
 NSString *code=logos?@"#import <UIKit/UIKit.h>\n\n%hook UIViewController\n- (void)viewDidAppear:(BOOL)animated {\n    %orig;\n    NSLog(@\"Built on iPhone\");\n}\n%end\n":@"#import <Foundation/Foundation.h>\n\n@interface PocketGreeting : NSObject\n+ (NSString *)message;\n@end\n\n@implementation PocketGreeting\n+ (NSString *)message {\n    return @\"Hello from iPhone\";\n}\n@end\n";
 if(ok)ok=[code writeToFile:[temp stringByAppendingPathComponent:source] atomically:YES encoding:NSUTF8StringEncoding error:&e];NSString *product=[package componentsSeparatedByString:@"."].lastObject;
 NSMutableDictionary *config=[@{@"name":name,@"productName":product.length>24?[product substringToIndex:24]:product,@"sources":@[source],@"frameworks":logos?@[@"Foundation",@"UIKit",@"CydiaSubstrate"]:@[@"Foundation",@"UIKit"],@"package":@(!lib),@"optimization":GlobalOptimization()} mutableCopy];if(!lib)[config removeObjectForKey:@"package"];if(ok)ok=JSONWrite(config,[temp stringByAppendingPathComponent:@"MobileCompiler.json"],&e);
 if(ok&&!lib){NSDictionary *filter=@{@"Filter":@{@"Bundles":@[target]}};NSData *data=[NSPropertyListSerialization dataWithPropertyList:filter format:NSPropertyListXMLFormat_v1_0 options:0 error:&e];ok=data&&[data writeToFile:[temp stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]] options:NSDataWritingAtomic error:&e];NSString *control=[NSString stringWithFormat:@"Package: %@\nName: %@\nVersion: %@\nArchitecture: iphoneos-arm64\nDescription: Built with Pocket Studio\nMaintainer: %@\nAuthor: %@\nSection: Tweaks\n",package,name,version,author,author];if(ok)ok=[control writeToFile:[temp stringByAppendingPathComponent:@"control"] atomically:YES encoding:NSUTF8StringEncoding error:&e];}if(ok)ok=[NSFileManager.defaultManager moveItemAtPath:temp toPath:root error:&e];if(!ok){Message(self,@"فشل في خلق",e.localizedDescription?:@"يرجى التحقق من مساحة التخزين");return;}MarkSaved(root);StudioEditor *v=[StudioEditor new];v.root=root;NSMutableArray *controllers=[self.navigationController.viewControllers mutableCopy];[controllers removeLastObject];[controllers addObject:v];[self.navigationController setViewControllers:controllers animated:YES];}
@end

@interface StudioDylibAnalysis : UIViewController <UIDocumentPickerDelegate,UISearchBarDelegate,UITableViewDataSource,UITableViewDelegate>
@property NSData *binaryData;
@property NSString *fileName;
@property NSString *output;
@property NSString *action;
@property NSMutableArray<NSMutableDictionary *> *sections;
@property NSArray<NSDictionary *> *visibleSections;
@property UISearchBar *search;
@property UISegmentedControl *filter;
@property UILabel *status;
@property UITableView *table;
@property NSUInteger generation;
@property NSNumber *nextOffset;
@property BOOL loadingMore;
@property BOOL searchFiltered;
@end
@implementation StudioDylibAnalysis
- (void)viewDidLoad {
 [super viewDidLoad];ApplyTheme(self);self.title=@"تحليل dylib";self.view.backgroundColor=UIColor.systemBackgroundColor;
 self.sections=[NSMutableArray new];self.visibleSections=@[];
 self.navigationItem.rightBarButtonItems=@[
  [[UIBarButtonItem alloc]initWithTitle:@"استيراد" style:UIBarButtonItemStylePlain target:self action:@selector(importBinary)],
  [[UIBarButtonItem alloc]initWithTitle:@"تحليل" style:UIBarButtonItemStylePlain target:self action:@selector(chooseAnalysis)]
 ];
 self.navigationItem.leftItemsSupplementBackButton=YES;
 self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"مشاركة" style:UIBarButtonItemStylePlain target:self action:@selector(share)];
 self.search=[UISearchBar new];self.search.delegate=self;self.search.placeholder=@"بحث وتصفية";self.search.searchBarStyle=UISearchBarStyleMinimal;self.search.autocapitalizationType=UITextAutocapitalizationTypeNone;
 self.filter=[[UISegmentedControl alloc]initWithItems:@[@"الكل",@"مهم",@"الرموز",@"السلاسل النصية",@"الدوال"]];
 self.filter.selectedSegmentIndex=0;[self.filter addTarget:self action:@selector(refreshVisible) forControlEvents:UIControlEventValueChanged];
 self.status=Label(@"استورد ملف dylib أو Mach-O للتحليل الساكن.",13,NO);self.status.numberOfLines=0;self.status.textColor=UIColor.secondaryLabelColor;
 self.status.userInteractionEnabled=YES;
 [self.status addGestureRecognizer:[[UILongPressGestureRecognizer alloc]initWithTarget:self action:@selector(copyAllFromGesture:)]];
 self.table=[[UITableView alloc]initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];self.table.dataSource=self;self.table.delegate=self;
 UIStackView *stack=[[UIStackView alloc]initWithArrangedSubviews:@[self.search,self.filter,self.status,self.table]];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=8;stack.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:stack];
 [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12],[stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12],[stack.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],[self.search.heightAnchor constraintEqualToConstant:48],[self.table.heightAnchor constraintGreaterThanOrEqualToConstant:200]]];
 self.navigationItem.leftBarButtonItem.enabled=NO;self.navigationItem.rightBarButtonItems.lastObject.enabled=NO;
}
- (void)importBinary {
 UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeData,UTTypeArchive] asCopy:YES];picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
 NSURL *url=urls.firstObject;if(!url)return;BOOL scoped=[url startAccessingSecurityScopedResource];NSError *error=nil;NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:&error];unsigned long long size=[attributes[NSFileSize] unsignedLongLongValue];
 NSData *data=size<=64ULL*1024*1024?[NSData dataWithContentsOfURL:url options:0 error:&error]:nil;if(scoped)[url stopAccessingSecurityScopedResource];
 if(!data){Message(self,@"تعذر استيراد الملف",size>64ULL*1024*1024?@"الحد الأقصى لحجم الملف 64 MB.":error.localizedDescription?:@"تعذر قراءة الملف.");return;}
 self.binaryData=data;self.fileName=url.lastPathComponent;self.sections=[NSMutableArray new];self.output=nil;self.nextOffset=nil;
 self.status.text=[NSString stringWithFormat:ZSStudioLocalized(@"الملف: %@ · %@ · التحليل ساكن ولا يفك التشفير."),self.fileName,[NSByteCountFormatter stringFromByteCount:(long long)data.length countStyle:NSByteCountFormatterCountStyleFile]];
 self.navigationItem.leftBarButtonItem.enabled=NO;self.navigationItem.rightBarButtonItems.lastObject.enabled=YES;[self refreshVisible];
 [self runAnalysis:@"smart"];
}
- (void)chooseAnalysis {
 if(!self.binaryData)return;
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"نوع التحليل" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
 NSArray *actions=@[@[@"تحليل شامل",@"smart"],@[@"ملخص Mach-O",@"overview"],@[@"الرموز",@"symbols"],@[@"السلاسل النصية",@"strings"],@[@"الدوال",@"functions"],@[@"تفكيك ARM64",@"disassemble"]];
 __weak typeof(self) weakSelf=self;
 for(NSArray *pair in actions)[sheet addAction:[UIAlertAction actionWithTitle:pair[0] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *item){[weakSelf runAnalysis:pair[1]];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"نسخ الكل" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *item){[weakSelf copyAll];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"مشاركة التقرير" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *item){[weakSelf share];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItems.lastObject;[self presentViewController:sheet animated:YES completion:nil];
}
+ (NSMutableDictionary *)sectionWithKey:(NSString *)key title:(NSString *)title rows:(NSArray<NSString *> *)rows {
 return [@{@"key":key,@"title":title,@"rows":[[rows mutableCopy]?:[NSMutableArray new] mutableCopy]} mutableCopy];
}
+ (NSString *)rowForItem:(NSDictionary *)item action:(NSString *)action {
 if([action isEqual:@"symbols"])return [NSString stringWithFormat:@"%@ · %@%@",item[@"name"]?:@"",item[@"address"]?:@"",[item[@"external"] boolValue]?@" · external":@""];
 if([action isEqual:@"strings"])return [NSString stringWithFormat:@"%@ · %@ · %@",item[@"text"]?:@"",item[@"address"]?:@"",item[@"section"]?:@""];
 if([action isEqual:@"functions"])return [NSString stringWithFormat:@"%@ · %@%@",item[@"name"]?:@"",item[@"address"]?:@"",item[@"source"]?[NSString stringWithFormat:@" · %@",item[@"source"]]:@""];
 return [NSString stringWithFormat:@"%@  %@",item[@"address"]?:@"",item[@"instruction"]?:@""];
}
// Pages through one parse action (200 per call) up to cap items.
+ (NSDictionary *)collectAction:(NSString *)action data:(NSData *)data query:(NSString *)query cap:(NSUInteger)cap {
 NSMutableArray<NSString *> *rows=[NSMutableArray new];NSMutableArray<NSString *> *texts=[NSMutableArray new];
 NSUInteger offset=0;BOOL hasMore=NO;NSNumber *total=nil;NSString *failure=nil;
 while(rows.count<cap){
  NSError *error=nil;
  NSDictionary *result=ZSTerminalBinaryParse(data,@{@"action":action,@"limit":@200,@"offset":@(offset),@"query":query?:@""},&error);
  if(!result){failure=error.localizedDescription?:@"صيغة Mach-O غير مدعومة أو الملف تالف.";break;}
  if([result[@"totalEntries"] isKindOfClass:NSNumber.class])total=result[@"totalEntries"];
  NSArray *items=[result[@"items"] isKindOfClass:NSArray.class]?result[@"items"]:@[];
  for(NSDictionary *item in items){if(![item isKindOfClass:NSDictionary.class])continue;
   NSString *row=[self rowForItem:item action:action];if(!row.length)continue;
   [rows addObject:row];
   NSString *text=item[@"name"]?:item[@"text"];if([text isKindOfClass:NSString.class]&&text.length)[texts addObject:text];
   if(rows.count>=cap)break;}
  hasMore=[result[@"hasMore"] boolValue]&&[result[@"next_offset"] isKindOfClass:NSNumber.class];
  if(!hasMore||!items.count)break;
  offset=[result[@"next_offset"] unsignedIntegerValue];
 }
 return @{@"rows":rows,@"texts":texts,@"hasMore":@(hasMore),@"total":total?:NSNull.null,@"failure":failure?:NSNull.null};
}
+ (NSArray<NSString *> *)notableRowsFromTexts:(NSArray<NSString *> *)texts {
 NSArray *categories=@[
  @[@"شبكة",@[@"nsurlsession",@"nsurlconnection",@"cfnetwork",@"getaddrinfo",@"websocket",@"socket",@"http://",@"https://"]],
  @[@"تشفير وأمان",@[@"cccrypt",@"commoncrypto",@"seckey",@"secitem",@"keychain",@"openssl",@"aes",@"sha256",@"md5"]],
  @[@"تحميل ديناميكي",@[@"dlopen",@"dlsym",@"nsclassfromstring",@"method_exchangeimplementations",@"objc_msgsend",@"performselector",@"ptrace",@"task_for_pid",@"mach_vm"]],
  @[@"ملفات ومسارات",@[@"nsfilemanager",@"fopen",@"unlink",@"/var/mobile",@"/private/var",@".plist"]],
 ];
 NSRegularExpression *link=[NSRegularExpression regularExpressionWithPattern:@"(https?://[^\\s\"']+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}|\\b(?:\\d{1,3}\\.){3}\\d{1,3}\\b)" options:0 error:nil];
 NSMutableArray<NSString *> *rows=[NSMutableArray new];NSMutableSet<NSString *> *seen=[NSMutableSet new];
 for(NSString *text in texts){
  if(rows.count>=200)break;
  NSString *lower=text.lowercaseString;
  NSString *shown=text.length>300?[text substringToIndex:300]:text;
  for(NSArray *category in categories){
   for(NSString *keyword in category[1])if([lower containsString:keyword]){
    NSString *row=[NSString stringWithFormat:@"%@: %@",ZSStudioLocalized(category[0]),shown];
    if(![seen containsObject:row]){[seen addObject:row];[rows addObject:row];}
    break;}
  }
  if(link&&[link firstMatchInString:text options:0 range:NSMakeRange(0,text.length)]){
   NSString *row=[NSString stringWithFormat:@"%@: %@",ZSStudioLocalized(@"روابط وعناوين"),shown];
   if(![seen containsObject:row]){[seen addObject:row];[rows addObject:row];}
  }
 }
 return rows;
}
+ (NSString *)fileTypeName:(NSNumber *)type {
 NSDictionary *names=@{@1:@"ملف كائن (Object)",@2:@"ملف تنفيذي",@6:@"مكتبة ديناميكية (dylib)",@7:@"محمّل ديناميكي",@8:@"حزمة (Bundle)",@10:@"رموز تصحيح (dSYM)",@11:@"إضافة نواة (Kext)"};
 NSString *name=names[type];return name?ZSStudioLocalized(name):[NSString stringWithFormat:@"Mach-O (%@)",type?:@0];
}
- (void)runAnalysis:(NSString *)action { [self runAnalysis:action append:NO]; }
- (void)runAnalysis:(NSString *)action append:(BOOL)append {
 if(!self.binaryData||self.loadingMore)return;
 if(!append){self.action=action;self.nextOffset=nil;}
 self.loadingMore=append;self.status.text=@"جارٍ التحليل…";
 NSUInteger generation=++self.generation;NSData *data=self.binaryData;NSString *fileName=self.fileName;
 NSString *query=self.search.text?:@"";NSUInteger offset=append?[self.nextOffset unsignedIntegerValue]:0;
 __weak typeof(self) weakSelf=self;
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  NSMutableArray<NSMutableDictionary *> *sections=[NSMutableArray new];
  NSString *failure=nil;NSNumber *nextOffset=nil;
  if([action isEqual:@"smart"]||[action isEqual:@"overview"]){
   NSError *error=nil;NSDictionary *result=ZSTerminalBinaryParse(data,@{@"action":@"overview"},&error);
   if(!result)failure=error.localizedDescription?:@"صيغة Mach-O غير مدعومة أو الملف تالف.";
   else{
    NSArray *dependencies=[result[@"dependencies"] isKindOfClass:NSArray.class]?result[@"dependencies"]:@[];
    NSArray *rpaths=[result[@"rpaths"] isKindOfClass:NSArray.class]?result[@"rpaths"]:@[];
    NSArray *rawSections=[result[@"sections"] isKindOfClass:NSArray.class]?result[@"sections"]:@[];
    NSMutableArray<NSString *> *summary=[NSMutableArray new];
    [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"الملف: %@"),fileName?:@""]];
    [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"النوع: %@"),[StudioDylibAnalysis fileTypeName:result[@"fileType"]]]];
    [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"المعمارية: %@"),result[@"cpu"]?:ZSStudioLocalized(@"غير معروفة")]];
    [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"الحجم: %@ (%@ بايت)"),[NSByteCountFormatter stringFromByteCount:[result[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile],[result[@"bytes"]?:@0 description]]];
    [summary addObject:[NSString stringWithFormat:@"UUID: %@",[result[@"uuid"] length]?result[@"uuid"]:ZSStudioLocalized(@"غير متاح")]];
    if([result[@"installName"] length])[summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"اسم التثبيت: %@"),result[@"installName"]]];
    BOOL encrypted=[result[@"encrypted"] boolValue];
    [summary addObject:encrypted?[NSString stringWithFormat:ZSStudioLocalized(@"التشفير: موجود (%lu نطاقاً) — لا يمكن استعادة المحتوى المشفّر ساكناً"),(unsigned long)[result[@"encryptionRanges"] count]]:ZSStudioLocalized(@"التشفير: غير موجود")];
    [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"المكتبات المرتبطة: %lu · الأقسام: %lu"),(unsigned long)dependencies.count,(unsigned long)rawSections.count]];
    NSMutableArray<NSString *> *sectionRows=[NSMutableArray new];
    for(NSDictionary *section in rawSections)if([section isKindOfClass:NSDictionary.class])
     [sectionRows addObject:[NSString stringWithFormat:ZSStudioLocalized(@"%@ · %@ · %@ بايت"),section[@"segment"]?:@"",section[@"name"]?:@"",[section[@"size"]?:@0 description]]];
    if([action isEqual:@"smart"]){
     NSDictionary *symbols=[StudioDylibAnalysis collectAction:@"symbols" data:data query:@"" cap:1000];
     NSDictionary *functions=[StudioDylibAnalysis collectAction:@"functions" data:data query:@"" cap:1000];
     NSDictionary *strings=[StudioDylibAnalysis collectAction:@"strings" data:data query:@"" cap:1000];
     NSMutableArray<NSString *> *texts=[NSMutableArray new];
     [texts addObjectsFromArray:symbols[@"texts"]];[texts addObjectsFromArray:strings[@"texts"]];[texts addObjectsFromArray:dependencies];
     NSArray<NSString *> *notable=[StudioDylibAnalysis notableRowsFromTexts:texts];
     [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"الرموز: %lu%@ · الدوال: %lu%@ · السلاسل النصية: %lu%@"),
      (unsigned long)[symbols[@"rows"] count],[symbols[@"hasMore"] boolValue]?ZSStudioLocalized(@" فأكثر"):@"",
      (unsigned long)([functions[@"total"] isKindOfClass:NSNumber.class]?[functions[@"total"] unsignedIntegerValue]:[functions[@"rows"] count]),[functions[@"hasMore"] boolValue]?ZSStudioLocalized(@" فأكثر"):@"",
      (unsigned long)[strings[@"rows"] count],[strings[@"hasMore"] boolValue]?ZSStudioLocalized(@" فأكثر"):@""]];
     [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"عناصر مهمة تستحق المراجعة: %lu"),(unsigned long)notable.count]];
     for(NSDictionary *part in @[symbols,functions,strings])
      if([part[@"failure"] isKindOfClass:NSString.class])
       [summary addObject:[NSString stringWithFormat:ZSStudioLocalized(@"تعذر جزء من التحليل: %@"),part[@"failure"]]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"summary" title:@"الملخص" rows:summary]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"notable" title:@"عناصر مهمة" rows:notable.count?notable:@[ZSStudioLocalized(@"لا عناصر مهمة ضمن النتائج المعروضة.")]]];
     if(dependencies.count)[sections addObject:[StudioDylibAnalysis sectionWithKey:@"dependencies" title:@"المكتبات المرتبطة" rows:dependencies]];
     if(rpaths.count)[sections addObject:[StudioDylibAnalysis sectionWithKey:@"rpaths" title:@"مسارات البحث" rows:rpaths]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"sections" title:@"الأقسام" rows:sectionRows]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"symbols" title:@"الرموز" rows:symbols[@"rows"]]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"functions" title:@"الدوال" rows:functions[@"rows"]]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"strings" title:@"السلاسل النصية" rows:strings[@"rows"]]];
    }else{
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"summary" title:@"الملخص" rows:summary]];
     if(dependencies.count)[sections addObject:[StudioDylibAnalysis sectionWithKey:@"dependencies" title:@"المكتبات المرتبطة" rows:dependencies]];
     if(rpaths.count)[sections addObject:[StudioDylibAnalysis sectionWithKey:@"rpaths" title:@"مسارات البحث" rows:rpaths]];
     [sections addObject:[StudioDylibAnalysis sectionWithKey:@"sections" title:@"الأقسام" rows:sectionRows]];
    }
   }
  }else{
   NSError *error=nil;
   NSDictionary *result=ZSTerminalBinaryParse(data,@{@"action":action,@"limit":@200,@"offset":@(offset),@"query":query},&error);
   if(!result)failure=error.localizedDescription?:@"صيغة Mach-O غير مدعومة أو الملف تالف.";
   else{
    NSMutableArray<NSString *> *rows=[NSMutableArray new];
    for(NSDictionary *item in [result[@"items"] isKindOfClass:NSArray.class]?result[@"items"]:@[])
     if([item isKindOfClass:NSDictionary.class]){NSString *row=[StudioDylibAnalysis rowForItem:item action:action];if(row.length)[rows addObject:row];}
    if([result[@"next_offset"] isKindOfClass:NSNumber.class])nextOffset=result[@"next_offset"];
    NSDictionary *titles=@{@"symbols":@"الرموز",@"strings":@"السلاسل النصية",@"functions":@"الدوال",@"disassemble":@"تفكيك ARM64"};
    [sections addObject:[StudioDylibAnalysis sectionWithKey:action title:titles[action]?:action rows:rows]];
   }
  }
  dispatch_async(dispatch_get_main_queue(),^{
   StudioDylibAnalysis *self=weakSelf;if(!self||generation!=self.generation)return;
   self.loadingMore=NO;
   if(failure){Message(self,@"تعذر تحليل الملف",failure);[self updateStatus];return;}
   if(append&&self.sections.count&&sections.count)[self.sections[0][@"rows"] addObjectsFromArray:sections[0][@"rows"]];
   else self.sections=sections;
   self.nextOffset=nextOffset;
   [self rebuildOutput];[self refreshVisible];[self updateStatus];
   self.navigationItem.leftBarButtonItem.enabled=self.output.length>0;
  });
 });
}
- (void)rebuildOutput {
 NSMutableArray<NSString *> *parts=[NSMutableArray new];
 for(NSDictionary *section in self.sections){
  [parts addObject:[NSString stringWithFormat:@"== %@ (%lu) ==",ZSStudioLocalized(section[@"title"]),(unsigned long)[section[@"rows"] count]]];
  [parts addObjectsFromArray:section[@"rows"]];
 }
 self.output=[parts componentsJoinedByString:@"\n"];
}
- (void)updateStatus {
 NSUInteger rows=0;for(NSDictionary *section in self.sections)rows+=[section[@"rows"] count];
 if(!rows&&!self.sections.count){self.status.text=@"استورد ملف dylib أو Mach-O للتحليل الساكن.";return;}
 self.status.text=[NSString stringWithFormat:ZSStudioLocalized(@"%@ · %lu قسماً · %lu سطراً · النقر أو الضغط المطوّل على أي سطر للنسخ"),self.fileName?:@"",(unsigned long)self.sections.count,(unsigned long)rows];
}
- (void)refreshVisible {
 NSArray *keys=@[@"",@"notable",@"symbols",@"strings",@"functions"];
 NSString *key=self.filter.selectedSegmentIndex<keys.count?keys[self.filter.selectedSegmentIndex]:@"";
 NSString *query=[self.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]?:@"";
 NSMutableArray<NSDictionary *> *visible=[NSMutableArray new];
 for(NSDictionary *section in self.sections){
  if(key.length&&![section[@"key"] isEqual:key])continue;
  NSArray<NSString *> *rows=section[@"rows"];
  if(query.length){
   NSMutableArray<NSString *> *matched=[NSMutableArray new];
   for(NSString *row in rows)if([row rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound)[matched addObject:row];
   if(!matched.count)continue;
   rows=matched;
  }
  [visible addObject:@{@"key":section[@"key"],@"title":section[@"title"],@"rows":rows}];
 }
 self.visibleSections=visible;[self.table reloadData];
}
- (BOOL)showsLoadMoreInSection:(NSInteger)section {
 return self.nextOffset&&section==(NSInteger)self.visibleSections.count-1&&self.visibleSections.count==1;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.visibleSections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
 return [self.visibleSections[section][@"rows"] count]+([self showsLoadMoreInSection:section]?1:0);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
 NSDictionary *item=self.visibleSections[section];
 return [NSString stringWithFormat:@"%@ (%lu)",ZSStudioLocalized(item[@"title"]),(unsigned long)[item[@"rows"] count]];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
 UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"analysis"]?:[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"analysis"];
 NSArray<NSString *> *rows=self.visibleSections[indexPath.section][@"rows"];
 BOOL loadMore=indexPath.row>=(NSInteger)rows.count;
 // Attributed text keeps binary strings/symbols exact (no fragment
 // localization); summary rows were localized when built.
 NSString *text=loadMore?ZSStudioLocalized(@"تحميل المزيد"):rows[indexPath.row];
 cell.textLabel.attributedText=[[NSAttributedString alloc]initWithString:text attributes:@{
  NSFontAttributeName:[UIFont monospacedSystemFontOfSize:12 weight:loadMore?UIFontWeightSemibold:UIFontWeightRegular],
  NSForegroundColorAttributeName:loadMore?UIColor.labelColor:UIColor.secondaryLabelColor}];
 cell.textLabel.numberOfLines=0;cell.selectionStyle=UITableViewCellSelectionStyleDefault;
 return cell;
}
- (void)copyText:(NSString *)text {
 if(!text.length)return;
 UIPasteboard.generalPasteboard.string=text;
 NSString *previous=self.status.text;self.status.text=@"نُسخ إلى الحافظة.";
 __weak typeof(self) weakSelf=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  StudioDylibAnalysis *self=weakSelf;if(self&&[self.status.text isEqual:ZSStudioLocalized(@"نُسخ إلى الحافظة.")])self.status.text=previous;});
}
- (void)copyAll { [self copyText:self.output]; }
- (void)copyAllFromGesture:(UILongPressGestureRecognizer *)gesture {
 if(gesture.state==UIGestureRecognizerStateBegan)[self copyAll];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
 [tableView deselectRowAtIndexPath:indexPath animated:YES];
 NSArray<NSString *> *rows=self.visibleSections[indexPath.section][@"rows"];
 if(indexPath.row>=(NSInteger)rows.count){[self runAnalysis:self.action append:YES];return;}
 [self copyText:rows[indexPath.row]];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point {
 NSDictionary *section=self.visibleSections[indexPath.section];
 NSArray<NSString *> *rows=section[@"rows"];
 if(indexPath.row>=(NSInteger)rows.count)return nil;
 NSString *row=rows[indexPath.row];
 NSString *sectionText=[NSString stringWithFormat:@"%@ (%lu)\n%@",ZSStudioLocalized(section[@"title"]),(unsigned long)rows.count,[rows componentsJoinedByString:@"\n"]];
 __weak typeof(self) weakSelf=self;
 return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested){
  return [UIMenu menuWithTitle:@"" children:@[
   [UIAction actionWithTitle:@"نسخ" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__unused UIAction *action){[weakSelf copyText:row];}],
   [UIAction actionWithTitle:@"نسخ القسم" image:[UIImage systemImageNamed:@"list.bullet.rectangle"] identifier:nil handler:^(__unused UIAction *action){[weakSelf copyText:sectionText];}],
   [UIAction actionWithTitle:@"نسخ الكل" image:[UIImage systemImageNamed:@"doc.on.doc.fill"] identifier:nil handler:^(__unused UIAction *action){[weakSelf copyAll];}],
   [UIAction actionWithTitle:@"مشاركة التقرير" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__unused UIAction *action){[weakSelf share];}],
  ]];}];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
 if(!searchText.length&&self.searchFiltered&&self.binaryData){self.searchFiltered=NO;[self runAnalysis:self.action];return;}
 [self refreshVisible];
}
- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar { searchBar.text=@"";[searchBar resignFirstResponder];if(self.searchFiltered&&self.binaryData){self.searchFiltered=NO;[self runAnalysis:self.action];}else[self refreshVisible]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
 [searchBar resignFirstResponder];
 // Single-category lists re-query the parser so matches beyond the loaded
 // page are found; the comprehensive view filters what is already loaded.
 if(self.binaryData&&[@[@"symbols",@"strings",@"functions",@"disassemble"] containsObject:self.action]){self.searchFiltered=searchBar.text.length>0;[self runAnalysis:self.action];}
 else [self refreshVisible];
}
- (void)share {
 if(!self.output.length)return;NSString *directory=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"DylibAnalysis"];NSError *error=nil;if(![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error]){Message(self,@"تعذر حفظ التقرير",error.localizedDescription);return;}
 NSString *name=[NSString stringWithFormat:@"%@-%@.txt",self.fileName.stringByDeletingPathExtension,self.action?:@"smart"];NSString *path=[directory stringByAppendingPathComponent:name];if(![self.output writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]){Message(self,@"تعذر حفظ التقرير",error.localizedDescription);return;}
 UIActivityViewController *activity=[[UIActivityViewController alloc]initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];activity.popoverPresentationController.sourceView=self.view;activity.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);[self presentViewController:activity animated:YES completion:nil];
}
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
 if(self.allProjects||self.trashMode){self.title=self.trashMode?@"المهملات":@"جميع المشاريع";if(!self.trashMode){self.projectSearch=[[UISearchController alloc] initWithSearchResultsController:nil];self.projectSearch.searchResultsUpdater=self;self.projectSearch.delegate=self;self.projectSearch.obscuresBackgroundDuringPresentation=NO;self.projectSearch.searchBar.placeholder=@"بحث";self.projectSearch.searchBar.autocapitalizationType=UITextAutocapitalizationTypeNone;self.navigationItem.searchController=self.projectSearch;self.navigationItem.hidesSearchBarWhenScrolling=NO;[self updateProjectActions];}return;}
 self.title=@"بناء dylib";self.navigationItem.backButtonTitle=@"المشاريع";UIBarButtonItem *terminal=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"terminal"] style:UIBarButtonItemStylePlain target:self action:@selector(openProjectTerminal)];terminal.accessibilityLabel=@"الطرفية";terminal.accessibilityIdentifier=@"home-linux-terminal";self.navigationItem.rightBarButtonItem=terminal;self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;self.tableView.backgroundColor=UIColor.systemBackgroundColor;
 UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,320,292)];UIStackView *stack=Stack(header);stack.spacing=12;[NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:22],[stack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-22],[stack.topAnchor constraintEqualToAnchor:header.topAnchor constant:12],[stack.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-8]]];UIImageView *logo=[[UIImageView alloc]initWithImage:[UIImage imageNamed:@"ZenithStudioLogo"]];logo.contentMode=UIViewContentModeScaleAspectFit;[logo.widthAnchor constraintEqualToConstant:64].active=YES;[logo.heightAnchor constraintEqualToConstant:64].active=YES;UILabel *brandTitle=Label(@"Zenith Studio",20,YES);UIStackView *brandRow=[[UIStackView alloc]initWithArrangedSubviews:@[logo,brandTitle]];brandRow.axis=UILayoutConstraintAxisHorizontal;brandRow.alignment=UIStackViewAlignmentCenter;brandRow.spacing=12;[stack addArrangedSubview:brandRow];[stack addArrangedSubview:Button(@"تحليل ملف dylib",@"doc.text.magnifyingglass",self,@selector(openDylibAnalysis),NO)];[stack addArrangedSubview:Button(@"إنشاء مشروع",@"plus",self,@selector(createProject),YES)];[stack addArrangedSubview:Button(@"فتح مشروع",@"folder",self,@selector(openProject),NO)];self.tableView.tableHeaderView=header;self.navigationController.navigationBar.prefersLargeTitles=NO;
}
- (void)openDylibAnalysis{[self.navigationController pushViewController:[StudioDylibAnalysis new] animated:YES];}
- (void)openProjectTerminal{if(!self.recent.count){Message(self,@"افتح مشروعاً أولاً",nil);return;}UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"الطرفية" message:nil preferredStyle:UIAlertControllerStyleActionSheet];for(NSString *root in self.recent)[sheet addAction:[UIAlertAction actionWithTitle:ProjectName(root) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){OpenLinuxProjectTerminal(self,root);}]];[sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItem;[self presentViewController:sheet animated:YES completion:nil];}
- (void)updateSearchResultsForSearchController:(UISearchController *)search{[self applyProjectFilter];[self updateProjectActions];[self.tableView reloadData];}
- (void)applyProjectFilter{NSString *query=self.projectSearch.searchBar.text?:@"";self.visibleProjects=query.length?[self.recent filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *path,NSDictionary *bindings){return [ProjectName(path) rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound;}]]:self.recent;}
- (void)updateProjectActions{
 if(!self.allProjects||self.trashMode)return;
 self.title=[NSString stringWithFormat:@"جميع المشاريع (%lu)",(unsigned long)self.recent.count];
 UIBarButtonItem *select=[[UIBarButtonItem alloc] initWithTitle:self.selectionMode?@"إلغاء":@"تحديد متعدد" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelection)];
 if(self.selectionMode){
  self.navigationItem.rightBarButtonItems=@[select];
  UIBarButtonItem *all=[[UIBarButtonItem alloc] initWithTitle:@"تحديد الكل" style:UIBarButtonItemStylePlain target:self action:@selector(selectAllProjects)];all.enabled=self.visibleProjects.count>0;
  UIBarButtonItem *space=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
  UIBarButtonItem *remove=[[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"تحذف%lu）",(unsigned long)self.selectedProjects.count] style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelectedProjects)];remove.enabled=self.selectedProjects.count>0;remove.tintColor=UIColor.secondaryLabelColor;
  self.toolbarItems=@[all,space,remove];
 }else{
  UIBarButtonItem *recycle=[[UIBarButtonItem alloc] initWithTitle:@"المهملات" style:UIBarButtonItemStylePlain target:self action:@selector(showTrash)];
  self.navigationItem.rightBarButtonItems=@[select,recycle];self.toolbarItems=@[];
 }
 [self.navigationController setToolbarHidden:!self.selectionMode animated:YES];
}
- (void)toggleSelection{self.selectionMode=!self.selectionMode;self.selectedProjects=[NSSet set];[self updateProjectActions];[self.tableView reloadData];}
- (void)toggleProject:(NSString *)path{NSMutableSet *items=[self.selectedProjects mutableCopy]?:[NSMutableSet new];if([items containsObject:path])[items removeObject:path];else[items addObject:path];self.selectedProjects=items;[self updateProjectActions];[self.tableView reloadData];}
- (void)selectAllProjects{self.selectedProjects=[NSSet setWithArray:self.visibleProjects];[self updateProjectActions];[self.tableView reloadData];}
- (void)deleteSelectedProjects{if(!self.selectionMode||!self.selectedProjects.count)return;NSArray *paths=self.selectedProjects.allObjects;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"حذف المشاريع المحددة" message:[NSString stringWithFormat:@"سيُنقل %lu مشروعاً إلى المهملات.",(unsigned long)paths.count] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDefault handler:^(id action){for(NSString *path in paths)[self deleteProjectConfirmed:path];self.selectionMode=NO;self.selectedProjects=[NSSet set];[self reloadProjects];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)refreshHeaderButtons:(UIView *)view{for(UIView *subview in view.subviews){if([subview isKindOfClass:UIButton.class]){UIButton *button=(UIButton *)subview;if(button.configuration){UIButtonConfiguration *configuration=[button.configuration copy];configuration.title=ZSStudioLocalized(configuration.title);configuration.subtitle=ZSStudioLocalized(configuration.subtitle);button.configuration=configuration;}}[self refreshHeaderButtons:subview];}}
- (void)viewWillAppear:(BOOL)animated{[super viewWillAppear:animated];ApplyTheme(self);self.navigationController.toolbarHidden=YES;[self refreshHeaderButtons:self.tableView.tableHeaderView];[self reloadProjects];}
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
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Confirm حذف المشروع؟" message:[NSString stringWithFormat:@"المشروع &quot;%@\"سوف يُبقي في (فايربين) لمدة 7 أيام، يُحذف بشكل دائم بعد انتهاء الصلاحية\".",ProjectName(root)] preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDefault handler:^(id action){[self deleteProjectConfirmed:root];}]];[self presentViewController:a animated:YES completion:nil];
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
 if(self.trashMode){UIContextualAction *restore=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"استعادة" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w restoreProject:root];}];restore.backgroundColor=UIColor.systemGrayColor;return [UISwipeActionsConfiguration configurationWithActions:@[restore]];}
 UIContextualAction *del=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"حذف" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w deleteProject:root];}];del.image=[UIImage systemImageNamed:@"trash"];
 UIContextualAction *share=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"مشاركة" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w shareProject:root];}];share.image=[UIImage systemImageNamed:@"square.and.arrow.up"];share.backgroundColor=UIColor.systemGrayColor;
 UIContextualAction *edit=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"تحرير" handler:^(UIContextualAction *a,UIView *v,void(^done)(BOOL)){done(YES);[w editProject:root];}];UIImage *editIcon=[UIImage systemImageNamed:@"pencil"];editIcon.accessibilityLabel=@"Edit إعدادات المشروع";edit.image=editIcon;edit.backgroundColor=UIColor.secondaryLabelColor;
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
 if(!self.allProjects&&!self.trashMode){UIButton *all=[UIButton buttonWithType:UIButtonTypeSystem];[all setTitle:@"جميع المشاريع" forState:UIControlStateNormal];all.accessibilityLabel=@"جميع المشاريع";all.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightMedium];all.tintColor=PrimaryTint();all.translatesAutoresizingMaskIntoConstraints=NO;[all addTarget:self action:@selector(showAllProjects) forControlEvents:UIControlEventTouchUpInside];[header addSubview:all];[NSLayoutConstraint activateConstraints:@[[all.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-22],[all.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],[all.heightAnchor constraintEqualToConstant:44],[label.trailingAnchor constraintLessThanOrEqualToAnchor:all.leadingAnchor constant:-12]]];}return header;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)section{return self.trashMode?ZSStudioLocalized(@"تُحذف المشاريع من المهملات نهائياً بعد سبعة أيام."):nil;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i{UITableViewCell *c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];if(!self.recent.count){c.textLabel.text=self.trashMode?@"المهملات فارغة":@"لا توجد مشاريع";c.textLabel.font=[UIFont systemFontOfSize:13];c.textLabel.textColor=UIColor.secondaryLabelColor;return c;}NSArray *rows=self.allProjects&&!self.trashMode?self.visibleProjects:self.recent;if(i.row>=rows.count){c.textLabel.text=self.projectSearch.searchBar.text.length?@"لا توجد مشاريع":@"لا توجد مشاريع";c.textLabel.textColor=UIColor.secondaryLabelColor;return c;}NSString *p=rows[i.row];c.textLabel.text=ProjectName(p);c.textLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightMedium];NSDate *date=self.saveDates[p];NSString *saved=SavedTimeLabel(date,NSDate.date);NSUInteger files=[self.projectFileCounts[p] unsignedIntegerValue];c.detailTextLabel.text=[NSString stringWithFormat:@"%@ · %lu ملفاً · آخر حفظ %@",[Config(p)[@"package"] isEqual:@NO]?@"مكتبة ديناميكية":@"مشروع Logos",(unsigned long)files,saved];c.detailTextLabel.numberOfLines=2;c.detailTextLabel.font=[UIFont systemFontOfSize:11];if(date){NSDateFormatter *exact=[NSDateFormatter new];exact.dateFormat=@"yyyy-MM-dd HH:mm";c.accessibilityValue=[@"آخر حفظ " stringByAppendingString:[exact stringFromDate:date]];}c.detailTextLabel.textColor=UIColor.secondaryLabelColor;c.imageView.image=[UIImage systemImageNamed:@"curlybraces.square"];c.imageView.tintColor=UIColor.secondaryLabelColor;if(self.selectionMode){c.accessoryView=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:[self.selectedProjects containsObject:p]?@"checkmark.circle.fill":@"circle"]];((UIImageView *)c.accessoryView).tintColor=UIColor.secondaryLabelColor;}c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i{return 76;}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i{[t deselectRowAtIndexPath:i animated:YES];NSArray *rows=self.allProjects&&!self.trashMode?self.visibleProjects:self.recent;if(i.row>=rows.count)return;NSString *path=rows[i.row];if(self.selectionMode){[self toggleProject:path];return;}if(self.trashMode){[self restoreProject:path];return;}if(self.projectSearch.active){self.pendingProject=path;self.projectSearch.active=NO;}else[self openSelectedProject:path];}
- (void)openSelectedProject:(NSString *)path{
 UIView *host=self.navigationController.view;if([host viewWithTag:8048])return;
 MBProgressHUD *hud=[MBProgressHUD showHUDAddedTo:host animated:!UIAccessibilityIsReduceMotionEnabled()];hud.tag=8048;hud.removeFromSuperViewOnHide=YES;hud.mode=MBProgressHUDModeAnnularDeterminate;hud.contentColor=PrimaryTint();hud.margin=18;hud.minSize=CGSizeMake(92,92);hud.animationType=MBProgressHUDAnimationFade;hud.backgroundView.style=MBProgressHUDBackgroundStyleSolidColor;hud.backgroundView.color=UIColor.clearColor;hud.bezelView.style=UIAccessibilityIsReduceTransparencyEnabled()?MBProgressHUDBackgroundStyleSolidColor:MBProgressHUDBackgroundStyleBlur;hud.bezelView.color=UIColor.secondarySystemBackgroundColor;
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
    v.initialEditorReady=^{progress.completedUnitCount=3;hud.label.text=@"جاهز";hud.accessibilityValue=hud.label.text;
     // Let the completed state render once, then navigate without a forced delay.
     dispatch_async(dispatch_get_main_queue(),^{StudioHome *home=weakHome;StudioEditor *editor=weakEditor;[hud hideAnimated:NO];home.tableView.userInteractionEnabled=YES;if(home&&editor)[home.navigationController pushViewController:editor animated:YES];home.loadingEditor=nil;});};
    [v loadViewIfNeeded];progress.completedUnitCount=2;hud.label.text=@"فتحة";hud.accessibilityValue=hud.label.text;
    if(v.initialEditorReady){void (^ready)(void)=v.initialEditorReady;v.initialEditorReady=nil;if(ready)ready();}
   });
  });
 });
}
- (void)didDismissSearchController:(UISearchController *)search{if(self.pendingProject){NSString *path=self.pendingProject;self.pendingProject=nil;[self openSelectedProject:path];}}
- (void)openProject{
 if(self.presentedViewController||self.importer.importInProgress)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"فتح مشروع" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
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

@interface TFStudioTabs : UITabBarController <UITabBarControllerDelegate>
@property BOOL tabUpdateScheduled;
@property (weak) UIViewController *legacyInsetOwner;
@property CGFloat legacyInsetAdjustment;
@end
@implementation TFStudioTabs
- (BOOL)workspaceWantsHiddenTabBar{
 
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
- (void)viewDidLoad{[super viewDidLoad];self.delegate=self;[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceNavigationChanged:) name:@"ZenithStudioWorkspaceNavigationChanged" object:nil];[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceNavigationChanged:) name:NSUserDefaultsDidChangeNotification object:nil];self.tabBar.tintColor=UIColor.whiteColor;self.tabBar.unselectedItemTintColor=UIColor.secondaryLabelColor;if(@available(iOS 26.0,*)){}else{UITabBarAppearance *a=[UITabBarAppearance new];[a configureWithDefaultBackground];a.backgroundEffect=UIAccessibilityIsReduceTransparencyEnabled()?nil:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];if(UIAccessibilityIsReduceTransparencyEnabled())a.backgroundColor=UIColor.systemBackgroundColor;self.tabBar.standardAppearance=a;self.tabBar.scrollEdgeAppearance=a;}}
@end
UIViewController *TMCStudioRoot(void) {
 TFStudioTabs *tabs=[TFStudioTabs new];TFWorkspaceListNavigation *projects=[[TFWorkspaceListNavigation alloc] initWithRootViewController:[[StudioHome alloc] initWithStyle:UITableViewStyleGrouped]];
 TMCNavigationController *settings=[[TMCNavigationController alloc] initWithRootViewController:[[StudioSettings alloc] initWithStyle:UITableViewStyleInsetGrouped]];
 [projects.topViewController loadViewIfNeeded];[settings.topViewController loadViewIfNeeded];projects.tabBarItem=[[UITabBarItem alloc] initWithTitle:@"بناء dylib" image:TabIcon(@"app",YES,NO) tag:0];settings.tabBarItem=[[UITabBarItem alloc] initWithTitle:@"الإعدادات" image:TabIcon(@"gearshape.fill",NO,NO) tag:3];TMCNavigationController *tools=[[TMCNavigationController alloc]initWithRootViewController:TMCIPAToolsRoot()];tools.tabBarItem=[[UITabBarItem alloc]initWithTitle:@"أدوات IPA" image:TabIcon(@"wrench.and.screwdriver.fill",NO,NO) tag:2];TMCNavigationController *ipa=[[TMCNavigationController alloc]initWithRootViewController:TMCIPAStudioRoot()];ipa.tabBarItem=[[UITabBarItem alloc]initWithTitle:@"بناء IPA" image:TabIcon(@"hammer.fill",NO,NO) tag:1];
 // Array order is leading-to-trailing: in Arabic (RTL) بناء dylib and بناء IPA
 // sit adjacent on the right, then أدوات IPA, with الإعدادات last at the far
 // left; in English (LTR) the same order reads left-to-right.
 tabs.viewControllers=@[projects,ipa,tools,settings];return tabs;
}
UIViewController *TMCStudioHome(void){return [[StudioHome alloc] initWithStyle:UITableViewStyleGrouped];}
#if TARGET_OS_SIMULATOR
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
 editor.initialEditorReady=^{dispatch_async(dispatch_get_main_queue(),^{[weak files];});};return editor;
}
UIViewController *TMCStudioRepairRegression(void){
 BOOL gitTest=[NSProcessInfo.processInfo.arguments containsObject:@"--repair-git-checkpoint-test"];NSString *root=[Docs() stringByAppendingPathComponent:gitTest?[@"RepairGitTest-" stringByAppendingString:NSUUID.UUID.UUIDString]:@"RepairSheetTest"];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];NSString *source=@"__weak typeof(self) weakSelf = self;\nstruct task_basic_info info;\n";NSString *path=[root stringByAppendingPathComponent:@"Tweak.xm"];[source writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];if(gitTest){TMCGitService *git=[[TMCGitService alloc] initWithRoot:root];[git initialize:nil];[git stage:@[@".gitignore",@"Tweak.xm"] remove:NO error:nil];[git commit:@"قبل الاختبار" name:@"الاختبار" email:@"test@example.com" error:nil];}StudioDiagnostics *v=[[StudioDiagnostics alloc] initWithStyle:UITableViewStylePlain];v.root=root;v.items=@[@{@"file":@"Tweak.xm",@"path":path,@"line":@1,@"column":@8,@"severity":@"error",@"message":@"متوقع غير مؤهل"},@{@"file":@"Tweak.xm",@"path":path,@"line":@2,@"column":@1,@"severity":@"error",@"message":@"variable has incomplete type 'struct task_basic_info'"}];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{[v repair];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{UINavigationController *nav=(id)v.presentedViewController;StudioRepairPreview *preview=(id)nav.topViewController;BOOL ready=[preview isKindOfClass:StudioRepairPreview.class];NSUInteger initial=preview.selected.count;UIButton *button=nil;NSMutableArray *views=[NSMutableArray arrayWithObject:preview.content];while(views.count){UIView *view=views.lastObject;[views removeLastObject];if([view isKindOfClass:UIButton.class]&&((UIButton *)view).tag==0){button=(id)view;break;}[views addObjectsFromArray:view.subviews];}if(button)[preview toggleChange:button];if([NSProcessInfo.processInfo.arguments containsObject:@"--repair-confirm-test"]){[preview apply];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.35*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIAlertController *alert=(id)preview.presentedViewController;BOOL applyPrompt=[alert isKindOfClass:UIAlertController.class]&&[alert.title isEqual:@"إصلاح التطبيقات؟"];BOOL before=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];[alert dismissViewControllerAnimated:NO completion:^{BOOL canceled=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];[preview applyConfirmed];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1.0*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIViewController *notice=v.presentedViewController;if(notice)[notice dismissViewControllerAnimated:NO completion:nil];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSString *changed=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];[v undoRepair];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{UIAlertController *undo=(id)v.presentedViewController;BOOL undoPrompt=[undo isKindOfClass:UIAlertController.class]&&[undo.title isEqual:@"تأكيد سحب آخر إصلاح.؟"];BOOL pending=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:changed];[undo dismissViewControllerAnimated:NO completion:^{BOOL undoCanceled=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:changed];[v undoRepairConfirmed];BOOL restored=[[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source];JSONWrite(@{@"applyPrompt":@(applyPrompt),@"applyPromptNoWrite":@(before),@"applyCancelNoWrite":@(canceled),@"confirmedApplyChanged":@(![changed isEqual:source]),@"undoPrompt":@(undoPrompt),@"undoPromptNoWrite":@(pending),@"undoCancelNoWrite":@(undoCanceled),@"confirmedUndoRestored":@(restored),@"undoIcon":@(v.toolbarItems.firstObject.image!=nil),@"toolbarCount":@(v.toolbarItems.count),@"gitCheckpointRecorded":@(!gitTest||[[[[[TMCGitService alloc] initWithRoot:root] history:nil] valueForKey:@"message"] containsObject:@"Before compatibility repair"])},[Docs() stringByAppendingPathComponent:@"repair-confirm-test.json"],nil);}];});});});}];});return;}UIScrollView *scroll=(id)preview.content.superview;[scroll setContentOffset:CGPointMake(0,-scroll.adjustedContentInset.top) animated:NO];NSArray *chosen=TMCSelectedCompatibilityPlan(preview.plan,preview.selected);NSUInteger selected=0;for(NSDictionary *entry in chosen)selected+=[entry[@"edits"] count];JSONWrite(@{@"previewPresented":@(ready),@"planCount":@(ready?preview.plan.count:0),@"initialSelected":@(initial),@"afterToggle":@(preview.selected.count),@"selectedEdits":@(selected),@"catalogRules":@(TMCCompatibilityRules().count),@"sourceUnchanged":@([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:source])},[Docs() stringByAppendingPathComponent:@"repair-sheet-test.json"],nil);});});return v;
}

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
 editor.initialEditorReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{StudioEditor *v=weak;[v diagnostics];StudioDiagnostics *diagnostics=(id)v.navigationController.topViewController;[diagnostics loadViewIfNeeded];NSDictionary *d=@{@"file":@"Long.c",@"path":[root stringByAppendingPathComponent:@"Long.c"],@"line":@700,@"column":@5,@"severity":@"توصيات بشأن المخاطر التشغيلية",@"message":@"اقتراح ثابت"};diagnostics.items=@[d];NSMutableDictionary *result=[NSMutableDictionary new];result[@"originalTopButtonsRestored"]=@(diagnostics.navigationItem.rightBarButtonItems.count==2);result[@"scanInBottomToolbar"]=@([diagnostics.toolbarItems containsObject:diagnostics.scanButton]);[diagnostics tableView:diagnostics.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1.7*NSEC_PER_SEC),dispatch_get_main_queue(),^{result[@"targetFile"]=v.filename?:@"";result[@"proEditorEmbedded"]=@(v.proEditor!=nil&&v.proEditor.embedded);result[@"selectedLine700"]=@(v.proEditor.selectedRange.location>0);result[@"hintVisible"]=@(!v.diagnosticHint.hidden);[v.proEditor setScrollOffset:CGPointMake(0,400)];CGFloat manual=v.proEditor.scrollOffset.y;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{result[@"hintCleared"]=@(v.diagnosticHint.hidden);result[@"manualScrollPreservedAfterExpiry"]=@(fabs(v.proEditor.scrollOffset.y-manual)<1);result[@"offsetAfterExpiry"]=@(v.proEditor.scrollOffset.y);JSONWrite(result,[Docs() stringByAppendingPathComponent:@"diagnostic-jump-test.json"],nil);});});
});});});};return editor;
}
static void AfterStudioNavigation(UINavigationController *nav,void (^next)(void)){id<UIViewControllerTransitionCoordinator> transition=nav.transitionCoordinator;if(transition)[transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){dispatch_async(dispatch_get_main_queue(),next);}];else dispatch_async(dispatch_get_main_queue(),next);}
UIViewController *TMCStudioEditorRegression(void){
 if([NSProcessInfo.processInfo.arguments containsObject:@"--editor-navigation-test"]){
 NSString *root=[Docs() stringByAppendingPathComponent:@"EditorNavigationRegression"];[NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];NSMutableString *source=[NSMutableString stringWithString:@"int main_value = 1;\n"];if([NSProcessInfo.processInfo.arguments containsObject:@"--large-editor-navigation-test"])for(NSUInteger n=0;n<30000;n++)[source appendFormat:@"int navigation_line_%lu = %lu; // visible gutter regression\n",(unsigned long)n,(unsigned long)n];[source writeToFile:[root stringByAppendingPathComponent:@"main.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 NSMutableArray *sources=[NSMutableArray arrayWithObject:@"main.c"];for(NSUInteger i=0;i<2000;i++)[sources addObject:[NSString stringWithFormat:@"Sources/file%lu.m",(unsigned long)i]];
 JSONWrite(@{@"name":@"اختبار الملاحة",@"sources":sources},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 StudioEditor *editor=[StudioEditor new];editor.root=root;__weak StudioEditor *weak=editor;
 editor.initialEditorReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
 StudioEditor *v=weak;NSMutableDictionary *result=[NSMutableDictionary new];NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;[v projectSettings];result[@"projectSettingsEntryMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*1000);
 AfterStudioNavigation(v.navigationController,^{StudioProjectSettings *settings=(id)v.navigationController.topViewController;result[@"settingsOpened"]=@([settings isKindOfClass:StudioProjectSettings.class]);result[@"fullSourceValidationStillRejectsMissingFiles"]=@(ValidateProject(root)!=nil);result[@"metadataFieldsLoaded"]=@(settings.fields.count==13);[settings tableView:settings.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:5 inSection:1]];
 AfterStudioNavigation(v.navigationController,^{[v.navigationController popViewControllerAnimated:YES];AfterStudioNavigation(v.navigationController,^{result[@"buildSettingsBackToProjectSettings"]=@(v.navigationController.topViewController==settings);[v.navigationController popViewControllerAnimated:YES];AfterStudioNavigation(v.navigationController,^{result[@"projectSettingsBackToEditor"]=@(v.navigationController.topViewController==v);JSONWrite(result,[Docs() stringByAppendingPathComponent:@"editor-navigation-test.json"],nil);});});});});});};return editor;}

 NSString *root=[Docs() stringByAppendingPathComponent:@"EditorLayoutRegression"];
 [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
 NSMutableString *text=[NSMutableString new];for(NSUInteger i=0;i<400;i++)[text appendFormat:@"int editor_line_%lu = %lu;\n",(unsigned long)i,(unsigned long)i];
 [text writeToFile:[root stringByAppendingPathComponent:@"Viewport.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 JSONWrite(@{@"name":@"محرر",@"sources":@[@"Viewport.c"],@"package":@NO},[root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);
 StudioEditor *v=[StudioEditor new];v.root=root;__weak StudioEditor *weak=v;
 v.initialEditorReady=^{dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
  StudioEditor *editor=weak;if(!editor)return;[editor.view layoutIfNeeded];
  NSMutableDictionary *result=[NSMutableDictionary new];
  NSString *build=[Docs() stringByAppendingPathComponent:@"EditorDiagnosticBenchmark"];[NSFileManager.defaultManager createDirectoryAtPath:build withIntermediateDirectories:YES attributes:nil error:nil];NSMutableArray *commands=[NSMutableArray new];NSMutableString *log=[NSMutableString new];for(NSUInteger i=0;i<500;i++){[commands addObject:@{@"source":@"Viewport.c",@"command":[@"العشائر" stringByPaddingToLength:2500 withString:@"x" startingAtIndex:0],@"exit":@0}];[log appendFormat:@"%@/Viewport.c:%lu:1: warning: benchmark\n",root,(unsigned long)i+1];}JSONWrite(@{@"commands":commands,@"success":@YES},[build stringByAppendingPathComponent:@"report.json"],nil);[log writeToFile:[build stringByAppendingPathComponent:@"build.log"] atomically:YES encoding:NSUTF8StringEncoding error:nil];editor.engine.lastBuild=build;NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;NSArray *diags=[editor diagnosticItems];result[@"diagnosticColdMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*1000);result[@"diagnosticCount"]=@(diags.count);start=NSProcessInfo.processInfo.systemUptime;for(NSUInteger i=0;i<20;i++)[editor diagnosticItems];result[@"diagnosticWarmMeanMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*50);start=NSProcessInfo.processInfo.systemUptime;for(NSUInteger i=0;i<10;i++)[editor openFile:@"Viewport.c"];result[@"fileOpenMeanMs"]=@((NSProcessInfo.processInfo.systemUptime-start)*100);
  result[@"proEditorEmbedded"]=@(editor.proEditor!=nil&&editor.proEditor.embedded);
  result[@"viewportHeight"]=@(editor.proEditor.view.bounds.size.height);
  [editor.proEditor setSelectedRange:NSMakeRange([editor.proEditor.currentText rangeOfString:@"int editor_line_30"].location,0)];
  [editor.proEditor setScrollOffset:CGPointMake(0,450)];
  result[@"scrollOffset"]=@(editor.proEditor.scrollOffset.y);
  [editor.proEditor focusEditor];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.8*NSEC_PER_SEC),dispatch_get_main_queue(),^{
   [editor.view layoutIfNeeded];result[@"keyboardVisible"]=@(editor.keyboardVisible);result[@"keyboardViewportHeight"]=@(editor.proEditor.view.bounds.size.height);
   CGFloat before=editor.proEditor.scrollOffset.y;editor.logVisible=YES;[editor endEditing];
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.6*NSEC_PER_SEC),dispatch_get_main_queue(),^{
    [editor.view layoutIfNeeded];[editor.proEditor setScrollOffset:CGPointMake(0,700)];
    result[@"scrollAfterKeyboard"]=@(editor.proEditor.scrollOffset.y);result[@"offsetDuringKeyboard"]=@(before);
    JSONWrite(result,[Docs() stringByAppendingPathComponent:@"editor-layout-test.json"],nil);
   });
  });
 });};return v;
}
#endif

#include "../tests/MaintenanceRegression.inc"

UIViewController *TMCStudioSDKRegression(void){
 StudioBuildPreferences *global=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
 NSUserDefaults *u=NSUserDefaults.standardUserDefaults;id oldSDK=[u objectForKey:@"StudioSDKVersion"],oldMin=[u objectForKey:@"StudioDeploymentTarget"];
 [u setObject:@"16.4" forKey:@"StudioSDKVersion"];[u setObject:@"15.0" forKey:@"StudioDeploymentTarget"];
 NSMutableDictionary *r=[NSMutableDictionary new];
 r[@"globalSDKSave"]=@([global saveSDKValue:@"16.4" key:@"sdkVersion"]);
 r[@"globalMinimumSave"]=@([global saveSDKValue:@"18.6" key:@"deploymentTarget"]);
 r[@"globalReopen"]=@([TMCSDKBuildSettings(@{},u,nil)[@"deploymentTarget"] isEqual:@"18.6"]);
 StudioBuildPreferences *project=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];project.root=[Docs() stringByAppendingPathComponent:[@"SDK118Fixture-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 [NSFileManager.defaultManager createDirectoryAtPath:project.root withIntermediateDirectories:YES attributes:nil error:nil];JSONWrite(@{@"name":@"SDK test",@"package":@NO},[project.root stringByAppendingPathComponent:@"MobileCompiler.json"],nil);[project loadViewIfNeeded];
 r[@"projectMinimumSave"]=@([project saveSDKValue:@"15.0" key:@"deploymentTarget"]);r[@"projectSDKSave"]=@([project saveSDKValue:@"16.4" key:@"sdkVersion"]);
 StudioBuildPreferences *reopened=[[StudioBuildPreferences alloc] initWithStyle:UITableViewStyleInsetGrouped];reopened.root=project.root;[reopened loadViewIfNeeded];
 r[@"projectReopen"]=@([TMCSDKBuildSettings(Config(reopened.root),u,nil)[@"sdkVersion"] isEqual:@"16.4"]);
 r[@"projectInherit"]=@([project saveSDKValue:nil key:@"sdkVersion"]&&[project saveSDKValue:nil key:@"deploymentTarget"]&&[TMCSDKBuildSettings(Config(project.root),u,nil)[@"sdkVersion"] isEqual:@"16.4"]);
 r[@"unrelatedConfigPreserved"]=@([Config(project.root)[@"package"] isEqual:@NO]&&[Config(project.root)[@"name"] isEqual:@"SDK test"]);
 JSONWrite(r,[Docs() stringByAppendingPathComponent:@"sdk118-ui-test.json"],nil);
 if(oldSDK)[u setObject:oldSDK forKey:@"StudioSDKVersion"];else[u removeObjectForKey:@"StudioSDKVersion"];if(oldMin)[u setObject:oldMin forKey:@"StudioDeploymentTarget"];else[u removeObjectForKey:@"StudioDeploymentTarget"];
 [NSFileManager.defaultManager removeItemAtPath:project.root error:nil];
 [global.settingCells removeAllObjects];[global.tableView reloadData];[global.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
 });return global;
}

BOOL TMCStudioResumeBuild(NSString *root,UINavigationController *navigation){if(![root isKindOfClass:NSString.class]||!navigation||![NSFileManager.defaultManager fileExistsAtPath:root])return NO;StudioEditor *editor=[StudioEditor new];editor.root=root;[editor loadViewIfNeeded];[navigation pushViewController:editor animated:YES];[editor build];return YES;}

#if TARGET_OS_SIMULATOR
#endif
