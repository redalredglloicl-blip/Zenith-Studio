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

static NSError *ZSIPError(NSString *message) {
    return [NSError errorWithDomain:@"ZenithStudio.IPATools" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"خطأ غير معروف"}];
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

static BOOL ZSIPExtractIPA(NSString *input, NSString *destination, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:destination]) return ZSIPFail(error, @"مجلد العمل موجود مسبقاً");
    if (![fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    struct archive *reader = archive_read_new();
    archive_read_support_filter_none(reader);
    archive_read_support_format_zip(reader);
    BOOL ok = YES;
    NSError *failure = nil;
    if (archive_read_open_filename(reader, input.fileSystemRepresentation, 65536) != ARCHIVE_OK) {
        ok = ZSIPFail(&failure, @"تعذر فتح ملف IPA، قد يكون تالفاً");
    }
    struct archive_entry *entry = NULL;
    int status = ARCHIVE_EOF;
    NSUInteger count = 0;
    unsigned long long total = 0;
    const unsigned long long maxTotal = 8ULL * 1024 * 1024 * 1024;
    while (ok && (status = archive_read_next_header(reader, &entry)) != ARCHIVE_EOF) {
        @autoreleasepool {
            if (status < ARCHIVE_WARN) { ok = ZSIPFail(&failure, @"ملف IPA تالف أو غير مكتمل"); break; }
            if (++count > 100000) { ok = ZSIPFail(&failure, @"عدد عناصر IPA كبير جداً"); break; }
            const char *raw = archive_entry_pathname_utf8(entry);
            if (!raw) raw = archive_entry_pathname(entry);
            NSString *name = raw ? [NSString stringWithUTF8String:raw] : nil;
            NSString *relative = ZSIPCleanPath(name);
            if (!relative) { ok = ZSIPFail(&failure, @"يحتوي IPA على مسار غير صالح"); break; }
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
                    ok = ZSIPFail(&failure, @"تعذر إنشاء رابط رمزي داخل IPA");
                }
                continue;
            }
            if (type != AE_IFREG) { archive_read_data_skip(reader); continue; }
            la_int64_t declared = archive_entry_size(entry);
            if (declared > 0 && (unsigned long long)declared > maxTotal - total) {
                ok = ZSIPFail(&failure, @"حجم IPA بعد فك الضغط كبير جداً"); break;
            }
            FILE *out = fopen(target.fileSystemRepresentation, "wb");
            if (!out) { ok = ZSIPFail(&failure, @"تعذر إنشاء ملف أثناء فك IPA، تحقق من مساحة التخزين"); break; }
            char buffer[65536];
            la_ssize_t length;
            while ((length = archive_read_data(reader, buffer, sizeof(buffer))) > 0) {
                total += (unsigned long long)length;
                if (total > maxTotal || fwrite(buffer, 1, (size_t)length, out) != (size_t)length) {
                    ok = ZSIPFail(&failure, @"تعذر كتابة ملفات IPA، تحقق من مساحة التخزين");
                    break;
                }
            }
            if (length < 0 && ok) ok = ZSIPFail(&failure, @"ملف IPA تالف أو غير مكتمل");
            if (fclose(out) != 0 && ok) ok = ZSIPFail(&failure, @"تعذر حفظ ملفات IPA");
            if (ok) {
                mode_t perm = archive_entry_perm(entry);
                chmod(target.fileSystemRepresentation, (perm & 0111) ? 0755 : 0644);
            }
        }
    }
    archive_read_free(reader);
    if (!ok) {
        [fm removeItemAtPath:destination error:nil];
        if (error) *error = failure;
    }
    return ok;
}

static BOOL ZSIPWriteIPA(NSString *root, NSString *output, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:output.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:output error:nil];
    struct archive *writer = archive_write_new();
    archive_write_set_format_zip(writer);
    archive_write_set_options(writer, "compression=deflate,compression-level=6");
    BOOL ok = archive_write_open_filename(writer, output.fileSystemRepresentation) == ARCHIVE_OK;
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
    if (!ok) {
        [fm removeItemAtPath:output error:nil];
        return ZSIPFail(error, @"تعذر تغليف IPA المعدّل، تحقق من مساحة التخزين");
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
    if (data.length < 4) return ZSIPFail(error, @"ملف Mach-O ناقص");
    const uint8_t *bytes = data.bytes;
    uint32_t magicBE = ZSBE32(bytes);
    if (magicBE == FAT_MAGIC || magicBE == FAT_CIGAM) {
        if (data.length < sizeof(struct fat_header)) return ZSIPFail(error, @"ترويسة Mach-O تالفة");
        uint32_t count = ZSBE32(bytes + 4);
        if (count == 0 || count > 16) return ZSIPFail(error, @"عدد شرائح Mach-O غير صالح");
        NSUInteger entrySize = sizeof(struct fat_arch);
        if (data.length < sizeof(struct fat_header) + count * entrySize) return ZSIPFail(error, @"ترويسة Mach-O تالفة");
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *p = bytes + sizeof(struct fat_header) + i * entrySize;
            ZSIPSlice slice;
            slice.cputype = (cpu_type_t)ZSBE32(p);
            slice.cpusubtype = (cpu_subtype_t)ZSBE32(p + 4);
            slice.offset = ZSBE32(p + 8);
            slice.size = ZSBE32(p + 12);
            slice.align = ZSBE32(p + 16);
            if (slice.offset > data.length || slice.size > data.length - slice.offset)
                return ZSIPFail(error, @"شريحة Mach-O خارج حدود الملف");
            [slices addObject:[NSValue valueWithBytes:&slice objCType:@encode(ZSIPSlice)]];
        }
        return YES;
    }
    if (magicBE == FAT_MAGIC_64 || magicBE == FAT_CIGAM_64) {
        if (data.length < sizeof(struct fat_header)) return ZSIPFail(error, @"ترويسة Mach-O تالفة");
        uint32_t count = ZSBE32(bytes + 4);
        if (count == 0 || count > 16 ||
            data.length < sizeof(struct fat_header) + count * sizeof(struct fat_arch_64))
            return ZSIPFail(error, @"ترويسة Mach-O تالفة");
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *p = bytes + sizeof(struct fat_header) + i * sizeof(struct fat_arch_64);
            ZSIPSlice slice;
            slice.cputype = (cpu_type_t)ZSBE32(p);
            slice.cpusubtype = (cpu_subtype_t)ZSBE32(p + 4);
            slice.offset = ((uint64_t)ZSBE32(p + 8) << 32) | ZSBE32(p + 12);
            slice.size = ((uint64_t)ZSBE32(p + 16) << 32) | ZSBE32(p + 20);
            slice.align = ZSBE32(p + 24);
            if (slice.offset > data.length || slice.size > data.length - slice.offset)
                return ZSIPFail(error, @"شريحة Mach-O خارج حدود الملف");
            [slices addObject:[NSValue valueWithBytes:&slice objCType:@encode(ZSIPSlice)]];
        }
        return YES;
    }
    struct mach_header_64 header;
    if (data.length < sizeof(header)) return ZSIPFail(error, @"ملف Mach-O ناقص");
    memcpy(&header, bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return ZSIPFail(error, @"الملف ليس Mach-O ‏64 بت");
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
    if (!data) return ZSIPFail(error, @"تعذر قراءة الملف التنفيذي");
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
    if (!touched) return ZSIPFail(error, @"لا توجد شريحة arm64 في الملف");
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

static BOOL ZSIPAddLoadCommand(NSMutableData *slice, uint32_t cmd, NSString *name, NSError **error) {
    for (NSDictionary *existing in ZSIPLoadCommands(slice)) {
        if ([existing[@"cmd"] unsignedIntValue] == cmd && [existing[@"name"] isEqualToString:name])
            return YES;
    }
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    NSData *nameData = [name dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger baseSize = (cmd == LC_RPATH) ? sizeof(struct rpath_command) : sizeof(struct dylib_command);
    NSUInteger cmdsize = (baseSize + nameData.length + 1 + 7) & ~7ULL;
    NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
    if (commandsEnd + cmdsize > ZSIPHeaderSlackEnd(slice) || commandsEnd + cmdsize > slice.length) {
        return ZSIPFail(error, @"لا توجد مساحة كافية في ترويسة الملف التنفيذي لإضافة أمر تحميل جديد");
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

static void ZSIPRemoveLoadCommands(NSMutableData *slice, NSString *nameSuffix) {
    struct mach_header_64 header;
    memcpy(&header, slice.bytes, sizeof(header));
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSDictionary *command in ZSIPLoadCommands(slice)) {
            uint32_t cmd = [command[@"cmd"] unsignedIntValue];
            NSString *name = command[@"name"];
            if ((cmd == LC_LOAD_DYLIB || cmd == LC_LOAD_WEAK_DYLIB ||
                 cmd == LC_REEXPORT_DYLIB || cmd == LC_LOAD_UPWARD_DYLIB) &&
                ([name isEqualToString:nameSuffix] || [name hasSuffix:[@"/" stringByAppendingString:nameSuffix]])) {
                NSUInteger offset = [command[@"offset"] unsignedIntegerValue];
                NSUInteger cmdsize = [command[@"cmdsize"] unsignedIntegerValue];
                NSUInteger commandsEnd = sizeof(header) + header.sizeofcmds;
                uint8_t *bytes = slice.mutableBytes;
                memmove(bytes + offset, bytes + offset + cmdsize, commandsEnd - (offset + cmdsize));
                memset(bytes + commandsEnd - cmdsize, 0, cmdsize);
                header.ncmds -= 1;
                header.sizeofcmds -= (uint32_t)cmdsize;
                memcpy(bytes, &header, sizeof(header));
                changed = YES;
                break;
            }
        }
    }
}

// Write a bare ad-hoc CodeDirectory (SHA-256, 16K pages) into the slice.
// This is a placeholder signature: the user's signer replaces it.
static BOOL ZSIPAdHocSignSlice(NSMutableData *slice, NSString *identifier,
                               NSData *infoPlist, NSData *codeResources, NSError **error) {
    struct mach_header_64 header;
    if (slice.length < sizeof(header)) return ZSIPFail(error, @"ملف Mach-O ناقص");
    memcpy(&header, slice.bytes, sizeof(header));
    if (header.magic != MH_MAGIC_64) return ZSIPFail(error, @"الملف ليس Mach-O ‏64 بت");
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
            return ZSIPFail(error, @"أوامر تحميل Mach-O تالفة");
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
    if (linkeditOffset == NSNotFound) return ZSIPFail(error, @"لا يوجد مقطع __LINKEDIT للتوقيع");

    uint32_t codeLimit;
    if (signatureOffset != NSNotFound) {
        if (signature.dataoff == 0 || signature.dataoff > slice.length)
            return ZSIPFail(error, @"موضع التوقيع الأصلي غير صالح");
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
            return ZSIPFail(error, @"لا توجد مساحة في الترويسة لإضافة توقيع");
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
        if (!atEOF) return ZSIPFail(error, @"مساحة التوقيع الأصلية صغيرة ولا يمكن توسيعها بأمان");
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

@interface ZSIPAToolsViewController : UITableViewController
    <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *workRoot;
@property (nonatomic, copy) NSString *appPath;
@property (nonatomic, strong) NSMutableDictionary *info;
@property (nonatomic, copy) NSString *originalIPAName;
@property (nonatomic, strong) NSArray<NSDictionary *> *libraries;
@property (nonatomic, strong) UIView *busyOverlay;
@property (nonatomic, assign) ZSIPPickerMode pickerMode;
@property (nonatomic, assign) BOOL busy;
@end

@implementation ZSIPAToolsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"أدوات IPA";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
    [self reloadLibraries];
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
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [overlay addSubview:spinner];
        [overlay addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [spinner.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [spinner.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor constant:-24],
            [label.topAnchor constraintEqualToAnchor:spinner.bottomAnchor constant:14],
            [label.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:24],
            [label.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-24],
        ]];
        [spinner startAnimating];
        self.busyOverlay = overlay;
    }
    ((UILabel *)[self.busyOverlay viewWithTag:7]).text = title;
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
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)runBusy:(NSString *)title work:(BOOL (^)(NSError **error))work done:(void (^)(void))done {
    if (self.busy) return;
    [self showBusy:title];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = work(&error);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideBusy];
            if (ok) {
                if (done) done();
            } else {
                [self alert:@"تعذرت العملية" message:error.localizedDescription ?: @"خطأ غير معروف"];
            }
            [self reloadLibraries];
            [self.tableView reloadData];
        });
    });
}

- (NSString *)executablePath {
    NSString *name = self.info[@"CFBundleExecutable"];
    return name.length ? [self.appPath stringByAppendingPathComponent:name] : nil;
}

- (NSString *)displayName {
    return self.info[@"CFBundleDisplayName"] ?: self.info[@"CFBundleName"] ?: @"";
}

- (void)reloadLibraries {
    if (!self.appPath) { self.libraries = @[]; return; }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *result = [NSMutableArray array];
    NSSet *loaded = [NSSet setWithArray:ZSIPLoadedLibraryNames(self.executablePath ?: @"")];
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
            BOOL injected = NO;
            for (NSString *loadName in loaded) {
                if ([loadName.lastPathComponent isEqualToString:name] ||
                    (isFramework && [loadName containsString:[name stringByAppendingString:@"/"]]))
                    injected = YES;
            }
            [result addObject:@{@"name": name, @"path": full, @"size": @(size),
                                @"framework": @(isFramework), @"injected": @(injected)}];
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.appPath ? 4 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.appPath) return @"ملف IPA";
    return @[@"التطبيق", @"تعديل", @"المكتبات والأطر", @"تصدير"][section];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.appPath) return 1;
    switch (section) {
        case 0: return 6;
        case 1: return 5;
        case 2: return self.libraries.count + 1;
        default: return 1;
    }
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

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.appPath) {
        return [self cellWithTitle:@"اختيار ملف IPA" subtitle:@"اختر أي تطبيق بصيغة IPA"
                              icon:@"shippingbox.fill" accessory:YES];
    }
    if (indexPath.section == 0) {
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
            case 1: return [self cellWithTitle:@"اسم الحزمة" subtitle:self.info[@"CFBundleIdentifier"] ?: @""
                                          icon:@"barcode" accessory:NO];
            case 2: return [self cellWithTitle:@"الإصدار"
                                      subtitle:[NSString stringWithFormat:@"%@ (%@)",
                                                self.info[@"CFBundleShortVersionString"] ?: @"",
                                                self.info[@"CFBundleVersion"] ?: @""]
                                          icon:@"number" accessory:NO];
            case 3: return [self cellWithTitle:@"الملف التنفيذي" subtitle:self.info[@"CFBundleExecutable"] ?: @""
                                          icon:@"terminal" accessory:NO];
            case 4: return [self cellWithTitle:@"أقل إصدار iOS" subtitle:self.info[@"MinimumOSVersion"] ?: @""
                                          icon:@"iphone" accessory:NO];
            default: return [self cellWithTitle:@"اختيار ملف IPA آخر" subtitle:nil
                                           icon:@"arrow.triangle.2.circlepath" accessory:YES];
        }
    }
    if (indexPath.section == 1) {
        NSArray *rows = @[
            @[@"تعديل اسم التطبيق", self.displayName, @"textformat"],
            @[@"تعديل اسم الحزمة", self.info[@"CFBundleIdentifier"] ?: @"", @"barcode"],
            @[@"تعديل الإصدار", self.info[@"CFBundleShortVersionString"] ?: @"", @"number"],
            @[@"تعديل رقم البناء", self.info[@"CFBundleVersion"] ?: @"", @"hammer"],
            @[@"تغيير صورة التطبيق", @"اختيار صورة من المكتبة", @"photo"],
        ];
        NSArray *row = rows[indexPath.row];
        return [self cellWithTitle:row[0] subtitle:row[1] icon:row[2] accessory:YES];
    }
    if (indexPath.section == 2) {
        if (indexPath.row == (NSInteger)self.libraries.count) {
            return [self cellWithTitle:@"حقن مكتبة dylib" subtitle:@"اختيار ملف dylib وحقنه في التطبيق"
                                  icon:@"syringe.fill" accessory:YES];
        }
        NSDictionary *library = self.libraries[indexPath.row];
        NSString *subtitle = [NSString stringWithFormat:@"%@ · %@",
                              [library[@"framework"] boolValue] ? @"إطار" : @"مكتبة",
                              [self sizeText:[library[@"size"] unsignedLongLongValue]]];
        if ([library[@"injected"] boolValue]) subtitle = [subtitle stringByAppendingString:@" · محقونة"];
        return [self cellWithTitle:library[@"name"] subtitle:subtitle
                              icon:[library[@"framework"] boolValue] ? @"cube.box" : @"books.vertical"
                         accessory:YES];
    }
    return [self cellWithTitle:@"تصدير IPA المعدّل"
                      subtitle:@"توقيع ad-hoc ثم مشاركة الملف لتوقيعه بشهادتك"
                          icon:@"square.and.arrow.up" accessory:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.busy) return;
    if (!self.appPath) { [self pickIPA]; return; }
    if (indexPath.section == 0 && indexPath.row == 5) [self pickIPA];
    else if (indexPath.section == 1) {
        switch (indexPath.row) {
            case 0: [self editField:@"اسم التطبيق" value:self.displayName key:@"name"]; break;
            case 1: [self editField:@"اسم الحزمة" value:self.info[@"CFBundleIdentifier"] key:@"bundle"]; break;
            case 2: [self editField:@"الإصدار" value:self.info[@"CFBundleShortVersionString"] key:@"version"]; break;
            case 3: [self editField:@"رقم البناء" value:self.info[@"CFBundleVersion"] key:@"build"]; break;
            case 4: [self pickIcon]; break;
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row == (NSInteger)self.libraries.count) [self pickDylib];
        else [self libraryActions:self.libraries[indexPath.row]];
    } else if (indexPath.section == 3) {
        [self exportIPA];
    }
}

#pragma mark - Picking IPA / dylib

- (void)pickIPA {
    self.pickerMode = ZSIPPickerIPA;
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipaType = [UTType typeWithIdentifier:@"com.apple.itunes.ipa"];
    if (ipaType) [types addObject:ipaType];
    [types addObject:UTTypeZip];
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

- (void)loadIPA:(NSURL *)url {
    NSString *name = url.lastPathComponent;
    NSString *base = [ZSIPDocs() stringByAppendingPathComponent:@"IPATools"];
    NSString *work = [base stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *extracted = [work stringByAppendingPathComponent:@"extracted"];
    __block NSString *foundApp = nil;
    __block NSMutableDictionary *foundInfo = nil;
    [self runBusy:@"جارٍ فتح IPA" work:^BOOL(NSError **error) {
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
        if (!ZSIPExtractIPA(url.path, extracted, error)) return NO;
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
                foundApp = candidate;
                foundInfo = plist;
                break;
            }
        }
        if (!foundApp) return ZSIPFail(error, @"لم يتم العثور على تطبيق داخل ملف IPA");
        return YES;
    } done:^{
        if (self.workRoot) [NSFileManager.defaultManager removeItemAtPath:self.workRoot error:nil];
        self.workRoot = work;
        self.appPath = foundApp;
        self.info = foundInfo;
        self.originalIPAName = name;
    }];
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
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        NSString *newValue = ZSIPTrim(alert.textFields.firstObject.text);
        [weakSelf applyEdit:key value:newValue];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)applyEdit:(NSString *)key value:(NSString *)value {
    if (!value.length) { [self alert:@"قيمة فارغة" message:@"أدخل قيمة صالحة"]; return; }
    if ([key isEqualToString:@"bundle"]) {
        NSRegularExpression *regex = [NSRegularExpression
            regularExpressionWithPattern:@"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" options:0 error:nil];
        if (![regex firstMatchInString:value options:0 range:NSMakeRange(0, value.length)]) {
            [self alert:@"اسم حزمة غير صالح" message:@"مثال: com.example.app"];
            return;
        }
    }
    if (([key isEqualToString:@"version"] || [key isEqualToString:@"build"]) &&
        [value rangeOfCharacterFromSet:
         [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].location != NSNotFound) {
        [self alert:@"إصدار غير صالح" message:@"استخدم أرقاماً ونقاطاً فقط، مثال: 1.2.3"];
        return;
    }
    NSString *oldBundle = self.info[@"CFBundleIdentifier"];
    [self runBusy:@"جارٍ الحفظ" work:^BOOL(NSError **error) {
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
        return [self saveInfo:error];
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
    [self showBusy:@"جارٍ تغيير الصورة"];
    [result.itemProvider loadObjectOfClass:UIImage.class
                         completionHandler:^(id<NSItemProviderReading> object, NSError *loadError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideBusy];
            if (![object isKindOfClass:UIImage.class]) {
                [self alert:@"تعذرت قراءة الصورة" message:loadError.localizedDescription ?: @""];
                return;
            }
            [self applyIcon:(UIImage *)object];
        });
    }];
}

- (NSData *)pngDataForImage:(UIImage *)image size:(CGFloat)size {
    CGSize target = CGSizeMake(size, size);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target];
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
    [self runBusy:@"جارٍ تغيير الصورة" work:^BOOL(NSError **error) {
        for (NSString *name in icons) {
            NSData *data = [self pngDataForImage:image size:icons[name].doubleValue];
            if (!data || ![data writeToFile:[self.appPath stringByAppendingPathComponent:name]
                                    options:NSDataWritingAtomic error:error]) return NO;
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
        return [self saveInfo:error];
    } done:^{
        [self alert:@"تم تغيير الصورة" message:@"ستظهر الصورة الجديدة بعد تصدير IPA وتثبيته"];
    }];
}

#pragma mark - Inject / extract / delete

- (void)injectDylib:(NSURL *)url {
    NSString *name = url.lastPathComponent;
    if (![name hasSuffix:@".dylib"]) name = [name stringByAppendingPathExtension:@"dylib"];
    NSString *frameworks = [self.appPath stringByAppendingPathComponent:@"Frameworks"];
    NSString *destination = [frameworks stringByAppendingPathComponent:name];
    NSString *executable = self.executablePath;
    [self runBusy:@"جارٍ حقن المكتبة" work:^BOOL(NSError **error) {
        NSData *data = [NSData dataWithContentsOfFile:url.path];
        if (!data) return ZSIPFail(error, @"تعذر قراءة ملف dylib");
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
        if (!valid) return ZSIPFail(error, @"الملف المختار ليس مكتبة dylib ‏arm64 صالحة");
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:frameworks withIntermediateDirectories:YES attributes:nil error:error])
            return NO;
        [fm removeItemAtPath:destination error:nil];
        if (![data writeToFile:destination options:NSDataWritingAtomic error:error]) return NO;
        chmod(destination.fileSystemRepresentation, 0755);
        if (!ZSIPAdHocSignFile(destination, name, nil, nil, error)) return NO;
        NSString *loadName = [@"@executable_path/Frameworks" stringByAppendingPathComponent:name];
        return ZSIPTransformMachO(executable, ^BOOL(NSMutableData *slice, NSError **sliceError) {
            if (!ZSIPAddLoadCommand(slice, LC_RPATH, @"@executable_path/Frameworks", sliceError)) {
                // rpath may already exist or header may be full; the absolute
                // @executable_path load command does not strictly need it.
                *sliceError = nil;
            }
            if (!ZSIPAddLoadCommand(slice, LC_LOAD_DYLIB, loadName, sliceError)) return NO;
            return ZSIPAdHocSignSlice(slice, self.info[@"CFBundleIdentifier"] ?: @"app",
                                      nil, nil, sliceError);
        }, error);
    } done:^{
        [self alert:@"تم حقن المكتبة" message:name];
    }];
}

- (void)injectExistingLibrary:(NSDictionary *)library {
    NSString *name = library[@"name"];
    NSString *loadName;
    if ([library[@"framework"] boolValue]) {
        NSString *binary = name.stringByDeletingPathExtension;
        loadName = [NSString stringWithFormat:@"@executable_path/Frameworks/%@/%@", name, binary];
    } else {
        loadName = [@"@executable_path/Frameworks" stringByAppendingPathComponent:name];
    }
    NSString *executable = self.executablePath;
    [self runBusy:@"جارٍ حقن المكتبة" work:^BOOL(NSError **error) {
        return ZSIPTransformMachO(executable, ^BOOL(NSMutableData *slice, NSError **sliceError) {
            if (!ZSIPAddLoadCommand(slice, LC_LOAD_DYLIB, loadName, sliceError)) return NO;
            return ZSIPAdHocSignSlice(slice, self.info[@"CFBundleIdentifier"] ?: @"app",
                                      nil, nil, sliceError);
        }, error);
    } done:^{
        [self alert:@"تم حقن المكتبة" message:name];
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
        [sheet addAction:[UIAlertAction actionWithTitle:@"حقن في التطبيق"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *action) {
            [self injectExistingLibrary:library];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"استخراج" style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        [self extractLibrary:library];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [self confirmDeleteLibrary:library];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)extractLibrary:(NSDictionary *)library {
    NSString *source = library[@"path"];
    NSString *name = library[@"name"];
    __block NSString *output = nil;
    [self runBusy:@"جارٍ الاستخراج" work:^BOOL(NSError **error) {
        NSString *dir = [[ZSIPDocs() stringByAppendingPathComponent:@"IPATools"]
                         stringByAppendingPathComponent:@"Exports"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES attributes:nil error:nil];
        if ([library[@"framework"] boolValue]) {
            output = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
            return ZSIPWriteIPA(source, output, error);
        }
        output = [dir stringByAppendingPathComponent:name];
        [NSFileManager.defaultManager removeItemAtPath:output error:nil];
        return [NSFileManager.defaultManager copyItemAtPath:source toPath:output error:error];
    } done:^{
        [self shareFile:output];
    }];
}

- (void)confirmDeleteLibrary:(NSDictionary *)library {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"حذف المكتبة؟"
                         message:[NSString stringWithFormat:@"سيتم حذف %@ وإزالة أمر تحميلها من التطبيق",
                                  library[@"name"]]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [self deleteLibrary:library];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)deleteLibrary:(NSDictionary *)library {
    NSString *path = library[@"path"];
    NSString *name = library[@"name"];
    NSString *loadSuffix = [library[@"framework"] boolValue]
        ? [NSString stringWithFormat:@"%@/%@", name, name.stringByDeletingPathExtension]
        : name;
    NSString *executable = self.executablePath;
    [self runBusy:@"جارٍ حذف المكتبة" work:^BOOL(NSError **error) {
        if (![NSFileManager.defaultManager removeItemAtPath:path error:error]) return NO;
        return ZSIPTransformMachO(executable, ^BOOL(NSMutableData *slice, NSError **sliceError) {
            ZSIPRemoveLoadCommands(slice, loadSuffix);
            return ZSIPAdHocSignSlice(slice, self.info[@"CFBundleIdentifier"] ?: @"app",
                                      nil, nil, sliceError);
        }, error);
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
    NSString *extracted = [self.workRoot stringByAppendingPathComponent:@"extracted"];
    NSString *baseName = self.displayName.length ? self.displayName
        : self.originalIPAName.stringByDeletingPathExtension;
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
    baseName = [[baseName componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"-"];
    NSString *output = [[[ZSIPDocs() stringByAppendingPathComponent:@"IPATools"]
                         stringByAppendingPathComponent:@"Exports"]
                        stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"%@-modified.ipa", baseName]];
    [self runBusy:@"جارٍ تصدير IPA" work:^BOOL(NSError **error) {
        NSFileManager *fm = NSFileManager.defaultManager;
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
        for (NSString *bundle in bundles) {
            NSError *bundleError = nil;
            if (![self signBundle:bundle error:&bundleError]) {
                // A nested bundle that cannot be re-signed should not block
                // export; the user's signer will handle it.
                NSLog(@"IPATools: nested sign failed for %@: %@", bundle, bundleError);
            }
        }
        if (![self signBundle:self.appPath error:error]) return NO;
        return ZSIPWriteIPA(extracted, output, error);
    } done:^{
        [self shareFile:output];
    }];
}

@end

UIViewController *TMCIPAToolsRoot(void) {
    return [[ZSIPAToolsViewController alloc] init];
}
