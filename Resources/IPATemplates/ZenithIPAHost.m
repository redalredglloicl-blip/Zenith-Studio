#import <UIKit/UIKit.h>
#import <JavaScriptCore/JavaScriptCore.h>

@class ZenithBridge;

@protocol ZenithBridgeExports <JSExport>
- (void)log:(JSValue *)value;
- (void)alert:(JSValue *)value;
- (void)setTitle:(NSString *)title;
- (NSNumber *)label:(NSString *)text;
JSExportAs(setLabel, - (void)setLabel:(NSNumber *)index text:(NSString *)text);
JSExportAs(button, - (NSNumber *)button:(NSString *)title callback:(JSValue *)callback);
- (NSNumber *)textField:(NSString *)placeholder;
- (NSString *)getText:(NSNumber *)index;
- (void)setTextValue:(NSNumber *)index text:(NSString *)text;
JSExportAs(setText, - (void)setTextValue:(NSNumber *)index text:(NSString *)text);
JSExportAs(storageSet, - (void)storageSet:(NSString *)key value:(NSString *)value);
- (NSString *)storageGet:(NSString *)key;
@end

@interface ZenithButtonTarget : NSObject
@property (nonatomic, strong) JSValue *callback;
- (void)invoke;
@end

@interface ZenithHostViewController : UIViewController
@property (nonatomic, strong) JSContext *context;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) NSMutableArray<UILabel *> *labels;
@property (nonatomic, strong) NSMutableArray<UITextField *> *fields;
@property (nonatomic, strong) NSMutableArray<ZenithButtonTarget *> *targets;
@property (nonatomic, strong) UILabel *runtimeLog;
- (void)appendRuntimeLog:(NSString *)message isError:(BOOL)isError;
- (void)showException:(NSString *)message;
@end

@interface ZenithBridge : NSObject <ZenithBridgeExports>
@property (nonatomic, weak) ZenithHostViewController *host;
@end

@implementation ZenithButtonTarget
- (void)invoke { if (self.callback && !self.callback.isUndefined) [self.callback callWithArguments:@[]]; }
@end

@implementation ZenithBridge
- (void)log:(JSValue *)value {
    NSString *message=value.toString ?: @"";
    NSLog(@"Zenith JS: %@",message);
    [self.host appendRuntimeLog:message isError:NO];
}
- (void)alert:(JSValue *)value {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Zenith" message:value.toString ?: @"" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
        [self.host presentViewController:alert animated:YES completion:nil];
    });
}
- (void)setTitle:(NSString *)title { dispatch_async(dispatch_get_main_queue(), ^{ self.host.title = title ?: @""; }); }
- (NSNumber *)label:(NSString *)text {
    __block NSUInteger index = 0;
    dispatch_block_t add = ^{
        UILabel *label = [UILabel new];
        label.text = text ?: @"";
        label.textColor = UIColor.labelColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        label.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        [self.host.labels addObject:label];
        [self.host.stack addArrangedSubview:label];
        index = self.host.labels.count - 1;
    };
    if (NSThread.isMainThread) add(); else dispatch_sync(dispatch_get_main_queue(), add);
    return @(index);
}
- (void)setLabel:(NSNumber *)index text:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSUInteger value = index.unsignedIntegerValue;
        if (value < self.host.labels.count) self.host.labels[value].text = text ?: @"";
    });
}
- (NSNumber *)button:(NSString *)title callback:(JSValue *)callback {
    __block NSUInteger index = 0;
    dispatch_block_t add = ^{
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:title ?: @"زر" forState:UIControlStateNormal];
        button.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1];
        button.layer.cornerRadius = 10;
        button.layer.borderWidth = 1.5;
        button.layer.borderColor = UIColor.separatorColor.CGColor;
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
        ZenithButtonTarget *target = [ZenithButtonTarget new];
        target.callback = callback;
        [self.host.targets addObject:target];
        [button addTarget:target action:@selector(invoke) forControlEvents:UIControlEventTouchUpInside];
        [self.host.stack addArrangedSubview:button];
        index = self.host.targets.count - 1;
    };
    if (NSThread.isMainThread) add(); else dispatch_sync(dispatch_get_main_queue(), add);
    return @(index);
}
- (NSNumber *)textField:(NSString *)placeholder {
    __block NSUInteger index = 0;
    dispatch_block_t add = ^{
        UITextField *field = [UITextField new];
        field.placeholder = placeholder ?: @"أدخل نصاً";
        field.borderStyle = UITextBorderStyleRoundedRect;
        field.textAlignment = NSTextAlignmentRight;
        field.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        [self.host.fields addObject:field];
        [self.host.stack addArrangedSubview:field];
        index = self.host.fields.count - 1;
    };
    if (NSThread.isMainThread) add(); else dispatch_sync(dispatch_get_main_queue(), add);
    return @(index);
}
- (NSString *)getText:(NSNumber *)index {
    NSUInteger value = index.unsignedIntegerValue;
    return value < self.host.fields.count ? (self.host.fields[value].text ?: @"") : @"";
}
- (void)setTextValue:(NSNumber *)index text:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSUInteger value = index.unsignedIntegerValue;
        if (value < self.host.fields.count) self.host.fields[value].text = text ?: @"";
    });
}
- (void)storageSet:(NSString *)key value:(NSString *)value {
    if (key.length) [NSUserDefaults.standardUserDefaults setObject:value ?: @"" forKey:[@"ZenithUser." stringByAppendingString:key]];
}
- (NSString *)storageGet:(NSString *)key {
    id value = key.length ? [NSUserDefaults.standardUserDefaults objectForKey:[@"ZenithUser." stringByAppendingString:key]] : nil;
    return [value isKindOfClass:NSString.class] ? value : @"";
}
@end

@implementation ZenithHostViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.view.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    self.labels = [NSMutableArray new];
    self.fields = [NSMutableArray new];
    self.targets = [NSMutableArray new];
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    self.stack = [UIStackView new];
    self.stack.axis = UILayoutConstraintAxisVertical;
    self.stack.spacing = 14;
    self.stack.layoutMargins = UIEdgeInsetsMake(28, 20, 28, 20);
    self.stack.layoutMarginsRelativeArrangement = YES;
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:self.stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [self.stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [self.stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor],
        [self.stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor]
    ]];
    [self runEntryPoint];
}
- (NSString *)modulePath:(NSString *)relative {
    if (![relative isKindOfClass:NSString.class] || !relative.length || relative.isAbsolutePath) return nil;
    NSString *root = NSBundle.mainBundle.resourcePath.stringByStandardizingPath;
    NSString *candidate = [[root stringByAppendingPathComponent:relative] stringByStandardizingPath];
    if (![candidate hasPrefix:[root stringByAppendingString:@"/"]]) return nil;
    return candidate;
}
- (void)runEntryPoint {
    NSString *entry = [NSBundle.mainBundle pathForResource:@"main" ofType:@"js"];
    NSError *readError = nil;
    NSString *source = entry ? [NSString stringWithContentsOfFile:entry encoding:NSUTF8StringEncoding error:&readError] : nil;
    if (!source) {
        [self showException:[NSString stringWithFormat:@"تعذر قراءة main.js: %@", readError.localizedDescription ?: @"الملف غير موجود"]];
        return;
    }
    self.context = [JSContext new];
    __weak typeof(self) weakSelf = self;
    self.context.exceptionHandler = ^(JSContext *context, JSValue *exception) {
        NSString *message = exception.toString ?: @"خطأ JavaScript غير معروف";
        NSLog(@"Zenith JS exception: %@", message);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showException:message]; });
    };
    ZenithBridge *bridge = [ZenithBridge new];
    bridge.host = self;
    self.context[@"Zenith"] = bridge;
    self.context[@"__zenithReadModule"] = ^NSString *(NSString *path) {
        NSString *full = [weakSelf modulePath:path];
        return full ? [NSString stringWithContentsOfFile:full encoding:NSUTF8StringEncoding error:nil] : nil;
    };
    NSString *bootstrap =
    @"var __zenithCache = {};\n"
    "var __zenithCurrentModule = 'main.js';\n"
    "function __zenithResolve(parent, request) {\n"
    "  if (typeof request !== 'string' || request.charAt(0) !== '.') throw new Error('require يدعم الملفات النسبية فقط');\n"
    "  var parts = parent.split('/'); parts.pop(); request.split('/').forEach(function (p) { if (!p || p === '.') return; if (p === '..') { if (parts.length <= 0) throw new Error('مسار require خارج التطبيق'); parts.pop(); } else parts.push(p); });\n"
    "  var path = parts.join('/'); if (!/\\.[A-Za-z0-9]+$/.test(path)) path += '.js'; return path;\n"
    "}\n"
    "function require(request) { var path = __zenithResolve(__zenithCurrentModule, request); if (__zenithCache[path]) return __zenithCache[path].exports; var source = __zenithReadModule(path); if (source === null) throw new Error('تعذر العثور على الوحدة ' + path); var module = {exports:{}}; __zenithCache[path] = module; if (/\\.json$/i.test(path)) { module.exports = JSON.parse(source); return module.exports; } var previous = __zenithCurrentModule; __zenithCurrentModule = path; try { new Function('module','exports','require','Zenith',source + '\\n//# sourceURL=' + path)(module,module.exports,require,Zenith); } finally { __zenithCurrentModule = previous; } return module.exports; }\n"
    "var module = {exports:{}}; __zenithCache['main.js'] = module; new Function('module','exports','require','Zenith',"
    "[JSON.stringify(source), '\\n//# sourceURL=main.js'].join(''))(module,module.exports,require,Zenith);\n";
    [self.context evaluateScript:bootstrap withSourceURL:[NSURL URLWithString:@"zenith://bootstrap.js"]];
}
- (void)showException:(NSString *)message {
    [self appendRuntimeLog:message isError:YES];
    for (UIView *view in self.stack.arrangedSubviews.copy) {
        if (view.tag == 7103) { [(UILabel *)view setText:message]; return; }
    }
    UILabel *error = [UILabel new];
    error.tag = 7103;
    error.text = [NSString stringWithFormat:@"خطأ في التطبيق: %@", message ?: @""];
    error.textColor = UIColor.secondaryLabelColor;
    error.numberOfLines = 0;
    error.textAlignment = NSTextAlignmentRight;
    error.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    [self.stack insertArrangedSubview:error atIndex:0];
}
- (void)appendRuntimeLog:(NSString *)message isError:(BOOL)isError {
    dispatch_block_t update = ^{
        if (!self.runtimeLog) {
            self.runtimeLog=[UILabel new];
            self.runtimeLog.numberOfLines=0;
            self.runtimeLog.textAlignment=NSTextAlignmentRight;
            self.runtimeLog.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
            [self.stack addArrangedSubview:self.runtimeLog];
        }
        NSMutableArray<NSString *> *lines=[[self.runtimeLog.text componentsSeparatedByString:@"\n"] mutableCopy] ?: [NSMutableArray new];
        if (lines.count==1 && !lines.firstObject.length) [lines removeAllObjects];
        [lines addObject:message ?: @""];
        if (lines.count>100) [lines removeObjectsInRange:NSMakeRange(0,lines.count-100)];
        self.runtimeLog.text=[lines componentsJoinedByString:@"\n"];
        self.runtimeLog.textColor=UIColor.secondaryLabelColor;
    };
    if (NSThread.isMainThread) update(); else dispatch_async(dispatch_get_main_queue(),update);
}
@end

@interface ZenithSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ZenithSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[ZenithHostViewController new]];
    [self.window makeKeyAndVisible];
}
@end

@interface ZenithAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation ZenithAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options { return YES; }
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
    configuration.delegateClass = ZenithSceneDelegate.class;
    return configuration;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ZenithAppDelegate.class));
    }
}
