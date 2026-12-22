#import "ZSCertificate.h"
#import <UIKit/UIKit.h>

static NSString *const ZSCertKeychainService = @"com.zenith.studio.certificate";
static NSString *const ZSCertKeychainAccount = @"p12-password";

static NSError *ZSCertError(NSString *message) {
    return [NSError errorWithDomain:@"ZenithStudio.Certificate" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"تعذر قراءة الشهادة."}];
}

@implementation ZSCertificateStore {
    NSDictionary *_provisionPlist;
    NSString *_certificateName;
    NSString *_teamIdentifier;
    NSDate *_expirationDate;
    BOOL _loaded;
}

+ (instancetype)sharedStore {
    static ZSCertificateStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [ZSCertificateStore new]; });
    return store;
}

- (NSString *)storeDirectory {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [base stringByAppendingPathComponent:@"ZenithStudioCertificate"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:@{NSFileProtectionKey: NSFileProtectionComplete}
                                                  error:nil];
    return dir;
}
- (NSString *)p12Path { return [[self storeDirectory] stringByAppendingPathComponent:@"certificate.p12"]; }
- (NSString *)provisionPath { return [[self storeDirectory] stringByAppendingPathComponent:@"provision.mobileprovision"]; }

- (BOOL)hasCertificate {
    NSFileManager *fm = NSFileManager.defaultManager;
    return [fm fileExistsAtPath:[self p12Path]] && [fm fileExistsAtPath:[self provisionPath]];
}

// MARK: - Keychain password (optional, may be empty)

- (NSString *)storedPassword {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: ZSCertKeychainService,
        (__bridge id)kSecAttrAccount: ZSCertKeychainAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) return @"";
    NSData *data = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}

- (void)storePassword:(NSString *)password {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: ZSCertKeychainService,
        (__bridge id)kSecAttrAccount: ZSCertKeychainAccount,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
    if (!password.length) return;
    NSMutableDictionary *item = [query mutableCopy];
    item[(__bridge id)kSecValueData] = [password dataUsingEncoding:NSUTF8StringEncoding];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)item, NULL);
}

// MARK: - Parsing

+ (NSDictionary *)parseProvisionData:(NSData *)data {
    if (!data.length) return nil;
    // A .mobileprovision is a CMS blob wrapping an XML plist.
    NSString *text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    NSRange start = [text rangeOfString:@"<?xml"];
    NSRange end = [text rangeOfString:@"</plist>"];
    if (start.location == NSNotFound || end.location == NSNotFound) return nil;
    NSString *plistText = [text substringWithRange:NSMakeRange(start.location, NSMaxRange(end) - start.location)];
    NSData *plistData = [plistText dataUsingEncoding:NSUTF8StringEncoding];
    id plist = [NSPropertyListSerialization propertyListWithData:plistData options:0 format:nil error:nil];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

+ (NSArray *)importP12Data:(NSData *)data password:(NSString *)password error:(NSError **)error {
    if (!data.length) {
        if (error) *error = ZSCertError(@"ملف الشهادة فارغ أو تعذر قراءته.");
        return nil;
    }
    NSDictionary *options = @{(__bridge id)kSecImportExportPassphrase: password ?: @""};
    CFArrayRef items = NULL;
    OSStatus status = SecPKCS12Import((__bridge CFDataRef)data, (__bridge CFDictionaryRef)options, &items);
    if (status != errSecSuccess || !items || CFArrayGetCount(items) == 0) {
        if (items) CFRelease(items);
        if (error) *error = ZSCertError(status == errSecAuthFailed
            ? @"كلمة مرور الشهادة غير صحيحة. إذا لم تكن للشهادة كلمة مرور، اترك الحقل فارغاً."
            : [NSString stringWithFormat:@"تعذر فتح ملف الشهادة (رمز %d). تأكد أنه ملف .p12 صحيح.", (int)status]);
        return nil;
    }
    return CFBridgingRelease(items);
}

- (void)reloadInfo {
    _loaded = YES;
    _provisionPlist = nil; _certificateName = nil; _teamIdentifier = nil; _expirationDate = nil;
    if (!self.hasCertificate) return;
    _provisionPlist = [ZSCertificateStore parseProvisionData:[NSData dataWithContentsOfFile:[self provisionPath]]];
    NSArray *teams = _provisionPlist[@"TeamIdentifier"];
    if ([teams isKindOfClass:NSArray.class] && [teams.firstObject isKindOfClass:NSString.class])
        _teamIdentifier = teams.firstObject;
    if ([_provisionPlist[@"ExpirationDate"] isKindOfClass:NSDate.class])
        _expirationDate = _provisionPlist[@"ExpirationDate"];
    // Certificate subject summary (best effort; never blocks use).
    NSError *error = nil;
    SecIdentityRef identity = [self copyIdentityWithError:&error];
    if (identity) {
        SecCertificateRef cert = NULL;
        if (SecIdentityCopyCertificate(identity, &cert) == errSecSuccess && cert) {
            CFStringRef summary = SecCertificateCopySubjectSummary(cert);
            if (summary) _certificateName = CFBridgingRelease(summary);
            CFRelease(cert);
        }
        CFRelease(identity);
    }
}

- (void)ensureLoaded { if (!_loaded) [self reloadInfo]; }
- (NSString *)certificateName { [self ensureLoaded]; return _certificateName; }
- (NSString *)teamIdentifier { [self ensureLoaded]; return _teamIdentifier; }
- (NSDate *)expirationDate { [self ensureLoaded]; return _expirationDate; }
- (NSString *)provisionName {
    [self ensureLoaded];
    id name = _provisionPlist[@"Name"];
    return [name isKindOfClass:NSString.class] ? name : nil;
}
- (NSString *)provisionAppIdentifier {
    [self ensureLoaded];
    id appID = _provisionPlist[@"Entitlements"][@"application-identifier"];
    return [appID isKindOfClass:NSString.class] ? appID : nil;
}
- (BOOL)isExpired {
    NSDate *expiry = self.expirationDate;
    return expiry && [expiry compare:NSDate.date] == NSOrderedAscending;
}
- (NSDictionary *)provisionEntitlements {
    [self ensureLoaded];
    id entitlements = _provisionPlist[@"Entitlements"];
    return [entitlements isKindOfClass:NSDictionary.class] ? entitlements : @{};
}
- (NSData *)provisionData {
    return self.hasCertificate ? [NSData dataWithContentsOfFile:[self provisionPath]] : nil;
}

// MARK: - Import / delete (copy only; originals untouched)

- (BOOL)importP12AtURL:(NSURL *)p12URL provisionAtURL:(NSURL *)provisionURL
              password:(NSString *)password error:(NSError **)error {
    // Read-only access to the picked files; we store our own copy.
    NSData *p12Data = [NSData dataWithContentsOfURL:p12URL];
    NSData *provisionData = [NSData dataWithContentsOfURL:provisionURL];
    if (!p12Data.length) { if (error) *error = ZSCertError(@"تعذر قراءة ملف الشهادة .p12."); return NO; }
    if (!provisionData.length) { if (error) *error = ZSCertError(@"تعذر قراءة ملف التوفير .mobileprovision."); return NO; }
    // Validate before replacing anything already imported.
    if (![ZSCertificateStore importP12Data:p12Data password:password error:error]) return NO;
    if (![ZSCertificateStore parseProvisionData:provisionData]) {
        if (error) *error = ZSCertError(@"ملف التوفير غير صالح. تأكد أنه ملف .mobileprovision صحيح.");
        return NO;
    }
    NSDictionary *attrs = @{NSFileProtectionKey: NSFileProtectionComplete};
    if (![p12Data writeToFile:[self p12Path] options:NSDataWritingAtomic error:error]) return NO;
    if (![provisionData writeToFile:[self provisionPath] options:NSDataWritingAtomic error:error]) return NO;
    [NSFileManager.defaultManager setAttributes:attrs ofItemAtPath:[self p12Path] error:nil];
    [NSFileManager.defaultManager setAttributes:attrs ofItemAtPath:[self provisionPath] error:nil];
    [self storePassword:password ?: @""];
    [self reloadInfo];
    return YES;
}

- (void)deleteCertificate {
    // Only Studio's imported copy and its Keychain password are removed.
    [NSFileManager.defaultManager removeItemAtPath:[self p12Path] error:nil];
    [NSFileManager.defaultManager removeItemAtPath:[self provisionPath] error:nil];
    [self storePassword:@""];
    [self reloadInfo];
}

// MARK: - Identity for signing

- (SecIdentityRef)copyIdentityWithError:(NSError **)error {
    if (!self.hasCertificate) {
        if (error) *error = ZSCertError(@"لا توجد شهادة مستوردة. أضف الشهادة من الإعدادات أولاً.");
        return NULL;
    }
    NSData *data = [NSData dataWithContentsOfFile:[self p12Path]];
    NSArray *items = [ZSCertificateStore importP12Data:data password:[self storedPassword] error:error];
    if (!items.count) return NULL;
    SecIdentityRef identity = (__bridge SecIdentityRef)items.firstObject[(__bridge id)kSecImportItemIdentity];
    if (!identity) {
        if (error) *error = ZSCertError(@"ملف الشهادة لا يحتوي مفتاحاً خاصاً صالحاً للتوقيع.");
        return NULL;
    }
    return (SecIdentityRef)CFRetain(identity);
}

- (NSArray<NSData *> *)certificateChainDERWithError:(NSError **)error {
    if (!self.hasCertificate) {
        if (error) *error = ZSCertError(@"لا توجد شهادة مستوردة. أضف الشهادة من الإعدادات أولاً.");
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:[self p12Path]];
    NSArray *items = [ZSCertificateStore importP12Data:data password:[self storedPassword] error:error];
    if (!items.count) return nil;
    NSDictionary *item = items.firstObject;
    NSMutableArray<NSData *> *chain = [NSMutableArray array];
    SecIdentityRef identity = (__bridge SecIdentityRef)item[(__bridge id)kSecImportItemIdentity];
    SecCertificateRef leaf = NULL;
    if (identity && SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess && leaf) {
        [chain addObject:CFBridgingRelease(SecCertificateCopyData(leaf))];
        CFRelease(leaf);
    }
    // Intermediates from the import trust chain when present.
    if (chain.count == 1) {
        SecTrustRef trust = (__bridge SecTrustRef)item[(__bridge id)kSecImportItemTrust];
        if (trust) {
            NSArray *certs = CFBridgingRelease(SecTrustCopyCertificateChain(trust));
            for (id entry in certs ?: @[]) {
                SecCertificateRef cert = (__bridge SecCertificateRef)entry;
                NSData *der = CFBridgingRelease(SecCertificateCopyData(cert));
                if (der && ![chain containsObject:der]) [chain addObject:der];
            }
        }
    }
    if (!chain.count) {
        if (error) *error = ZSCertError(@"تعذر استخراج الشهادة من ملف .p12.");
        return nil;
    }
    return chain;
}

@end
