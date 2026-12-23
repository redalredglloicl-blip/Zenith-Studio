#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main queue whenever the Swift SDK state or download
/// progress changes (state, bytes, pause/resume, install, failure).
extern NSNotificationName const ZSSwiftSDKStateDidChangeNotification;

/// Manages the user-downloaded Apple iOS SDK used only for Swift projects.
///
/// The SDK is never shipped inside Zenith Studio. The user signs in with
/// their own Apple ID in a non-persistent web view; only Apple's
/// `ADCDownloadAuth` download cookie is read, it is kept in memory only,
/// and it is sent only to `download.developer.apple.com`. The pinned SDK
/// index (see Resources/SwiftSDK) says which byte ranges of Apple's Xcode
/// .xip hold the iPhoneOS SDK; those ranges are fetched, decoded
/// (pbzx/xz + odc cpio), verified per file with SHA-256, staged under
/// Application Support and swapped into place atomically. Completed
/// files and chunks are journaled on disk, so pause, leaving the screen,
/// leaving the app, or even force-quitting resumes from the persisted
/// point instead of restarting (after a force-quit the in-memory cookie
/// is gone, so the user signs in again before the resume continues).
@interface ZSSwiftSDKManager : NSObject
+ (instancetype)sharedManager;

/// Absolute path of the installed SDK, or nil when it is not downloaded.
@property (nonatomic, readonly, nullable) NSString *installedSDKPath;
@property (nonatomic, readonly) BOOL isInstalled;
/// YES while a download is running or suspended with the app; leaving
/// the download screen never cancels it.
@property (nonatomic, readonly) BOOL isDownloading;
@property (nonatomic, readonly) BOOL isPaused;
/// Exact byte counters for the pinned download (compressed ranges,
/// including the 16-byte pbzx headers between chunks of one run).
@property (nonatomic, readonly) long long totalDownloadBytes;
@property (nonatomic, readonly) long long downloadedBytes;
/// Measured receive rate of the current session; 0 until measurable.
@property (nonatomic, readonly) double bytesPerSecond;
/// Short localized status for the Settings row.
@property (nonatomic, readonly) NSString *statusText;
/// Localized failure text of the last attempt, if any.
@property (nonatomic, readonly, nullable) NSString *lastErrorText;

/// The «Swift SDK» download screen (status, MB counters, remaining,
/// ETA, pause/resume, safety text).
- (UIViewController *)downloadViewController;
/// Acknowledgements screen: AGPL text, Appwright NOTICE and the
/// third-party licenses bundled in Resources/ThirdPartyNotices.
- (UIViewController *)acknowledgementsViewController;
@end

/// Runs the in-process Swift frontend from the bundled ToolchainKit
/// framework (otc_frontend). `arguments` are the arguments that follow
/// `swift-frontend -frontend`. Returns the frontend exit code, or 127
/// when the framework or symbol is unavailable. Log output (stdout and
/// stderr of the frontend) is returned in `output`.
int ZSRunSwiftFrontend(NSArray<NSString *> *arguments, NSString * _Nullable * _Nullable output);
/// Runs the in-process Mach-O linker from ToolchainKit (otc_link) with
/// ld64-style arguments (no argv[0]). Returns the linker exit code, 126
/// when lld reported it cannot run again in this process, or 127 when
/// the framework or symbol is unavailable.
int ZSRunSwiftLinker(NSArray<NSString *> *arguments, NSString * _Nullable * _Nullable output);
/// NO once the in-process linker must not be invoked again in this
/// process; a Swift build then needs the app restarted first.
BOOL ZSSwiftLinkerCanRunAgain(void);
/// Bundled Swift resource dir inside ToolchainKit.framework
/// (`ResourceDir`), or nil when the framework is absent.
NSString * _Nullable ZSSwiftResourceDirPath(void);

NS_ASSUME_NONNULL_END
