#import <Foundation/Foundation.h>
#import <Security/Security.h>

NS_ASSUME_NONNULL_BEGIN

// Certificate store for Zenith Studio preview/signing.
//
// The user imports a COPY of his .p12 and .mobileprovision once in
// Settings. The originals are never modified, moved, or deleted, nothing
// is sent anywhere, and no Apple/provider service is contacted. The copy
// lives in app-private storage with file protection; the optional p12
// password lives in the Keychain. Signing happens locally only.
@interface ZSCertificateStore : NSObject

+ (instancetype)sharedStore;

// YES when both files are imported (password may be empty).
@property (nonatomic, readonly) BOOL hasCertificate;
// Display info parsed from the imported copy; nil values when absent.
@property (nonatomic, readonly, nullable) NSString *certificateName;
@property (nonatomic, readonly, nullable) NSString *teamIdentifier;
@property (nonatomic, readonly, nullable) NSDate *expirationDate;
@property (nonatomic, readonly, nullable) NSString *provisionName;
@property (nonatomic, readonly, nullable) NSString *provisionAppIdentifier;
@property (nonatomic, readonly) BOOL isExpired;

// Import copies of the two files. The password may be empty/nil for a
// passwordless p12. Validates the p12 opens with the password and the
// provision parses before replacing any previously imported copy.
// The source files are only read.
- (BOOL)importP12AtURL:(NSURL *)p12URL
       provisionAtURL:(NSURL *)provisionURL
             password:(nullable NSString *)password
                error:(NSError **)error;

// Removes only Studio's imported copy and the Keychain password.
- (void)deleteCertificate;

// Loads the signing identity (private key + certificate) from the copy.
// Caller must CFRelease the returned identity.
- (nullable SecIdentityRef)copyIdentityWithError:(NSError **)error CF_RETURNS_RETAINED;
// DER chain: leaf first, then intermediates found in the p12/trust.
- (nullable NSArray<NSData *> *)certificateChainDERWithError:(NSError **)error;
// Entitlements dictionary from the provision (may be empty).
- (NSDictionary *)provisionEntitlements;
// Raw imported provision data, for embedding into a signed app bundle.
- (nullable NSData *)provisionData;

@end

NS_ASSUME_NONNULL_END
