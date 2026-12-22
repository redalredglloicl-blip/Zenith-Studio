#import "ZSPreview.h"
#import "StudioLanguage.h"
#include <dlfcn.h>

static NSError *ZSPreviewError(NSString *message) {
    return [NSError errorWithDomain:@"ZenithStudio.Preview" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// Host screen for dylib preview: a plain key-window surface the loaded
// dylib can attach its menu/overlay to, with host controls on top.
@interface ZSPreviewHostViewController : UIViewController
@property (nonatomic, copy) NSString *dylibPath;
@property (nonatomic) void *handle;
@end

@implementation ZSPreviewHostViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"معاينة";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"إغلاق" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(closePreview)];
    UILabel *hint = [UILabel new];
    hint.text = @"إذا كان للدايلب منيو يظهر وحده، سيظهر هنا. اضغط «إظهار المنيو» إذا لم يظهر.";
    hint.numberOfLines = 0;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:hint];
    UIButton *show = [UIButton buttonWithType:UIButtonTypeSystem];
    [show setTitle:@"إظهار المنيو" forState:UIControlStateNormal];
    show.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    show.layer.borderColor = UIColor.separatorColor.CGColor;
    show.layer.borderWidth = 0.5;
    show.layer.cornerRadius = 12;
    show.clipsToBounds = YES;
    [show setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    show.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    show.translatesAutoresizingMaskIntoConstraints = NO;
    [show addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:show];
    [NSLayoutConstraint activateConstraints:@[
        [hint.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [hint.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-40],
        [hint.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],
        [hint.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24],
        [show.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [show.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:20],
        [show.widthAnchor constraintGreaterThanOrEqualToConstant:180],
        [show.heightAnchor constraintEqualToConstant:48],
    ]];
}

- (void)closePreview {
    [self dismissViewControllerAnimated:YES completion:nil];
    // The handle is deliberately not dlclose'd: preview code may have
    // installed hooks/observers that would crash on unload. It stays
    // loaded until Studio restarts, like other on-device hosts.
}

- (void)showMenu {
    if (!self.handle) return;
    // Common entry points menu dylibs expose, tried in order.
    const char *symbols[] = {
        "ZSPreviewShowMenu", "showMenu", "ShowMenu", "toggleMenu",
        "ToggleMenu", "openMenu", "OpenMenu", "show", NULL
    };
    for (int i = 0; symbols[i]; i++) {
        void (*fn)(void) = (void (*)(void))dlsym(self.handle, symbols[i]);
        if (fn) { fn(); return; }
    }
    // Objective-C menu classes with a shared/show pattern.
    for (NSString *name in @[@"Menu", @"ModMenu", @"MenuView", @"Overlay", @"FloatingMenu"]) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        for (NSString *selectorName in @[@"show", @"showMenu", @"toggle", @"sharedInstance"]) {
            SEL sel = NSSelectorFromString(selectorName);
            if ([cls respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                id result = [cls performSelector:sel];
                if ([selectorName isEqual:@"sharedInstance"] && result &&
                    [result respondsToSelector:@selector(show)])
                    [result performSelector:@selector(show)];
#pragma clang diagnostic pop
                return;
            }
        }
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"إظهار المنيو"
                         message:@"لم يُعثر على مدخل إظهار معروف في هذا الدايلب. إذا كان المنيو يظهر وحده عند التحميل فهو ظاهر الآن، أما إذا كان يُفتح من داخل تطبيق آخر فلن يظهر في المعاينة."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

@implementation ZSPreview

+ (void *)loadDylibAtPath:(NSString *)path error:(NSError **)error {
    dlerror();
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        const char *reason = dlerror();
        if (error) *error = ZSPreviewError([NSString stringWithFormat:
            @"تعذر تحميل كود المعاينة. تأكد أن الشهادة المستوردة هي نفسها التي وُقّع بها الستوديو وأنها غير منتهية.\n%s",
            reason ?: "سبب غير معروف"]);
        return NULL;
    }
    return handle;
}

+ (BOOL)presentIPAProjectPreviewDylibAtPath:(NSString *)path
                                       from:(UIViewController *)presenter
                                      error:(NSError **)error {
    void *handle = [self loadDylibAtPath:path error:error];
    if (!handle) return NO;
    typedef UIViewController *(*ZSPreviewEntry)(UIWindowScene *);
    ZSPreviewEntry entry = (ZSPreviewEntry)dlsym(handle, "ZSPreviewCreateRootViewController");
    if (!entry) {
        if (error) *error = ZSPreviewError(@"كود المعاينة لا يحتوي نقطة دخول صالحة. أعد بناء المعاينة من جديد.");
        return NO;
    }
    UIWindowScene *scene = presenter.view.window.windowScene;
    UIViewController *root = entry(scene);
    if (!root) {
        if (error) *error = ZSPreviewError(@"لم يُنشئ المشروع شاشة رئيسية للمعاينة. تأكد من وجود ViewController أو AppDelegate/SceneDelegate ينشئ نافذة.");
        return NO;
    }
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    root.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"إغلاق" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(closePresentedPreview:)];
    [presenter presentViewController:nav animated:YES completion:nil];
    return YES;
}

+ (void)closePresentedPreview:(UIBarButtonItem *)sender {
    UIViewController *top = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            for (UIWindow *window in ((UIWindowScene *)scene).windows)
                if (window.isKeyWindow) { top = window.rootViewController; break; }
        }
        if (top) break;
    }
    while (top.presentedViewController) top = top.presentedViewController;
    [top dismissViewControllerAnimated:YES completion:nil];
}

+ (BOOL)presentDylibPreviewAtPath:(NSString *)path
                             from:(UIViewController *)presenter
                            error:(NSError **)error {
    ZSPreviewHostViewController *host = [ZSPreviewHostViewController new];
    host.dylibPath = path;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:host];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [presenter presentViewController:nav animated:YES completion:^{
        // Load after the host window is key, so self-presenting menus
        // attach to the preview surface instead of Studio's own UI.
        NSError *loadError = nil;
        void *handle = [self loadDylibAtPath:path error:&loadError];
        if (!handle) {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"المعاينة"
                                 message:loadError.localizedDescription
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault
                                                    handler:^(__unused UIAlertAction *action) {
                [host dismissViewControllerAnimated:YES completion:nil];
            }]];
            [host presentViewController:alert animated:YES completion:nil];
            return;
        }
        host.handle = handle;
    }];
    return YES;
}

@end
