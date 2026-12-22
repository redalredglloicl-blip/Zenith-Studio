/*
 * ZSSigningCore.c — see ZSSigningCore.h.
 *
 * Layout references (Apple open source):
 *   <kern/cs_blobs.h>    superblob / CodeDirectory / blob magics
 *   <mach-o/loader.h>    mach_header_64, segment_command_64,
 *                        linkedit_data_command
 *   RFC 5652             CMS SignedData
 *   RFC 5754             SHA-256 algorithm identifiers in CMS
 */

#include "ZSSigningCore.h"

#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------ */
/* Constants from cs_blobs.h / loader.h                                */
/* ------------------------------------------------------------------ */

#define CSMAGIC_REQUIREMENT            0xFADE0C00u
#define CSMAGIC_REQUIREMENTS           0xFADE0C01u
#define CSMAGIC_CODEDIRECTORY          0xFADE0C02u
#define CSMAGIC_EMBEDDED_SIGNATURE     0xFADE0CC0u
#define CSMAGIC_BLOBWRAPPER            0xFADE0B01u
#define CSMAGIC_EMBEDDED_ENTITLEMENTS  0xFADE7171u
#define CSMAGIC_EMBEDDED_DER_ENTITLEMENTS 0xFADE7172u

#define CSSLOT_CODEDIRECTORY 0u
#define CSSLOT_REQUIREMENTS  2u
#define CSSLOT_ENTITLEMENTS  5u
#define CSSLOT_DER_ENTITLEMENTS 7u
#define CSSLOT_SIGNATURESLOT 0x10000u

/* Special-slot indices in the CodeDirectory (negative slots):
 * -1 Info.plist, -2 requirements, -3 CodeResources, -4 application
 * specific, -5 entitlements, -6 rep-specific, -7 DER entitlements. */
#define ZS_N_SPECIAL_SLOTS 7u

#define CS_HASHTYPE_SHA256 2u
#define CS_CODEDIRECTORY_VERSION 0x20400u
#define ZS_PAGE_SIZE 4096u
#define ZS_PAGE_SHIFT 12u

#define MH_MAGIC_64   0xFEEDFACFu
#define MH_EXECUTE    2u
#define MH_DYLIB      6u
#define MH_BUNDLE     8u
#define CPU_TYPE_ARM64 0x0100000Cu
#define LC_SEGMENT_64        0x19u
#define LC_CODE_SIGNATURE    0x1Du
#define LC_ENCRYPTION_INFO_64 0x2Cu

#define ZS_MAX_SIG_LEN 8192u /* generous cap for RSA signatures */

/* ------------------------------------------------------------------ */
/* SHA-256 (FIPS 180-4)                                                */
/* ------------------------------------------------------------------ */

typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t buf[64];
    size_t buflen;
} zs_sha256_ctx;

static const uint32_t k_sha256_k[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
};

#define ZS_ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

static void zs_sha256_block(zs_sha256_ctx *c, const uint8_t *p)
{
    uint32_t w[64];
    int i;
    for (i = 0; i < 16; i++)
        w[i] = ((uint32_t)p[i*4] << 24) | ((uint32_t)p[i*4+1] << 16) |
               ((uint32_t)p[i*4+2] << 8) | (uint32_t)p[i*4+3];
    for (i = 16; i < 64; i++) {
        uint32_t s0 = ZS_ROR(w[i-15],7) ^ ZS_ROR(w[i-15],18) ^ (w[i-15] >> 3);
        uint32_t s1 = ZS_ROR(w[i-2],17) ^ ZS_ROR(w[i-2],19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    {
        uint32_t a=c->state[0],b=c->state[1],cc=c->state[2],d=c->state[3];
        uint32_t e=c->state[4],f=c->state[5],g=c->state[6],h=c->state[7];
        for (i = 0; i < 64; i++) {
            uint32_t S1 = ZS_ROR(e,6) ^ ZS_ROR(e,11) ^ ZS_ROR(e,25);
            uint32_t ch = (e & f) ^ (~e & g);
            uint32_t t1 = h + S1 + ch + k_sha256_k[i] + w[i];
            uint32_t S0 = ZS_ROR(a,2) ^ ZS_ROR(a,13) ^ ZS_ROR(a,22);
            uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
            uint32_t t2 = S0 + maj;
            h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
        }
        c->state[0]+=a; c->state[1]+=b; c->state[2]+=cc; c->state[3]+=d;
        c->state[4]+=e; c->state[5]+=f; c->state[6]+=g;  c->state[7]+=h;
    }
}

static void zs_sha256_init(zs_sha256_ctx *c)
{
    c->state[0]=0x6a09e667u; c->state[1]=0xbb67ae85u;
    c->state[2]=0x3c6ef372u; c->state[3]=0xa54ff53au;
    c->state[4]=0x510e527fu; c->state[5]=0x9b05688cu;
    c->state[6]=0x1f83d9abu; c->state[7]=0x5be0cd19u;
    c->bitlen = 0;
    c->buflen = 0;
}

static void zs_sha256_update(zs_sha256_ctx *c, const uint8_t *data, size_t len)
{
    c->bitlen += (uint64_t)len * 8u;
    while (len > 0) {
        size_t take = 64 - c->buflen;
        if (take > len) take = len;
        memcpy(c->buf + c->buflen, data, take);
        c->buflen += take;
        data += take;
        len -= take;
        if (c->buflen == 64) {
            zs_sha256_block(c, c->buf);
            c->buflen = 0;
        }
    }
}

static void zs_sha256_final(zs_sha256_ctx *c, uint8_t out[32])
{
    uint64_t bits = c->bitlen;
    uint8_t pad = 0x80;
    uint8_t zero = 0;
    uint8_t lenbuf[8];
    int i;
    /* Feed padding through update but keep the original bit count. */
    c->bitlen = 0;
    zs_sha256_update(c, &pad, 1);
    while (c->buflen != 56)
        zs_sha256_update(c, &zero, 1);
    for (i = 0; i < 8; i++)
        lenbuf[i] = (uint8_t)(bits >> (56 - 8*i));
    zs_sha256_update(c, lenbuf, 8);
    for (i = 0; i < 8; i++) {
        out[i*4]   = (uint8_t)(c->state[i] >> 24);
        out[i*4+1] = (uint8_t)(c->state[i] >> 16);
        out[i*4+2] = (uint8_t)(c->state[i] >> 8);
        out[i*4+3] = (uint8_t)(c->state[i]);
    }
}

void zs_sha256(const uint8_t *data, size_t len, uint8_t out[32])
{
    zs_sha256_ctx c;
    zs_sha256_init(&c);
    if (len > 0)
        zs_sha256_update(&c, data, len);
    zs_sha256_final(&c, out);
}

/* ------------------------------------------------------------------ */
/* Small utilities                                                     */
/* ------------------------------------------------------------------ */

typedef struct {
    uint8_t *data;
    size_t len;
    size_t cap;
    int oom;
} zs_buf;

static void buf_init(zs_buf *b) { b->data = NULL; b->len = 0; b->cap = 0; b->oom = 0; }
static void buf_free(zs_buf *b) { free(b->data); buf_init(b); }

static void buf_append(zs_buf *b, const void *data, size_t len)
{
    if (b->oom || len == 0) return;
    if (b->len + len > b->cap) {
        size_t ncap = b->cap ? b->cap : 256;
        uint8_t *nd;
        while (ncap < b->len + len) {
            if (ncap > (size_t)-1 / 2) { b->oom = 1; return; }
            ncap *= 2;
        }
        nd = (uint8_t *)realloc(b->data, ncap);
        if (!nd) { b->oom = 1; return; }
        b->data = nd;
        b->cap = ncap;
    }
    memcpy(b->data + b->len, data, len);
    b->len += len;
}

static void buf_u8(zs_buf *b, uint8_t v) { buf_append(b, &v, 1); }

static void buf_be32(zs_buf *b, uint32_t v)
{
    uint8_t t[4] = { (uint8_t)(v >> 24), (uint8_t)(v >> 16),
                     (uint8_t)(v >> 8), (uint8_t)v };
    buf_append(b, t, 4);
}

static void buf_zeros(zs_buf *b, size_t n)
{
    static const uint8_t z[64] = {0};
    while (n > 0) {
        size_t take = n > sizeof(z) ? sizeof(z) : n;
        buf_append(b, z, take);
        n -= take;
    }
}

static uint32_t rd_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t rd_le64(const uint8_t *p)
{
    return (uint64_t)rd_le32(p) | ((uint64_t)rd_le32(p + 4) << 32);
}
static uint32_t rd_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
static void wr_le32(uint8_t *p, uint32_t v)
{
    p[0]=(uint8_t)v; p[1]=(uint8_t)(v>>8); p[2]=(uint8_t)(v>>16); p[3]=(uint8_t)(v>>24);
}
static void wr_le64(uint8_t *p, uint64_t v)
{
    wr_le32(p, (uint32_t)v);
    wr_le32(p + 4, (uint32_t)(v >> 32));
}
static void wr_be32(uint8_t *p, uint32_t v)
{
    p[0]=(uint8_t)(v>>24); p[1]=(uint8_t)(v>>16); p[2]=(uint8_t)(v>>8); p[3]=(uint8_t)v;
}
static void wr_be64(uint8_t *p, uint64_t v)
{
    wr_be32(p, (uint32_t)(v >> 32));
    wr_be32(p + 4, (uint32_t)v);
}

static size_t align_up(size_t v, size_t a) { return (v + a - 1) & ~(a - 1); }

static zs_error set_err(zs_error e, char *errbuf, size_t errbuf_len,
                        const char *msg)
{
    if (errbuf && errbuf_len > 0) {
        size_t i = 0;
        while (msg[i] && i + 1 < errbuf_len) { errbuf[i] = msg[i]; i++; }
        errbuf[i] = '\0';
    }
    return e;
}

const char *zs_version(void) { return "ZSSigningCore 1.0"; }

const char *zs_strerror(zs_error err)
{
    switch (err) {
    case ZS_OK: return "ok";
    case ZS_ERR_ARGUMENT: return "invalid argument";
    case ZS_ERR_NOMEM: return "out of memory";
    case ZS_ERR_NOT_MACHO: return "not a Mach-O file";
    case ZS_ERR_FAT: return "fat/universal binary not supported";
    case ZS_ERR_NOT_ARM64: return "not a 64-bit arm64 Mach-O";
    case ZS_ERR_FILETYPE: return "unsupported Mach-O filetype";
    case ZS_ERR_TRUNCATED: return "truncated Mach-O";
    case ZS_ERR_ENCRYPTED: return "Mach-O is encrypted (cryptid != 0)";
    case ZS_ERR_NO_LINKEDIT: return "no __LINKEDIT segment";
    case ZS_ERR_NO_HEADERPAD: return "no LC_CODE_SIGNATURE and no header pad to add one";
    case ZS_ERR_LAYOUT: return "unsupported Mach-O layout for signing";
    case ZS_ERR_SIGN_CALLBACK: return "signing callback failed";
    default: return "internal error";
    }
}

/* ------------------------------------------------------------------ */
/* DER encoding helpers (hand-rolled, definite length, DER)            */
/* ------------------------------------------------------------------ */

static void der_length(zs_buf *b, size_t len)
{
    if (len < 0x80) {
        buf_u8(b, (uint8_t)len);
    } else {
        uint8_t tmp[sizeof(size_t)];
        int n = 0, i;
        size_t v = len;
        while (v > 0) { tmp[n++] = (uint8_t)v; v >>= 8; }
        buf_u8(b, (uint8_t)(0x80 | n));
        for (i = n - 1; i >= 0; i--) buf_u8(b, tmp[i]);
    }
}

/* Append tag + length + content. */
static void der_tlv(zs_buf *b, uint8_t tag, const uint8_t *content, size_t len)
{
    buf_u8(b, tag);
    der_length(b, len);
    if (len > 0) buf_append(b, content, len);
}

/* Wrap an already-encoded content buffer: tag + length + content. */
static void der_wrap(zs_buf *out, uint8_t tag, const zs_buf *content)
{
    buf_u8(out, tag);
    der_length(out, content->len);
    if (content->len > 0) buf_append(out, content->data, content->len);
    if (content->oom) out->oom = 1;
}

#define DER_SEQUENCE 0x30u
#define DER_SET      0x31u
#define DER_INTEGER  0x02u
#define DER_OID      0x06u
#define DER_NULL     0x05u
#define DER_OCTET_STRING 0x04u
#define DER_UTCTIME  0x17u
#define DER_CTX0     0xA0u /* [0] constructed */

/* OID content bytes (pre-encoded base-128 arcs). */
static const uint8_t OID_ID_DATA[]       = {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x07,0x01}; /* 1.2.840.113549.1.7.1 */
static const uint8_t OID_ID_SIGNEDDATA[] = {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x07,0x02}; /* 1.2.840.113549.1.7.2 */
static const uint8_t OID_SHA256[]        = {0x60,0x86,0x48,0x01,0x65,0x03,0x04,0x02,0x01}; /* 2.16.840.1.101.3.4.2.1 */
static const uint8_t OID_RSA_ENCRYPTION[]= {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x01,0x01}; /* 1.2.840.113549.1.1.1 */
static const uint8_t OID_ATTR_CONTENT_TYPE[]  = {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x09,0x03}; /* 1.2.840.113549.1.9.3 */
static const uint8_t OID_ATTR_MESSAGE_DIGEST[]= {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x09,0x04}; /* 1.2.840.113549.1.9.4 */
static const uint8_t OID_ATTR_SIGNING_TIME[]  = {0x2A,0x86,0x48,0x86,0xF7,0x0D,0x01,0x09,0x05}; /* 1.2.840.113549.1.9.5 */
/* Apple code-signing attributes (cs_blobs / Security framework):
 * 1.2.840.113635.100.9.1 = plist { cdhashes: [data, ...] }
 * 1.2.840.113635.100.9.2 = SEQUENCEs of (digest OID, digest)     */
static const uint8_t OID_APPLE_CDHASH_PLIST[] = {0x2A,0x86,0x48,0x86,0xF7,0x63,0x64,0x09,0x01};
static const uint8_t OID_APPLE_CDHASHES[]     = {0x2A,0x86,0x48,0x86,0xF7,0x63,0x64,0x09,0x02};

static void der_oid(zs_buf *b, const uint8_t *oid, size_t len)
{
    der_tlv(b, DER_OID, oid, len);
}

/* AlgorithmIdentifier ::= SEQUENCE { OID, params OPTIONAL }.
 * SHA-256: parameters MUST be absent (RFC 5754).
 * rsaEncryption: parameters MUST be NULL (RFC 8017). */
static void der_alg_id(zs_buf *b, const uint8_t *oid, size_t oid_len, int null_params)
{
    zs_buf inner; buf_init(&inner);
    der_oid(&inner, oid, oid_len);
    if (null_params) der_tlv(&inner, DER_NULL, NULL, 0);
    der_wrap(b, DER_SEQUENCE, &inner);
    buf_free(&inner);
}

static void der_integer_u32(zs_buf *b, uint32_t v)
{
    uint8_t tmp[5];
    int n = 0, i;
    uint8_t out[5];
    if (v == 0) { der_tlv(b, DER_INTEGER, (const uint8_t *)"\0", 1); return; }
    while (v > 0) { tmp[n++] = (uint8_t)v; v >>= 8; }
    if (tmp[n-1] & 0x80) tmp[n++] = 0;
    for (i = 0; i < n; i++) out[i] = tmp[n-1-i];
    der_tlv(b, DER_INTEGER, out, (size_t)n);
}

/* INTEGER from big-endian content bytes (serial number). */
static void der_integer_bytes(zs_buf *b, const uint8_t *data, size_t len)
{
    while (len > 1 && data[0] == 0 && !(data[1] & 0x80)) { data++; len--; }
    buf_u8(b, DER_INTEGER);
    if (len > 0 && (data[0] & 0x80)) {
        der_length(b, len + 1);
        buf_u8(b, 0);
    } else {
        der_length(b, len);
    }
    if (len > 0) buf_append(b, data, len);
}

/* ------------------------------------------------------------------ */
/* Code-signature sub-blobs                                            */
/* ------------------------------------------------------------------ */

/* Generic blob: magic (BE) + length (BE) + payload. */
static void build_generic_blob(zs_buf *out, uint32_t magic,
                               const uint8_t *payload, size_t len)
{
    buf_be32(out, magic);
    buf_be32(out, (uint32_t)(8 + len));
    if (len > 0) buf_append(out, payload, len);
}

/*
 * Default requirements blob: a CSMAGIC_REQUIREMENTS vector holding
 * one designated requirement (type 3 = kSecDesignatedRequirementType)
 * whose expression is opTrue (1 = "always"). Requirement blob body
 * is: kind (1 = expression kind) followed by big-endian opcodes.
 * Total 36 bytes:
 *   FADE0C01 len=36 count=1 | type=3 offset=20 |
 *   FADE0C00 len=16 kind=1 expr=1
 */
static void build_default_requirements(zs_buf *out)
{
    buf_be32(out, CSMAGIC_REQUIREMENTS);
    buf_be32(out, 36);
    buf_be32(out, 1);            /* count */
    buf_be32(out, 3);            /* designated requirement */
    buf_be32(out, 20);           /* offset of requirement blob */
    buf_be32(out, CSMAGIC_REQUIREMENT);
    buf_be32(out, 16);
    buf_be32(out, 1);            /* kind: expression */
    buf_be32(out, 1);            /* opTrue */
}

/*
 * Build the CodeDirectory blob.
 *
 * Layout (all fields big-endian, cs_blobs.h struct __CodeDirectory,
 * version 0x20400 => 96-byte header):
 *   header | ident\0 | team\0 | special hashes (nSpecial * 32) |
 *   code hashes (nCode * 32)
 * hashOffset points at code slot 0; special slot -k lives at
 * hashOffset - k*32.
 *
 * Page hashes cover file[0 .. code_limit); the final partial page
 * is hashed over only its remaining bytes (not zero-padded).
 */
static zs_error build_code_directory(zs_buf *out,
                                     const uint8_t *file, size_t code_limit,
                                     const zs_sign_options *opts,
                                     uint32_t filetype,
                                     uint64_t text_fileoff, uint64_t text_filesize,
                                     const uint8_t special[ZS_N_SPECIAL_SLOTS + 1][32],
                                     char *errbuf, size_t errbuf_len)
{
    size_t ident_len = strlen(opts->ident);
    size_t team_len = (opts->team_id && opts->team_id[0]) ? strlen(opts->team_id) : 0;
    size_t n_code = (code_limit + ZS_PAGE_SIZE - 1) / ZS_PAGE_SIZE;
    size_t ident_off = 96;
    size_t team_off = team_len ? ident_off + ident_len + 1 : 0;
    size_t hash_off = ident_off + ident_len + 1 +
                      (team_len ? team_len + 1 : 0) +
                      ZS_N_SPECIAL_SLOTS * 32;
    size_t total = hash_off + n_code * 32;
    uint32_t flags = opts->flags;
    size_t i;
    uint8_t *cd;

    if (total > 0xFFFFFFFFu || code_limit > 0xFFFFFFFFu)
        return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                       "file too large for 32-bit codeLimit");
    if (opts->adhoc) flags |= ZS_CS_ADHOC;
    else flags &= ~ZS_CS_ADHOC;

    buf_zeros(out, total);
    if (out->oom) return set_err(ZS_ERR_NOMEM, errbuf, errbuf_len, "out of memory");
    cd = out->data + out->len - total;

    wr_be32(cd + 0, CSMAGIC_CODEDIRECTORY);
    wr_be32(cd + 4, (uint32_t)total);              /* length */
    wr_be32(cd + 8, CS_CODEDIRECTORY_VERSION);     /* version */
    wr_be32(cd + 12, flags);                       /* flags */
    wr_be32(cd + 16, (uint32_t)hash_off);          /* hashOffset */
    wr_be32(cd + 20, (uint32_t)ident_off);         /* identOffset */
    wr_be32(cd + 24, ZS_N_SPECIAL_SLOTS);          /* nSpecialSlots */
    wr_be32(cd + 28, (uint32_t)n_code);            /* nCodeSlots */
    wr_be32(cd + 32, (uint32_t)code_limit);        /* codeLimit */
    cd[36] = 32;                                   /* hashSize */
    cd[37] = CS_HASHTYPE_SHA256;                   /* hashType */
    cd[38] = 0;                                    /* platform */
    cd[39] = ZS_PAGE_SHIFT;                        /* pageSize log2 */
    wr_be32(cd + 40, 0);                           /* spare2 */
    /* >= 0x20100 */
    wr_be32(cd + 44, 0);                           /* scatterOffset */
    wr_be32(cd + 48, (uint32_t)team_off);          /* teamOffset */
    /* >= 0x20200 */
    wr_be32(cd + 52, 0);                           /* spare3 */
    wr_be64(cd + 56, (uint64_t)code_limit);        /* codeLimit64 */
    /* >= 0x20300: execSeg. Zero for dylibs/bundles; for a main
     * executable it describes the __TEXT segment file range. */
    if (filetype == MH_EXECUTE) {
        wr_be64(cd + 64, text_fileoff);            /* execSegBase */
        wr_be64(cd + 72, text_filesize);           /* execSegLimit */
        wr_be64(cd + 80, (uint64_t)(ZS_CS_EXECSEG_MAIN_BINARY |
                                    opts->exec_seg_flags)); /* execSegFlags */
    }
    /* >= 0x20400 */
    wr_be32(cd + 88, opts->runtime_version);       /* runtime */
    wr_be32(cd + 92, 0);                           /* preEncryptOffset */

    memcpy(cd + ident_off, opts->ident, ident_len + 1);
    if (team_len)
        memcpy(cd + team_off, opts->team_id, team_len + 1);

    for (i = 1; i <= ZS_N_SPECIAL_SLOTS; i++)
        memcpy(cd + hash_off - i * 32, special[i], 32);

    for (i = 0; i < n_code; i++) {
        size_t off = i * ZS_PAGE_SIZE;
        size_t n = code_limit - off;
        if (n > ZS_PAGE_SIZE) n = ZS_PAGE_SIZE;
        zs_sha256(file + off, n, cd + hash_off + i * 32);
    }
    return ZS_OK;
}

/* ------------------------------------------------------------------ */
/* CMS SignedData (RFC 5652), Apple detached form                      */
/* ------------------------------------------------------------------ */

static const char k_b64[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static void buf_base64(zs_buf *b, const uint8_t *data, size_t len)
{
    size_t i;
    for (i = 0; i < len; i += 3) {
        size_t rem = len - i;
        uint32_t v = (uint32_t)data[i] << 16;
        if (rem > 1) v |= (uint32_t)data[i+1] << 8;
        if (rem > 2) v |= data[i+2];
        buf_u8(b, (uint8_t)k_b64[(v >> 18) & 63]);
        buf_u8(b, (uint8_t)k_b64[(v >> 12) & 63]);
        buf_u8(b, (uint8_t)(rem > 1 ? k_b64[(v >> 6) & 63] : '='));
        buf_u8(b, (uint8_t)(rem > 2 ? k_b64[v & 63] : '='));
    }
}

/* Attribute ::= SEQUENCE { OID, SET OF value } */
static void build_attribute(zs_buf *out, const uint8_t *oid, size_t oid_len,
                            const zs_buf *value_der)
{
    zs_buf inner, set;
    buf_init(&inner); buf_init(&set);
    der_oid(&inner, oid, oid_len);
    der_wrap(&set, DER_SET, value_der);
    buf_append(&inner, set.data, set.len);
    if (set.oom) inner.oom = 1;
    der_wrap(out, DER_SEQUENCE, &inner);
    buf_free(&inner); buf_free(&set);
}

/* DER SET OF sorting: lexicographic by encoded bytes. */
static int cmp_der(const void *a, const void *b)
{
    const zs_buf *ba = (const zs_buf *)a;
    const zs_buf *bb = (const zs_buf *)b;
    size_t n = ba->len < bb->len ? ba->len : bb->len;
    int r = n ? memcmp(ba->data, bb->data, n) : 0;
    if (r != 0) return r;
    if (ba->len < bb->len) return -1;
    if (ba->len > bb->len) return 1;
    return 0;
}

/*
 * Build the CMS ContentInfo DER for the given CodeDirectory.
 * Signed attributes: contentType=id-data, signingTime (optional),
 * messageDigest=SHA256(CD), Apple 100.9.1 cdhash plist,
 * Apple 100.9.2 (SHA-256 OID, CD hash) sequence.
 */
static zs_error build_cms(zs_buf *out,
                          const uint8_t *cd, size_t cd_len,
                          const uint8_t cd_hash[32],
                          const zs_sign_options *opts,
                          char *errbuf, size_t errbuf_len)
{
    zs_buf attrs[5];
    size_t n_attrs = 0, i;
    zs_buf signed_attrs_content, signed_attrs_set;
    zs_buf signer_info, signed_data, content_info;
    uint8_t *sig = NULL;
    size_t sig_len = ZS_MAX_SIG_LEN;
    zs_error err = ZS_OK;

    for (i = 0; i < 5; i++) buf_init(&attrs[i]);
    buf_init(&signed_attrs_content); buf_init(&signed_attrs_set);
    buf_init(&signer_info); buf_init(&signed_data); buf_init(&content_info);

    /* contentType */
    {
        zs_buf v; buf_init(&v);
        der_oid(&v, OID_ID_DATA, sizeof(OID_ID_DATA));
        build_attribute(&attrs[n_attrs++], OID_ATTR_CONTENT_TYPE,
                        sizeof(OID_ATTR_CONTENT_TYPE), &v);
        buf_free(&v);
    }
    /* signingTime */
    if (opts->signing_time_utc) {
        zs_buf v; buf_init(&v);
        der_tlv(&v, DER_UTCTIME, (const uint8_t *)opts->signing_time_utc,
                strlen(opts->signing_time_utc));
        build_attribute(&attrs[n_attrs++], OID_ATTR_SIGNING_TIME,
                        sizeof(OID_ATTR_SIGNING_TIME), &v);
        buf_free(&v);
    }
    /* messageDigest */
    {
        zs_buf v; buf_init(&v);
        der_tlv(&v, DER_OCTET_STRING, cd_hash, 32);
        build_attribute(&attrs[n_attrs++], OID_ATTR_MESSAGE_DIGEST,
                        sizeof(OID_ATTR_MESSAGE_DIGEST), &v);
        buf_free(&v);
    }
    /* Apple 1.2.840.113635.100.9.1: OCTET STRING of XML plist
     * { cdhashes: [ <20-byte cdhash> ] } with trailing newline,
     * matching Apple's plist writer output shape. */
    {
        static const char plist_head[] =
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
            "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
            "<plist version=\"1.0\">\n"
            "<dict>\n"
            "\t<key>cdhashes</key>\n"
            "\t<array>\n"
            "\t\t<data>\n"
            "\t\t";
        static const char plist_tail[] =
            "\n\t\t</data>\n"
            "\t</array>\n"
            "</dict>\n"
            "</plist>\n";
        zs_buf plist, v;
        buf_init(&plist); buf_init(&v);
        buf_append(&plist, plist_head, sizeof(plist_head) - 1);
        buf_base64(&plist, cd_hash, 20);
        buf_append(&plist, plist_tail, sizeof(plist_tail) - 1);
        der_tlv(&v, DER_OCTET_STRING, plist.data, plist.len);
        if (plist.oom) v.oom = 1;
        build_attribute(&attrs[n_attrs++], OID_APPLE_CDHASH_PLIST,
                        sizeof(OID_APPLE_CDHASH_PLIST), &v);
        buf_free(&plist); buf_free(&v);
    }
    /* Apple 1.2.840.113635.100.9.2: SEQUENCE { sha256 OID,
     * OCTET STRING full CD hash } */
    {
        zs_buf seq_inner, v;
        buf_init(&seq_inner); buf_init(&v);
        der_oid(&seq_inner, OID_SHA256, sizeof(OID_SHA256));
        der_tlv(&seq_inner, DER_OCTET_STRING, cd_hash, 32);
        der_wrap(&v, DER_SEQUENCE, &seq_inner);
        build_attribute(&attrs[n_attrs++], OID_APPLE_CDHASHES,
                        sizeof(OID_APPLE_CDHASHES), &v);
        buf_free(&seq_inner); buf_free(&v);
    }

    for (i = 0; i < n_attrs; i++)
        if (attrs[i].oom) err = ZS_ERR_NOMEM;
    if (err != ZS_OK) goto done;

    /* DER SET OF: sort attribute encodings, then sign the SET
     * encoding (tag 0x31), per RFC 5652 section 5.4. */
    qsort(attrs, n_attrs, sizeof(zs_buf), cmp_der);
    for (i = 0; i < n_attrs; i++)
        buf_append(&signed_attrs_content, attrs[i].data, attrs[i].len);
    der_wrap(&signed_attrs_set, DER_SET, &signed_attrs_content);
    if (signed_attrs_set.oom) { err = ZS_ERR_NOMEM; goto done; }

    sig = (uint8_t *)malloc(ZS_MAX_SIG_LEN);
    if (!sig) { err = ZS_ERR_NOMEM; goto done; }
    if (opts->sign(opts->sign_ctx, signed_attrs_set.data,
                   signed_attrs_set.len, sig, &sig_len) != 0 ||
        sig_len == 0 || sig_len > ZS_MAX_SIG_LEN) {
        err = set_err(ZS_ERR_SIGN_CALLBACK, errbuf, errbuf_len,
                      "signing callback failed");
        goto done;
    }

    /* SignerInfo */
    {
        zs_buf si, issuer_serial;
        buf_init(&si); buf_init(&issuer_serial);
        der_integer_u32(&si, 1);                       /* version */
        buf_append(&issuer_serial, opts->issuer_name_der.data,
                   opts->issuer_name_der.len);         /* issuer Name */
        der_integer_bytes(&issuer_serial, opts->serial_number.data,
                          opts->serial_number.len);    /* serial */
        der_wrap(&si, DER_SEQUENCE, &issuer_serial);   /* issuerAndSerialNumber */
        buf_free(&issuer_serial);
        der_alg_id(&si, OID_SHA256, sizeof(OID_SHA256), 0);
        /* signedAttrs [0] IMPLICIT SET OF: same content, tag A0 */
        der_wrap(&si, DER_CTX0, &signed_attrs_content);
        der_alg_id(&si, OID_RSA_ENCRYPTION, sizeof(OID_RSA_ENCRYPTION), 1);
        der_tlv(&si, DER_OCTET_STRING, sig, sig_len);  /* signature */
        der_wrap(&signer_info, DER_SEQUENCE, &si);
        buf_free(&si);
    }

    /* SignedData */
    {
        zs_buf sd, alg_set, encap, certs, signer_set;
        buf_init(&sd); buf_init(&alg_set); buf_init(&encap);
        buf_init(&certs); buf_init(&signer_set);

        der_integer_u32(&sd, 1);                       /* version */
        {
            zs_buf alg; buf_init(&alg);
            der_alg_id(&alg, OID_SHA256, sizeof(OID_SHA256), 0);
            der_wrap(&alg_set, DER_SET, &alg);
            buf_free(&alg);
        }
        buf_append(&sd, alg_set.data, alg_set.len);    /* digestAlgorithms */

        der_oid(&encap, OID_ID_DATA, sizeof(OID_ID_DATA));
        if (opts->cms_encapsulated) {
            zs_buf octet, explicit;
            buf_init(&octet); buf_init(&explicit);
            der_tlv(&octet, DER_OCTET_STRING, cd, cd_len);
            der_wrap(&explicit, DER_CTX0, &octet);     /* [0] EXPLICIT */
            buf_append(&encap, explicit.data, explicit.len);
            if (octet.oom || explicit.oom) encap.oom = 1;
            buf_free(&octet); buf_free(&explicit);
        }
        {
            zs_buf encap_seq; buf_init(&encap_seq);
            der_wrap(&encap_seq, DER_SEQUENCE, &encap);
            buf_append(&sd, encap_seq.data, encap_seq.len);
            if (encap_seq.oom) sd.oom = 1;
            buf_free(&encap_seq);
        }

        /* certificates [0] IMPLICIT CertificateSet: concatenated
         * certificate DER, leaf first (Apple order). */
        for (i = 0; i < opts->certificate_count; i++)
            buf_append(&certs, opts->certificates[i].data,
                       opts->certificates[i].len);
        {
            zs_buf certs_tagged; buf_init(&certs_tagged);
            der_wrap(&certs_tagged, DER_CTX0, &certs);
            buf_append(&sd, certs_tagged.data, certs_tagged.len);
            if (certs_tagged.oom) sd.oom = 1;
            buf_free(&certs_tagged);
        }

        der_wrap(&signer_set, DER_SET, &signer_info);
        buf_append(&sd, signer_set.data, signer_set.len);
        if (alg_set.oom || encap.oom || certs.oom || signer_set.oom)
            sd.oom = 1;
        der_wrap(&signed_data, DER_SEQUENCE, &sd);
        buf_free(&sd); buf_free(&alg_set); buf_free(&encap);
        buf_free(&certs); buf_free(&signer_set);
    }

    /* ContentInfo ::= SEQUENCE { id-signedData, [0] EXPLICIT SignedData } */
    {
        zs_buf ci, explicit;
        buf_init(&ci); buf_init(&explicit);
        der_oid(&ci, OID_ID_SIGNEDDATA, sizeof(OID_ID_SIGNEDDATA));
        der_wrap(&explicit, DER_CTX0, &signed_data);
        buf_append(&ci, explicit.data, explicit.len);
        if (explicit.oom) ci.oom = 1;
        der_wrap(&content_info, DER_SEQUENCE, &ci);
        buf_free(&ci); buf_free(&explicit);
    }

    if (content_info.oom) { err = ZS_ERR_NOMEM; goto done; }
    buf_append(out, content_info.data, content_info.len);
    if (out->oom) err = ZS_ERR_NOMEM;

done:
    if (err == ZS_ERR_NOMEM)
        set_err(err, errbuf, errbuf_len, "out of memory");
    for (i = 0; i < 5; i++) buf_free(&attrs[i]);
    buf_free(&signed_attrs_content); buf_free(&signed_attrs_set);
    buf_free(&signer_info); buf_free(&signed_data); buf_free(&content_info);
    free(sig);
    return err;
}

/* ------------------------------------------------------------------ */
/* Mach-O parsing                                                      */
/* ------------------------------------------------------------------ */

typedef struct {
    uint32_t filetype;
    uint32_t ncmds;
    uint32_t sizeofcmds;
    size_t cmds_end;          /* 32 + sizeofcmds */
    size_t first_data_off;    /* first section/segment data after header */
    int has_linkedit;
    size_t linkedit_cmd_off;
    uint64_t linkedit_vmaddr, linkedit_vmsize;
    uint64_t linkedit_fileoff, linkedit_filesize;
    uint64_t next_seg_vmaddr; /* smallest vmaddr above __LINKEDIT, or ~0 */
    int has_text;
    uint64_t text_fileoff, text_filesize;
    int has_sig;
    size_t sig_cmd_off;
    uint32_t sig_dataoff, sig_datasize;
} zs_macho_info;

static zs_error parse_macho(const uint8_t *in, size_t len,
                            zs_macho_info *info,
                            char *errbuf, size_t errbuf_len)
{
    uint32_t magic, cputype, ncmds, sizeofcmds;
    size_t off;
    uint32_t i;

    memset(info, 0, sizeof(*info));
    info->next_seg_vmaddr = ~(uint64_t)0;
    info->first_data_off = len;

    if (len < 32)
        return set_err(ZS_ERR_NOT_MACHO, errbuf, errbuf_len, "file too small");
    /* Fat magic is stored big-endian: CA FE BA BE / CA FE BA BF. */
    if (in[0] == 0xCA && in[1] == 0xFE && in[2] == 0xBA &&
        (in[3] == 0xBE || in[3] == 0xBF))
        return set_err(ZS_ERR_FAT, errbuf, errbuf_len,
                       "fat/universal binary: extract the arm64 slice and sign it separately");
    magic = rd_le32(in);
    if (magic != MH_MAGIC_64)
        return set_err(ZS_ERR_NOT_MACHO, errbuf, errbuf_len,
                       "not a 64-bit little-endian Mach-O (bad magic)");
    cputype = rd_le32(in + 4);
    if (cputype != CPU_TYPE_ARM64)
        return set_err(ZS_ERR_NOT_ARM64, errbuf, errbuf_len,
                       "cputype is not arm64");
    info->filetype = rd_le32(in + 12);
    if (info->filetype != MH_EXECUTE && info->filetype != MH_DYLIB &&
        info->filetype != MH_BUNDLE)
        return set_err(ZS_ERR_FILETYPE, errbuf, errbuf_len,
                       "filetype is not MH_EXECUTE/MH_DYLIB/MH_BUNDLE");
    ncmds = rd_le32(in + 16);
    sizeofcmds = rd_le32(in + 20);
    info->ncmds = ncmds;
    info->sizeofcmds = sizeofcmds;
    if (32u + (size_t)sizeofcmds > len)
        return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                       "load commands extend past EOF");
    info->cmds_end = 32 + sizeofcmds;

    off = 32;
    for (i = 0; i < ncmds; i++) {
        uint32_t cmd, cmdsize;
        if (off + 8 > info->cmds_end)
            return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                           "load command header out of bounds");
        cmd = rd_le32(in + off);
        cmdsize = rd_le32(in + off + 4);
        if (cmdsize < 8 || off + cmdsize > info->cmds_end)
            return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                           "load command size out of bounds");

        if (cmd == LC_SEGMENT_64) {
            uint64_t vmaddr, vmsize, fileoff, filesize;
            uint32_t nsects, s;
            char segname[17];
            if (cmdsize < 72)
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "LC_SEGMENT_64 too small");
            memcpy(segname, in + off + 8, 16);
            segname[16] = '\0';
            vmaddr = rd_le64(in + off + 24);
            vmsize = rd_le64(in + off + 32);
            fileoff = rd_le64(in + off + 40);
            filesize = rd_le64(in + off + 48);
            nsects = rd_le32(in + off + 64);
            if (72u + (size_t)nsects * 80u > cmdsize)
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "segment sections out of bounds");
            if (filesize > 0 && (fileoff > len || filesize > len - fileoff))
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "segment file range past EOF");
            /* Track first data byte after the header area, for
             * header-pad calculation. __TEXT starts at fileoff 0
             * and contains the header; its sections matter. */
            for (s = 0; s < nsects; s++) {
                const uint8_t *sect = in + off + 72 + (size_t)s * 80;
                uint64_t sect_size = rd_le64(sect + 40);
                uint32_t sect_off = rd_le32(sect + 48);
                if (sect_size > 0 && sect_off >= info->cmds_end &&
                    sect_off < info->first_data_off)
                    info->first_data_off = sect_off;
            }
            if (filesize > 0 && fileoff >= info->cmds_end &&
                fileoff < info->first_data_off)
                info->first_data_off = (size_t)fileoff;

            if (strcmp(segname, "__LINKEDIT") == 0) {
                info->has_linkedit = 1;
                info->linkedit_cmd_off = off;
                info->linkedit_vmaddr = vmaddr;
                info->linkedit_vmsize = vmsize;
                info->linkedit_fileoff = fileoff;
                info->linkedit_filesize = filesize;
            } else {
                if (strcmp(segname, "__TEXT") == 0) {
                    info->has_text = 1;
                    info->text_fileoff = fileoff;
                    info->text_filesize = filesize;
                }
                if (vmaddr > 0 && vmaddr < info->next_seg_vmaddr &&
                    info->has_linkedit && vmaddr > info->linkedit_vmaddr)
                    info->next_seg_vmaddr = vmaddr;
                /* Segments declared before __LINKEDIT are handled
                 * by the second pass below. */
            }
        } else if (cmd == LC_CODE_SIGNATURE) {
            if (cmdsize < 16)
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "LC_CODE_SIGNATURE too small");
            info->has_sig = 1;
            info->sig_cmd_off = off;
            info->sig_dataoff = rd_le32(in + off + 8);
            info->sig_datasize = rd_le32(in + off + 12);
        } else if (cmd == LC_ENCRYPTION_INFO_64) {
            if (cmdsize >= 20 && rd_le32(in + off + 16) != 0)
                return set_err(ZS_ERR_ENCRYPTED, errbuf, errbuf_len,
                               "Mach-O is encrypted (cryptid != 0); decrypt before signing");
        }
        off += cmdsize;
    }

    /* Second pass: smallest segment vmaddr above __LINKEDIT. */
    if (info->has_linkedit) {
        off = 32;
        for (i = 0; i < ncmds; i++) {
            uint32_t cmd = rd_le32(in + off);
            uint32_t cmdsize = rd_le32(in + off + 4);
            if (cmd == LC_SEGMENT_64 && off != info->linkedit_cmd_off) {
                uint64_t vmaddr = rd_le64(in + off + 24);
                if (vmaddr > info->linkedit_vmaddr &&
                    vmaddr < info->next_seg_vmaddr)
                    info->next_seg_vmaddr = vmaddr;
            }
            off += cmdsize;
        }
    }
    return ZS_OK;
}

/* ------------------------------------------------------------------ */
/* Signing                                                             */
/* ------------------------------------------------------------------ */

void zs_sign_result_free(zs_sign_result *result)
{
    if (!result) return;
    free(result->data);
    memset(result, 0, sizeof(*result));
}

static int valid_signing_time(const char *s)
{
    int i;
    if (strlen(s) != 13 || s[12] != 'Z') return 0;
    for (i = 0; i < 12; i++)
        if (s[i] < '0' || s[i] > '9') return 0;
    return 1;
}

zs_error zs_sign_macho(const uint8_t *input, size_t input_len,
                       const zs_sign_options *options,
                       zs_sign_result *out,
                       char *errbuf, size_t errbuf_len)
{
    zs_macho_info info;
    zs_error err;
    size_t base_len;      /* file length with old signature stripped */
    size_t sig_off;       /* == codeLimit */
    int insert_lc = 0;
    zs_buf requirements, entitlements, der_entitlements;
    uint8_t special[ZS_N_SPECIAL_SLOTS + 1][32];
    size_t superblob_size = 0;
    int iteration;

    if (out) memset(out, 0, sizeof(*out));
    if (!input || !options || !out || !options->ident || !options->ident[0])
        return set_err(ZS_ERR_ARGUMENT, errbuf, errbuf_len,
                       "input, options, out and a non-empty ident are required");
    if (!options->adhoc) {
        if (!options->sign || !options->certificates ||
            options->certificate_count == 0 ||
            !options->issuer_name_der.data || options->issuer_name_der.len == 0 ||
            !options->serial_number.data || options->serial_number.len == 0)
            return set_err(ZS_ERR_ARGUMENT, errbuf, errbuf_len,
                           "certificate signing needs sign callback, certificates, issuer name and serial");
        if (options->signing_time_utc &&
            !valid_signing_time(options->signing_time_utc))
            return set_err(ZS_ERR_ARGUMENT, errbuf, errbuf_len,
                           "signing_time_utc must be \"YYMMDDHHMMSSZ\"");
    }
    if (options->requirements_blob.len > 0) {
        const uint8_t *r = options->requirements_blob.data;
        if (!r || options->requirements_blob.len < 12 ||
            rd_be32(r) != CSMAGIC_REQUIREMENTS ||
            rd_be32(r + 4) != options->requirements_blob.len)
            return set_err(ZS_ERR_ARGUMENT, errbuf, errbuf_len,
                           "requirements_blob must be a complete CSMAGIC_REQUIREMENTS blob");
    }

    err = parse_macho(input, input_len, &info, errbuf, errbuf_len);
    if (err != ZS_OK) return err;
    if (!info.has_linkedit)
        return set_err(ZS_ERR_NO_LINKEDIT, errbuf, errbuf_len,
                       "no __LINKEDIT segment");

    if (info.has_sig && info.sig_datasize > 0) {
        if ((size_t)info.sig_dataoff > input_len ||
            (size_t)info.sig_dataoff + info.sig_datasize != input_len)
            return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                           "existing code signature does not end at EOF; refusing to guess layout");
        base_len = info.sig_dataoff;
    } else if (info.has_sig) {
        /* Placeholder LC_CODE_SIGNATURE with datasize 0. */
        base_len = input_len;
        if (info.sig_dataoff != 0 && info.sig_dataoff < input_len)
            base_len = info.sig_dataoff;
    } else {
        base_len = input_len;
        insert_lc = 1;
        if (info.cmds_end + 16 > info.first_data_off)
            return set_err(ZS_ERR_NO_HEADERPAD, errbuf, errbuf_len,
                           "no LC_CODE_SIGNATURE and less than 16 bytes of header pad; relink with -headerpad");
    }
    sig_off = align_up(base_len, 16);
    if (sig_off < info.linkedit_fileoff)
        return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                       "signature offset would fall before __LINKEDIT");

    /* Build the fixed sub-blobs and special-slot hashes. */
    buf_init(&requirements); buf_init(&entitlements); buf_init(&der_entitlements);
    memset(special, 0, sizeof(special));

    if (options->requirements_blob.len > 0)
        buf_append(&requirements, options->requirements_blob.data,
                   options->requirements_blob.len);
    else
        build_default_requirements(&requirements);
    if (options->entitlements_xml.len > 0)
        build_generic_blob(&entitlements, CSMAGIC_EMBEDDED_ENTITLEMENTS,
                           options->entitlements_xml.data,
                           options->entitlements_xml.len);
    if (options->entitlements_der.len > 0)
        build_generic_blob(&der_entitlements,
                           CSMAGIC_EMBEDDED_DER_ENTITLEMENTS,
                           options->entitlements_der.data,
                           options->entitlements_der.len);
    if (requirements.oom || entitlements.oom || der_entitlements.oom) {
        err = set_err(ZS_ERR_NOMEM, errbuf, errbuf_len, "out of memory");
        goto cleanup_blobs;
    }

    if (options->info_plist.len > 0)
        zs_sha256(options->info_plist.data, options->info_plist.len, special[1]);
    zs_sha256(requirements.data, requirements.len, special[2]);
    if (options->code_resources.len > 0)
        zs_sha256(options->code_resources.data,
                  options->code_resources.len, special[3]);
    /* special[4] application-specific: zero */
    if (entitlements.len > 0)
        zs_sha256(entitlements.data, entitlements.len, special[5]);
    /* special[6] rep-specific: zero */
    if (der_entitlements.len > 0)
        zs_sha256(der_entitlements.data, der_entitlements.len, special[7]);

    /*
     * Iterate: LC_CODE_SIGNATURE.datasize and __LINKEDIT sizes live
     * in page 0 and are therefore covered by the CodeDirectory page
     * hashes, but they depend on the superblob size, which depends
     * on the CMS signature. RSA signature length is fixed, so after
     * the first pass the size is known and the second pass (with
     * correct header fields) produces the final bytes. The loop
     * also verifies convergence.
     */
    err = ZS_ERR_INTERNAL;
    for (iteration = 0; iteration < 4; iteration++) {
        zs_buf file, cd, cms, cms_blob, superblob;
        size_t file_len = sig_off + superblob_size;
        uint64_t new_linkedit_filesize, new_linkedit_vmsize;
        uint8_t cd_hash[32];
        size_t blob_count, index_size, pos;
        struct { uint32_t type; const zs_buf *blob; } blobs[5];
        size_t n_blobs = 0, bi;

        buf_init(&file); buf_init(&cd); buf_init(&cms);
        buf_init(&cms_blob); buf_init(&superblob);

        /* Working copy: input up to base_len, zero-pad to sig_off,
         * then room for the superblob. */
        buf_append(&file, input, base_len);
        if (sig_off > base_len) buf_zeros(&file, sig_off - base_len);
        if (superblob_size > 0) buf_zeros(&file, superblob_size);
        if (file.oom) {
            err = set_err(ZS_ERR_NOMEM, errbuf, errbuf_len, "out of memory");
            goto iter_cleanup;
        }

        if (insert_lc) {
            uint8_t *lc = file.data + info.cmds_end;
            memset(lc, 0, 16);
            wr_le32(lc + 0, LC_CODE_SIGNATURE);
            wr_le32(lc + 4, 16);
            wr_le32(file.data + 16, info.ncmds + 1);
            wr_le32(file.data + 20, info.sizeofcmds + 16);
            info.sig_cmd_off = info.cmds_end;
        }
        wr_le32(file.data + info.sig_cmd_off + 8, (uint32_t)sig_off);
        wr_le32(file.data + info.sig_cmd_off + 12, (uint32_t)superblob_size);

        new_linkedit_filesize = (uint64_t)(file_len - (size_t)info.linkedit_fileoff);
        new_linkedit_vmsize = info.linkedit_vmsize;
        if (new_linkedit_vmsize < new_linkedit_filesize)
            new_linkedit_vmsize = new_linkedit_filesize;
        if (info.next_seg_vmaddr != ~(uint64_t)0 &&
            info.linkedit_vmaddr + new_linkedit_vmsize > info.next_seg_vmaddr) {
            err = set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                          "extended __LINKEDIT would overlap the next segment");
            goto iter_cleanup;
        }
        wr_le64(file.data + info.linkedit_cmd_off + 32, new_linkedit_vmsize);
        wr_le64(file.data + info.linkedit_cmd_off + 48, new_linkedit_filesize);

        err = build_code_directory(&cd, file.data, sig_off, options,
                                   info.filetype,
                                   info.text_fileoff, info.text_filesize,
                                   special, errbuf, errbuf_len);
        if (err != ZS_OK) goto iter_cleanup;
        zs_sha256(cd.data, cd.len, cd_hash);

        if (!options->adhoc) {
            err = build_cms(&cms, cd.data, cd.len, cd_hash, options,
                            errbuf, errbuf_len);
            if (err != ZS_OK) goto iter_cleanup;
            build_generic_blob(&cms_blob, CSMAGIC_BLOBWRAPPER,
                               cms.data, cms.len);
            if (cms_blob.oom) {
                err = set_err(ZS_ERR_NOMEM, errbuf, errbuf_len, "out of memory");
                goto iter_cleanup;
            }
        }

        blobs[n_blobs].type = CSSLOT_CODEDIRECTORY; blobs[n_blobs++].blob = &cd;
        blobs[n_blobs].type = CSSLOT_REQUIREMENTS;  blobs[n_blobs++].blob = &requirements;
        if (entitlements.len > 0) {
            blobs[n_blobs].type = CSSLOT_ENTITLEMENTS;
            blobs[n_blobs++].blob = &entitlements;
        }
        if (der_entitlements.len > 0) {
            blobs[n_blobs].type = CSSLOT_DER_ENTITLEMENTS;
            blobs[n_blobs++].blob = &der_entitlements;
        }
        if (!options->adhoc) {
            blobs[n_blobs].type = CSSLOT_SIGNATURESLOT;
            blobs[n_blobs++].blob = &cms_blob;
        }
        blob_count = n_blobs;
        index_size = 12 + blob_count * 8;

        buf_be32(&superblob, CSMAGIC_EMBEDDED_SIGNATURE);
        buf_be32(&superblob, 0); /* length, patched below */
        buf_be32(&superblob, (uint32_t)blob_count);
        pos = index_size;
        for (bi = 0; bi < n_blobs; bi++) {
            buf_be32(&superblob, blobs[bi].type);
            buf_be32(&superblob, (uint32_t)pos);
            pos += blobs[bi].blob->len;
        }
        for (bi = 0; bi < n_blobs; bi++)
            buf_append(&superblob, blobs[bi].blob->data, blobs[bi].blob->len);
        if (superblob.oom) {
            err = set_err(ZS_ERR_NOMEM, errbuf, errbuf_len, "out of memory");
            goto iter_cleanup;
        }
        wr_be32(superblob.data + 4, (uint32_t)superblob.len);

        if (superblob.len == superblob_size) {
            /* Header fields already describe this exact superblob;
             * page hashes are final. Assemble the result. */
            memcpy(file.data + sig_off, superblob.data, superblob.len);
            out->data = file.data;
            out->len = file.len;
            file.data = NULL; file.len = file.cap = 0;
            memcpy(out->cdhash_full, cd_hash, 32);
            memcpy(out->cdhash, cd_hash, 20);
            out->signature_offset = sig_off;
            out->signature_size = superblob.len;
            err = ZS_OK;
            goto iter_cleanup;
        }
        superblob_size = superblob.len;
        err = ZS_ERR_INTERNAL; /* not converged yet */

    iter_cleanup:
        buf_free(&file); buf_free(&cd); buf_free(&cms);
        buf_free(&cms_blob); buf_free(&superblob);
        if (err != ZS_ERR_INTERNAL) break;
    }
    if (err == ZS_ERR_INTERNAL)
        err = set_err(ZS_ERR_INTERNAL, errbuf, errbuf_len,
                      "superblob size did not converge (variable-length signature?)");

cleanup_blobs:
    buf_free(&requirements); buf_free(&entitlements); buf_free(&der_entitlements);
    if (err != ZS_OK && out->data) zs_sign_result_free(out);
    return err;
}

/* ------------------------------------------------------------------ */
/* cdhash of an already-signed image                                   */
/* ------------------------------------------------------------------ */

zs_error zs_compute_cdhash(const uint8_t *macho, size_t len,
                           uint8_t cdhash20[20],
                           uint8_t cdhash_full[32],
                           char *errbuf, size_t errbuf_len)
{
    zs_macho_info info;
    zs_error err;
    const uint8_t *sb;
    uint32_t sb_len, count, i;

    if (!macho)
        return set_err(ZS_ERR_ARGUMENT, errbuf, errbuf_len, "NULL input");
    err = parse_macho(macho, len, &info, errbuf, errbuf_len);
    if (err != ZS_OK) return err;
    if (!info.has_sig || info.sig_datasize < 12 ||
        (size_t)info.sig_dataoff + info.sig_datasize > len)
        return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                       "no embedded code signature");
    sb = macho + info.sig_dataoff;
    if (rd_be32(sb) != CSMAGIC_EMBEDDED_SIGNATURE)
        return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                       "signature is not a superblob");
    sb_len = rd_be32(sb + 4);
    count = rd_be32(sb + 8);
    if (sb_len > info.sig_datasize || 12 + (size_t)count * 8 > sb_len)
        return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                       "superblob index out of bounds");
    for (i = 0; i < count; i++) {
        uint32_t type = rd_be32(sb + 12 + (size_t)i * 8);
        uint32_t off = rd_be32(sb + 12 + (size_t)i * 8 + 4);
        if (type == CSSLOT_CODEDIRECTORY) {
            uint32_t cd_len;
            uint8_t hash[32];
            if (off + 8 > sb_len || rd_be32(sb + off) != CSMAGIC_CODEDIRECTORY)
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "CodeDirectory blob out of bounds");
            cd_len = rd_be32(sb + off + 4);
            if (off + cd_len > sb_len)
                return set_err(ZS_ERR_TRUNCATED, errbuf, errbuf_len,
                               "CodeDirectory length out of bounds");
            zs_sha256(sb + off, cd_len, hash);
            if (cdhash_full) memcpy(cdhash_full, hash, 32);
            if (cdhash20) memcpy(cdhash20, hash, 20);
            return ZS_OK;
        }
    }
    return set_err(ZS_ERR_LAYOUT, errbuf, errbuf_len,
                   "superblob has no CodeDirectory");
}
