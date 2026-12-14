#import <Foundation/Foundation.h>
#import <mach-o/loader.h>
#import <CommonCrypto/CommonDigest.h>

// Validate bundled LLD's thin ARM64 ad-hoc output, including every code page.
// File-integrity validation does not imply device trustcache admission.
static uint32_t TMCSigBE32(const uint8_t *p) {
    return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];
}
static BOOL TMCValidateDylibSignature(NSData *data, NSError **error) {
    NSString *(^problem)(void) = ^NSString *{
        if (data.length < sizeof(struct mach_header_64)) return @"مكتبة الديناميكية Mach-O";
        struct mach_header_64 h; memcpy(&h, data.bytes, sizeof(h));
        if (h.magic != MH_MAGIC_64 || h.cputype != CPU_TYPE_ARM64 || h.filetype != MH_DYLIB || h.sizeofcmds > data.length-sizeof(h) || h.ncmds > h.sizeofcmds/8) return @"Dynamic library Mach-O header invalid";
        const uint8_t *bytes = data.bytes;
        NSUInteger offset=sizeof(h), end=offset+h.sizeofcmds, signatures=0;
        struct linkedit_data_command sig={0};
        for (uint32_t i=0;i<h.ncmds;i++) {
            if (offset>end || end-offset<sizeof(struct load_command)) return @"أوقفت القيادة الدينامية لتحميل المكتبة";
            struct load_command c; memcpy(&c,bytes+offset,sizeof(c));
            if (c.cmdsize<8 || c.cmdsize%8 || c.cmdsize>end-offset) return @"طول فترة قيادة المكتبات الدينامية";
            if (c.cmd==LC_CODE_SIGNATURE) {
                if (++signatures!=1 || c.cmdsize!=sizeof(sig)) return @"توقيع المكتبة الديناميكية";
                memcpy(&sig,bytes+offset,sizeof(sig));
            }
            offset+=c.cmdsize;
        }
        if (offset!=end) return @"عدم اتساق عدد أوامر تحميل المكتبات الدينامية";
        if (!signatures) return @"المكتبة الديناميكية المفقودة للتوقيع الإعلاني توقف عن التصدير والتعبئة";
        if (sig.dataoff<end || sig.dataoff>data.length || sig.datasize<12 || sig.datasize>data.length-sig.dataoff) return @"نطاق التوقيع غير المستقر للمكتبة الدينامية";
        const uint8_t *blob=bytes+sig.dataoff;
        uint32_t length=TMCSigBE32(blob+4), count=TMCSigBE32(blob+8);
        if (TMCSigBE32(blob)!=0xFADE0CC0 || length<12 || length>sig.datasize || count>(length-12)/8) return @"توقيع المكتبة الديناميكية غير صالح";
        NSUInteger primary=0, directories=0;
        for (uint32_t i=0;i<count;i++) {
            uint32_t slot=TMCSigBE32(blob+12+i*8), start=TMCSigBE32(blob+16+i*8);
            if (start<12+(uint64_t)count*8 || start>length || length-start<8) return @"عوض غير قابل للقيد الدينامي للتوقيع على المكتبة";
            const uint8_t *cd=blob+start;
            uint32_t size=TMCSigBE32(cd+4);
            if (size<8 || size>length-start) return @"حجب توقيع المكتبة الديناميكية";
            if (slot!=0 && !(slot>=0x1000 && slot<=0x1005)) continue;
            if (slot==0 && ++primary!=1) return @"مالك المستودع الديناميكي";
            directories++;
            if (size<44 || TMCSigBE32(cd)!=0xFADE0C02) return @"دليل توقيع المكتبة الديناميكية غير صالح";
            uint32_t version=TMCSigBE32(cd+8), flags=TMCSigBE32(cd+12), hashOffset=TMCSigBE32(cd+16), special=TMCSigBE32(cd+24), slots=TMCSigBE32(cd+28);
            uint64_t limit=TMCSigBE32(cd+32);
            if (!(flags&2) || version<0x20001 || version>0x20600) return @"The dynamic library is not supported for ad-hoc signatures";
            if (version>=0x20100 && (size<48 || TMCSigBE32(cd+44))) return @"توقيع المكتبة الديناميكية يحتوي على مخططات غير مدعومة";
            if (version>=0x20300) {
                if (size<64) return @"تم إيقاف برمجية المكتبة الديناميكية";
                uint64_t large=((uint64_t)TMCSigBE32(cd+56)<<32)|TMCSigBE32(cd+60);
                if (large) limit=large;
            }
            if (cd[36]!=CC_SHA256_DIGEST_LENGTH || cd[37]!=2 || !cd[39] || cd[39]>20) return @"عدم دعم المكتبة الدينامية التي توقع على خوارزمية هاش أو حجم الصفحات";
            uint64_t page=1ULL<<cd[39];
            if (limit!=sig.dataoff || slots!=(limit+page-1)/page || hashOffset<44 || hashOffset>size || (uint64_t)special*32>hashOffset-44 || (uint64_t)slots*32>size-hashOffset) return @"التغطية الدينامية لتوقيع المكتبة أو طاولة هاش غير صحيحة";
            for (uint32_t n=0;n<slots;n++) {
                uint64_t begin=(uint64_t)n*page;
                unsigned char digest[CC_SHA256_DIGEST_LENGTH];
                CC_SHA256(bytes+begin,(CC_LONG)MIN(page,limit-begin),digest);
                if (memcmp(digest,cd+hashOffset+(NSUInteger)n*32,32)) return @"صفحة توقيع المكتبة الدينامية لا تتطابق مع هاش ويمكن تعديل الملف بعد التوقيع";
            }
        }
        if (primary!=1 || !directories) return @"المكتبة الدينامية تفتقر إلى المعلم";
        return nil;
    };
    NSString *message=problem();
    if (message && error) *error=[NSError errorWithDomain:@"Dylix.Signature" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return message==nil;
}
