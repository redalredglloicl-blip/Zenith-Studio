#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const ZSRemotePatchDidChangeNotification;

// Data-only hotfix channel backed by Firebase Realtime Database.
//
// A patch may change translations, project templates, generated-app host
// assets, allowlisted settings/build options, and allowlisted generated
// Info.plist values. It cannot replace Zenith Studio's native executable,
// load a dylib/framework, or execute downloaded JavaScript inside Studio.
@interface ZSRemotePatch : NSObject

// Loads and validates the last cached patch synchronously, applies its
// registered defaults, then refreshes from Firebase when the throttle allows.
+ (void)loadCachedPatch;
+ (void)start;

// Manual refresh bypasses the launch/foreground throttle. The completion is
// called on the main queue. An invalid/offline response never replaces the
// currently cached patch.
+ (void)refreshWithCompletion:(void (^)(BOOL success, NSString *message))completion;

// Restores the previous cached patch, or the bundled data when there is no
// previous patch. The rolled-back version is suppressed until Firebase
// publishes a higher patchVersion.
+ (void)rollbackWithCompletion:(void (^)(BOOL success, NSString *message))completion;

+ (NSInteger)patchVersion;
+ (NSString *)statusTextEnglish:(BOOL)english;

+ (nullable NSString *)translationForText:(NSString *)text english:(BOOL)english;
+ (NSDictionary<NSString *, NSString *> *)templateFilesForType:(NSString *)type
                                                   displayName:(NSString *)displayName;
+ (nullable NSString *)assetNamed:(NSString *)name;
+ (NSDictionary<NSString *, id> *)settingsDefaults;
+ (NSDictionary<NSString *, id> *)buildSettings;
+ (NSDictionary<NSString *, id> *)generatedPlistOverrides;

@end

NS_ASSUME_NONNULL_END
