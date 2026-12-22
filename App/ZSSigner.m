#import "ZSSigner.h"
#import "ZSCertificate.h"
#import "ZSSigningCore.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>

// Bridges the portable signing core (ZSSigningCore.c) to the imported
// certificate: identity/private key and chain come from the Security
// framework, signing is RSA PKCS#1 v1.5 + SHA-256 via
// SecKeyCreateSignature. Everything is local: no network, no contact
// with Apple or the certificate provider, and the user's original
// .p12/.mobileprovision files are never touched (only Studio's own
// imported copies are read).

static NSError *ZSSignerError(NSString *message) {
    return [NSError errorWithDomain:@"ZenithStudioSigner" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// Minimal DER walk of the leaf certificate to extract the issuer Name
// (full DER) and serial number content bytes for CMS signerInfo.
static BOOL ZSDERReadLength(const uint8_t *bytes, size_t len, size_t *offset, size_t *outLength) {
    if (*offset >= len) return NO;
    uint8_t first = bytes[(*offset)++];
    if (first < 0x80) { *outLength = first; return YES; }
    size_t count = first & 0x7F;
    if (count == 0 || count > 4 || *offset + count > len) return NO;
    size_t value = 0;
    for (size_t i = 0; i < count; i++) value = (value << 8) | bytes[(*offset)++];
    *outLength = value;
    return YES;
}

static BOOL ZSDERReadTLV(const uint8_t *bytes, size_t len, size_t *offset,
                         uint8_t *tag, size_t *contentOffset, size_t *contentLength) {
    if (*offset >= len) return NO;
    *tag = bytes[(*offset)++];
    if (!ZSDERReadLength(bytes, len, offset, contentLength)) return NO;
    *contentOffset = *offset;
    if (*contentOffset + *contentLength > len) return NO;
    *offset = *contentOffset + *contentLength;
    return YES;
}

static BOOL ZSLeafIssuerAndSerial(NSData *leafDER, NSData **issuerDER, NSData **serial) {
    const uint8_t *bytes = leafDER.bytes;
    size_t len = leafDER.length, offset = 0;
    uint8_t tag; size_t content, contentLen;
    // Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm, signature }
    if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen) || tag != 0x30) return NO;
    offset = content;
    // TBSCertificate ::= SEQUENCE { version [0] EXPLICIT optional,
    //   serialNumber INTEGER, signature, issuer Name, ... }
    if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen) || tag != 0x30) return NO;
    offset = content;
    size_t fieldStart = offset;
    if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen)) return NO;
    if (tag == 0xA0) { // explicit version; next field is the serial
        fieldStart = offset;
        if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen)) return NO;
    }
    if (tag != 0x02) return NO; // serial INTEGER
    *serial = [leafDER subdataWithRange:NSMakeRange(content, contentLen)];
    (void)fieldStart;
    // signature AlgorithmIdentifier
    if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen) || tag != 0x30) return NO;
    // issuer Name: keep the complete DER
    size_t issuerStart = offset;
    if (!ZSDERReadTLV(bytes, len, &offset, &tag, &content, &contentLen) || tag != 0x30) return NO;
    *issuerDER = [leafDER subdataWithRange:NSMakeRange(issuerStart, offset - issuerStart)];
    return YES;
}

typedef struct {
    SecKeyRef privateKey;
} ZSSignContext;

static int ZSSignCallback(void *ctx, const uint8_t *data, size_t len,
                          uint8_t *sig, size_t *sig_len) {
    ZSSignContext *context = (ZSSignContext *)ctx;
    NSData *input = [NSData dataWithBytes:data length:len];
    CFErrorRef error = NULL;
    CFDataRef signature = SecKeyCreateSignature(
        context->privateKey,
        kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
        (__bridge CFDataRef)input, &error);
    if (!signature) {
        if (error) CFRelease(error);
        return 1;
    }
    size_t signatureLength = CFDataGetLength(signature);
    if (signatureLength > *sig_len) {
        CFRelease(signature);
        return 1;
    }
    memcpy(sig, CFDataGetBytePtr(signature), signatureLength);
    *sig_len = signatureLength;
    CFRelease(signature);
    return 0;
}

// Designated requirement, Apple form:
//   identifier "<ident>" and anchor apple generic
//   and certificate leaf[subject.OU] = "<team>"
// Requirement expression opcodes from <kern/cs_blobs.h>.
static void ZSAppendBE32(NSMutableData *data, uint32_t value) {
    uint32_t be = htonl(value);
    [data appendBytes:&be length:4];
}

static void ZSAppendRequirementData(NSMutableData *data, NSString *string) {
    NSData *bytes = [string dataUsingEncoding:NSUTF8StringEncoding];
    ZSAppendBE32(data, (uint32_t)bytes.length);
    [data appendData:bytes];
    while (data.length % 4) { uint8_t zero = 0; [data appendBytes:&zero length:1]; }
}

static NSData *ZSDesignatedRequirements(NSString *ident, NSString *teamID) {
    if (!ident.length || !teamID.length) return nil;
    NSMutableData *expr = [NSMutableData data];
    ZSAppendBE32(expr, 2);            // opIdent
    ZSAppendRequirementData(expr, ident);
    ZSAppendBE32(expr, 15);           // opAppleGenericAnchor
    ZSAppendBE32(expr, 6);            // opAnd
    ZSAppendBE32(expr, 11);           // opCertField
    ZSAppendBE32(expr, 0);            // leaf slot
    ZSAppendRequirementData(expr, @"subject.OU");
    ZSAppendBE32(expr, 1);            // matchEqual
    ZSAppendRequirementData(expr, teamID);
    ZSAppendBE32(expr, 6);            // opAnd

    NSMutableData *requirement = [NSMutableData data];
    ZSAppendBE32(requirement, 0xFADE0C00); // CSMAGIC_REQUIREMENT
    ZSAppendBE32(requirement, (uint32_t)(12 + expr.length));
    ZSAppendBE32(requirement, 1);          // exprForm
    [requirement appendData:expr];

    NSMutableData *blob = [NSMutableData data];
    ZSAppendBE32(blob, 0xFADE0C01);        // CSMAGIC_REQUIREMENTS
    ZSAppendBE32(blob, (uint32_t)(12 + 8 + requirement.length));
    ZSAppendBE32(blob, 1);                 // count
    ZSAppendBE32(blob, 3);                 // kSecDesignatedRequirementType
    ZSAppendBE32(blob, 20);                // offset of requirement
    [blob appendData:requirement];
    return blob;
}


// DER entitlements (special slot -7). Since iOS 15 the system checks
// for DER-embedded entitlements on apps that carry entitlements;
// a signature with XML entitlements (slot -5) but a zero -7 slot can
// be rejected at install/launch. Encoding follows Apple's plist DER
// form: dict = SET of SEQUENCE { UTF8String key, value }, array =
// SEQUENCE of values, string = UTF8String, bool = BOOLEAN,
// number = INTEGER. Returns nil for unsupported value types so the
// caller fails loudly instead of shipping a half-signed app.
static void ZSDERAppendLength(NSMutableData *data, NSUInteger length) {
    if (length < 128) {
        uint8_t byte = (uint8_t)length;
        [data appendBytes:&byte length:1];
        return;
    }
    uint8_t bytes[8];
    int count = 0;
    NSUInteger value = length;
    while (value) { bytes[count++] = (uint8_t)(value & 0xff); value >>= 8; }
    uint8_t header = (uint8_t)(0x80 | count);
    [data appendBytes:&header length:1];
    for (int i = count - 1; i >= 0; i--) [data appendBytes:&bytes[i] length:1];
}

static NSData *ZSDEREncodeValue(id value);

static NSData *ZSDERWrap(uint8_t tag, NSData *content) {
    NSMutableData *data = [NSMutableData dataWithBytes:&tag length:1];
    ZSDERAppendLength(data, content.length);
    [data appendData:content];
    return data;
}

static NSData *ZSDEREncodeValue(id value) {
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableArray<NSData *> *entries = [NSMutableArray array];
        for (id key in (NSDictionary *)value) {
            if (![key isKindOfClass:NSString.class]) return nil;
            NSData *encodedKey = ZSDEREncodeValue(key);
            NSData *encodedValue = ZSDEREncodeValue(((NSDictionary *)value)[key]);
            if (!encodedKey || !encodedValue) return nil;
            NSMutableData *entry = [NSMutableData data];
            [entry appendData:encodedKey];
            [entry appendData:encodedValue];
            [entries addObject:ZSDERWrap(0x30, entry)]; // SEQUENCE
        }
        // DER SET OF: entries sorted by their encoded bytes.
        [entries sortUsingComparator:^NSComparisonResult(NSData *a, NSData *b) {
            NSUInteger shared = MIN(a.length, b.length);
            int order = memcmp(a.bytes, b.bytes, shared);
            if (order) return order < 0 ? NSOrderedAscending : NSOrderedDescending;
            return a.length < b.length ? NSOrderedAscending
                 : a.length > b.length ? NSOrderedDescending : NSOrderedSame;
        }];
        NSMutableData *content = [NSMutableData data];
        for (NSData *entry in entries) [content appendData:entry];
        return ZSDERWrap(0x31, content); // SET
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableData *content = [NSMutableData data];
        for (id item in (NSArray *)value) {
            NSData *encoded = ZSDEREncodeValue(item);
            if (!encoded) return nil;
            [content appendData:encoded];
        }
        return ZSDERWrap(0x30, content); // SEQUENCE
    }
    if ([value isKindOfClass:NSString.class]) {
        return ZSDERWrap(0x0c, [(NSString *)value dataUsingEncoding:NSUTF8StringEncoding]);
    }
    if ([value isKindOfClass:NSNumber.class]) {
        NSNumber *number = value;
        if (CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID()) {
            uint8_t byte = number.boolValue ? 1 : 0;
            return ZSDERWrap(0x01, [NSData dataWithBytes:&byte length:1]); // BOOLEAN
        }
        if (strcmp(number.objCType, @encode(double)) == 0 ||
            strcmp(number.objCType, @encode(float)) == 0) return nil;
        int64_t integer = number.longLongValue;
        uint8_t bytes[8];
        int count = 0;
        uint64_t bits = (uint64_t)integer;
        do { bytes[count++] = (uint8_t)(bits & 0xff); bits >>= 8; } while (bits);
        // Trim redundant sign-extension bytes, keep the sign bit clear
        // for positive values.
        while (count > 1) {
            uint8_t top = bytes[count - 1], next = bytes[count - 2];
            if ((top == 0x00 && !(next & 0x80)) || (top == 0xff && (next & 0x80))) count--;
            else break;
        }
        NSMutableData *content = [NSMutableData data];
        if (integer >= 0 && (bytes[count - 1] & 0x80)) {
            uint8_t zero = 0;
            [content appendBytes:&zero length:1];
        }
        for (int i = count - 1; i >= 0; i--) [content appendBytes:&bytes[i] length:1];
        return ZSDERWrap(0x02, content); // INTEGER
    }
    if ([value isKindOfClass:NSData.class]) {
        return ZSDERWrap(0x04, value); // OCTET STRING
    }
    return nil;
}

@interface ZSSigner ()
+ (BOOL)signMachOAtPath:(NSString *)path
                  ident:(NSString *)ident
           entitlements:(NSDictionary *)entitlements
          infoPlistData:(NSData *)infoPlistData
          codeResources:(NSData *)codeResources
    designatedRequirement:(BOOL)designatedRequirement
                  error:(NSError **)error;
@end

@implementation ZSSigner

+ (BOOL)signMachOAtPath:(NSString *)path
                  ident:(NSString *)ident
           entitlements:(NSDictionary *)entitlements
          infoPlistData:(NSData *)infoPlistData
                  error:(NSError **)error {
    return [self signMachOAtPath:path ident:ident entitlements:entitlements
                   infoPlistData:infoPlistData codeResources:nil
           designatedRequirement:NO error:error];
}

+ (BOOL)signMachOAtPath:(NSString *)path
                  ident:(NSString *)ident
           entitlements:(NSDictionary *)entitlements
          infoPlistData:(NSData *)infoPlistData
          codeResources:(NSData *)codeResources
    designatedRequirement:(BOOL)designatedRequirement
                  error:(NSError **)error {
    ZSCertificateStore *store = ZSCertificateStore.sharedStore;
    if (!store.hasCertificate) {
        if (error) *error = ZSSignerError(@"لا توجد شهادة مستوردة. أضف الشهادة من الإعدادات أولاً.");
        return NO;
    }
    if (store.isExpired) {
        if (error) *error = ZSSignerError(@"الشهادة المستوردة منتهية. استبدلها من الإعدادات.");
        return NO;
    }
    NSError *identityError = nil;
    SecIdentityRef identity = [store copyIdentityWithError:&identityError];
    if (!identity) {
        if (error) *error = identityError ?: ZSSignerError(@"تعذر فتح الشهادة المستوردة.");
        return NO;
    }
    SecKeyRef privateKey = NULL;
    OSStatus status = SecIdentityCopyPrivateKey(identity, &privateKey);
    CFRelease(identity);
    if (status != errSecSuccess || !privateKey) {
        if (error) *error = ZSSignerError(@"تعذر قراءة المفتاح الخاص من الشهادة المستوردة.");
        return NO;
    }
    NSArray<NSData *> *chain = [store certificateChainDERWithError:&identityError];
    if (!chain.count) {
        CFRelease(privateKey);
        if (error) *error = identityError ?: ZSSignerError(@"تعذر قراءة سلسلة الشهادة المستوردة.");
        return NO;
    }
    NSData *issuerDER = nil, *serial = nil;
    if (!ZSLeafIssuerAndSerial(chain.firstObject, &issuerDER, &serial)) {
        CFRelease(privateKey);
        if (error) *error = ZSSignerError(@"تعذر قراءة بيانات الشهادة المستوردة.");
        return NO;
    }
    NSData *input = [NSData dataWithContentsOfFile:path];
    if (!input.length) {
        CFRelease(privateKey);
        if (error) *error = ZSSignerError([NSString stringWithFormat:@"تعذر قراءة الملف المراد توقيعه: %@", path.lastPathComponent]);
        return NO;
    }
    NSData *entitlementsXML = nil;
    NSData *entitlementsDER = nil;
    if (entitlements.count) {
        entitlementsDER = ZSDEREncodeValue(entitlements);
        if (!entitlementsDER) {
            CFRelease(privateKey);
            if (error) *error = ZSSignerError(@"تعذر تجهيز صلاحيات التوقيع بصيغة DER من ملف التوفير.");
            return NO;
        }
        entitlementsXML = [NSPropertyListSerialization
            dataWithPropertyList:entitlements
                          format:NSPropertyListXMLFormat_v1_0
                         options:0 error:&identityError];
        if (!entitlementsXML) {
            CFRelease(privateKey);
            if (error) *error = ZSSignerError(@"تعذر تجهيز صلاحيات التوقيع من ملف التوفير.");
            return NO;
        }
    }
    NSString *teamID = store.teamIdentifier ?: @"";
    NSData *requirements = designatedRequirement
        ? ZSDesignatedRequirements(ident, teamID) : nil;

    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    formatter.dateFormat = @"yyMMddHHmmss'Z'";
    NSString *signingTime = [formatter stringFromDate:[NSDate date]];

    zs_slice *certificates = calloc(chain.count, sizeof(zs_slice));
    for (NSUInteger i = 0; i < chain.count; i++) {
        certificates[i].data = chain[i].bytes;
        certificates[i].len = chain[i].length;
    }
    ZSSignContext context = { .privateKey = privateKey };
    zs_sign_options options = {0};
    options.ident = ident.UTF8String;
    options.team_id = teamID.length ? teamID.UTF8String : NULL;
    options.entitlements_xml = (zs_slice){ entitlementsXML.bytes, entitlementsXML.length };
    options.entitlements_der = (zs_slice){ entitlementsDER.bytes, entitlementsDER.length };
    options.info_plist = (zs_slice){ infoPlistData.bytes, infoPlistData.length };
    options.code_resources = (zs_slice){ codeResources.bytes, codeResources.length };
    options.requirements_blob = (zs_slice){ requirements.bytes, requirements.length };
    options.certificates = certificates;
    options.certificate_count = chain.count;
    options.issuer_name_der = (zs_slice){ issuerDER.bytes, issuerDER.length };
    options.serial_number = (zs_slice){ serial.bytes, serial.length };
    options.signing_time_utc = signingTime.UTF8String;
    options.sign = ZSSignCallback;
    options.sign_ctx = &context;

    zs_sign_result result;
    char errbuf[256] = {0};
    zs_error signError = zs_sign_macho(input.bytes, input.length, &options,
                                       &result, errbuf, sizeof(errbuf));
    free(certificates);
    CFRelease(privateKey);
    if (signError != ZS_OK) {
        if (error) *error = ZSSignerError([NSString stringWithFormat:
            @"تعذر توقيع %@: %s", path.lastPathComponent,
            errbuf[0] ? errbuf : zs_strerror(signError)]);
        return NO;
    }
    NSData *signedData = [NSData dataWithBytes:result.data length:result.len];
    zs_sign_result_free(&result);
    NSError *writeError = nil;
    if (![signedData writeToFile:path options:NSDataWritingAtomic error:&writeError]) {
        if (error) *error = writeError;
        return NO;
    }
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755}
                                   ofItemAtPath:path error:nil];
    return YES;
}

// CodeResources with SHA-1 + SHA-256 per file, mirroring the shape
// Studio already writes for unsigned IPAs.
+ (NSData *)codeResourcesForBundleAtPath:(NSString *)bundlePath
                          executableName:(NSString *)executableName {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    NSMutableDictionary *files2 = [NSMutableDictionary dictionary];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:bundlePath];
    for (NSString *relative in enumerator) {
        if ([relative isEqual:executableName] ||
            [relative hasPrefix:@"_CodeSignature/"] ||
            [relative isEqual:@"embedded.mobileprovision"] ||
            [relative isEqual:@"Info.plist"]) continue;
        NSString *full = [bundlePath stringByAppendingPathComponent:relative];
        BOOL isDirectory = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDirectory] || isDirectory) continue;
        // Nested bundles carry their own CodeResources; seal the
        // directory itself through their signature, not file hashes.
        if ([relative containsString:@".app/"] || [relative containsString:@".appex/"] ||
            [relative containsString:@".framework/"]) continue;
        NSData *data = [NSData dataWithContentsOfFile:full];
        if (!data) continue;
        uint8_t sha1[CC_SHA1_DIGEST_LENGTH];
        CC_SHA1(data.bytes, (CC_LONG)data.length, sha1);
        files[relative] = [NSData dataWithBytes:sha1 length:sizeof(sha1)];
        uint8_t sha256[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(data.bytes, (CC_LONG)data.length, sha256);
        files2[relative] = @{@"hash": [NSData dataWithBytes:sha256 length:sizeof(sha256)]};
    }
    NSDictionary *resources = @{
        @"files": files,
        @"files2": files2,
        @"rules": @{@".*": @YES, @"^Info\\.plist$": @{@"omit": @YES, @"weight": @10},
                    @"^embedded\\.mobileprovision$": @{@"omit": @YES, @"weight": @20}},
        @"rules2": @{@".*": @YES, @"^Info\\.plist$": @{@"omit": @YES, @"weight": @10},
                     @"^embedded\\.mobileprovision$": @{@"omit": @YES, @"weight": @20},
                     @"^(Frameworks|PlugIns)/": @{@"weight": @10}},
    };
    return [NSPropertyListSerialization dataWithPropertyList:resources
                                                      format:NSPropertyListXMLFormat_v1_0
                                                     options:0 error:nil];
}

+ (NSDictionary *)entitlementsForBundleID:(NSString *)bundleID {
    ZSCertificateStore *store = ZSCertificateStore.sharedStore;
    NSMutableDictionary *entitlements =
        [(store.provisionEntitlements ?: @{}) mutableCopy];
    NSString *teamID = store.teamIdentifier ?: @"";
    NSString *appID = teamID.length && bundleID.length
        ? [NSString stringWithFormat:@"%@.%@", teamID, bundleID] : bundleID;
    if (appID.length) entitlements[@"application-identifier"] = appID;
    if (teamID.length) {
        entitlements[@"com.apple.developer.team-identifier"] = teamID;
        id groups = entitlements[@"keychain-access-groups"];
        if ([groups isKindOfClass:NSArray.class]) {
            NSMutableArray *fixed = [NSMutableArray array];
            for (NSString *group in groups) {
                if ([group containsString:@"*"] && appID.length) [fixed addObject:appID];
                else [fixed addObject:group];
            }
            entitlements[@"keychain-access-groups"] = fixed;
        }
    }
    return entitlements;
}

+ (BOOL)signBundleAtPath:(NSString *)bundlePath
           isMainBundle:(BOOL)isMainBundle
                  error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
        [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *executableName = info[@"CFBundleExecutable"];
    NSString *bundleID = info[@"CFBundleIdentifier"] ?: bundlePath.lastPathComponent;
    if (!executableName.length) {
        if (error) *error = ZSSignerError([NSString stringWithFormat:
            @"لا يوجد ملف تنفيذي في الحزمة: %@", bundlePath.lastPathComponent]);
        return NO;
    }

    // Nested code first: dylibs, frameworks, extensions.
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:bundlePath];
    NSMutableArray<NSString *> *nestedBundles = [NSMutableArray array];
    NSMutableArray<NSString *> *dylibs = [NSMutableArray array];
    for (NSString *relative in enumerator) {
        NSString *full = [bundlePath stringByAppendingPathComponent:relative];
        BOOL isDirectory = NO;
        [fm fileExistsAtPath:full isDirectory:&isDirectory];
        NSString *extension = relative.pathExtension.lowercaseString;
        if (isDirectory && ([extension isEqual:@"framework"] ||
                            [extension isEqual:@"appex"] ||
                            [extension isEqual:@"app"])) {
            [nestedBundles addObject:full];
            [enumerator skipDescendants];
        } else if (!isDirectory && [extension isEqual:@"dylib"]) {
            [dylibs addObject:full];
        }
    }
    for (NSString *nested in nestedBundles) {
        if (![self signBundleAtPath:nested isMainBundle:NO error:error]) return NO;
    }
    for (NSString *dylib in dylibs) {
        if (![self signMachOAtPath:dylib ident:dylib.lastPathComponent
                      entitlements:nil infoPlistData:nil error:error]) return NO;
    }

    if (isMainBundle) {
        NSData *provision = ZSCertificateStore.sharedStore.provisionData;
        if (provision.length) {
            [provision writeToFile:[bundlePath stringByAppendingPathComponent:
                @"embedded.mobileprovision"] atomically:YES];
        }
    }

    NSString *codeSignatureDir = [bundlePath stringByAppendingPathComponent:@"_CodeSignature"];
    [fm createDirectoryAtPath:codeSignatureDir withIntermediateDirectories:YES
                   attributes:nil error:nil];
    NSData *codeResources = [self codeResourcesForBundleAtPath:bundlePath
                                                executableName:executableName];
    if (!codeResources ||
        ![codeResources writeToFile:[codeSignatureDir stringByAppendingPathComponent:@"CodeResources"]
                         atomically:YES]) {
        if (error) *error = ZSSignerError(@"تعذر كتابة ملف CodeResources داخل التطبيق.");
        return NO;
    }

    NSData *infoPlistData = [NSData dataWithContentsOfFile:
        [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    NSDictionary *entitlements = [self entitlementsForBundleID:bundleID];
    return [self signMachOAtPath:[bundlePath stringByAppendingPathComponent:executableName]
                           ident:bundleID
                    entitlements:entitlements
                   infoPlistData:infoPlistData
                   codeResources:codeResources
           designatedRequirement:YES
                           error:error];
}

+ (BOOL)signAppBundleAtPath:(NSString *)appPath error:(NSError **)error {
    return [self signBundleAtPath:appPath isMainBundle:YES error:error];
}

@end
