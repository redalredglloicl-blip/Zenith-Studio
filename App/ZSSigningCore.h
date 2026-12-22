/*
 * ZSSigningCore.h — portable Mach-O code-signing core for Zenith Studio.
 *
 * Pure C99. No Apple frameworks, no OpenSSL, no filesystem access.
 * The caller supplies:
 *   - the thin arm64 Mach-O bytes,
 *   - ident / team ID / entitlements / Info.plist bytes,
 *   - the certificate chain (DER), leaf issuer name (DER) and serial,
 *   - a signing callback that produces an RSA PKCS#1 v1.5 + SHA-256
 *     signature over a DER-encoded CMS signedAttrs SET.
 *     On iOS that maps directly to
 *       SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, ...)
 *     In the Linux test harness it maps to OpenSSL EVP_DigestSign*.
 *
 * Format constants and layouts follow Apple's <kern/cs_blobs.h>
 * (xnu) and <mach-o/loader.h>. All code-signature blobs are
 * BIG-endian on disk, unlike the Mach-O header/load commands
 * (little-endian for arm64).
 *
 * This core signs ONE thin arm64 Mach-O image. Bundle-level work
 * (walking .app/.framework/.appex, CodeResources generation,
 * provisioning-profile parsing, .p12 import) belongs to the caller.
 */

#ifndef ZS_SIGNING_CORE_H
#define ZS_SIGNING_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ */
/* Errors                                                              */
/* ------------------------------------------------------------------ */

typedef enum {
    ZS_OK = 0,
    ZS_ERR_ARGUMENT = 1,      /* NULL / inconsistent options            */
    ZS_ERR_NOMEM = 2,
    ZS_ERR_NOT_MACHO = 3,     /* bad magic                              */
    ZS_ERR_FAT = 4,           /* fat/universal binary: extract slice    */
    ZS_ERR_NOT_ARM64 = 5,     /* 32-bit or non-arm64 cputype            */
    ZS_ERR_FILETYPE = 6,      /* not MH_EXECUTE / MH_DYLIB / MH_BUNDLE  */
    ZS_ERR_TRUNCATED = 7,     /* load commands / segments out of bounds */
    ZS_ERR_ENCRYPTED = 8,     /* LC_ENCRYPTION_INFO_64 cryptid != 0     */
    ZS_ERR_NO_LINKEDIT = 9,   /* no __LINKEDIT segment                  */
    ZS_ERR_NO_HEADERPAD = 10, /* no LC_CODE_SIGNATURE and no room to add*/
    ZS_ERR_LAYOUT = 11,       /* signature not at EOF / data after it   */
    ZS_ERR_SIGN_CALLBACK = 12,/* caller signing callback failed         */
    ZS_ERR_INTERNAL = 13
} zs_error;

/* CodeDirectory flags (cs_blobs.h CS_*). Only the common ones. */
#define ZS_CS_VALID            0x00000001u
#define ZS_CS_ADHOC            0x00000002u
#define ZS_CS_GET_TASK_ALLOW   0x00000004u
#define ZS_CS_HARD             0x00000100u
#define ZS_CS_KILL             0x00000200u
#define ZS_CS_CHECK_EXPIRATION 0x00000400u
#define ZS_CS_RESTRICT         0x00000800u
#define ZS_CS_REQUIRE_LV       0x00002000u
#define ZS_CS_RUNTIME          0x00010000u
#define ZS_CS_LINKER_SIGNED    0x00020000u

/* execSegFlags (cs_blobs.h CS_EXECSEG_*). */
#define ZS_CS_EXECSEG_MAIN_BINARY   0x00000001u
#define ZS_CS_EXECSEG_ALLOW_UNSIGNED 0x00000010u
#define ZS_CS_EXECSEG_DEBUGGER      0x00000020u
#define ZS_CS_EXECSEG_JIT           0x00000040u
#define ZS_CS_EXECSEG_SKIP_LV       0x00000080u
#define ZS_CS_EXECSEG_CAN_LOAD_CDHASH 0x00000100u
#define ZS_CS_EXECSEG_CAN_EXEC_CDHASH 0x00000200u

/* A borrowed byte slice. */
typedef struct {
    const uint8_t *data;
    size_t len;
} zs_slice;

/*
 * Signing callback.
 *
 * `data`/`len` is the DER encoding of the CMS signedAttrs as a
 * SET OF (tag 0x31 ...), exactly the bytes CMS requires to be
 * signed. The callback must return an RSA PKCS#1 v1.5 signature
 * using SHA-256 over those bytes (i.e. it performs the SHA-256 +
 * DigestInfo wrapping itself; do NOT pre-hash, do NOT raw-RSA).
 *
 * On entry *sig_len is the capacity of `sig`. On success set
 * *sig_len to the signature length and return 0. Return non-zero
 * on failure.
 *
 * NOTE: the callback may be invoked more than once for one
 * zs_sign_macho() call (the core iterates until the
 * LC_CODE_SIGNATURE datasize field, which is itself page-hashed,
 * matches the final superblob size; RSA signatures are fixed
 * length so this converges in at most 2 calls). It must be
 * idempotent.
 */
typedef int (*zs_sign_fn)(void *ctx,
                          const uint8_t *data, size_t len,
                          uint8_t *sig, size_t *sig_len);

typedef struct {
    /* CodeDirectory ident string, e.g. bundle ID. Required. */
    const char *ident;
    /* Team ID string, e.g. "ABCDE12345". NULL/"" -> no team slot. */
    const char *team_id;

    /*
     * Entitlements XML plist bytes (raw plist, NOT wrapped in the
     * 0xFADE7171 blob header; the core wraps them).
     * NULL/empty -> no entitlements blob, special slot -5 is zero.
     */
    zs_slice entitlements_xml;
    /*
     * DER-encoded entitlements (raw DER, core wraps in 0xFADE7172).
     * Optional; NULL -> no slot 7 blob, special slot -7 is zero.
     * Modern iOS may require DER entitlements for main executables;
     * generating them from the XML plist is the caller's job for now.
     */
    zs_slice entitlements_der;
    /*
     * Info.plist file bytes. Only hashed into special slot -1;
     * not embedded. NULL -> slot -1 is zero (normal for a dylib
     * that is not in a bundle; for a framework/app executable the
     * caller should pass the bundle's Info.plist bytes).
     */
    zs_slice info_plist;
    /*
     * _CodeSignature/CodeResources file bytes. Only hashed into
     * special slot -3. NULL -> zero.
     */
    zs_slice code_resources;
    /*
     * Caller-provided requirements blob, complete with
     * CSMAGIC_REQUIREMENTS (0xFADE0C01) header; its length field
     * must equal len. NULL -> core emits a minimal designated
     * requirement: type 3 (designated), kind 1, expr opTrue
     * ("always"). That is structurally valid but is NOT the
     * identifier+anchor designated requirement Apple's codesign
     * emits; supply your own if designated-requirement evaluation
     * matters.
     */
    zs_slice requirements_blob;

    /* Extra CodeDirectory flags (ZS_CS_*). CS_ADHOC is managed by
     * the core: cleared for certificate signing, set for adhoc. */
    uint32_t flags;
    /* Extra execSegFlags for MH_EXECUTE (ZS_CS_EXECSEG_*). */
    uint32_t exec_seg_flags;
    /* CodeDirectory "runtime" field (hardened-runtime version,
     * e.g. 0x000D0000). 0 unless ZS_CS_RUNTIME is used. */
    uint32_t runtime_version;

    /* --- Certificate signing (ignored when adhoc != 0) --- */
    int adhoc; /* 1 -> no CMS blob, CS_ADHOC set (ldid -S style) */

    /*
     * Certificate chain, DER, leaf first, then intermediates,
     * then root if the caller wants it embedded (Apple embeds
     * leaf + WWDR intermediate; the root is normally not embedded
     * for iOS app signing, but embedding it is harmless).
     */
    const zs_slice *certificates;
    size_t certificate_count;
    /* Leaf certificate issuer Name, complete DER (SEQUENCE). */
    zs_slice issuer_name_der;
    /*
     * Leaf certificate serial number as big-endian integer content
     * bytes (no tag/length; a leading 0x00 is added by the core if
     * the high bit is set, and redundant leading zeros are stripped).
     */
    zs_slice serial_number;
    /*
     * Signing time as UTCTime string "YYMMDDHHMMSSZ" (13 chars).
     * NULL -> signingTime attribute omitted (Apple always includes
     * it; callers should pass the current UTC time).
     * UTCTime covers 1950-2049.
     */
    const char *signing_time_utc;
    /*
     * 0 (default, Apple form): CMS is DETACHED — encapContentInfo
     * has eContentType id-data and no eContent; messageDigest is
     * SHA-256(CodeDirectory). This is what codesign/zsign/ldid
     * emit and what AMFI expects.
     * 1: encapsulated form (eContent = CodeDirectory bytes).
     * Provided for experimentation; do not ship it.
     */
    int cms_encapsulated;

    zs_sign_fn sign;
    void *sign_ctx;
} zs_sign_options;

typedef struct {
    uint8_t *data;          /* malloc'd signed Mach-O; free with
                               zs_sign_result_free() */
    size_t len;
    uint8_t cdhash[20];     /* SHA-256(CodeDirectory)[0..20) */
    uint8_t cdhash_full[32];/* SHA-256(CodeDirectory) */
    size_t signature_offset;/* == codeLimit */
    size_t signature_size;  /* superblob length */
} zs_sign_result;

/*
 * Sign a thin arm64 Mach-O (MH_EXECUTE / MH_DYLIB / MH_BUNDLE).
 *
 * Signature placement:
 *  - If LC_CODE_SIGNATURE exists and its data ends exactly at EOF
 *    (the lld -adhoc_codesign layout), the new superblob is placed
 *    at the old dataoff (codeLimit unchanged) and the file is
 *    grown/shrunk to fit it.
 *  - If there is no LC_CODE_SIGNATURE, one is appended to the load
 *    commands (requires >= 16 bytes of header pad before the first
 *    section/segment data) and the superblob is appended at the
 *    16-byte-aligned EOF.
 *  - __LINKEDIT filesize is extended to cover the superblob;
 *    vmsize is grown to at least the new filesize (never shrunk,
 *    and the core errors if that would overlap a following
 *    segment's vmaddr).
 * Fat binaries are rejected with ZS_ERR_FAT; sign each arm64 slice
 * separately and re-fat in the caller if needed.
 *
 * On error returns a zs_error and, if errbuf is given, a
 * human-readable message. `out` is zeroed on entry.
 */
zs_error zs_sign_macho(const uint8_t *input, size_t input_len,
                       const zs_sign_options *options,
                       zs_sign_result *out,
                       char *errbuf, size_t errbuf_len);

void zs_sign_result_free(zs_sign_result *result);

/*
 * Compute the cdhash of an already-signed thin arm64 Mach-O by
 * locating its CodeDirectory. cdhash20 may be NULL if only the
 * full hash is wanted, and vice versa.
 */
zs_error zs_compute_cdhash(const uint8_t *macho, size_t len,
                           uint8_t cdhash20[20],
                           uint8_t cdhash_full[32],
                           char *errbuf, size_t errbuf_len);

/* SHA-256 (FIPS 180-4), included so the core has no dependencies. */
void zs_sha256(const uint8_t *data, size_t len, uint8_t out[32]);

const char *zs_strerror(zs_error err);
const char *zs_version(void);

#ifdef __cplusplus
}
#endif

#endif /* ZS_SIGNING_CORE_H */
