#import "IPATools.h"
#import "../Vendor/libarchive-headers/archive.h"
#import "../Vendor/libarchive-headers/archive_entry.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PhotosUI/PhotosUI.h>
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import <sys/stat.h>
#import <unistd.h>

// IPA Tools: inspect and modify an IPA entirely on device.
// The exported IPA is ad-hoc signed (placeholder CodeDirectory) so it can be
// re-signed by the user's own signer; no Apple certificate is involved.

// Arabic is the default UI language. English strings live next to the Arabic
// ones here (instead of only in the global translation map) so every IPA
// Tools string, including errors and dynamic messages, has a proper English
// form. The defaults key is the same one StudioLanguage uses.
static BOOL ZSIPEnglish(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"StudioLanguage"] isEqualToString:@"en"];
}
static NSString *ZSIPLoc(NSString *arabic, NSString *english) {
    return ZSIPEnglish() ? english : arabic;
}
// fraction is 0..1 (or <0 when unknown); done/total are byte counters when
// known (total == 0 means no byte counter).
typedef void (^ZSIPProgressBlock)(double fraction, unsigned long long done, unsigned long long total);

static NSError *ZSIPError(NSString *message) {
    return [NSError errorWithDomain:@"ZenithStudio.IPATools" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: ZSIPLoc(@"خطأ غير معروف", @"Unknown error")}];
}
static BOOL ZSIPFail(NSError **error, NSString *message) {
    if (error) *error = ZSIPError(message);
    return NO;
}
static uint32_t ZSBE32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static void ZSWriteBE32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }
static NSString *ZSIPDocs(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }
static NSString *ZSIPTrim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""; }

#pragma mark - Archive extraction / packaging

static NSString *ZSIPCleanPath(NSString *name) {
    if (!name.length || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return nil;
    name = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if ([name hasPrefix:@"/"]) return nil;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *part in [name componentsSeparatedByString:@"/"]) {
        if ([part isEqualToString:@".."]) return nil;
        if (part.length && ![part isEqualToString:@"."]) [parts addObject:part];
    }
    return [parts componentsJoinedByString:@"/"];
}

static BOOL ZSIPSymlinkIsSafe(NSString *relative, NSString *target) {
    if (!target.length || target.isAbsolutePath) return NO;
    NSMutableArray *parts = [[relative.stringByDeletingLastPathComponent pathComponents] mutableCopy];
    if ([parts.firstObject isEqualToString:@"/"]) [parts removeObjectAtIndex:0];
    for (NSString *part in [target componentsSeparatedByString:@"/"]) {
        if (!part.length || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."]) {
            if (!parts.count) return NO;
            [parts removeLastObject];
        } else [parts addObject:part];
    }
    return YES;
}

static uint16_t ZSIPLE16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t ZSIPLE32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t ZSIPLE64(const uint8_t *p) {
    return (uint64_t)ZSIPLE32(p) | ((uint64_t)ZSIPLE32(p + 4) << 32);
}

// Sum of uncompressed entry sizes from the zip central directory, used as
// the denominator for import progress. Returns 0 when it cannot be known
// (not a plain zip, ZIP64 end record, truncated directory); callers then
// show a byte counter without a percentage.
static unsigned long long ZSIPZipUncompressedTotal(NSString *path) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return 0;
    unsigned long long total = 0;
    @try {
        unsigned long long size = [handle seekToEndOfFile];
        if (size < 22) return 0;
        NSUInteger tailLength = (NSUInteger)MIN(size, 22ULL + 65535ULL);
        [handle seekToFileOffset:size - tailLength];
        NSData *tail = [handle readDataOfLength:tailLength];
        if (tail.length != tailLength) return 0;
        const uint8_t *bytes = tail.bytes;
        NSInteger eocd = -1;
        for (NSInteger i = (NSInteger)tailLength - 22; i >= 0; i--) {
            if (bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 &&
                i + 22 + ZSIPLE16(bytes + i + 20) == (NSInteger)tailLength) { eocd = i; break; }
        }
        if (eocd < 0) return 0;
        uint32_t count = ZSIPLE16(bytes + eocd + 10);
        uint32_t directorySize = ZSIPLE32(bytes + eocd + 12);
        uint32_t directoryOffset = ZSIPLE32(bytes + eocd + 16);
        if (count == 0xFFFF || directorySize == 0xFFFFFFFF || directoryOffset == 0xFFFFFFFF) return 0;
        if ((unsigned long long)directoryOffset + directorySize > size) return 0;
        [handle seekToFileOffset:directoryOffset];
        NSData *directory = [handle readDataOfLength:directorySize];
        if (directory.length != directorySize) return 0;
        const uint8_t *dir = directory.bytes;
        NSUInteger offset = 0;
        for (uint32_t i = 0; i < count; i++) {
            if (offset + 46 > directory.length || ZSIPLE32(dir + offset) != 0x02014B50) return 0;
            uint64_t uncompressed = ZSIPLE32(dir + offset + 24);
            NSUInteger nameLength = ZSIPLE16(dir + offset + 28);
            NSUInteger extraLength = ZSIPLE16(dir + offset + 30);
            NSUInteger commentLength = ZSIPLE16(dir + offset + 32);
            NSUInteger entryLength = 46 + nameLength + extraLength + commentLength;
            if (offset + entryLength > directory.length) return 0;
            if (uncompressed == 0xFFFFFFFF) {
                // ZIP64 extra field: uncompressed size is its first value.
                uncompressed = 0;
                NSUInteger extra = offset + 46 + nameLength;
                NSUInteger extraEnd = extra + extraLength;
                while (extra + 4 <= extraEnd) {
                    uint16_t fieldID = ZSIPLE16(dir + extra);
                    uint16_t fieldSize = ZSIPLE16(dir + extra + 2);
                    if (extra + 4 + fieldSize > extraEnd) break;
                    if (fieldID == 0x0001 && fieldSize >= 8) {
                        uncompressed = ZSIPLE64(dir + extra + 4);
                        break;
                    }
                    extra += 4 + fieldSize;
                }
                if (!uncompressed) return 0;
            }
            total += uncompressed;
            offset += entryLength;
        }
    } @catch (NSException *exception) {
        total = 0;
    } @finally {
        [handle closeFile];
    }
    return total;
}

static BOOL ZSIPExtractIPA(NSString *input, NSString *destination, NSError **error,
                           ZSIPProgressBlock progress) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:destination]) return ZSIPFail(error, ZSIPLoc(@"مجلد العمل موجود مسبقاً", @"The work folder already exists"));
    if (![fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    struct archive *reader = archive_read_new();
    archive_read_support_filter_none(reader);
    archive_read_support_format_zip(reader);
    BOOL ok = YES;
    NSError *failure = nil;
    if (archive_read_open_filename(reader, input.fileSystemRepresentation, 65536) != ARCHIVE_OK) {
        ok = ZSIPFail(&failure, ZSIPLoc(@"تعذر فتح ملف IPA، قد يكون تالفاً", @"Could not open the IPA file; it may be corrupted"));
    }
    struct archive_entry *entry = NULL;
    int status = ARCHIVE_EOF;
    NSUInteger count = 0;
    unsigned long long total = 0;
    unsigned long long expectedTotal = progress ? ZSIPZipUncompressedTotal(input) : 0;
    if (progress) progress(expectedTotal ? 0 : -1, 0, expectedTotal);
    const unsigned long long maxTotal = 8ULL * 1024 * 1024 * 1024;
    while (ok && (status = archive_read_next_header(reader, &entry)) != ARCHIVE_EOF) {
        @autoreleasepool {
            if (status < ARCHIVE_WARN) { ok = ZSIPFail(&failure, ZSIPLoc(@"ملف IPA تالف أو غير مكتمل", @"The IPA file is corrupted or incomplete")); break; }
            if (++count > 100000) { ok = ZSIPFail(&failure, ZSIPLoc(@"عدد عناصر IPA كبير جداً", @"The IPA contains too many items")); break; }
            const char *raw = archive_entry_pathname_utf8(entry);
            if (!raw) raw = archive_entry_pathname(entry);
            NSString *name = raw ? [NSString stringWithUTF8String:raw] : nil;
            NSString *relative = ZSIPCleanPath(name);
            if (!relative) { ok = ZSIPFail(&failure, ZSIPLoc(@"يحتوي IPA على مسار غير صالح", @"The IPA contains an invalid path")); break; }
            if (!relative.length) { archive_read_data_skip(reader); continue; }
            for (NSString *part in relative.pathComponents) {
                if ([part isEqualToString:@"__MACOSX"] || [part hasPrefix:@"._"]) { relative = nil; break; }
            }
            if (!relative) { archive_read_data_skip(reader); continue; }
            NSString *target = [destination stringByAppendingPathComponent:relative];
            mode_t type = archive_entry_filetype(entry);
            const char *linkRaw = archive_entry_symlink(entry);
            if (type == AE_IFDIR) {
                if (![fm createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:&failure]) ok = NO;
                continue;
            }
            if (![fm createDirectoryAtPath:target.stringByDeletingLastPathComponent
                withIntermediateDirectories:YES attributes:nil error:&failure]) { ok = NO; break; }
            if (type == AE_IFLNK && linkRaw) {
                NSString *linkTarget = [NSString stringWithUTF8String:linkRaw];
                if (!ZSIPSymlinkIsSafe(relative, linkTarget)) { archive_read_data_skip(reader); continue; }
                [fm removeItemAtPath:target error:nil];
                if (symlink(linkTarget.fileSystemRepresentation, target.fileSystemRepresentation) != 0) {
                    ok = ZSIPFail(&failure, ZSIPLoc(@"تعذر إنشاء رابط رمزي داخل IPA", @"Could not create a symbolic link inside the IPA"));
                }
                continue;
            }
            if (type != AE_IFREG) { archive_read_data_skip(reader); continue; }
            la_int64_t declared = archive_entry_size(entry);
            if (declared > 0 && (unsigned long long)declared > maxTotal - total) {
                ok = ZSIPFail(&failure, ZSIPLoc(@"حجم IPA بعد فك الضغط كبير جداً", @"The IPA is too large when extracted")); break;
            }
            FILE *out = fopen(target.fileSystemRepresentation, "wb");
            if (!out) { ok = ZSIPFail(&failure, ZSIPLoc(@"تعذر إنشاء ملف أثناء فك IPA، تحقق من مساحة التخزين", @"Could not create a file while extracting the IPA; check available storage")); break; }
            char buffer[65536];
            la_ssize_t length;
            while ((length = archive_read_data(reader, buffer, sizeof(buffer))) > 0) {
                total += (unsigned long long)length;
                if (progress) {
                    double fraction = expectedTotal
                        ? MIN((double)total / (double)expectedTotal, 1.0) : -1;
                    progress(fraction, total, expectedTotal);
                }
                if (total > maxTotal || fwrite(buffer, 1, (size_t)length, out) != (size_t)length) {
                    ok = ZSIPFail(&failure, ZSIPLoc(@"تعذر كتابة ملفات IPA، تحقق من مساحة التخزين", @"Could not write IPA files; check available storage"));
                    break;
                }
            }
            if (length < 0 && ok) ok = ZSIPFail(&failure, ZSIPLoc(@"ملف IPA تالف أو غير مكتمل", @"The IPA file is corrupted or incomplete"));
            if (fclose(out) != 0 && ok) ok = ZSIPFail(&failure, ZSIPLoc(@"تعذر حفظ ملفات IPA", @"Could not save the IPA files"));
            if (ok) {
                mode_t perm = archive_entry_perm(entry);
                chmod(target.fileSystemRepresentation, (perm & 0111) ? 0755 : 0644);
            }
        }
    }
    archive_read_free(reader);
    if (ok && progress) progress(1.0, total, expectedTotal ?: total);
    if (!ok) {
        [fm removeItemAtPath:destination error:nil];
        if (error) *error = failure;
    }
    return ok;
}

static BOOL ZSIPWriteIPA(NSString *root, NSString *output, NSError **error,
                         ZSIPProgressBlock progress) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:output.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:output error:nil];
    struct archive *writer = archive_write_new();
    archive_write_set_format_zip(writer);
    archive_write_set_options(writer, "compression=deflate,compression-level=6");
    BOOL ok = archive_write_open_filename(writer, output.fileSystemRepresentation) == ARCHIVE_OK;
    unsigned long long expectedTotal = 0;
    unsigned long long writtenTotal = 0;
    if (progress) {
        NSDirectoryEnumerator *sizing = [fm enumeratorAtPath:root];
        NSString *sized;
        while ((sized = [sizing nextObject])) {
            struct stat sizedStat;
            NSString *full = [root stringByAppendingPathComponent:sized];
            if (lstat(full.fileSystemRepresentation, &sizedStat) == 0 && S_ISREG(sizedStat.st_mode))
                expectedTotal += (unsigned long long)sizedStat.st_size;
        }
        progress(expectedTotal ? 0 : -1, 0, expectedTotal);
    }
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
    NSString *relative;
    while (ok && (relative = [enumerator nextObject])) {
        @autoreleasepool {
            NSString *full = [root stringByAppendingPathComponent:relative];
            struct stat st;
            if (lstat(full.fileSystemRepresentation, &st) != 0) continue;
            struct archive_entry *entry = archive_entry_new();
            archive_entry_set_pathname(entry, relative.UTF8String);
            archive_entry_set_mtime(entry, st.st_mtime, 0);
            if (S_ISLNK(st.st_mode)) {
                char linkBuffer[4096];
                ssize_t n = readlink(full.fileSystemRepresentation, linkBuffer, sizeof(linkBuffer) - 1);
                if (n <= 0) { archive_entry_free(entry); continue; }
                linkBuffer[n] = 0;
                archive_entry_set_filetype(entry, AE_IFLNK);
                archive_entry_set_symlink(entry, linkBuffer);
                archive_entry_set_perm(entry, 0777);
                ok = archive_write_header(writer, entry) == ARCHIVE_OK;
            } else if (S_ISREG(st.st_mode)) {
                archive_entry_set_filetype(entry, AE_IFREG);
                archive_entry_set_perm(entry, (st.st_mode & 0111) ? 0755 : 0644);
                archive_entry_set_size(entry, st.st_size);
                ok = archive_write_header(writer, entry) == ARCHIVE_OK;
                if (ok) {
                    FILE *in = fopen(full.fileSystemRepresentation, "rb");
                    if (!in) ok = NO;
                    char buffer[65536];
                    size_t length;
                    while (ok && (length = fread(buffer, 1, sizeof(buffer), in)) > 0) {
                        ok = archive_write_data(writer, buffer, length) == (la_ssize_t)length;
                        if (ok && progress) {
                            writtenTotal += length;
                            double fraction = expectedTotal
                                ? MIN((double)writtenTotal / (double)expectedTotal, 1.0) : -1;
                            progress(fraction, writtenTotal, expectedTotal);
                        }
                    }
                    if (in) fclose(in);
                }
            } else {
                archive_entry_free(entry);
                continue;
            }
            archive_entry_free(entry);
        }
    }
    if (archive_write_close(writer) != ARCHIVE_OK) ok = NO;
    archive_write_free(writer);
    if (ok && progress) progress(1.0, writtenTotal, expectedTotal ?: writtenTotal);
    if (!ok) {
        [fm removeItemAtPath:output error:nil];
        return ZSIPFail(error, ZSIPLoc(@"تعذر تغليف IPA المعدّل، تحقق من مساحة التخزين", @"Could not package the modified IPA; check available storage"));
    }
    return YES;
}

#pragma mark - Mach-O helpers

typedef struct {
    NSUInteger offset;
    NSUInteger size;
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    uint32_t align;
} ZSIPSlice;

static BOOL ZSIPParseSlices(NSData *data, NSMutableArray<NSValue *> *slices, NSError **error) {
    if (data.length < 4) return ZSIPFail(error, ZSIPLoc(@"ملف Mach-O ناقص", @"The Mach-O file is truncated"));
    const uint8_t *bytes = data.bytes;
    uint32_t magicBE = ZSBE32(bytes);
    if (magicBE == FAT_MAGIC || magicBE == FAT_CIGAM) {
        if (data.length < sizeof(struct fat_header)) return ZSIPFail(error, ZSIPLoc(@"ترويسة Mach-O تالفة", @"The Mach-O header is corrupted"));
        uint32_t count = ZSBE32(bytes + 4);
        if (count == 0 || count > 16) return ZSIPFail(error, ZSIPLoc(@"عدد شرائح Mach-O غير صالح", @"Invalid number of Mach-O slices"));
        NSUInteger entrySize = sizeof(struct fat_arch);
        if (data.length < sizeof(struct fat_header) + count * entrySize) return ZSIPFail(error, ZSIPLoc(@"ترويسة Mach-O تالفة", @"The Mach-O header is corrupted"));
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *p = bytes + sizeof(struct fat_header) + i * entrySize;
            ZSIPSlice slice;
            slice.cputype = (cpu_type_t)ZSBE32(p);
            slice.cpusubtype = (cpu_subtype_t)ZSBE32(p + 4);
            slice.offset = ZSBE32(p + 8);
            slice.size = ZSBE32(p + 12);
            slice.align = ZSBE32(p + 16);
            if (slice.offset > data.length || slice.size > data.length - slice.offset)
                return ZSIPFail(error, ZSIPLoc(@"شريحة Mach-O خارج حدود الملف", @"A Mach-O slice lies outside the file bounds"));
            [slices addObject:[NSValue valueWithBytes:&slice objCType:@encode(ZSIPSlice)]];
        }
        return YES;
    }
    if (magicBE == FAT_MAGIC_64 || magicBE == FAT_CIGAM_64) {
        if (data.length < sizeof(struct fat_header)) return ZSIPFail(error, ZSIPLoc(@"ترويسة Mach-O تالفة", @"The Mach-O header is corrupted"));
        uint32_t count = ZSBE32(bytes + 4);
        if (count == 0 || count > 16 ||
            data.length < sizeof(struct fat_header) + count * sizeof(struct fat_arch_64))
            return ZSIPFail(error, ZSIPLoc(@"ترويسة Mach-O تالفة", @"The Mach-O header is corrupted"));
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *p = bytes + sizeof(struct fat_header) + i * sizeof(struct fat_arch_64);
            ZSIPSlice slice;
            slice.cputype = (cpu_type_t)ZSBE32(p);
            slice.cpusubtype = (cpu_subtype_t)ZSBE32(p + 4);
            slice.offset = ((uint64_t)ZSBE32(p + 8) << 32) | ZSBE32(p + 12);
            slice.size = ((uint64_t)ZSBE32(p + 16) << 32) | ZSBE32(p + 20);
            slice.align = ZSBE32(p + 24);
            if (slice.offset > data.length || slice.size > data.length - slice.offset)
                return ZSIPFail(error, ZSIPLoc(@"شريحة Mach-O خارج حدود الملف", @"A Mach-O slice lies outside the file bounds"));
            [slices addObject:[NSValue valueWithBytes:&slice objCType:@encode(ZSIPSlice)]];
        }
        return YES;
    }
    struct mach_header_64 header;
    if (data.length < sizeof(header)) return ZSIPFail(error, ZSIPLoc(@"ملف Mach-O ناقص", @"The Mach-O file is truncated"));
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return ZSIPFail(error, ZSIPLoc(@"الملف ليس Mach-O ‏64 بت", @"The file is not a 64-bit Mach-O"));
    ZSIPSlice slice = {0, data.length, header.cputype, header.cpusubtype, 14};
    [slices addObject:[NSValue valueWithBytes:&slice objCType:@encode(ZSIPSlice)]];
    return YES;
}

static BOOL ZSIPIsARM64Slice(NSData *sliceData, uint32_t *filetype) {
    if (sliceData.length < sizeof(struct mach_header_64)) return NO;
    struct mach_header_64 header;
    memcpy(&header, sliceData.bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64) return NO;
    if (filetype) *filetype = header.filetype;
    return YES;
}

// Apply a transform to every arm64 slice; rebuilds fat binaries when needed.
static BOOL ZSIPTransformMachO(NSString *path,
                               BOOL (^transform)(NSMutableData *slice, NSError **error),
                               NSError **error) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return ZSIPFail(error, ZSIPLoc(@"تعذر قراءة الملف التنفيذي", @"Could not read the executable"));
    NSMutableArray<NSValue *> *slices = [NSMutableArray array];
    if (!ZSIPParseSlices(data, slices, error)) return NO;
    BOOL isFat = slices.count > 1 ||
        (data.length >= 4 && (ZSBE32(data.bytes) == FAT_MAGIC || ZSBE32(data.bytes) == FAT_MAGIC_64));
    NSMutableArray<NSData *> *outputs = [NSMutableArray array];
    NSMutableArray<NSValue *> *metas = [NSMutableArray array];
    BOOL touched = NO;
    for (NSValue *value in slices) {
        ZSIPSlice slice;
        [value getValue:&slice];
        NSMutableData *sliceData = [[data subdataWithRange:NSMakeRange(slice.offset, slice.size)] mutableCopy];
        if (ZSIPIsARM64Slice(sliceData, NULL)) {
            NSError *sliceError = nil;
            if (!transform(sliceData, &sliceError)) {
                if (error) *error = sliceError;
                return NO;
            }
            touched = YES;
        }
        [outputs addObject:sliceData];
        [metas addObject:value];
    }
    if (!touched) return ZSIPFail(error, ZSIPLoc(@"لا توجد شريحة arm64 في الملف", @"The file has no arm64 slice"));
    NSMutableData *result;
    if (!isFat) {
        result = [outputs.firstObject mutableCopy];
    } else {
        result = [NSMutableData data];
        uint8_t header[8];
        ZSWriteBE32(header, FAT_MAGIC);
        ZSWriteBE32(header + 4, (uint32_t)outputs.count);
        [result appendBytes:header length:8];
        NSUInteger entriesOffset = result.length;
        [result increaseLengthBy:outputs.count * sizeof(struct fat_arch)];
        for (NSUInteger i = 0; i < outputs.count; i++) {
            ZSIPSlice slice;
            [metas[i] getValue:&slice];
            uint32_t align = MIN(MAX(slice.align, 12U), 16U);
            NSUInteger alignment = 1ULL << align;
            NSUInteger offset = (result.length + alignment - 1) & ~(alignment - 1);
            [result increaseLengthBy:offset - result.length];
            uint8_t *entry = result.mutableBytes + entriesOffset + i * sizeof(struct fat_arch);
            ZSWriteBE32(entry, (uint32_t)slice.cputype);
            ZSWriteBE32(entry + 4, (uint32_t)slice.cpusubtype);
            ZSWriteBE32(entry + 8, (uint32_t)offset);
            ZSWriteBE32(entry + 12, (uint32_t)[outputs[i] length]);
            ZSWriteBE32(entry + 16, align);
            [result appendData:outputs[i]];
        }
    }
    NSError *writeError = nil;
    if (![result writeToFile:path options:NSDataWritingAtomic error:&writeError]) {
        if (error) *error = writeError;
        return NO;
    }
    chmod(path.fileSystemRepresentation, 0755);
    return YES;
}

static NSArray<NSDictionary *> *ZSIPLoadCommands(NSData *slice) {
    NSMutableArray *commands = [NSMutableArray array];
    if (slice.length < sizeof(struct mach_header_64)) return commands;
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return commands;
    const uint8_t *bytes = slice.bytes;
    NSUInteger offset = sizeof(header);
    NSUInteger end = MIN(slice.length, offset + header.sizeofcmds);
    for (uint32_t i = 0; i < header.ncmds && offset + sizeof(struct load_command) <= end; i++) {
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > end - offset) break;
        NSString *name = nil;
        if ((command.cmd == LC_LOAD_DYLIB || command.cmd == LC_LOAD_WEAK_DYLIB ||
             command.cmd == LC_REEXPORT_DYLIB || command.cmd == LC_LOAD_UPWARD_DYLIB ||
             command.cmd == LC_ID_DYLIB || command.cmd == LC_RPATH) &&
            command.cmdsize > sizeof(struct dylib_command)) {
            struct dylib_command dylib;
            memcpy(&dylib, bytes + offset, MIN(sizeof(dylib), (size_t)command.cmdsize));
            uint32_t nameOffset = (command.cmd == LC_RPATH)
                ? ((struct rpath_command *)&dylib)->path.offset : dylib.dylib.name.offset;
            if (nameOffset < command.cmdsize) {
                const char *raw = (const char *)bytes + offset + nameOffset;
                NSUInteger maxLength = command.cmdsize - nameOffset;
                NSUInteger length = strnlen(raw, maxLength);
                name = [[NSString alloc] initWithBytes:raw length:length encoding:NSUTF8StringEncoding];
            }
        }
        [commands addObject:@{@"offset": @(offset), @"cmd": @(command.cmd),
                              @"cmdsize": @(command.cmdsize), @"name": name ?: @""}];
        offset += command.cmdsize;
    }
    return commands;
}

static NSUInteger ZSIPHeaderSlackEnd(NSData *slice) {
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    const uint8_t *bytes = slice.bytes;
    NSUInteger slackEnd = slice.length;
    NSUInteger offset = sizeof(header);
    NSUInteger end = MIN(slice.length, offset + header.sizeofcmds);
    for (uint32_t i = 0; i < header.ncmds && offset + sizeof(struct load_command) <= end; i++) {
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > end - offset) break;
        if (command.cmd == LC_SEGMENT_64 && command.cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 segment;
            memcpy(&segment, bytes + offset, sizeof(segment));
            if (segment.fileoff > 0 && segment.filesize > 0)
                slackEnd = MIN(slackEnd, (NSUInteger)segment.fileoff);
            NSUInteger sectionOffset = offset + sizeof(segment);
            for (uint32_t s = 0; s < segment.nsects &&
                 sectionOffset + sizeof(struct section_64) <= offset + command.cmdsize; s++) {
                struct section_64 section;
                memcpy(&section, bytes + sectionOffset, sizeof(section));
                if (section.offset > 0 && section.size > 0)
                    slackEnd = MIN(slackEnd, (NSUInteger)section.offset);
                sectionOffset += sizeof(section);
            }
        }
        offset += command.cmdsize;
    }
    return slackEnd;
}

// Canonical form for comparing load-command paths. @loader_path and
// @executable_path name the same directory in the main executable (the only
// binary this file adds load commands to), and trailing slashes / "/./" /
// resolvable "/../" segments do not change the directory an rpath means.
// Without this, injecting into an app that already carries e.g.
// "@loader_path/Frameworks" added a second, duplicate rpath
// "@executable_path/Frameworks".
static NSString *ZSIPCanonicalLoadPath(NSString *name) {
    if (!name.length) return @"";
    NSString *path = name;
    while (path.length > 1 && [path hasSuffix:@"/"])
        path = [path substringToIndex:path.length - 1];
    if ([path isEqualToString:@"@loader_path"]) path = @"@executable_path";
    else if ([path hasPrefix:@"@loader_path/"])
        path = [@"@executable_path" stringByAppendingString:[path substringFromIndex:@"@loader_path".length]];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (!part.length || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."] && parts.count > 1 &&
            ![parts.lastObject isEqualToString:@".."]) {
            [parts removeLastObject];
            continue;
        }
        [parts addObject:part];
    }
    NSString *joined = [parts componentsJoinedByString:@"/"];
    if ([path hasPrefix:@"/"]) joined = [@"/" stringByAppendingString:joined];
    return joined;
}

static BOOL ZSIPIsLoadCommand(uint32_t cmd) {
    return cmd == LC_LOAD_DYLIB || cmd == LC_LOAD_WEAK_DYLIB ||
           cmd == LC_REEXPORT_DYLIB || cmd == LC_LOAD_UPWARD_DYLIB;
}

static BOOL ZSIPAddLoadCommand(NSMutableData *slice, uint32_t cmd, NSString *name, NSError **error) {
    NSString *canonical = ZSIPCanonicalLoadPath(name);
    NSArray<NSDictionary *> *existingCommands = ZSIPLoadCommands(slice);
    NSMutableArray<NSString *> *rpaths = [NSMutableArray array];
    for (NSDictionary *existing in existingCommands) {
        if ([existing[@"cmd"] unsignedIntValue] == LC_RPATH)
            [rpaths addObject:ZSIPCanonicalLoadPath(existing[@"name"])];
    }
    for (NSDictionary *existing in existingCommands) {
        uint32_t existingCmd = [existing[@"cmd"] unsignedIntValue];
        NSString *existingName = existing[@"name"];
        if (!existingName.length) continue;
        NSString *existingCanonical = ZSIPCanonicalLoadPath(existingName);
        // Same rpath, or the same library already loaded under any load
        // command kind: adding another command would only duplicate it.
        if (cmd == LC_RPATH && existingCmd == LC_RPATH &&
            [existingCanonical isEqualToString:canonical])
            return YES;
        if (ZSIPIsLoadCommand(cmd) && ZSIPIsLoadCommand(existingCmd)) {
            if ([existingCanonical isEqualToString:canonical]) return YES;
            // "@rpath/Foo.dylib" with an rpath of "@executable_path/Frameworks"
            // is the same file as "@executable_path/Frameworks/Foo.dylib".
            if ([existingName hasPrefix:@"@rpath/"]) {
                NSString *rest = [existingName substringFromIndex:@"@rpath/".length];
                for (NSString *rpath in rpaths) {
                    NSString *candidate = ZSIPCanonicalLoadPath(
                        [rpath stringByAppendingPathComponent:rest]);
                    if ([candidate isEqualToString:canonical]) return YES;
                }
            }
            if ([name hasPrefix:@"@rpath/"]) {
                NSString *rest = [name substringFromIndex:@"@rpath/".length];
                for (NSString *rpath in rpaths) {
                    NSString *candidate = ZSIPCanonicalLoadPath(
                        [rpath stringByAppendingPathComponent:rest]);
                    if ([candidate isEqualToString:existingCanonical]) return YES;
                }
            }
        }
    }
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    NSData *nameData = [name dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger baseSize = (cmd == LC_RPATH) ? sizeof(struct rpath_command) : sizeof(struct dylib_command);
    NSUInteger cmdsize = (baseSize + nameData.length + 1 + 7) & ~7ULL;
    NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
    if (commandsEnd + cmdsize > ZSIPHeaderSlackEnd(slice) || commandsEnd + cmdsize > slice.length) {
        return ZSIPFail(error, ZSIPLoc(@"لا توجد مساحة كافية في ترويسة الملف التنفيذي لإضافة أمر تحميل جديد", @"Not enough room in the executable header to add a new load command"));
    }
    uint8_t *bytes = slice.mutableBytes;
    memset(bytes + commandsEnd, 0, cmdsize);
    if (cmd == LC_RPATH) {
        struct rpath_command command = {cmd, (uint32_t)cmdsize, {(uint32_t)baseSize}};
        memcpy(bytes + commandsEnd, &command, sizeof(command));
    } else {
        struct dylib_command command = {0};
        command.cmd = cmd;
        command.cmdsize = (uint32_t)cmdsize;
        command.dylib.name.offset = (uint32_t)baseSize;
        command.dylib.timestamp = 2;
        command.dylib.current_version = 0x10000;
        command.dylib.compatibility_version = 0x10000;
        memcpy(bytes + commandsEnd, &command, sizeof(command));
    }
    memcpy(bytes + commandsEnd + baseSize, nameData.bytes, nameData.length);
    header.ncmds += 1;
    header.sizeofcmds += (uint32_t)cmdsize;
    memcpy(bytes, &header, sizeof(header));
    return YES;
}

// Remove the single load command at offset, shifting the remaining
// commands down and zeroing the freed tail so header slack stays clean.
static BOOL ZSIPRemoveLoadCommandAtOffset(NSMutableData *slice, NSUInteger offset) {
    if (slice.length < sizeof(struct mach_header_64)) return NO;
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
    if (offset + sizeof(struct load_command) > commandsEnd || commandsEnd > slice.length)
        return NO;
    struct load_command command;
    memcpy(&command, (const uint8_t *)slice.bytes + offset, sizeof(command));
    if (command.cmdsize < sizeof(command) || offset + command.cmdsize > commandsEnd)
        return NO;
    uint8_t *bytes = slice.mutableBytes;
    memmove(bytes + offset, bytes + offset + command.cmdsize,
            commandsEnd - (offset + command.cmdsize));
    memset(bytes + commandsEnd - command.cmdsize, 0, command.cmdsize);
    header.ncmds -= 1;
    header.sizeofcmds -= command.cmdsize;
    memcpy(bytes, &header, sizeof(header));
    return YES;
}

// Remove load commands whose name matches exactly. The previous
// suffix match could strip the load command of a different library that
// merely shared a file name (e.g. Frameworks/A/Foo.dylib vs
// Frameworks/B/Foo.dylib), breaking the exported app.
static void ZSIPRemoveLoadCommandsWithNames(NSMutableData *slice, NSSet<NSString *> *names) {
    if (!names.count) return;
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSDictionary *command in ZSIPLoadCommands(slice)) {
            if (ZSIPIsLoadCommand([command[@"cmd"] unsignedIntValue]) &&
                [names containsObject:command[@"name"]]) {
                changed = ZSIPRemoveLoadCommandAtOffset(
                    slice, [command[@"offset"] unsignedIntegerValue]);
                break;
            }
        }
    }
}

// Drop duplicate LC_RPATH entries (same canonical directory), keeping the
// first. dyld searches rpaths in order, so removing later duplicates of
// the same directory cannot change which library is found.
static void ZSIPRemoveDuplicateRPaths(NSMutableData *slice) {
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (NSDictionary *command in ZSIPLoadCommands(slice)) {
            if ([command[@"cmd"] unsignedIntValue] != LC_RPATH) continue;
            NSString *canonical = ZSIPCanonicalLoadPath(command[@"name"]);
            if (!canonical.length) continue;
            if ([seen containsObject:canonical]) {
                changed = ZSIPRemoveLoadCommandAtOffset(
                    slice, [command[@"offset"] unsignedIntegerValue]);
                break;
            }
            [seen addObject:canonical];
        }
    }
}

// Write a bare ad-hoc CodeDirectory (SHA-256, 16K pages) into the slice.
// This is a placeholder signature: the user's signer replaces it.
static BOOL ZSIPAdHocSignSlice(NSMutableData *slice, NSString *identifier,
                               NSData *infoPlist, NSData *codeResources, NSError **error) {
    struct mach_header_64 header;
    if (slice.length < sizeof(header)) return ZSIPFail(error, ZSIPLoc(@"ملف Mach-O ناقص", @"The Mach-O file is truncated"));
    memcpy(&header, slice.bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return ZSIPFail(error, ZSIPLoc(@"الملف ليس Mach-O ‏64 بت", @"The file is not a 64-bit Mach-O"));
    NSUInteger signatureOffset = NSNotFound, linkeditOffset = NSNotFound;
    struct linkedit_data_command signature = {0};
    struct segment_command_64 linkedit = {0}, text = {0};
    BOOL hasText = NO;
    const uint8_t *bytes = slice.bytes;
    NSUInteger offset = sizeof(header);
    NSUInteger end = MIN(slice.length, offset + header.sizeofcmds);
    for (uint32_t i = 0; i < header.ncmds && offset + sizeof(struct load_command) <= end; i++) {
        struct load_command command;
        memcpy(&command, bytes + offset, sizeof(command));
        if (command.cmdsize < sizeof(command) || command.cmdsize > end - offset)
            return ZSIPFail(error, ZSIPLoc(@"أوامر تحميل Mach-O تالفة", @"The Mach-O load commands are corrupted"));
        if (command.cmd == LC_CODE_SIGNATURE && command.cmdsize >= sizeof(signature)) {
            signatureOffset = offset;
            memcpy(&signature, bytes + offset, sizeof(signature));
        } else if (command.cmd == LC_SEGMENT_64 && command.cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 segment;
            memcpy(&segment, bytes + offset, sizeof(segment));
            if (strncmp(segment.segname, "__LINKEDIT", 16) == 0) {
                linkeditOffset = offset;
                linkedit = segment;
            } else if (strncmp(segment.segname, "__TEXT", 16) == 0) {
                text = segment;
                hasText = YES;
            }
        }
        offset += command.cmdsize;
    }
    if (linkeditOffset == NSNotFound) return ZSIPFail(error, ZSIPLoc(@"لا يوجد مقطع __LINKEDIT للتوقيع", @"No __LINKEDIT segment available for signing"));

    uint32_t codeLimit;
    if (signatureOffset != NSNotFound) {
        if (signature.dataoff == 0 || signature.dataoff > slice.length)
            return ZSIPFail(error, ZSIPLoc(@"موضع التوقيع الأصلي غير صالح", @"The original signature location is invalid"));
        codeLimit = signature.dataoff;
    } else {
        codeLimit = (uint32_t)((slice.length + 15) & ~15ULL);
    }
    const uint32_t pageSize = 16384;
    const uint32_t specialCount = 7;
    uint32_t codeSlots = (codeLimit + pageSize - 1) / pageSize;
    NSData *identData = [identifier dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    const uint32_t cdHeaderSize = 88;
    uint32_t identOffset = cdHeaderSize;
    uint32_t hashOffset = (identOffset + (uint32_t)identData.length + 1 + 7) & ~7U;
    hashOffset += specialCount * CC_SHA256_DIGEST_LENGTH;
    uint32_t cdLength = hashOffset + codeSlots * CC_SHA256_DIGEST_LENGTH;
    uint32_t superLength = 12 + 8 + cdLength;
    uint32_t needed = (superLength + 15) & ~15U;

    if (signatureOffset == NSNotFound) {
        // Append a signature and add LC_CODE_SIGNATURE in header slack.
        NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
        if (commandsEnd + sizeof(signature) > ZSIPHeaderSlackEnd(slice))
            return ZSIPFail(error, ZSIPLoc(@"لا توجد مساحة في الترويسة لإضافة توقيع", @"Not enough room in the header to add a signature"));
        if (slice.length < codeLimit) [slice increaseLengthBy:codeLimit - slice.length];
        [slice increaseLengthBy:needed];
        uint8_t *mutable = slice.mutableBytes;
        struct linkedit_data_command command = {LC_CODE_SIGNATURE, sizeof(command), codeLimit, needed};
        memcpy(mutable + commandsEnd, &command, sizeof(command));
        header.ncmds += 1;
        header.sizeofcmds += sizeof(command);
        memcpy(mutable, &header, sizeof(header));
        signature = command;
        signatureOffset = commandsEnd;
        // Grow __LINKEDIT to cover the appended signature.
        struct segment_command_64 updated = linkedit;
        uint64_t newEnd = (uint64_t)codeLimit + needed;
        if (newEnd > updated.fileoff + updated.filesize) {
            updated.filesize = newEnd - updated.fileoff;
            uint64_t vmSize = (updated.filesize + 0x3fffULL) & ~0x3fffULL;
            if (vmSize > updated.vmsize) updated.vmsize = vmSize;
            memcpy(mutable + linkeditOffset, &updated, sizeof(updated));
        }
    } else if (signature.datasize < needed) {
        BOOL atEOF = (uint64_t)signature.dataoff + signature.datasize == slice.length &&
                     linkedit.fileoff + linkedit.filesize == slice.length;
        if (!atEOF) return ZSIPFail(error, ZSIPLoc(@"مساحة التوقيع الأصلية صغيرة ولا يمكن توسيعها بأمان", @"The original signature space is too small and cannot be expanded safely"));
        [slice setLength:codeLimit];
        [slice increaseLengthBy:needed];
        uint8_t *mutable = slice.mutableBytes;
        struct linkedit_data_command updated = signature;
        updated.datasize = needed;
        memcpy(mutable + signatureOffset, &updated, sizeof(updated));
        signature = updated;
        struct segment_command_64 updatedLinkedit = linkedit;
        updatedLinkedit.filesize = (uint64_t)codeLimit + needed - updatedLinkedit.fileoff;
        uint64_t vmSize = (updatedLinkedit.filesize + 0x3fffULL) & ~0x3fffULL;
        if (vmSize > updatedLinkedit.vmsize) updatedLinkedit.vmsize = vmSize;
        memcpy(mutable + linkeditOffset, &updatedLinkedit, sizeof(updatedLinkedit));
    }

    uint8_t *mutable = slice.mutableBytes;
    uint8_t *super = mutable + signature.dataoff;
    memset(super, 0, signature.datasize);
    ZSWriteBE32(super, 0xFADE0CC0);
    ZSWriteBE32(super + 4, superLength);
    ZSWriteBE32(super + 8, 1);
    ZSWriteBE32(super + 12, 0);
    ZSWriteBE32(super + 16, 20);
    uint8_t *cd = super + 20;
    ZSWriteBE32(cd, 0xFADE0C02);
    ZSWriteBE32(cd + 4, cdLength);
    ZSWriteBE32(cd + 8, 0x20400);
    ZSWriteBE32(cd + 12, 0x2); // CS_ADHOC
    ZSWriteBE32(cd + 16, hashOffset);
    ZSWriteBE32(cd + 20, identOffset);
    ZSWriteBE32(cd + 24, specialCount);
    ZSWriteBE32(cd + 28, codeSlots);
    ZSWriteBE32(cd + 32, codeLimit);
    cd[36] = CC_SHA256_DIGEST_LENGTH;
    cd[37] = 2; // SHA-256
    cd[38] = 0;
    cd[39] = 14; // 16K pages
    if (hasText) {
        uint64_t execBase = text.fileoff;
        uint64_t execLimit = text.filesize;
        for (int i = 0; i < 8; i++) {
            cd[64 + i] = (execBase >> (56 - i * 8)) & 0xff;
            cd[72 + i] = (execLimit >> (56 - i * 8)) & 0xff;
        }
        if (header.filetype == MH_EXECUTE) ZSWriteBE32(cd + 80, 0x1);
    }
    memcpy(cd + identOffset, identData.bytes, identData.length);
    // Special slots: -1 Info.plist, -3 CodeResources (others zero).
    if (infoPlist.length)
        CC_SHA256(infoPlist.bytes, (CC_LONG)infoPlist.length,
                  cd + hashOffset - 1 * CC_SHA256_DIGEST_LENGTH);
    if (codeResources.length)
        CC_SHA256(codeResources.bytes, (CC_LONG)codeResources.length,
                  cd + hashOffset - 3 * CC_SHA256_DIGEST_LENGTH);
    for (uint32_t page = 0; page < codeSlots; page++) {
        uint64_t start = (uint64_t)page * pageSize;
        uint32_t length = (uint32_t)MIN((uint64_t)pageSize, codeLimit - start);
        CC_SHA256(mutable + start, length, cd + hashOffset + page * CC_SHA256_DIGEST_LENGTH);
    }
    return YES;
}

static BOOL ZSIPAdHocSignFile(NSString *path, NSString *identifier,
                              NSData *infoPlist, NSData *codeResources, NSError **error) {
    return ZSIPTransformMachO(path, ^BOOL(NSMutableData *slice, NSError **sliceError) {
        return ZSIPAdHocSignSlice(slice, identifier, infoPlist, codeResources, sliceError);
    }, error);
}

static NSArray<NSString *> *ZSIPLoadedLibraryNames(NSString *executablePath) {
    NSData *data = [NSData dataWithContentsOfFile:executablePath];
    NSMutableArray<NSValue *> *slices = [NSMutableArray array];
    if (!data || !ZSIPParseSlices(data, slices, nil)) return @[];
    NSMutableSet *names = [NSMutableSet set];
    for (NSValue *value in slices) {
        ZSIPSlice slice;
        [value getValue:&slice];
        NSData *sliceData = [data subdataWithRange:NSMakeRange(slice.offset, slice.size)];
        if (!ZSIPIsARM64Slice(sliceData, NULL)) continue;
        for (NSDictionary *command in ZSIPLoadCommands(sliceData)) {
            uint32_t cmd = [command[@"cmd"] unsignedIntValue];
            if (cmd == LC_LOAD_DYLIB || cmd == LC_LOAD_WEAK_DYLIB ||
                cmd == LC_REEXPORT_DYLIB || cmd == LC_LOAD_UPWARD_DYLIB) {
                NSString *name = command[@"name"];
                if (name.length) [names addObject:name];
            }
        }
    }
    return names.allObjects;
}

// The Mach-O binary inside a library entry: the file itself for a dylib,
// the bundle executable for a framework (its name is not guaranteed to
// match the framework name).
static NSString *ZSIPLibraryBinaryPath(NSString *path, BOOL isFramework) {
    if (!isFramework) return path;
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
                           [path stringByAppendingPathComponent:@"Info.plist"]];
    NSString *executable = plist[@"CFBundleExecutable"];
    if (![executable isKindOfClass:NSString.class] || !executable.length)
        executable = path.lastPathComponent.stringByDeletingPathExtension;
    return [path stringByAppendingPathComponent:executable];
}

static NSString *ZSIPStandardPath(NSString *path) {
    if (!path.length) return @"";
    return path.stringByStandardizingPath.stringByResolvingSymlinksInPath;
}

// Absolute paths a load-command name can resolve to, given the referencing
// binary and its rpaths. Empty for bare names dyld resolves via its own
// search paths, which cannot be pinned to a file inside the app.
static NSString *ZSIPExecutableDirectory(NSString *appPath, NSString *binaryPath) {
    if (![binaryPath hasPrefix:[appPath stringByAppendingString:@"/"]]) return appPath;
    NSString *relative = [binaryPath substringFromIndex:appPath.length + 1];
    NSArray<NSString *> *components = relative.pathComponents;
    for (NSUInteger i = 0; i < components.count; i++) {
        if ([components[i] hasSuffix:@".appex"] || [components[i] hasSuffix:@".app"]) {
            NSString *directory = appPath;
            for (NSUInteger j = 0; j <= i; j++)
                directory = [directory stringByAppendingPathComponent:components[j]];
            return directory;
        }
    }
    return appPath;
}

static NSArray<NSString *> *ZSIPLoadNameCandidates(NSString *name, NSString *appPath,
                                                   NSString *binaryPath,
                                                   NSArray<NSString *> *rpaths) {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *loaderDir = binaryPath.stringByDeletingLastPathComponent;
    NSString *executableDir = ZSIPExecutableDirectory(appPath, binaryPath);
    if ([name isEqualToString:@"@executable_path"]) {
        [candidates addObject:executableDir];
    } else if ([name hasPrefix:@"@executable_path/"]) {
        [candidates addObject:[executableDir stringByAppendingPathComponent:
                               [name substringFromIndex:@"@executable_path/".length]]];
    } else if ([name isEqualToString:@"@loader_path"]) {
        [candidates addObject:loaderDir];
    } else if ([name hasPrefix:@"@loader_path/"]) {
        [candidates addObject:[loaderDir stringByAppendingPathComponent:
                               [name substringFromIndex:@"@loader_path/".length]]];
    } else if ([name hasPrefix:@"@rpath/"]) {
        NSString *rest = [name substringFromIndex:@"@rpath/".length];
        for (NSString *rpath in rpaths) {
            NSString *base = nil;
            if ([rpath isEqualToString:@"@executable_path"]) base = executableDir;
            else if ([rpath hasPrefix:@"@executable_path/"])
                base = [executableDir stringByAppendingPathComponent:
                        [rpath substringFromIndex:@"@executable_path/".length]];
            else if ([rpath isEqualToString:@"@loader_path"]) base = loaderDir;
            else if ([rpath hasPrefix:@"@loader_path/"])
                base = [loaderDir stringByAppendingPathComponent:
                        [rpath substringFromIndex:@"@loader_path/".length]];
            else if (rpath.isAbsolutePath) base = rpath;
            if (base) [candidates addObject:[base stringByAppendingPathComponent:rest]];
        }
    } else if (name.isAbsolutePath) {
        [candidates addObject:name];
    }
    NSMutableArray<NSString *> *standardized = [NSMutableArray array];
    for (NSString *candidate in candidates)
        [standardized addObject:ZSIPStandardPath(candidate)];
    return standardized;
}

// Mach-O binaries worth scanning for library references: the main
// executable, every dylib in the bundle, and the executable of every
// nested framework / extension / app.
static NSArray<NSString *> *ZSIPBundleBinaries(NSString *appPath, NSString *executablePath) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableOrderedSet<NSString *> *binaries = [NSMutableOrderedSet orderedSet];
    if (executablePath.length) [binaries addObject:executablePath];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:appPath];
    NSString *relative;
    while ((relative = [enumerator nextObject])) {
        NSString *full = [appPath stringByAppendingPathComponent:relative];
        if ([relative hasSuffix:@".dylib"]) {
            [binaries addObject:full];
        } else if ([relative hasSuffix:@".framework"] || [relative hasSuffix:@".appex"] ||
                   [relative hasSuffix:@".app"]) {
            NSString *binary = ZSIPLibraryBinaryPath(full, YES);
            if ([fm fileExistsAtPath:binary]) [binaries addObject:binary];
        }
    }
    return binaries.array;
}

// Every load command in the bundle that references the given library
// binary. Each entry: binary (path relative to the app), cmd, name.
// Deleting a library is only safe when this list is empty or limited to
// the main executable (whose load commands we can remove) and weak loads
// (which dyld tolerates missing); anything else would leave a dangling
// reference and the exported app would crash at launch.
static NSArray<NSDictionary *> *ZSIPLibraryReferences(NSString *appPath,
                                                      NSString *executablePath,
                                                      NSString *targetBinaryPath) {
    NSString *target = ZSIPStandardPath(targetBinaryPath);
    NSMutableArray<NSDictionary *> *references = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *binary in ZSIPBundleBinaries(appPath, executablePath)) {
        if ([ZSIPStandardPath(binary) isEqualToString:target]) continue;
        NSData *data = [NSData dataWithContentsOfFile:binary];
        NSMutableArray<NSValue *> *slices = [NSMutableArray array];
        if (!data || !ZSIPParseSlices(data, slices, nil)) continue;
        NSString *relativeBinary = [binary hasPrefix:[appPath stringByAppendingString:@"/"]]
            ? [binary substringFromIndex:appPath.length + 1] : binary.lastPathComponent;
        for (NSValue *value in slices) {
            ZSIPSlice slice;
            [value getValue:&slice];
            NSData *sliceData = [data subdataWithRange:NSMakeRange(slice.offset, slice.size)];
            if (!ZSIPIsARM64Slice(sliceData, NULL)) continue;
            NSArray<NSDictionary *> *commands = ZSIPLoadCommands(sliceData);
            NSMutableArray<NSString *> *rpaths = [NSMutableArray array];
            for (NSDictionary *command in commands) {
                if ([command[@"cmd"] unsignedIntValue] == LC_RPATH &&
                    [command[@"name"] length])
                    [rpaths addObject:command[@"name"]];
            }
            for (NSDictionary *command in commands) {
                uint32_t cmd = [command[@"cmd"] unsignedIntValue];
                if (!ZSIPIsLoadCommand(cmd)) continue;
                NSString *name = command[@"name"];
                if (!name.length) continue;
                BOOL matches = [ZSIPLoadNameCandidates(name, appPath, binary, rpaths)
                                containsObject:target];
                // A bare file name cannot be resolved exactly; treat a
                // name match as a reference so deletion stays conservative.
                if (!matches && ![name containsString:@"/"] &&
                    [name isEqualToString:targetBinaryPath.lastPathComponent])
                    matches = YES;
                if (!matches) continue;
                NSString *key = [NSString stringWithFormat:@"%@|%u|%@",
                                 relativeBinary, cmd, name];
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                [references addObject:@{@"binary": relativeBinary, @"cmd": @(cmd),
                                        @"name": name}];
            }
        }
    }
    return references;
}

static BOOL ZSIPRegenerateCodeResources(NSString *bundlePath, NSString *executableName, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    NSMutableDictionary *files2 = [NSMutableDictionary dictionary];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:bundlePath];
    NSString *relative;
    while ((relative = [enumerator nextObject])) {
        if ([relative isEqualToString:executableName] ||
            [relative isEqualToString:@"Info.plist"] ||
            [relative isEqualToString:@"PkgInfo"] ||
            [relative isEqualToString:@"embedded.mobileprovision"] ||
            [relative hasPrefix:@"_CodeSignature/"] ||
            [relative hasPrefix:@"SC_Info/"]) continue;
        NSString *full = [bundlePath stringByAppendingPathComponent:relative];
        struct stat st;
        if (lstat(full.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) continue;
        NSData *data = [NSData dataWithContentsOfFile:full];
        if (!data) continue;
        unsigned char sha1[CC_SHA1_DIGEST_LENGTH];
        unsigned char sha256[CC_SHA256_DIGEST_LENGTH];
        CC_SHA1(data.bytes, (CC_LONG)data.length, sha1);
        CC_SHA256(data.bytes, (CC_LONG)data.length, sha256);
        BOOL optional = [relative rangeOfString:@".lproj/"].location != NSNotFound;
        if (optional) {
            files[relative] = @{@"hash": [NSData dataWithBytes:sha1 length:sizeof(sha1)], @"optional": @YES};
            files2[relative] = @{@"hash2": [NSData dataWithBytes:sha256 length:sizeof(sha256)], @"optional": @YES};
        } else {
            files[relative] = [NSData dataWithBytes:sha1 length:sizeof(sha1)];
            files2[relative] = @{@"hash2": [NSData dataWithBytes:sha256 length:sizeof(sha256)]};
        }
    }
    NSDictionary *rules = @{
        @"^.*": @YES,
        @"^.*\\.lproj/": @{@"optional": @YES, @"weight": @1000},
        @"^.*\\.lproj/locversion.plist$": @{@"omit": @YES, @"weight": @1100},
        @"^Base\\.lproj/": @{@"weight": @1010},
        @"^version\\.plist$": @YES
    };
    NSDictionary *rules2 = @{
        @".*": @YES,
        @".*\\.dSYM($|/)": @{@"weight": @11},
        @"^(.*/)?\\.DS_Store$": @{@"omit": @YES, @"weight": @2000},
        @"^.*\\.lproj/": @{@"optional": @YES, @"weight": @1000},
        @"^.*\\.lproj/locversion.plist$": @{@"omit": @YES, @"weight": @1100},
        @"^Base\\.lproj/": @{@"weight": @1010},
        @"^Info\\.plist$": @{@"omit": @YES, @"weight": @20},
        @"^PkgInfo$": @{@"omit": @YES, @"weight": @20},
        @"^embedded\\.mobileprovision$": @{@"weight": @20},
        @"^version\\.plist$": @YES
    };
    NSDictionary *resources = @{@"files": files, @"files2": files2, @"rules": rules, @"rules2": rules2};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:resources
                                                               format:NSPropertyListBinaryFormat_v1_0
                                                              options:0 error:error];
    if (!data) return NO;
    NSString *dir = [bundlePath stringByAppendingPathComponent:@"_CodeSignature"];
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    return [data writeToFile:[dir stringByAppendingPathComponent:@"CodeResources"]
                     options:NSDataWritingAtomic error:error];
}

#pragma mark - View controller

typedef NS_ENUM(NSInteger, ZSIPPickerMode) {
    ZSIPPickerIPA,
    ZSIPPickerDylib,
};

typedef NS_ENUM(NSInteger, ZSIPSectionKind) {
    ZSIPSectionChoose,
    ZSIPSectionApp,
    ZSIPSectionEdit,
    ZSIPSectionLibraries,
    ZSIPSectionExport,
    ZSIPSectionSaved,
};

@interface ZSIPAToolsViewController : UITableViewController
    <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *workRoot;
@property (nonatomic, copy) NSString *appPath;
@property (nonatomic, strong) NSMutableDictionary *info;
@property (nonatomic, copy) NSString *originalIPAName;
@property (nonatomic, strong) NSArray<NSDictionary *> *libraries;
@property (nonatomic, strong) NSArray<NSDictionary *> *savedEntries;
@property (nonatomic, copy) NSString *currentEntryID;
@property (nonatomic, assign) BOOL currentModified;
// YES when the extracted tree has changes the saved .ipa does not (fresh
// import, or an auto-save that failed), so export must package first.
@property (nonatomic, assign) BOOL currentNeedsPackage;
@property (nonatomic, copy) NSString *autoSaveWarning;
@property (nonatomic, strong) UIView *busyOverlay;
@property (nonatomic, strong) UIProgressView *busyProgressView;
@property (nonatomic, strong) UILabel *busyProgressLabel;
@property (nonatomic, assign) ZSIPPickerMode pickerMode;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL librarySelectionMode;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedLibraryPaths;
@end

@implementation ZSIPAToolsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        // The root controller is created when the app starts, so this also
        // cleans up unedited imports left behind by a previous session
        // that was closed/killed before any edit was made.
        [self cleanupUnmodifiedEntries];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(handleWillTerminate)
                                                   name:UIApplicationWillTerminateNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)handleWillTerminate {
    [self cleanupUnmodifiedEntries];
    // An import that was never edited is only a hidden copy; do not leave
    // it eating storage after the app closes. Edited entries are kept.
    if (!self.currentModified) [self discardUnmodifiedEntry:self.currentEntryID];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = ZSIPLoc(@"أدوات IPA", @"IPA Tools");
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
    self.selectedLibraryPaths = [NSMutableSet set];
    [self reloadLibraries];
    [self reloadSavedEntries];
    [self updateLibrarySelectionActions];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Pick up language changes and saved entries from a previous session.
    self.title = ZSIPLoc(@"أدوات IPA", @"IPA Tools");
    [self reloadSavedEntries];
    [self updateLibrarySelectionActions];
    [self.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.librarySelectionMode)
        [self.navigationController setToolbarHidden:YES animated:animated];
}

- (void)updateLibrarySelectionActions {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateLibrarySelectionActions]; });
        return;
    }
    if (!self.selectedLibraryPaths) self.selectedLibraryPaths = [NSMutableSet set];
    NSMutableSet<NSString *> *valid = [NSMutableSet set];
    for (NSDictionary *library in self.libraries ?: @[]) [valid addObject:library[@"path"]];
    [self.selectedLibraryPaths intersectSet:valid];
    if (!self.libraries.count) self.librarySelectionMode = NO;
    UIBarButtonItem *select = [[UIBarButtonItem alloc]
        initWithTitle:self.librarySelectionMode ? ZSIPLoc(@"إلغاء", @"Cancel")
                                                : ZSIPLoc(@"تحديد متعدد", @"Multi-Select")
                style:UIBarButtonItemStylePlain target:self
               action:@selector(toggleLibrarySelectionMode)];
    self.navigationItem.rightBarButtonItem = self.libraries.count ? select : nil;
    if (self.librarySelectionMode) {
        UIBarButtonItem *all = [[UIBarButtonItem alloc]
            initWithTitle:ZSIPLoc(@"تحديد الكل", @"Select All") style:UIBarButtonItemStylePlain
                   target:self action:@selector(selectAllLibraries)];
        UIBarButtonItem *deleteAll = [[UIBarButtonItem alloc]
            initWithTitle:ZSIPLoc(@"حذف الكل", @"Delete All") style:UIBarButtonItemStylePlain
                   target:self action:@selector(confirmDeleteAllLibraries)];
        deleteAll.tintColor = UIColor.secondaryLabelColor;
        UIBarButtonItem *space = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        UIBarButtonItem *remove = [[UIBarButtonItem alloc]
            initWithTitle:[NSString stringWithFormat:ZSIPLoc(@"حذف (%lu)", @"Delete (%lu)"),
                           (unsigned long)self.selectedLibraryPaths.count]
                    style:UIBarButtonItemStylePlain target:self
                   action:@selector(confirmDeleteSelectedLibraries)];
        remove.enabled = self.selectedLibraryPaths.count > 0;
        remove.tintColor = UIColor.secondaryLabelColor;
        self.toolbarItems = @[all, space, deleteAll, space, remove];
    } else {
        self.toolbarItems = @[];
    }
    [self.navigationController setToolbarHidden:!self.librarySelectionMode animated:YES];
}

- (void)toggleLibrarySelectionMode {
    self.librarySelectionMode = !self.librarySelectionMode;
    [self.selectedLibraryPaths removeAllObjects];
    [self updateLibrarySelectionActions];
    [self.tableView reloadData];
}

- (void)selectAllLibraries {
    for (NSDictionary *library in self.libraries ?: @[])
        [self.selectedLibraryPaths addObject:library[@"path"]];
    [self updateLibrarySelectionActions];
    [self.tableView reloadData];
}

- (NSArray<NSDictionary *> *)selectedLibraries {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (NSDictionary *library in self.libraries ?: @[])
        if ([self.selectedLibraryPaths containsObject:library[@"path"]])
            [result addObject:library];
    return result;
}

- (void)showBusy:(NSString *)title {
    self.busy = YES;
    if (!self.busyOverlay) {
        UIView *overlay = [[UIView alloc] initWithFrame:self.view.bounds];
        overlay.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.45];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIActivityIndicatorView *spinner =
            [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
        spinner.color = UIColor.whiteColor;
        spinner.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        label.textAlignment = NSTextAlignmentCenter;
        label.tag = 7;
        label.numberOfLines = 2;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        UIProgressView *progressView =
            [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        progressView.trackTintColor = [UIColor.whiteColor colorWithAlphaComponent:0.3];
        progressView.progressTintColor = UIColor.whiteColor;
        progressView.hidden = YES;
        progressView.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *progressLabel = [UILabel new];
        progressLabel.textColor = UIColor.whiteColor;
        progressLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
        progressLabel.textAlignment = NSTextAlignmentCenter;
        progressLabel.hidden = YES;
        progressLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [overlay addSubview:spinner];
        [overlay addSubview:label];
        [overlay addSubview:progressView];
        [overlay addSubview:progressLabel];
        [NSLayoutConstraint activateConstraints:@[
            [spinner.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [spinner.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor constant:-64],
            [label.topAnchor constraintEqualToAnchor:spinner.bottomAnchor constant:14],
            [label.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:24],
            [label.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-24],
            [progressView.topAnchor constraintEqualToAnchor:label.bottomAnchor constant:16],
            [progressView.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:48],
            [progressView.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-48],
            [progressLabel.topAnchor constraintEqualToAnchor:progressView.bottomAnchor constant:10],
            [progressLabel.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:24],
            [progressLabel.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-24],
        ]];
        [spinner startAnimating];
        self.busyOverlay = overlay;
        self.busyProgressView = progressView;
        self.busyProgressLabel = progressLabel;
    }
    ((UILabel *)[self.busyOverlay viewWithTag:7]).text = title;
    self.busyProgressView.hidden = YES;
    self.busyProgressView.progress = 0;
    self.busyProgressLabel.hidden = YES;
    self.busyProgressLabel.text = nil;
    self.busyOverlay.frame = self.view.bounds;
    [self.view addSubview:self.busyOverlay];
    self.view.userInteractionEnabled = NO;
}

- (void)hideBusy {
    self.busy = NO;
    [self.busyOverlay removeFromSuperview];
    self.view.userInteractionEnabled = YES;
}

- (void)alert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                     message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حسناً", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)setBusyStage:(NSString *)title {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.busy) ((UILabel *)[self.busyOverlay viewWithTag:7]).text = title;
    });
}

- (void)updateBusyProgressFraction:(double)fraction
                              done:(unsigned long long)done
                             total:(unsigned long long)total {
    if (!self.busy) return;
    self.busyProgressLabel.hidden = NO;
    if (fraction >= 0) {
        self.busyProgressView.hidden = NO;
        [self.busyProgressView setProgress:(float)MIN(MAX(fraction, 0), 1) animated:YES];
        NSInteger percent = (NSInteger)lround(MIN(MAX(fraction, 0), 1) * 100);
        self.busyProgressLabel.text = total
            ? [NSString stringWithFormat:@"%ld%% · %@ / %@", (long)percent,
               [self sizeText:done], [self sizeText:total]]
            : [NSString stringWithFormat:@"%ld%%", (long)percent];
    } else {
        // Total size unknown: byte counter only, no misleading percentage.
        self.busyProgressView.hidden = YES;
        self.busyProgressLabel.text = [self sizeText:done];
    }
}

// Progress reporter handed to background work; throttled to whole-percent
// (or whole-megabyte, when the total is unknown) changes.
- (ZSIPProgressBlock)busyProgressReporter {
    __weak typeof(self) weakSelf = self;
    __block NSInteger lastShown = -1;
    return ^(double fraction, unsigned long long done, unsigned long long total) {
        NSInteger shown = fraction >= 0
            ? (NSInteger)lround(MIN(MAX(fraction, 0), 1) * 100)
            : (NSInteger)(done / (1024 * 1024));
        if (shown == lastShown && fraction < 1) return;
        lastShown = shown;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf updateBusyProgressFraction:fraction done:done total:total];
        });
    };
}

- (void)runBusy:(NSString *)title
       progress:(BOOL)showProgress
           work:(BOOL (^)(ZSIPProgressBlock progress, NSError **error))work
           done:(void (^)(void))done {
    if (self.busy) return;
    self.autoSaveWarning = nil;
    [self showBusy:title];
    ZSIPProgressBlock reporter = nil;
    if (showProgress) reporter = [self busyProgressReporter];
    if (reporter) reporter(0, 0, 0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = work(reporter, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideBusy];
            if (ok) {
                if (self.autoSaveWarning) {
                    NSString *warning = self.autoSaveWarning;
                    self.autoSaveWarning = nil;
                    UIAlertController *alert = [UIAlertController
                        alertControllerWithTitle:ZSIPLoc(@"تعذر الحفظ التلقائي", @"Auto-Save Failed")
                                         message:warning
                                  preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حسناً", @"OK")
                                                               style:UIAlertActionStyleDefault
                                                             handler:^(UIAlertAction *action) {
                        if (done) done();
                    }]];
                    [self presentViewController:alert animated:YES completion:nil];
                } else if (done) {
                    done();
                }
            } else {
                [self alert:ZSIPLoc(@"تعذرت العملية", @"Operation Failed") message:error.localizedDescription ?: ZSIPLoc(@"خطأ غير معروف", @"Unknown error")];
            }
            [self reloadLibraries];
            [self reloadSavedEntries];
            [self updateLibrarySelectionActions];
            [self.tableView reloadData];
        });
    });
}

- (void)runBusy:(NSString *)title work:(BOOL (^)(NSError **error))work done:(void (^)(void))done {
    [self runBusy:title progress:NO
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) { return work(error); }
             done:done];
}

- (NSString *)executablePath {
    NSString *name = self.info[@"CFBundleExecutable"];
    return name.length ? [self.appPath stringByAppendingPathComponent:name] : nil;
}

- (NSString *)displayName {
    return self.info[@"CFBundleDisplayName"] ?: self.info[@"CFBundleName"] ?: @"";
}

#pragma mark - Saved edited apps

// Every imported IPA lives in Documents/IPATools/Saved/<id>/ with its
// extracted tree, a meta.plist, and — once modified — the auto-saved
// modified .ipa. Edited entries are listed in the table so they can be
// reopened, edited further, or shared without picking the file again.
- (NSString *)savedRoot {
    return [[ZSIPDocs() stringByAppendingPathComponent:@"IPATools"]
            stringByAppendingPathComponent:@"Saved"];
}

- (NSString *)entryDirectoryForID:(NSString *)entryID {
    return entryID.length ? [[self savedRoot] stringByAppendingPathComponent:entryID] : nil;
}

- (NSDictionary *)metaForEntryDirectory:(NSString *)directory {
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:
                          [directory stringByAppendingPathComponent:@"meta.plist"]];
    return [meta isKindOfClass:NSDictionary.class] ? meta : nil;
}

- (NSString *)savedIPAPathForEntry:(NSDictionary *)entry {
    NSString *fileName = entry[@"ipaFileName"];
    NSString *directory = [self entryDirectoryForID:entry[@"id"]];
    if (!directory || ![fileName isKindOfClass:NSString.class] || !fileName.length) return nil;
    return [directory stringByAppendingPathComponent:fileName];
}

// Marker file present while the extracted tree has changes the saved
// .ipa does not (an edit whose auto-save packaging failed, or a mutation
// that failed part-way). It survives closing the app, unlike the
// in-memory currentNeedsPackage flag, so sharing after a restart — or
// from the saved list after switching to another app — can never
// silently send the older saved .ipa: it must repackage first, and a
// packaging failure surfaces as an error instead of sharing stale data.
- (NSString *)needsPackageMarkerPathForDirectory:(NSString *)directory {
    return directory ? [directory stringByAppendingPathComponent:@".needs-package"] : nil;
}

// The saved .ipa file name inside an entry directory, ignoring the
// temporary packaging file. Newest wins if several are left behind.
- (NSString *)savedIPAFileNameInDirectory:(NSString *)directory {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *best = nil;
    NSDate *bestDate = nil;
    for (NSString *item in [fm contentsOfDirectoryAtPath:directory error:nil]) {
        if (![item hasSuffix:@".ipa"] || [item isEqualToString:@".autosave-tmp.ipa"]) continue;
        NSDate *date = [fm attributesOfItemAtPath:[directory stringByAppendingPathComponent:item]
                                            error:nil].fileModificationDate;
        if (!best || (date && (!bestDate || [date compare:bestDate] == NSOrderedDescending))) {
            best = item;
            bestDate = date;
        }
    }
    return best;
}

- (BOOL)entryDirectoryNeedsPackage:(NSString *)directory
                              meta:(NSDictionary *)meta
                           ipaPath:(NSString *)ipaPath {
    if (!directory) return YES;
    if ([meta[@"needsPackage"] boolValue]) return YES;
    if ([NSFileManager.defaultManager
            fileExistsAtPath:[self needsPackageMarkerPathForDirectory:directory]])
        return YES;
    // Entries saved before the marker existed: a failed auto-save rewrote
    // meta (updatedAt) after the failure, while a successful one writes
    // meta immediately after moving the new .ipa into place. A meta much
    // newer than the saved .ipa therefore means the .ipa is stale.
    NSDate *updatedAt = [meta[@"updatedAt"] isKindOfClass:NSDate.class] ? meta[@"updatedAt"] : nil;
    NSDate *ipaDate = ipaPath ? [NSFileManager.defaultManager
        attributesOfItemAtPath:ipaPath error:nil].fileModificationDate : nil;
    if (updatedAt && ipaDate && [updatedAt timeIntervalSinceDate:ipaDate] > 3.0) return YES;
    return NO;
}

// Mark the current entry as having changes the saved .ipa does not, and
// persist that before mutating anything, so a failure part-way through
// an edit (or while packaging it) can never make share send the old
// saved .ipa as if it contained the edit.
- (void)markCurrentEntryNeedsPackage {
    self.currentModified = YES;
    self.currentNeedsPackage = YES;
    NSString *directory = [self entryDirectoryForID:self.currentEntryID];
    if (directory) {
        [NSFileManager.defaultManager createDirectoryAtPath:directory
                                withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSData data] writeToFile:[self needsPackageMarkerPathForDirectory:directory]
                           options:0 error:nil];
    }
    [self writeMetaForCurrentEntry:nil];
}

- (BOOL)writeMetaForCurrentEntry:(NSError **)error {
    NSString *directory = [self entryDirectoryForID:self.currentEntryID];
    if (!directory) return YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableDictionary *meta = [[self metaForEntryDirectory:directory] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    meta[@"id"] = self.currentEntryID;
    meta[@"displayName"] = self.displayName;
    meta[@"bundleID"] = self.info[@"CFBundleIdentifier"] ?: @"";
    meta[@"version"] = self.info[@"CFBundleShortVersionString"] ?: @"";
    meta[@"build"] = self.info[@"CFBundleVersion"] ?: @"";
    meta[@"originalIPAName"] = self.originalIPAName ?: @"";
    meta[@"modified"] = @(self.currentModified);
    meta[@"needsPackage"] = @(self.currentNeedsPackage);
    meta[@"updatedAt"] = [NSDate date];
    NSString *ipaPath = [self savedIPAPathForEntry:meta];
    if (ipaPath && [fm fileExistsAtPath:ipaPath]) {
        meta[@"size"] = @([[fm attributesOfItemAtPath:ipaPath error:nil][NSFileSize]
                           unsignedLongLongValue]);
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:meta
                                                               format:NSPropertyListBinaryFormat_v1_0
                                                              options:0 error:error];
    if (!data) return NO;
    return [data writeToFile:[directory stringByAppendingPathComponent:@"meta.plist"]
                     options:NSDataWritingAtomic error:error];
}

- (void)reloadSavedEntries {
    [self cleanupUnmodifiedEntries];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:[self savedRoot] error:nil]) {
        NSString *directory = [[self savedRoot] stringByAppendingPathComponent:name];
        NSDictionary *meta = [self metaForEntryDirectory:directory];
        NSString *ipaFileName = [self savedIPAFileNameInDirectory:directory];
        BOOL hasMarker = [fm fileExistsAtPath:
                          [self needsPackageMarkerPathForDirectory:directory]];
        if (!meta) {
            // No meta but a saved .ipa exists (meta write failed or was
            // lost): surface it instead of leaving a hidden copy eating
            // storage with no way to share or delete it.
            if (!ipaFileName) continue;
            NSString *ipaPath = [directory stringByAppendingPathComponent:ipaFileName];
            NSString *displayName = ipaFileName.stringByDeletingPathExtension;
            if ([displayName hasSuffix:@"-modified"])
                displayName = [displayName substringToIndex:displayName.length - @"-modified".length];
            meta = @{@"displayName": displayName ?: @"",
                     @"ipaFileName": ipaFileName,
                     @"modified": @YES,
                     @"updatedAt": [fm attributesOfItemAtPath:ipaPath error:nil]
                                       .fileModificationDate ?: [NSDate distantPast]};
        } else if (![meta[@"modified"] boolValue] && !hasMarker && !ipaFileName) {
            continue; // plain unedited import; cleanup removes it
        }
        NSMutableDictionary *entry = [meta mutableCopy];
        entry[@"id"] = name;
        // An entry with a saved .ipa or a needs-package marker was edited
        // even if its meta still says otherwise (meta write failed).
        entry[@"modified"] = @YES;
        if (![entry[@"ipaFileName"] length] && ipaFileName)
            entry[@"ipaFileName"] = ipaFileName;
        NSString *ipaPath = [self savedIPAPathForEntry:entry];
        BOOL ipaExists = ipaPath && [fm fileExistsAtPath:ipaPath];
        entry[@"ipaExists"] = @(ipaExists);
        entry[@"needsPackage"] = @([self entryDirectoryNeedsPackage:directory
                                                                meta:entry
                                                             ipaPath:ipaPath]);
        if (ipaExists) {
            entry[@"size"] = @([[fm attributesOfItemAtPath:ipaPath error:nil][NSFileSize]
                                unsignedLongLongValue]);
        } else {
            [entry removeObjectForKey:@"size"];
        }
        [entries addObject:entry];
    }
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSDate *dateA = [a[@"updatedAt"] isKindOfClass:NSDate.class] ? a[@"updatedAt"] : [NSDate distantPast];
        NSDate *dateB = [b[@"updatedAt"] isKindOfClass:NSDate.class] ? b[@"updatedAt"] : [NSDate distantPast];
        return [dateB compare:dateA];
    }];
    self.savedEntries = entries;
}

// Discard a previous import that was never modified, so unedited copies do
// not pile up. Anything edited — modified meta, a needs-package marker,
// or a saved .ipa — is always kept.
- (void)discardUnmodifiedEntry:(NSString *)entryID {
    if (!entryID.length) return;
    NSString *directory = [self entryDirectoryForID:entryID];
    NSDictionary *meta = [self metaForEntryDirectory:directory];
    if ([meta[@"modified"] boolValue]) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:[self needsPackageMarkerPathForDirectory:directory]]) return;
    if ([self savedIPAFileNameInDirectory:directory]) return;
    [fm removeItemAtPath:directory error:nil];
}

// Remove unedited imports left behind by a previous session (imported,
// never edited, app closed) plus stale temporary packaging files. The
// entry currently open is kept; while work is running nothing is
// touched, because an import in progress has no meta yet and is not yet
// the current entry.
- (void)cleanupUnmodifiedEntries {
    if (self.busy) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:[self savedRoot] error:nil]) {
        NSString *directory = [[self savedRoot] stringByAppendingPathComponent:name];
        [fm removeItemAtPath:[directory stringByAppendingPathComponent:@".autosave-tmp.ipa"]
                       error:nil];
        if ([name isEqualToString:self.currentEntryID]) continue;
        [self discardUnmodifiedEntry:name];
    }
}

- (NSString *)sanitizedIPAFileName {
    NSString *baseName = self.displayName.length ? self.displayName
        : self.originalIPAName.stringByDeletingPathExtension;
    if (!baseName.length) baseName = @"App";
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
    baseName = [[baseName componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"-"];
    return [NSString stringWithFormat:@"%@-modified.ipa", baseName];
}

// Sign and package the current extracted tree into the entry's saved .ipa.
// This is both the auto-save after every modification and the export
// packaging, so the saved file is always share-ready.
- (BOOL)packageCurrentIPAWithProgress:(ZSIPProgressBlock)progress error:(NSError **)error {
    NSString *directory = [self entryDirectoryForID:self.currentEntryID];
    NSString *extracted = [self.workRoot stringByAppendingPathComponent:@"extracted"];
    if (!directory || !self.appPath) return ZSIPFail(error, ZSIPLoc(@"لا يوجد تطبيق مفتوح", @"No app is open"));
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:[self.appPath stringByAppendingPathComponent:@"embedded.mobileprovision"] error:nil];
    [fm removeItemAtPath:[self.appPath stringByAppendingPathComponent:@"SC_Info"] error:nil];
    // Sign nested bundles first, then the main app.
    NSMutableArray<NSString *> *bundles = [NSMutableArray array];
    NSDirectoryEnumerator *e = [fm enumeratorAtPath:self.appPath];
    NSString *rel;
    while ((rel = [e nextObject])) {
        if ([rel hasSuffix:@".appex"] || [rel hasSuffix:@".framework"] || [rel hasSuffix:@".app"])
            [bundles addObject:[self.appPath stringByAppendingPathComponent:rel]];
    }
    [bundles sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [@(b.length) compare:@(a.length)];
    }];
    NSUInteger bundleIndex = 0;
    for (NSString *bundle in bundles) {
        NSError *bundleError = nil;
        if (![self signBundle:bundle error:&bundleError]) {
            // A nested bundle that cannot be re-signed should not block
            // export; the user's signer will handle it.
            NSLog(@"IPATools: nested sign failed for %@: %@", bundle, bundleError);
        }
        bundleIndex++;
        if (progress) progress(0.15 * (double)bundleIndex / (double)MAX(bundles.count, 1), 0, 0);
    }
    if (![self signBundle:self.appPath error:error]) return NO;
    if (progress) progress(0.15, 0, 0);
    // Package to a temporary file first so a failed auto-save never
    // destroys the previously saved .ipa.
    NSString *temporary = [directory stringByAppendingPathComponent:@".autosave-tmp.ipa"];
    ZSIPProgressBlock writeProgress = nil;
    if (progress) {
        writeProgress = ^(double fraction, unsigned long long done, unsigned long long total) {
            double mapped = fraction >= 0 ? 0.15 + 0.85 * fraction : -1;
            progress(mapped, done, total);
        };
    }
    if (!ZSIPWriteIPA(extracted, temporary, error, writeProgress)) return NO;
    NSString *fileName = [self sanitizedIPAFileName];
    NSString *output = [directory stringByAppendingPathComponent:fileName];
    for (NSString *item in [fm contentsOfDirectoryAtPath:directory error:nil]) {
        if ([item hasSuffix:@".ipa"] && ![item isEqualToString:fileName] &&
            ![item isEqualToString:temporary.lastPathComponent])
            [fm removeItemAtPath:[directory stringByAppendingPathComponent:item] error:nil];
    }
    [fm removeItemAtPath:output error:nil];
    if (![fm moveItemAtPath:temporary toPath:output error:error]) return NO;
    self.currentModified = YES;
    self.currentNeedsPackage = NO;
    // Record the file name in meta before the general meta write.
    NSMutableDictionary *meta = [[self metaForEntryDirectory:directory] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    meta[@"ipaFileName"] = fileName;
    NSData *metaData = [NSPropertyListSerialization dataWithPropertyList:meta
                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                  options:0 error:nil];
    [metaData writeToFile:[directory stringByAppendingPathComponent:@"meta.plist"]
                  options:NSDataWritingAtomic error:nil];
    if (![self writeMetaForCurrentEntry:error]) {
        // The new .ipa is in place but its state could not be recorded;
        // keep the needs-package marker so share repackages (or errors)
        // instead of trusting a file whose state is unrecorded.
        self.currentNeedsPackage = YES;
        return NO;
    }
    [fm removeItemAtPath:[self needsPackageMarkerPathForDirectory:directory] error:nil];
    return YES;
}

// Auto-save after a modification. A packaging failure does not undo the
// modification: the entry is still marked modified (so it stays listed and
// reopenable) and export will retry packaging, but the user is warned.
- (void)autoSaveWithProgress:(ZSIPProgressBlock)progress {
    [self markCurrentEntryNeedsPackage];
    [self setBusyStage:ZSIPLoc(@"جارٍ الحفظ التلقائي", @"Auto-saving…")];
    NSError *saveError = nil;
    if (![self packageCurrentIPAWithProgress:progress error:&saveError]) {
        self.autoSaveWarning = [NSString stringWithFormat:
            ZSIPLoc(@"تم تطبيق التعديل وحفظه داخل التطبيق، لكن تعذر تجهيز ملف IPA المعدّل: %@",
                    @"The change was applied and saved in the app, but the modified IPA could not be packaged: %@"),
            saveError.localizedDescription ?: ZSIPLoc(@"خطأ غير معروف", @"Unknown error")];
        // Persist the stale state again: the saved .ipa (if any) is the
        // previous version and must not be shared as the new edit.
        [self markCurrentEntryNeedsPackage];
    }
}

- (void)reloadLibraries {
    if (!self.appPath) { self.libraries = @[]; return; }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *result = [NSMutableArray array];
    NSArray<NSString *> *loadedNames = ZSIPLoadedLibraryNames(self.executablePath ?: @"");
    // Resolve the main executable's load commands to real files so a
    // library is only marked injected when a command actually points at
    // it, not merely when another library shares its file name.
    NSMutableSet<NSString *> *loadedPaths = [NSMutableSet set];
    NSMutableArray<NSString *> *mainRPaths = [NSMutableArray array];
    NSData *executableData = self.executablePath
        ? [NSData dataWithContentsOfFile:self.executablePath] : nil;
    NSMutableArray<NSValue *> *executableSlices = [NSMutableArray array];
    if (executableData && ZSIPParseSlices(executableData, executableSlices, nil)) {
        for (NSValue *value in executableSlices) {
            ZSIPSlice slice;
            [value getValue:&slice];
            NSData *sliceData = [executableData subdataWithRange:NSMakeRange(slice.offset, slice.size)];
            if (!ZSIPIsARM64Slice(sliceData, NULL)) continue;
            for (NSDictionary *command in ZSIPLoadCommands(sliceData)) {
                if ([command[@"cmd"] unsignedIntValue] == LC_RPATH && [command[@"name"] length])
                    [mainRPaths addObject:command[@"name"]];
            }
        }
    }
    for (NSString *loadName in loadedNames) {
        [loadedPaths addObjectsFromArray:ZSIPLoadNameCandidates(
            loadName, self.appPath, self.executablePath ?: @"", mainRPaths)];
    }
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    NSString *frameworks = [self.appPath stringByAppendingPathComponent:@"Frameworks"];
    if ([fm fileExistsAtPath:frameworks]) [roots addObject:frameworks];
    [roots addObject:self.appPath];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *root in roots) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:root error:nil]) {
            NSString *full = [root stringByAppendingPathComponent:name];
            BOOL isFramework = [name hasSuffix:@".framework"];
            BOOL isDylib = [name hasSuffix:@".dylib"];
            if (!isFramework && !isDylib) continue;
            if ([seen containsObject:full]) continue;
            [seen addObject:full];
            unsigned long long size = 0;
            if (isFramework) {
                NSDirectoryEnumerator *e = [fm enumeratorAtPath:full];
                NSString *rel;
                while ((rel = [e nextObject])) {
                    NSDictionary *attrs = [fm attributesOfItemAtPath:[full stringByAppendingPathComponent:rel] error:nil];
                    if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular])
                        size += [attrs[NSFileSize] unsignedLongLongValue];
                }
            } else {
                size = [[fm attributesOfItemAtPath:full error:nil][NSFileSize] unsignedLongLongValue];
            }
            NSString *binaryPath = ZSIPLibraryBinaryPath(full, isFramework);
            BOOL injected = [loadedPaths containsObject:ZSIPStandardPath(binaryPath)];
            if (!injected) {
                // Bare-name load commands cannot be resolved to a file;
                // keep the old name match for those only.
                for (NSString *loadName in loadedNames) {
                    if (![loadName containsString:@"/"] &&
                        [loadName isEqualToString:binaryPath.lastPathComponent])
                        injected = YES;
                }
            }
            NSString *relativePath = [full hasPrefix:[self.appPath stringByAppendingString:@"/"]]
                ? [full substringFromIndex:self.appPath.length + 1] : name;
            [result addObject:@{@"name": name, @"path": full, @"size": @(size),
                                @"framework": @(isFramework), @"injected": @(injected),
                                @"relativePath": relativePath, @"binaryPath": binaryPath}];
        }
    }
    [result sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] compare:b[@"name"]];
    }];
    self.libraries = result;
}

- (UIImage *)currentIcon {
    if (!self.appPath) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *best = nil;
    unsigned long long bestSize = 0;
    for (NSString *name in [fm contentsOfDirectoryAtPath:self.appPath error:nil]) {
        if (![name.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        if (![name.lowercaseString containsString:@"appicon"] &&
            ![name.lowercaseString containsString:@"icon"]) continue;
        unsigned long long size = [[fm attributesOfItemAtPath:[self.appPath stringByAppendingPathComponent:name]
                                                        error:nil][NSFileSize] unsignedLongLongValue];
        if (size > bestSize) { bestSize = size; best = name; }
    }
    if (!best) return nil;
    UIImage *image = [UIImage imageWithContentsOfFile:[self.appPath stringByAppendingPathComponent:best]];
    if (!image) return nil;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(44, 44)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, 44, 44)];
    }];
}

#pragma mark - Table

- (NSArray<NSNumber *> *)sectionKinds {
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    if (!self.appPath) {
        [kinds addObject:@(ZSIPSectionChoose)];
    } else {
        [kinds addObjectsFromArray:@[@(ZSIPSectionApp), @(ZSIPSectionEdit),
                                     @(ZSIPSectionLibraries), @(ZSIPSectionExport)]];
    }
    if (self.savedEntries.count) [kinds addObject:@(ZSIPSectionSaved)];
    return kinds;
}

- (ZSIPSectionKind)sectionKindAtIndex:(NSInteger)section {
    NSArray<NSNumber *> *kinds = [self sectionKinds];
    return section < (NSInteger)kinds.count ? (ZSIPSectionKind)kinds[section].integerValue
                                           : ZSIPSectionChoose;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self sectionKinds].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ([self sectionKindAtIndex:section]) {
        case ZSIPSectionChoose: return ZSIPLoc(@"ملف IPA", @"IPA File");
        case ZSIPSectionApp: return ZSIPLoc(@"التطبيق", @"App");
        case ZSIPSectionEdit: return ZSIPLoc(@"تعديل", @"Edit");
        case ZSIPSectionLibraries: return ZSIPLoc(@"المكتبات والأطر", @"Libraries & Frameworks");
        case ZSIPSectionExport: return ZSIPLoc(@"تصدير", @"Export");
        case ZSIPSectionSaved: return ZSIPLoc(@"التطبيقات المعدّلة المحفوظة", @"Saved Edited Apps");
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ([self sectionKindAtIndex:section]) {
        case ZSIPSectionChoose: return 1;
        case ZSIPSectionApp: return 6;
        case ZSIPSectionEdit: return 5;
        case ZSIPSectionLibraries: return self.libraries.count + 1;
        case ZSIPSectionExport: return 1;
        case ZSIPSectionSaved: return self.savedEntries.count;
    }
    return 0;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self sectionKindAtIndex:indexPath.section] == ZSIPSectionSaved;
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete &&
        indexPath.row < (NSInteger)self.savedEntries.count)
        [self confirmDeleteSavedEntry:self.savedEntries[indexPath.row]];
}

// Swipe/long-press menus are not covered by the global label/alert
// translation, so their titles go through ZSIPLoc like every other
// string in this file; otherwise they stayed in the device language
// (Arabic) while the app was in English mode.
- (NSString *)tableView:(UITableView *)tableView
    titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    return ZSIPLoc(@"حذف", @"Delete");
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self sectionKindAtIndex:indexPath.section] != ZSIPSectionSaved ||
        indexPath.row >= (NSInteger)self.savedEntries.count)
        return nil;
    NSDictionary *entry = self.savedEntries[indexPath.row];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive
                            title:ZSIPLoc(@"حذف", @"Delete")
                          handler:^(UIContextualAction *action, UIView *sourceView,
                                    void (^completionHandler)(BOOL)) {
        completionHandler(NO); // confirmation alert decides
        [weakSelf confirmDeleteSavedEntry:entry];
    }];
    UISwipeActionsConfiguration *configuration =
        [UISwipeActionsConfiguration configurationWithActions:@[delete]];
    configuration.performsFirstActionWithFullSwipe = NO;
    return configuration;
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
    if (self.busy) return nil;
    ZSIPSectionKind kind = [self sectionKindAtIndex:indexPath.section];
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    NSString *menuTitle = nil;
    if (kind == ZSIPSectionSaved && indexPath.row < (NSInteger)self.savedEntries.count) {
        NSDictionary *entry = self.savedEntries[indexPath.row];
        menuTitle = [entry[@"displayName"] length] ? entry[@"displayName"]
                                                   : entry[@"originalIPAName"];
        [actions addObject:[UIAction actionWithTitle:ZSIPLoc(@"فتح وتعديل", @"Open & Edit")
                                                image:[UIImage systemImageNamed:@"folder"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
            [weakSelf openSavedEntry:entry shareAfter:NO];
        }]];
        [actions addObject:[UIAction actionWithTitle:ZSIPLoc(@"مشاركة IPA المعدّل", @"Share Modified IPA")
                                                image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
            [weakSelf shareSavedEntry:entry];
        }]];
        UIAction *delete = [UIAction actionWithTitle:ZSIPLoc(@"حذف من المحفوظة", @"Delete Saved App")
                                                image:[UIImage systemImageNamed:@"trash"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
            [weakSelf confirmDeleteSavedEntry:entry];
        }];
        delete.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:delete];
    } else if (kind == ZSIPSectionLibraries && !self.librarySelectionMode &&
               indexPath.row < (NSInteger)self.libraries.count) {
        NSDictionary *library = self.libraries[indexPath.row];
        menuTitle = library[@"name"];
        if (![library[@"injected"] boolValue]) {
            [actions addObject:[UIAction actionWithTitle:ZSIPLoc(@"حقن في التطبيق", @"Inject into App")
                                                    image:[UIImage systemImageNamed:@"syringe.fill"]
                                               identifier:nil
                                                  handler:^(__unused UIAction *action) {
                [weakSelf injectExistingLibrary:library];
            }]];
        }
        [actions addObject:[UIAction actionWithTitle:ZSIPLoc(@"استخراج", @"Extract")
                                                image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
            [weakSelf extractLibrary:library];
        }]];
        UIAction *delete = [UIAction actionWithTitle:ZSIPLoc(@"حذف", @"Delete")
                                                image:[UIImage systemImageNamed:@"trash"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
            [weakSelf confirmDeleteLibrary:library];
        }];
        delete.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:delete];
    } else {
        return nil;
    }
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu *(
                                                        NSArray<UIMenuElement *> *suggestedActions) {
        return [UIMenu menuWithTitle:menuTitle ?: @"" children:actions];
    }];
}

- (UITableViewCell *)cellWithTitle:(NSString *)title subtitle:(NSString *)subtitle
                              icon:(NSString *)icon accessory:(BOOL)accessory {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                   reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.detailTextLabel.text = subtitle;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.numberOfLines = 2;
    if (icon) {
        cell.imageView.image = [UIImage systemImageNamed:icon];
        cell.imageView.tintColor = UIColor.labelColor;
    }
    cell.accessoryType = accessory ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = accessory ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
}

- (NSString *)sizeText:(unsigned long long)size {
    return [NSByteCountFormatter stringFromByteCount:(long long)size
                                          countStyle:NSByteCountFormatterCountStyleFile];
}

- (UITableViewCell *)savedEntryCell:(NSDictionary *)entry {
    NSString *title = [entry[@"displayName"] length] ? entry[@"displayName"]
        : ([entry[@"originalIPAName"] length] ? entry[@"originalIPAName"]
                                              : ZSIPLoc(@"تطبيق معدّل", @"Edited App"));
    NSMutableArray<NSString *> *details = [NSMutableArray array];
    if ([entry[@"bundleID"] length]) [details addObject:entry[@"bundleID"]];
    if ([entry[@"version"] length])
        [details addObject:[NSString stringWithFormat:@"%@ %@",
                            ZSIPLoc(@"الإصدار", @"Version"), entry[@"version"]]];
    if ([entry[@"size"] unsignedLongLongValue])
        [details addObject:[self sizeText:[entry[@"size"] unsignedLongLongValue]]];
    if ([entry[@"updatedAt"] isKindOfClass:NSDate.class]) {
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        [details addObject:[formatter stringFromDate:entry[@"updatedAt"]]];
    }
    if (![entry[@"ipaExists"] boolValue] || [entry[@"needsPackage"] boolValue])
        [details addObject:ZSIPLoc(@"سيُجهَّز عند المشاركة", @"Packaged when shared")];
    UITableViewCell *cell = [self cellWithTitle:title
                                       subtitle:[details componentsJoinedByString:@" · "]
                                           icon:@"shippingbox" accessory:YES];
    if ([entry[@"id"] isEqualToString:self.currentEntryID]) {
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    ZSIPSectionKind kind = [self sectionKindAtIndex:indexPath.section];
    if (kind == ZSIPSectionSaved) return [self savedEntryCell:self.savedEntries[indexPath.row]];
    if (kind == ZSIPSectionChoose) {
        return [self cellWithTitle:ZSIPLoc(@"اختيار ملف IPA", @"Choose IPA File") subtitle:ZSIPLoc(@"اختر أي تطبيق بصيغة IPA", @"Choose any IPA app")
                              icon:@"shippingbox.fill" accessory:YES];
    }
    if (kind == ZSIPSectionApp) {
        switch (indexPath.row) {
            case 0: {
                UITableViewCell *cell = [self cellWithTitle:self.displayName
                                                   subtitle:self.originalIPAName ?: @""
                                                       icon:nil accessory:NO];
                UIImage *icon = [self currentIcon];
                if (icon) {
                    cell.imageView.image = icon;
                    cell.imageView.layer.cornerRadius = 10;
                    cell.imageView.clipsToBounds = YES;
                }
                return cell;
            }
            case 1: return [self cellWithTitle:ZSIPLoc(@"اسم الحزمة", @"Bundle ID") subtitle:self.info[@"CFBundleIdentifier"] ?: @""
                                          icon:@"barcode" accessory:NO];
            case 2: return [self cellWithTitle:ZSIPLoc(@"الإصدار", @"Version")
                                      subtitle:[NSString stringWithFormat:@"%@ (%@)",
                                                self.info[@"CFBundleShortVersionString"] ?: @"",
                                                self.info[@"CFBundleVersion"] ?: @""]
                                          icon:@"number" accessory:NO];
            case 3: return [self cellWithTitle:ZSIPLoc(@"الملف التنفيذي", @"Executable") subtitle:self.info[@"CFBundleExecutable"] ?: @""
                                          icon:@"terminal" accessory:NO];
            case 4: return [self cellWithTitle:ZSIPLoc(@"أقل إصدار iOS", @"Minimum iOS") subtitle:self.info[@"MinimumOSVersion"] ?: @""
                                          icon:@"iphone" accessory:NO];
            default: return [self cellWithTitle:ZSIPLoc(@"اختيار ملف IPA آخر", @"Choose Another IPA") subtitle:nil
                                           icon:@"arrow.triangle.2.circlepath" accessory:YES];
        }
    }
    if (kind == ZSIPSectionEdit) {
        NSArray *rows = @[
            @[ZSIPLoc(@"تعديل اسم التطبيق", @"Edit App Name"), self.displayName, @"textformat"],
            @[ZSIPLoc(@"تعديل اسم الحزمة", @"Edit Bundle ID"), self.info[@"CFBundleIdentifier"] ?: @"", @"barcode"],
            @[ZSIPLoc(@"تعديل الإصدار", @"Edit Version"), self.info[@"CFBundleShortVersionString"] ?: @"", @"number"],
            @[ZSIPLoc(@"تعديل رقم البناء", @"Edit Build Number"), self.info[@"CFBundleVersion"] ?: @"", @"hammer"],
            @[ZSIPLoc(@"تغيير صورة التطبيق", @"Change App Icon"), ZSIPLoc(@"اختيار صورة من المكتبة", @"Choose a photo"), @"photo"],
        ];
        NSArray *row = rows[indexPath.row];
        return [self cellWithTitle:row[0] subtitle:row[1] icon:row[2] accessory:YES];
    }
    if (kind == ZSIPSectionLibraries) {
        if (indexPath.row == (NSInteger)self.libraries.count) {
            return [self cellWithTitle:ZSIPLoc(@"حقن مكتبة dylib", @"Inject dylib") subtitle:ZSIPLoc(@"اختيار ملف dylib وحقنه في التطبيق", @"Choose a dylib to inject into the app")
                                  icon:@"syringe.fill" accessory:YES];
        }
        NSDictionary *library = self.libraries[indexPath.row];
        NSString *subtitle = [NSString stringWithFormat:@"%@ · %@",
                              [library[@"framework"] boolValue] ? ZSIPLoc(@"إطار", @"Framework") : ZSIPLoc(@"مكتبة", @"Library"),
                              [self sizeText:[library[@"size"] unsignedLongLongValue]]];
        if ([library[@"injected"] boolValue]) subtitle = [subtitle stringByAppendingString:ZSIPLoc(@" · محقونة", @" · Injected")];
        UITableViewCell *cell = [self cellWithTitle:library[@"name"] subtitle:subtitle
                              icon:[library[@"framework"] boolValue] ? @"cube.box" : @"books.vertical"
                         accessory:YES];
        if (self.librarySelectionMode)
            cell.accessoryType = [self.selectedLibraryPaths containsObject:library[@"path"]]
                ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return cell;
    }
    return [self cellWithTitle:ZSIPLoc(@"تصدير IPA المعدّل", @"Export Modified IPA")
                      subtitle:ZSIPLoc(@"توقيع ad-hoc ثم مشاركة الملف لتوقيعه بشهادتك", @"Ad-hoc sign, then share the file to re-sign with your certificate")
                          icon:@"square.and.arrow.up" accessory:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.busy) return;
    ZSIPSectionKind kind = [self sectionKindAtIndex:indexPath.section];
    if (kind == ZSIPSectionChoose) { [self pickIPA]; return; }
    if (kind == ZSIPSectionSaved) {
        [self savedEntryActions:self.savedEntries[indexPath.row]];
        return;
    }
    if (kind == ZSIPSectionApp && indexPath.row == 5) [self pickIPA];
    else if (kind == ZSIPSectionEdit) {
        switch (indexPath.row) {
            case 0: [self editField:ZSIPLoc(@"اسم التطبيق", @"App Name") value:self.displayName key:@"name"]; break;
            case 1: [self editField:ZSIPLoc(@"اسم الحزمة", @"Bundle ID") value:self.info[@"CFBundleIdentifier"] key:@"bundle"]; break;
            case 2: [self editField:ZSIPLoc(@"الإصدار", @"Version") value:self.info[@"CFBundleShortVersionString"] key:@"version"]; break;
            case 3: [self editField:ZSIPLoc(@"رقم البناء", @"Build Number") value:self.info[@"CFBundleVersion"] key:@"build"]; break;
            case 4: [self pickIcon]; break;
        }
    } else if (kind == ZSIPSectionLibraries) {
        if (self.librarySelectionMode) {
            if (indexPath.row < (NSInteger)self.libraries.count) {
                NSString *path = self.libraries[indexPath.row][@"path"];
                if ([self.selectedLibraryPaths containsObject:path])
                    [self.selectedLibraryPaths removeObject:path];
                else
                    [self.selectedLibraryPaths addObject:path];
                [self updateLibrarySelectionActions];
                [tableView reloadRowsAtIndexPaths:@[indexPath]
                                  withRowAnimation:UITableViewRowAnimationNone];
            }
        } else if (indexPath.row == (NSInteger)self.libraries.count) [self pickDylib];
        else [self libraryActions:self.libraries[indexPath.row]];
    } else if (kind == ZSIPSectionExport) {
        [self exportIPA];
    }
}

#pragma mark - Picking IPA / dylib

- (void)pickIPA {
    self.pickerMode = ZSIPPickerIPA;
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipaType = [UTType typeWithIdentifier:@"com.apple.itunes.ipa"];
    if (ipaType) [types addObject:ipaType];
    [types addObject:UTTypeZIP];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)pickDylib {
    self.pickerMode = ZSIPPickerDylib;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (self.pickerMode == ZSIPPickerIPA) [self loadIPA:url];
    else [self injectDylib:url];
}

- (BOOL)findAppInExtracted:(NSString *)extracted
                   appPath:(NSString **)appPath
                      info:(NSMutableDictionary **)info
                     error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *payload = [extracted stringByAppendingPathComponent:@"Payload"];
    for (NSString *item in [fm contentsOfDirectoryAtPath:payload error:nil]) {
        if (![item hasSuffix:@".app"]) continue;
        NSString *candidate = [payload stringByAppendingPathComponent:item];
        NSData *plistData = [NSData dataWithContentsOfFile:
                             [candidate stringByAppendingPathComponent:@"Info.plist"]];
        id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData
                                                                         options:NSPropertyListMutableContainersAndLeaves
                                                                          format:nil error:nil] : nil;
        if ([plist isKindOfClass:NSDictionary.class]) {
            if (appPath) *appPath = candidate;
            if (info) *info = plist;
            return YES;
        }
    }
    return ZSIPFail(error, ZSIPLoc(@"لم يتم العثور على تطبيق داخل ملف IPA", @"No app was found inside the IPA file"));
}

- (void)loadIPA:(NSURL *)url {
    NSString *name = url.lastPathComponent;
    NSString *entryID = NSUUID.UUID.UUIDString;
    NSString *work = [self entryDirectoryForID:entryID];
    NSString *extracted = [work stringByAppendingPathComponent:@"extracted"];
    NSString *previousEntryID = self.currentEntryID;
    __block NSString *foundApp = nil;
    __block NSMutableDictionary *foundInfo = nil;
    [self runBusy:ZSIPLoc(@"جارٍ فتح IPA", @"Opening IPA…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
        ZSIPProgressBlock extractProgress = ^(double fraction, unsigned long long done,
                                              unsigned long long total) {
            if (progress) progress(fraction >= 0 ? fraction * 0.98 : -1, done, total);
        };
        BOOL ok = ZSIPExtractIPA(url.path, extracted, error, extractProgress) &&
                  [self findAppInExtracted:extracted appPath:&foundApp info:&foundInfo error:error];
        if (!ok) {
            [fm removeItemAtPath:work error:nil];
            return NO;
        }
        if (progress) progress(1.0, 0, 0);
        return YES;
    } done:^{
        [self discardUnmodifiedEntry:previousEntryID];
        self.workRoot = work;
        self.appPath = foundApp;
        self.info = foundInfo;
        self.originalIPAName = name;
        self.currentEntryID = entryID;
        self.currentModified = NO;
        self.currentNeedsPackage = YES;
        [self writeMetaForCurrentEntry:nil];
    }];
}

// Reopen a saved edited app from its extracted tree (no re-import), or
// from its saved .ipa when the tree is gone.
- (void)openSavedEntry:(NSDictionary *)entry shareAfter:(BOOL)shareAfter {
    NSString *entryID = entry[@"id"];
    if ([entryID isEqualToString:self.currentEntryID] && self.appPath) {
        if (shareAfter) [self exportIPA];
        return;
    }
    NSString *work = [self entryDirectoryForID:entryID];
    NSString *extracted = [work stringByAppendingPathComponent:@"extracted"];
    NSString *savedIPA = [self savedIPAPathForEntry:entry];
    NSString *previousEntryID = self.currentEntryID;
    __block NSString *foundApp = nil;
    __block NSMutableDictionary *foundInfo = nil;
    [self runBusy:ZSIPLoc(@"جارٍ فتح التطبيق المحفوظ", @"Opening saved app…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm fileExistsAtPath:[extracted stringByAppendingPathComponent:@"Payload"]]) {
            if (!savedIPA || ![fm fileExistsAtPath:savedIPA])
                return ZSIPFail(error, ZSIPLoc(@"ملف التطبيق المحفوظ غير موجود", @"The saved app file is missing"));
            ZSIPProgressBlock extractProgress = ^(double fraction, unsigned long long done,
                                                  unsigned long long total) {
                if (progress) progress(fraction >= 0 ? fraction * 0.98 : -1, done, total);
            };
            if (!ZSIPExtractIPA(savedIPA, extracted, error, extractProgress)) return NO;
        }
        if (![self findAppInExtracted:extracted appPath:&foundApp info:&foundInfo error:error])
            return NO;
        if (progress) progress(1.0, 0, 0);
        return YES;
    } done:^{
        [self discardUnmodifiedEntry:previousEntryID];
        self.workRoot = work;
        self.appPath = foundApp;
        self.info = foundInfo;
        self.originalIPAName = entry[@"originalIPAName"];
        self.currentEntryID = entryID;
        self.currentModified = [entry[@"modified"] boolValue];
        // The saved .ipa contains every auto-saved change only when no
        // later edit failed to package; that state is persisted in the
        // marker/meta, so a stale .ipa is repackaged (or errors) here
        // instead of being shared as the latest edit.
        self.currentNeedsPackage = [entry[@"needsPackage"] boolValue] ||
            [self entryDirectoryNeedsPackage:work meta:entry ipaPath:savedIPA] ||
            !(savedIPA && [NSFileManager.defaultManager fileExistsAtPath:savedIPA]);
        if (shareAfter) [self exportIPA];
    }];
}

// Share a saved entry. Direct sharing is only for a saved .ipa known to
// contain every edit; a stale one (a later edit failed to package) goes
// through open+export, which repackages first and surfaces an error
// rather than silently sending the previous version.
- (void)shareSavedEntry:(NSDictionary *)entry {
    NSString *savedIPA = [self savedIPAPathForEntry:entry];
    BOOL isCurrent = [entry[@"id"] isEqualToString:self.currentEntryID];
    BOOL needsPackage = [entry[@"needsPackage"] boolValue] ||
        [self entryDirectoryNeedsPackage:[self entryDirectoryForID:entry[@"id"]]
                                    meta:entry ipaPath:savedIPA];
    if (!isCurrent && !needsPackage && savedIPA &&
        [NSFileManager.defaultManager fileExistsAtPath:savedIPA]) {
        [self shareFile:savedIPA];
    } else {
        [self openSavedEntry:entry shareAfter:YES];
    }
}

- (void)savedEntryActions:(NSDictionary *)entry {
    NSString *title = [entry[@"displayName"] length] ? entry[@"displayName"]
        : entry[@"originalIPAName"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"فتح وتعديل", @"Open & Edit")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        [self openSavedEntry:entry shareAfter:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"مشاركة IPA المعدّل", @"Share Modified IPA")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        [self shareSavedEntry:entry];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حذف من المحفوظة", @"Delete Saved App")
                                               style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [self confirmDeleteSavedEntry:entry];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel")
                                               style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)confirmDeleteSavedEntry:(NSDictionary *)entry {
    NSString *title = [entry[@"displayName"] length] ? entry[@"displayName"]
        : entry[@"originalIPAName"];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:ZSIPLoc(@"حذف التطبيق المحفوظ؟", @"Delete Saved App?")
                         message:[NSString stringWithFormat:
                                  ZSIPLoc(@"سيتم حذف %@ وملف IPA المعدّل المحفوظ داخل التطبيق نهائياً",
                                          @"%@ and its saved modified IPA will be permanently deleted from the app"),
                                  title ?: @""]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel")
                                               style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حذف", @"Delete")
                                               style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        NSString *entryID = entry[@"id"];
        [NSFileManager.defaultManager removeItemAtPath:[self entryDirectoryForID:entryID]
                                                 error:nil];
        if ([entryID isEqualToString:self.currentEntryID]) {
            self.workRoot = nil;
            self.appPath = nil;
            self.info = nil;
            self.originalIPAName = nil;
            self.currentEntryID = nil;
            self.currentModified = NO;
            self.currentNeedsPackage = NO;
        }
        [self reloadLibraries];
        [self reloadSavedEntries];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)saveInfo:(NSError **)error {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:self.info
                                                               format:NSPropertyListBinaryFormat_v1_0
                                                              options:0 error:error];
    if (!data) return NO;
    return [data writeToFile:[self.appPath stringByAppendingPathComponent:@"Info.plist"]
                     options:NSDataWritingAtomic error:error];
}

- (void)editField:(NSString *)title value:(NSString *)value key:(NSString *)key {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = value ?: @"";
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        if (![key isEqualToString:@"name"]) field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حفظ", @"Save") style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        NSString *newValue = ZSIPTrim(alert.textFields.firstObject.text);
        [weakSelf applyEdit:key value:newValue];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)applyEdit:(NSString *)key value:(NSString *)value {
    if (!value.length) { [self alert:ZSIPLoc(@"قيمة فارغة", @"Empty Value") message:ZSIPLoc(@"أدخل قيمة صالحة", @"Enter a valid value")]; return; }
    if ([key isEqualToString:@"bundle"]) {
        NSRegularExpression *regex = [NSRegularExpression
            regularExpressionWithPattern:@"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" options:0 error:nil];
        if (![regex firstMatchInString:value options:0 range:NSMakeRange(0, value.length)]) {
            [self alert:ZSIPLoc(@"اسم حزمة غير صالح", @"Invalid Bundle ID") message:ZSIPLoc(@"مثال: com.example.app", @"Example: com.example.app")];
            return;
        }
    }
    if (([key isEqualToString:@"version"] || [key isEqualToString:@"build"]) &&
        [value rangeOfCharacterFromSet:
         [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].location != NSNotFound) {
        [self alert:ZSIPLoc(@"إصدار غير صالح", @"Invalid Version") message:ZSIPLoc(@"استخدم أرقاماً ونقاطاً فقط، مثال: 1.2.3", @"Use digits and dots only, e.g. 1.2.3")];
        return;
    }
    NSString *oldBundle = self.info[@"CFBundleIdentifier"];
    [self runBusy:ZSIPLoc(@"جارٍ الحفظ", @"Saving…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        [self markCurrentEntryNeedsPackage];
        NSFileManager *fm = NSFileManager.defaultManager;
        if ([key isEqualToString:@"name"]) {
            self.info[@"CFBundleDisplayName"] = value;
            self.info[@"CFBundleName"] = value;
            for (NSString *item in [fm contentsOfDirectoryAtPath:self.appPath error:nil]) {
                if (![item hasSuffix:@".lproj"]) continue;
                NSString *stringsPath = [[self.appPath stringByAppendingPathComponent:item]
                                         stringByAppendingPathComponent:@"InfoPlist.strings"];
                NSData *data = [NSData dataWithContentsOfFile:stringsPath];
                if (!data) continue;
                id plist = [NSPropertyListSerialization propertyListWithData:data
                                                                     options:NSPropertyListMutableContainersAndLeaves
                                                                      format:nil error:nil];
                if (![plist isKindOfClass:NSMutableDictionary.class]) continue;
                plist[@"CFBundleDisplayName"] = value;
                plist[@"CFBundleName"] = value;
                NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist
                                                                           format:NSPropertyListBinaryFormat_v1_0
                                                                          options:0 error:nil];
                [out writeToFile:stringsPath options:NSDataWritingAtomic error:nil];
            }
        } else if ([key isEqualToString:@"bundle"]) {
            self.info[@"CFBundleIdentifier"] = value;
            // Keep nested bundle identifiers under the new prefix.
            if (oldBundle.length) {
                NSDirectoryEnumerator *e = [fm enumeratorAtPath:self.appPath];
                NSString *rel;
                while ((rel = [e nextObject])) {
                    if (![rel.lastPathComponent isEqualToString:@"Info.plist"] ||
                        [rel isEqualToString:@"Info.plist"]) continue;
                    NSString *path = [self.appPath stringByAppendingPathComponent:rel];
                    NSData *data = [NSData dataWithContentsOfFile:path];
                    id plist = data ? [NSPropertyListSerialization propertyListWithData:data
                                                                                 options:NSPropertyListMutableContainersAndLeaves
                                                                                  format:nil error:nil] : nil;
                    if (![plist isKindOfClass:NSMutableDictionary.class]) continue;
                    NSString *nested = plist[@"CFBundleIdentifier"];
                    if ([nested hasPrefix:[oldBundle stringByAppendingString:@"."]]) {
                        plist[@"CFBundleIdentifier"] =
                            [value stringByAppendingString:[nested substringFromIndex:oldBundle.length]];
                        NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist
                                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                                  options:0 error:nil];
                        [out writeToFile:path options:NSDataWritingAtomic error:nil];
                    }
                }
            }
        } else if ([key isEqualToString:@"version"]) {
            self.info[@"CFBundleShortVersionString"] = value;
        } else if ([key isEqualToString:@"build"]) {
            self.info[@"CFBundleVersion"] = value;
        }
        if (![self saveInfo:error]) return NO;
        [self autoSaveWithProgress:progress];
        return YES;
    } done:nil];
}

#pragma mark - Icon

- (void)pickIcon {
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.selectionLimit = 1;
    config.filter = [PHPickerFilter imagesFilter];
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *result = results.firstObject;
    if (!result) return;
    [self showBusy:ZSIPLoc(@"جارٍ تغيير الصورة", @"Changing icon…")];
    [result.itemProvider loadObjectOfClass:UIImage.class
                         completionHandler:^(id<NSItemProviderReading> object, NSError *loadError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideBusy];
            if (![object isKindOfClass:UIImage.class]) {
                [self alert:ZSIPLoc(@"تعذرت قراءة الصورة", @"Could Not Read Image") message:loadError.localizedDescription ?: @""];
                return;
            }
            [self applyIcon:(UIImage *)object];
        });
    }];
}

- (NSData *)pngDataForImage:(UIImage *)image size:(CGFloat)size {
    CGSize target = CGSizeMake(size, size);
    // The default renderer format uses the screen scale, which doubled (or
    // tripled) every icon's pixel size. Icons are specified in pixels, so
    // render at scale 1 and opaque (app icons must not carry alpha).
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1.0;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:target format:format];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat scale = MAX(size / image.size.width, size / image.size.height);
        CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
        [image drawInRect:CGRectMake((size - drawn.width) / 2, (size - drawn.height) / 2,
                                     drawn.width, drawn.height)];
    }];
    return UIImagePNGRepresentation(rendered);
}

- (void)applyIcon:(UIImage *)image {
    NSDictionary<NSString *, NSNumber *> *icons = @{
        @"AppIcon60x60@2x.png": @120,
        @"AppIcon60x60@3x.png": @180,
        @"AppIcon76x76@2x~ipad.png": @152,
        @"AppIcon83.5x83.5@2x~ipad.png": @167,
        @"AppIcon1024x1024.png": @1024,
    };
    [self runBusy:ZSIPLoc(@"جارٍ تغيير الصورة", @"Changing icon…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        [self markCurrentEntryNeedsPackage];
        for (NSString *name in icons) {
            NSData *data = [self pngDataForImage:image size:icons[name].doubleValue];
            if (!data || ![data writeToFile:[self.appPath stringByAppendingPathComponent:name]
                                    options:NSDataWritingAtomic error:error]) return NO;
        }
        // Remove stale loose AppIcon files so iOS cannot fall back to an
        // old icon size/name left over from the original app.
        NSFileManager *fm = NSFileManager.defaultManager;
        for (NSString *item in [fm contentsOfDirectoryAtPath:self.appPath error:nil]) {
            if ([item hasPrefix:@"AppIcon"] &&
                [item.pathExtension.lowercaseString isEqualToString:@"png"] &&
                !icons[item])
                [fm removeItemAtPath:[self.appPath stringByAppendingPathComponent:item] error:nil];
        }
        NSMutableDictionary *bundleIcons = [self.info[@"CFBundleIcons"] mutableCopy] ?: [NSMutableDictionary dictionary];
        bundleIcons[@"CFBundlePrimaryIcon"] = @{
            @"CFBundleIconFiles": @[@"AppIcon60x60", @"AppIcon76x76", @"AppIcon83.5x83.5"],
            @"UIPrerenderedIcon": @NO,
        };
        self.info[@"CFBundleIcons"] = bundleIcons;
        NSMutableDictionary *ipadIcons = [self.info[@"CFBundleIcons~ipad"] mutableCopy] ?: [NSMutableDictionary dictionary];
        ipadIcons[@"CFBundlePrimaryIcon"] = bundleIcons[@"CFBundlePrimaryIcon"];
        self.info[@"CFBundleIcons~ipad"] = ipadIcons;
        [self.info removeObjectForKey:@"CFBundleIconName"];
        if (![self saveInfo:error]) return NO;
        [self autoSaveWithProgress:progress];
        return YES;
    } done:^{
        [self alert:ZSIPLoc(@"تم تغيير الصورة", @"Icon Changed") message:ZSIPLoc(@"ستظهر الصورة الجديدة بعد تصدير IPA وتثبيته", @"The new icon will appear after exporting and installing the IPA")];
    }];
}

#pragma mark - Inject / extract / delete

- (void)injectDylib:(NSURL *)url {
    NSString *name = url.lastPathComponent;
    if (![name hasSuffix:@".dylib"]) name = [name stringByAppendingPathExtension:@"dylib"];
    NSString *frameworks = [self.appPath stringByAppendingPathComponent:@"Frameworks"];
    NSString *destination = [frameworks stringByAppendingPathComponent:name];
    NSString *executable = self.executablePath;
    [self runBusy:ZSIPLoc(@"جارٍ حقن المكتبة", @"Injecting library…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        NSData *data = [NSData dataWithContentsOfFile:url.path];
        if (!data) return ZSIPFail(error, ZSIPLoc(@"تعذر قراءة ملف dylib", @"Could not read the dylib file"));
        NSMutableArray<NSValue *> *slices = [NSMutableArray array];
        if (!ZSIPParseSlices(data, slices, error)) return NO;
        BOOL valid = NO;
        for (NSValue *value in slices) {
            ZSIPSlice slice;
            [value getValue:&slice];
            NSData *sliceData = [data subdataWithRange:NSMakeRange(slice.offset, slice.size)];
            uint32_t filetype = 0;
            if (ZSIPIsARM64Slice(sliceData, &filetype) && filetype == MH_DYLIB) valid = YES;
        }
        if (!valid) return ZSIPFail(error, ZSIPLoc(@"الملف المختار ليس مكتبة dylib ‏arm64 صالحة", @"The selected file is not a valid arm64 dylib"));
        [self markCurrentEntryNeedsPackage];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:frameworks withIntermediateDirectories:YES attributes:nil error:error])
            return NO;
        [fm removeItemAtPath:destination error:nil];
        if (![data writeToFile:destination options:NSDataWritingAtomic error:error]) return NO;
        chmod(destination.fileSystemRepresentation, 0755);
        if (!ZSIPAdHocSignFile(destination, name, nil, nil, error)) return NO;
        NSString *loadName = [@"@executable_path/Frameworks" stringByAppendingPathComponent:name];
        BOOL transformed = ZSIPTransformMachO(executable, ^BOOL(NSMutableData *slice, NSError **sliceError) {
            ZSIPRemoveDuplicateRPaths(slice);
            if (!ZSIPAddLoadCommand(slice, LC_RPATH, @"@executable_path/Frameworks", sliceError)) {
                // Header may be full; the absolute @executable_path load
                // command does not strictly need an rpath.
                *sliceError = nil;
            }
            if (!ZSIPAddLoadCommand(slice, LC_LOAD_DYLIB, loadName, sliceError)) return NO;
            return ZSIPAdHocSignSlice(slice, self.info[@"CFBundleIdentifier"] ?: @"app",
                                      nil, nil, sliceError);
        }, error);
        if (!transformed) return NO;
        [self autoSaveWithProgress:progress];
        return YES;
    } done:^{
        [self alert:ZSIPLoc(@"تم حقن المكتبة", @"Library Injected") message:name];
    }];
}

- (void)injectExistingLibrary:(NSDictionary *)library {
    NSString *name = library[@"name"];
    // Use the library's real location inside the app. A library sitting in
    // the app root was previously injected as
    // "@executable_path/Frameworks/<name>", a path that does not exist, so
    // dyld failed to launch the exported app.
    NSString *binaryPath = library[@"binaryPath"];
    NSString *relativeBinary = nil;
    if ([binaryPath hasPrefix:[self.appPath stringByAppendingString:@"/"]])
        relativeBinary = [binaryPath substringFromIndex:self.appPath.length + 1];
    if (!relativeBinary.length ||
        ![NSFileManager.defaultManager fileExistsAtPath:binaryPath]) {
        [self alert:ZSIPLoc(@"تعذر حقن المكتبة", @"Could Not Inject Library")
              message:[NSString stringWithFormat:
                       ZSIPLoc(@"ملف %@ التنفيذي غير موجود داخل التطبيق، لذلك لن تتم إضافة أمر تحميل لمسار غير حقيقي",
                               @"The executable for %@ is missing inside the app, so no load command was added for a non-existent path"),
                       name]];
        return;
    }
    NSString *loadName = [@"@executable_path" stringByAppendingPathComponent:relativeBinary];
    NSString *executable = self.executablePath;
    [self runBusy:ZSIPLoc(@"جارٍ حقن المكتبة", @"Injecting library…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        [self markCurrentEntryNeedsPackage];
        BOOL transformed = ZSIPTransformMachO(executable, ^BOOL(NSMutableData *slice, NSError **sliceError) {
            ZSIPRemoveDuplicateRPaths(slice);
            if (!ZSIPAddLoadCommand(slice, LC_RPATH, @"@executable_path/Frameworks", sliceError)) {
                *sliceError = nil;
            }
            if (!ZSIPAddLoadCommand(slice, LC_LOAD_DYLIB, loadName, sliceError)) return NO;
            return ZSIPAdHocSignSlice(slice, self.info[@"CFBundleIdentifier"] ?: @"app",
                                      nil, nil, sliceError);
        }, error);
        if (!transformed) return NO;
        [self autoSaveWithProgress:progress];
        return YES;
    } done:^{
        [self alert:ZSIPLoc(@"تم حقن المكتبة", @"Library Injected") message:name];
    }];
}

- (void)shareFile:(NSString *)path {
    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view;
    share.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:share animated:YES completion:nil];
}

- (void)libraryActions:(NSDictionary *)library {
    NSString *name = library[@"name"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:name
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    if (![library[@"injected"] boolValue]) {
        [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حقن في التطبيق", @"Inject into App")
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *action) {
            [self injectExistingLibrary:library];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"استخراج", @"Extract") style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        [self extractLibrary:library];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حذف", @"Delete") style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [self confirmDeleteLibrary:library];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)extractLibrary:(NSDictionary *)library {
    NSString *source = library[@"path"];
    NSString *name = library[@"name"];
    __block NSString *output = nil;
    [self runBusy:ZSIPLoc(@"جارٍ الاستخراج", @"Extracting…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        NSString *dir = [[ZSIPDocs() stringByAppendingPathComponent:@"IPATools"]
                         stringByAppendingPathComponent:@"Exports"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES attributes:nil error:nil];
        if ([library[@"framework"] boolValue]) {
            output = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
            return ZSIPWriteIPA(source, output, error, progress);
        }
        output = [dir stringByAppendingPathComponent:name];
        [NSFileManager.defaultManager removeItemAtPath:output error:nil];
        return [NSFileManager.defaultManager copyItemAtPath:source toPath:output error:error];
    } done:^{
        [self shareFile:output];
    }];
}

// References that make deletion unsafe: anything outside the main
// executable that strongly loads the library (its load command would
// dangle and dyld would kill the app at launch), plus re-export/upward
// loads anywhere. Weak loads are tolerated by dyld when missing, and the
// main executable's own commands can be removed exactly.
- (NSArray<NSDictionary *> *)blockingReferences:(NSArray<NSDictionary *> *)references {
    return [self blockingReferences:references excludingBinaries:[NSSet set]];
}

// References from binaries that are themselves being deleted in the same
// batch do not block: both files go away together, so nothing dangles.
- (NSArray<NSDictionary *> *)blockingReferences:(NSArray<NSDictionary *> *)references
                            excludingBinaries:(NSSet<NSString *> *)excludedBinaries {
    NSString *executableName = self.info[@"CFBundleExecutable"] ?: @"";
    NSMutableArray<NSDictionary *> *blocking = [NSMutableArray array];
    for (NSDictionary *reference in references) {
        if ([excludedBinaries containsObject:reference[@"binary"]]) continue;
        uint32_t cmd = [reference[@"cmd"] unsignedIntValue];
        BOOL fromMain = [reference[@"binary"] isEqualToString:executableName];
        if (cmd == LC_REEXPORT_DYLIB || cmd == LC_LOAD_UPWARD_DYLIB ||
            (!fromMain && cmd != LC_LOAD_WEAK_DYLIB))
            [blocking addObject:reference];
    }
    return blocking;
}

- (NSSet<NSString *> *)relativeBinaryPathsForLibraries:(NSArray<NSDictionary *> *)libraries {
    NSMutableSet<NSString *> *paths = [NSMutableSet set];
    NSString *prefix = [self.appPath stringByAppendingString:@"/"];
    for (NSDictionary *library in libraries) {
        NSString *binaryPath = library[@"binaryPath"];
        if ([binaryPath hasPrefix:prefix])
            [paths addObject:[binaryPath substringFromIndex:prefix.length]];
    }
    return paths;
}

- (void)confirmDeleteSelectedLibraries {
    [self confirmDeleteLibraries:[self selectedLibraries] deleteAll:NO];
}

- (void)confirmDeleteAllLibraries {
    [self confirmDeleteLibraries:self.libraries ?: @[] deleteAll:YES];
}

- (void)confirmDeleteLibraries:(NSArray<NSDictionary *> *)libraries deleteAll:(BOOL)deleteAll {
    if (!libraries.count || self.busy) return;
    NSString *appPath = self.appPath;
    NSString *executable = self.executablePath;
    NSSet<NSString *> *excluded = [self relativeBinaryPathsForLibraries:libraries];
    __block NSMutableArray<NSDictionary *> *deletable = [NSMutableArray array];
    __block NSMutableArray<NSString *> *blockedNames = [NSMutableArray array];
    [self runBusy:ZSIPLoc(@"جارٍ فحص ارتباطات المكتبات", @"Checking library references…")
             work:^BOOL(NSError **error) {
        for (NSDictionary *library in libraries) {
            NSArray<NSDictionary *> *references =
                ZSIPLibraryReferences(appPath, executable, library[@"binaryPath"]);
            if ([self blockingReferences:references excludingBinaries:excluded].count)
                [blockedNames addObject:library[@"name"]];
            else
                [deletable addObject:library];
        }
        return YES;
    } done:^{
        if (!deletable.count) {
            [self alert:ZSIPLoc(@"لا يمكن حذف هذه المكتبات", @"These Libraries Cannot Be Deleted")
                  message:[NSString stringWithFormat:
                           ZSIPLoc(@"هذه مكتبات أصلية تعتمد عليها ملفات أخرى في التطبيق، وحذفها سيكسر التطبيق المصدَّر عند التشغيل:\n%@",
                                   @"These are original libraries other files in the app depend on; deleting them would break the exported app at launch:\n%@"),
                           [blockedNames componentsJoinedByString:@"\n"]]];
            return;
        }
        NSMutableString *message = [NSMutableString stringWithFormat:
            deleteAll ? ZSIPLoc(@"سيُحذف كل ما يمكن حذفه من المكتبات والأطر (%lu عنصراً) نهائياً.",
                                @"All deletable libraries and frameworks (%lu items) will be deleted permanently.")
                      : ZSIPLoc(@"سيُحذف %lu عنصراً نهائياً.",
                                @"%lu items will be deleted permanently."),
            (unsigned long)deletable.count];
        if (blockedNames.count)
            [message appendFormat:ZSIPLoc(@"\nلن تُحذف هذه المكتبات الأصلية لأن ملفات أخرى تعتمد عليها:\n%@",
                                          @"\nThese original libraries will not be deleted because other files depend on them:\n%@"),
             [blockedNames componentsJoinedByString:@"\n"]];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:ZSIPLoc(@"حذف المكتبات؟", @"Delete Libraries?")
                             message:message
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel")
                                                   style:UIAlertActionStyleCancel handler:nil]];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حذف", @"Delete")
                                                   style:UIAlertActionStyleDestructive
                                                 handler:^(UIAlertAction *action) {
            [weakSelf deleteLibraries:deletable];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)deleteLibraries:(NSArray<NSDictionary *> *)libraries {
    NSString *appPath = self.appPath;
    NSString *executable = self.executablePath;
    NSString *executableName = self.info[@"CFBundleExecutable"] ?: @"";
    NSSet<NSString *> *excluded = [self relativeBinaryPathsForLibraries:libraries];
    [self runBusy:ZSIPLoc(@"جارٍ حذف المكتبات", @"Deleting libraries…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        // Re-check at deletion time, exactly like single-library delete.
        NSMutableSet<NSString *> *mainLoadNames = [NSMutableSet set];
        for (NSDictionary *library in libraries) {
            NSArray<NSDictionary *> *references =
                ZSIPLibraryReferences(appPath, executable, library[@"binaryPath"]);
            if ([self blockingReferences:references excludingBinaries:excluded].count) {
                return ZSIPFail(error, [NSString stringWithFormat:
                    ZSIPLoc(@"%@ مكتبة أصلية تعتمد عليها ملفات أخرى في التطبيق، وحذفها سيكسر التطبيق المصدَّر",
                            @"%@ is an original library other files in the app depend on; deleting it would break the exported app"),
                    library[@"name"]]);
            }
            for (NSDictionary *reference in references)
                if ([reference[@"binary"] isEqualToString:executableName])
                    [mainLoadNames addObject:reference[@"name"]];
        }
        [self markCurrentEntryNeedsPackage];
        if (mainLoadNames.count) {
            BOOL transformed = ZSIPTransformMachO(executable,
                ^BOOL(NSMutableData *slice, NSError **sliceError) {
                    ZSIPRemoveLoadCommandsWithNames(slice, mainLoadNames);
                    ZSIPRemoveDuplicateRPaths(slice);
                    return ZSIPAdHocSignSlice(slice,
                        self.info[@"CFBundleIdentifier"] ?: @"app", nil, nil, sliceError);
                }, error);
            if (!transformed) return NO;
        }
        NSMutableArray<NSString *> *failed = [NSMutableArray array];
        for (NSDictionary *library in libraries) {
            NSError *removeError = nil;
            if (![NSFileManager.defaultManager removeItemAtPath:library[@"path"]
                                                          error:&removeError])
                [failed addObject:library[@"name"]];
        }
        [self autoSaveWithProgress:progress];
        if (failed.count) {
            return ZSIPFail(error, [NSString stringWithFormat:
                ZSIPLoc(@"أُزيلت أوامر تحميل هذه المكتبات لكن تعذر حذف ملفاتها؛ ستبقى دون استخدام ولن يتعطل التطبيق:\n%@",
                        @"The load commands for these libraries were removed but their files could not be deleted; they will remain unused and the app will still launch:\n%@"),
                [failed componentsJoinedByString:@"\n"]]);
        }
        return YES;
    } done:^{
        self.librarySelectionMode = NO;
        [self.selectedLibraryPaths removeAllObjects];
        [self updateLibrarySelectionActions];
    }];
}

- (void)confirmDeleteLibrary:(NSDictionary *)library {
    NSString *appPath = self.appPath;
    NSString *executable = self.executablePath;
    NSString *binaryPath = library[@"binaryPath"];
    __block NSArray<NSDictionary *> *references = @[];
    [self runBusy:ZSIPLoc(@"جارٍ فحص ارتباطات المكتبة", @"Checking library references…")
             work:^BOOL(NSError **error) {
        references = ZSIPLibraryReferences(appPath, executable, binaryPath);
        return YES;
    } done:^{
        NSArray<NSDictionary *> *blocking = [self blockingReferences:references];
        if (blocking.count) {
            // Prevent: deleting an original library other binaries load
            // would break the exported app, and their load commands
            // cannot be removed safely from here.
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (NSDictionary *reference in blocking) {
                if (![names containsObject:reference[@"binary"]])
                    [names addObject:reference[@"binary"]];
                if (names.count >= 5) break;
            }
            [self alert:ZSIPLoc(@"لا يمكن حذف هذه المكتبة", @"This Library Cannot Be Deleted")
                  message:[NSString stringWithFormat:
                           ZSIPLoc(@"%@ مكتبة أصلية يعتمد عليها التطبيق، وتحذفها سيكسر التطبيق المصدَّر عند التشغيل. ما زالت ملفات أخرى تحمّلها:\n%@",
                                   @"%@ is an original library the app depends on; deleting it would break the exported app at launch. These files still load it:\n%@"),
                           library[@"name"], [names componentsJoinedByString:@"\n"]]];
            return;
        }
        BOOL loadedByMain = NO;
        BOOL weaklyLoadedElsewhere = NO;
        NSString *executableName = self.info[@"CFBundleExecutable"] ?: @"";
        for (NSDictionary *reference in references) {
            if ([reference[@"binary"] isEqualToString:executableName]) loadedByMain = YES;
            else weaklyLoadedElsewhere = YES;
        }
        NSMutableString *message = [NSMutableString stringWithFormat:
            ZSIPLoc(@"سيتم حذف %@", @"%@ will be deleted"), library[@"name"]];
        if (loadedByMain)
            [message appendString:ZSIPLoc(@" وإزالة أمر تحميلها من الملف التنفيذي الرئيسي حتى لا يتعطل تشغيل التطبيق المصدَّر",
                                           @" and its load command will be removed from the main executable so the exported app still launches")];
        [message appendString:ZSIPLoc(@". إذا كان كود التطبيق يستخدم هذه المكتبة فقد تتوقف بعض الميزات أو يتعطل التطبيق عند استخدامها.",
                                       @". If the app's code uses this library, some features may stop working or crash when used.")];
        if (weaklyLoadedElsewhere)
            [message appendString:ZSIPLoc(@" توجد ملفات أخرى تحمّلها بشكل اختياري (weak) وسيتجاوزها النظام عند غيابها.",
                                           @" Other files load it weakly, which the system tolerates when it is missing.")];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:ZSIPLoc(@"حذف المكتبة؟", @"Delete Library?")
                             message:message
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"إلغاء", @"Cancel")
                                                   style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:ZSIPLoc(@"حذف", @"Delete")
                                                   style:UIAlertActionStyleDestructive
                                                 handler:^(UIAlertAction *action) {
            [self deleteLibrary:library];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)deleteLibrary:(NSDictionary *)library {
    NSString *path = library[@"path"];
    NSString *binaryPath = library[@"binaryPath"];
    NSString *appPath = self.appPath;
    NSString *executable = self.executablePath;
    NSString *executableName = self.info[@"CFBundleExecutable"] ?: @"";
    [self runBusy:ZSIPLoc(@"جارٍ حذف المكتبة", @"Deleting library…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        // Re-check at deletion time; never delete first and discover a
        // dangling reference afterwards.
        NSArray<NSDictionary *> *references =
            ZSIPLibraryReferences(appPath, executable, binaryPath);
        if ([self blockingReferences:references].count) {
            return ZSIPFail(error, ZSIPLoc(@"هذه مكتبة أصلية تعتمد عليها ملفات أخرى في التطبيق، وحذفها سيكسر التطبيق المصدَّر",
                                           @"This is an original library other files in the app depend on; deleting it would break the exported app"));
        }
        [self markCurrentEntryNeedsPackage];
        NSMutableSet<NSString *> *mainLoadNames = [NSMutableSet set];
        for (NSDictionary *reference in references) {
            if ([reference[@"binary"] isEqualToString:executableName])
                [mainLoadNames addObject:reference[@"name"]];
        }
        // Remove the main executable's load commands first: if that
        // fails, the library file is still in place and nothing breaks.
        if (mainLoadNames.count) {
            BOOL transformed = ZSIPTransformMachO(executable,
                ^BOOL(NSMutableData *slice, NSError **sliceError) {
                    ZSIPRemoveLoadCommandsWithNames(slice, mainLoadNames);
                    ZSIPRemoveDuplicateRPaths(slice);
                    return ZSIPAdHocSignSlice(slice,
                        self.info[@"CFBundleIdentifier"] ?: @"app", nil, nil, sliceError);
                }, error);
            if (!transformed) return NO;
        }
        if (![NSFileManager.defaultManager removeItemAtPath:path error:error]) {
            // Load commands are already gone, so the leftover file is
            // simply unused; the exported app still launches.
            return ZSIPFail(error, ZSIPLoc(@"أُزيل أمر تحميل المكتبة لكن تعذر حذف ملفها؛ سيبقى الملف دون استخدام ولن يتعطل التطبيق",
                                           @"The library's load command was removed but its file could not be deleted; the file will remain unused and the app will still launch"));
        }
        [self autoSaveWithProgress:progress];
        return YES;
    } done:nil];
}

#pragma mark - Export

- (BOOL)signBundle:(NSString *)bundlePath error:(NSError **)error {
    NSData *plistData = [NSData dataWithContentsOfFile:
                         [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData
                                                                     options:0 format:nil error:nil] : nil;
    if (![plist isKindOfClass:NSDictionary.class]) return YES;
    NSString *executableName = plist[@"CFBundleExecutable"];
    NSString *identifier = plist[@"CFBundleIdentifier"] ?: executableName;
    if (!executableName.length) return YES;
    NSString *executable = [bundlePath stringByAppendingPathComponent:executableName];
    if (![NSFileManager.defaultManager fileExistsAtPath:executable]) return YES;
    if (!ZSIPRegenerateCodeResources(bundlePath, executableName, error)) return NO;
    NSData *resources = [NSData dataWithContentsOfFile:
        [[bundlePath stringByAppendingPathComponent:@"_CodeSignature"]
         stringByAppendingPathComponent:@"CodeResources"]];
    return ZSIPAdHocSignFile(executable, identifier, plistData, resources, error);
}

- (void)exportIPA {
    if (!self.appPath) return;
    // Auto-save keeps the saved .ipa current after every modification, so
    // sharing is immediate unless packaging is still owed.
    NSDictionary *entry = @{@"id": self.currentEntryID ?: @"",
                            @"ipaFileName": [self sanitizedIPAFileName]};
    NSString *savedIPA = [self savedIPAPathForEntry:entry];
    NSString *directory = [self entryDirectoryForID:self.currentEntryID];
    BOOL needsPackage = self.currentNeedsPackage ||
        [self entryDirectoryNeedsPackage:directory
                                    meta:[self metaForEntryDirectory:directory]
                                 ipaPath:savedIPA];
    if (!needsPackage && savedIPA &&
        [NSFileManager.defaultManager fileExistsAtPath:savedIPA]) {
        [self shareFile:savedIPA];
        return;
    }
    // Packaging is owed: if it fails, runBusy shows the error and nothing
    // is shared, so the previous saved version is never sent silently.
    __block NSString *output = nil;
    [self runBusy:ZSIPLoc(@"جارٍ تصدير IPA", @"Exporting IPA…") progress:YES
             work:^BOOL(ZSIPProgressBlock progress, NSError **error) {
        if (![self packageCurrentIPAWithProgress:progress error:error]) return NO;
        output = [self savedIPAPathForEntry:@{@"id": self.currentEntryID ?: @"",
                                              @"ipaFileName": [self sanitizedIPAFileName]}];
        return output != nil;
    } done:^{
        if (output) [self shareFile:output];
    }];
}

@end

UIViewController *TMCIPAToolsRoot(void) {
    return [[ZSIPAToolsViewController alloc] init];
}
