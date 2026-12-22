#import "ZSInstall.h"
#import <WebKit/WebKit.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#include <string.h>

// Minimal local HTTP server: serves the signed IPA and a redirect page.
// One file, GET/HEAD only, stays alive until the next install replaces it.
@interface ZSInstallServer : NSObject
@property (nonatomic, copy) NSString *ipaPath;
@property (nonatomic, copy) NSString *redirectURL;
@property (nonatomic) int listenSocket;
@property (nonatomic) uint16_t port;
- (BOOL)start;
- (void)stop;
@end

@interface UIViewController (ZSInstallClose)
- (void)closeInstallPage;
@end

@implementation UIViewController (ZSInstallClose)
- (void)closeInstallPage { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@implementation ZSInstallServer

- (BOOL)start {
    [self stop];
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) return NO;
    int yes = 1;
    setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    if (bind(sock, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(sock, 8) != 0) {
        close(sock);
        return NO;
    }
    socklen_t len = sizeof(addr);
    getsockname(sock, (struct sockaddr *)&addr, &len);
    self.port = ntohs(addr.sin_port);
    self.listenSocket = sock;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [weakSelf serveLoop];
    });
    return YES;
}

- (void)stop {
    if (self.listenSocket > 0) {
        shutdown(self.listenSocket, SHUT_RDWR);
        close(self.listenSocket);
        self.listenSocket = 0;
    }
}

- (void)serveLoop {
    while (self.listenSocket > 0) {
        int client = accept(self.listenSocket, NULL, NULL);
        if (client < 0) break;
        @autoreleasepool { [self handleClient:client]; }
        close(client);
    }
}

- (void)sendAll:(const void *)bytes length:(size_t)length to:(int)client {
    const uint8_t *p = bytes;
    while (length > 0) {
        ssize_t sent = send(client, p, length, 0);
        if (sent <= 0) return;
        p += sent;
        length -= (size_t)sent;
    }
}

- (void)handleClient:(int)client {
    char buffer[4096];
    ssize_t received = recv(client, buffer, sizeof(buffer) - 1, 0);
    if (received <= 0) return;
    buffer[received] = 0;
    NSString *request = [NSString stringWithUTF8String:buffer] ?: @"";
    BOOL headOnly = [request hasPrefix:@"HEAD "];
    if ([request containsString:@" /app.ipa"]) {
        NSData *data = [NSData dataWithContentsOfFile:self.ipaPath];
        if (!data) {
            const char *notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
            [self sendAll:notFound length:strlen(notFound) to:client];
            return;
        }
        NSString *header = [NSString stringWithFormat:
            @"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
            (unsigned long)data.length];
        [self sendAll:header.UTF8String length:strlen(header.UTF8String) to:client];
        if (!headOnly) [self sendAll:data.bytes length:data.length to:client];
        return;
    }
    // Redirect page: Safari/WebView handing itms-services to iOS.
    NSString *page = [NSString stringWithFormat:
        @"<html><head><meta charset=\"utf-8\"></head><body>"
        @"<script>window.location.replace(\"%@\");</script>"
        @"</body></html>", self.redirectURL ?: @""];
    NSData *body = [page dataUsingEncoding:NSUTF8StringEncoding];
    NSString *header = [NSString stringWithFormat:
        @"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
        (unsigned long)body.length];
    [self sendAll:header.UTF8String length:strlen(header.UTF8String) to:client];
    if (!headOnly) [self sendAll:body.bytes length:body.length to:client];
}

@end

@implementation ZSInstall

+ (ZSInstallServer *)sharedServer {
    static ZSInstallServer *server;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ server = [ZSInstallServer new]; });
    return server;
}

+ (NSString *)escape:(NSString *)value {
    // Strict unreserved-only encoding. URLQueryAllowedCharacterSet
    // leaves &, = and ? untouched, which truncates the nested
    // manifest URL inside itms-services://...&url=<manifest> at the
    // first & and breaks the install before it starts.
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._~"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
}

+ (void)presentInstallForSignedIPAAtPath:(NSString *)ipaPath
                                bundleID:(NSString *)bundleID
                                 version:(NSString *)version
                                    name:(NSString *)name
                                    from:(UIViewController *)presenter {
    ZSInstallServer *server = [self sharedServer];
    server.ipaPath = ipaPath;
    if (![server start]) {
        [self presentShareForIPAAtPath:ipaPath from:presenter
                               message:@"تعذر بدء خادم التثبيت المحلي. الـIPA الموقّع محفوظ ويمكن مشاركته أو حفظه."];
        return;
    }
    NSString *fetchURL = [NSString stringWithFormat:@"http://127.0.0.1:%u/app.ipa", server.port];
    NSString *manifestURL = [NSString stringWithFormat:
        @"https://api.palera.in/genPlist?bundleid=%@&name=%@&version=%@&fetchurl=%@",
        [self escape:bundleID], [self escape:name ?: bundleID],
        [self escape:version ?: @"1.0"], [self escape:fetchURL]];
    NSString *itmsURL = [NSString stringWithFormat:
        @"itms-services://?action=download-manifest&url=%@", [self escape:manifestURL]];
    server.redirectURL = itmsURL;

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"توقيع وتثبيت"
                         message:@"وُقّع التطبيق داخل الستوديو بشهادتك، وبقي ملف IPA على جهازك يُقدَّم من خادم محلي. بيان التثبيت يُنشأ عبر خادم وسيط عام كما في وضع التثبيت شبه المحلي، ولا يصل إليه ملف IPA ولا الشهادة. إذا لم يبدأ التثبيت، شارك ملف IPA الموقّع من هنا واحفظه."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak UIViewController *weakPresenter = presenter;
    [alert addAction:[UIAlertAction actionWithTitle:@"بدء التثبيت" style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        NSURL *url = [NSURL URLWithString:itmsURL];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
            if (success) return;
            // iOS refused the direct scheme open: route through a web
            // view redirect page served locally, as semi-local installers do.
            UIViewController *host = weakPresenter;
            if (!host) return;
            UIViewController *page = [UIViewController new];
            page.title = @"تثبيت";
            WKWebView *web = [[WKWebView alloc] initWithFrame:host.view.bounds];
            web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [page.view addSubview:web];
            page.navigationItem.leftBarButtonItem =
                [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                              target:page action:@selector(closeInstallPage)];
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
            [host presentViewController:nav animated:YES completion:^{
                NSString *local = [NSString stringWithFormat:@"http://127.0.0.1:%u/install", server.port];
                [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:local]]];
            }];
        }];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"مشاركة IPA الموقّع" style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        [self presentShareForIPAAtPath:ipaPath from:weakPresenter message:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

+ (void)presentShareForIPAAtPath:(NSString *)ipaPath from:(UIViewController *)presenter message:(NSString *)message {
    if (!presenter) return;
    if (message) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"توقيع وتثبيت"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"مشاركة IPA الموقّع" style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            [self presentShareForIPAAtPath:ipaPath from:presenter message:nil];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:ipaPath]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = presenter.view;
    share.popoverPresentationController.sourceRect = presenter.view.bounds;
    [presenter presentViewController:share animated:YES completion:nil];
}

@end
