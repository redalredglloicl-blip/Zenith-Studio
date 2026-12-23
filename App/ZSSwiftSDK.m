#import "ZSSwiftSDK.h"
#import "StudioLanguage.h"
#import <WebKit/WebKit.h>
#import <CommonCrypto/CommonDigest.h>
// The vendored SDK sysroot has no Compression framework headers, so the
// small C API surface used here is declared directly (values per Apple's
// compression.h); the framework itself is linked in scripts/build.py.
typedef struct {
    uint8_t *dst_ptr;
    size_t dst_size;
    const uint8_t *src_ptr;
    size_t src_size;
    void *state;
} compression_stream;
typedef int compression_status;
enum {
    COMPRESSION_STATUS_OK = 0,
    COMPRESSION_STATUS_END = 1,
    COMPRESSION_STATUS_ERROR = -1,
    COMPRESSION_STREAM_DECODE = 1,
    COMPRESSION_STREAM_FINALIZE = 0x0001,
    COMPRESSION_LZMA = 0x306,
};
compression_status compression_stream_init(compression_stream *stream,
                                           int operation, int algorithm);
compression_status compression_stream_process(compression_stream *stream,
                                              int flags);
compression_status compression_stream_destroy(compression_stream *stream);
#import <dlfcn.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

// Swift SDK download design and the pinned index are derived from
// Appwright (AGPL-3.0); see Resources/SwiftSDK/NOTICE.txt and
// Settings -> Acknowledgements. No Apple SDK content ships in the app:
// the user downloads it from Apple with their own Apple ID.

NSNotificationName const ZSSwiftSDKStateDidChangeNotification = @"ZSSwiftSDKStateDidChange";

// SHA-256 of Resources/SwiftSDK/iphoneos-27.3.json (Appwright SDK index
// for Xcode 27.3, format 1). Verified before every download; a mismatch
// stops the download instead of trusting a changed index.
static NSString *const ZSIndexSHA256 = @"11e16481cca783c8f4aee114dc3d6cd9714cc0bf6f3b5f6f0b356e5a868ce8d3";
static NSString *const ZSSDKVersion = @"27.3";
static NSString *const ZSDownloadHost = @"download.developer.apple.com";
static NSString *const ZSCookieName = @"ADCDownloadAuth";

static NSString *ZSL(NSString *arabic, NSString *english) {
    return ZSStudioLanguageIsEnglish() ? english : arabic;
}
static NSString *ZSSHA256Hex(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}
static NSString *ZSFileSHA256Hex(NSString *path) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    while (YES) {
        NSData *piece = [handle readDataOfLength:1 << 20];
        if (!piece.length) break;
        CC_SHA256_Update(&ctx, piece.bytes, (CC_LONG)piece.length);
    }
    [handle closeFile];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}
// `root/relative` with every component checked: no absolute paths, no
// "..", and the resolved parent must stay inside root (index paths are
// data, never trusted blindly).
static NSString *ZSContainedPath(NSString *root, NSString *relative) {
    if (!relative.length || [relative hasPrefix:@"/"]) return nil;
    for (NSString *part in relative.pathComponents)
        if ([part isEqual:@"."] || [part isEqual:@".."]) return nil;
    NSString *path = [[root stringByAppendingPathComponent:relative] stringByStandardizingPath];
    NSString *base = [root stringByStandardizingPath];
    return [path hasPrefix:[base stringByAppendingString:@"/"]] ? path : nil;
}

// MARK: - ToolchainKit (in-process swift-frontend + lld)

typedef int (*ZSOtcFrontendFn)(int, const char *const *, const char *);
typedef int (*ZSOtcLinkFn)(int, const char *const *, const char *);
typedef int (*ZSOtcCanRunAgainFn)(void);

static void *ZSToolchainKitHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle.privateFrameworksPath
            stringByAppendingPathComponent:@"ToolchainKit.framework/ToolchainKit"];
        handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (!handle) NSLog(@"ToolchainKit unavailable: %s", dlerror());
    });
    return handle;
}
NSString *ZSSwiftResourceDirPath(void) {
    NSString *dir = [NSBundle.mainBundle.privateFrameworksPath
        stringByAppendingPathComponent:@"ToolchainKit.framework/ResourceDir"];
    BOOL isDir = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:dir isDirectory:&isDir] && isDir ? dir : nil;
}
static int ZSRunOtc(NSArray<NSString *> *arguments, NSString **output, BOOL link) {
    void *handle = ZSToolchainKitHandle();
    void *symbol = handle ? dlsym(handle, link ? "otc_link" : "otc_frontend") : NULL;
    if (!symbol) {
        if (output) *output = ZSL(@"إطار ToolchainKit غير موجود داخل التطبيق؛ لا يمكن تجميع Swift في هذه النسخة.",
                                  @"ToolchainKit.framework is missing from the app; Swift cannot be compiled in this build.");
        return 127;
    }
    NSString *logPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"zs-swift-%@.log", NSUUID.UUID.UUIDString]];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createFileAtPath:logPath contents:nil attributes:nil];
    char **argv = calloc(arguments.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < arguments.count; i++) argv[i] = strdup(arguments[i].UTF8String);
    // Build 70: the Swift frontend recurses deeply (type checker /
    // SILGen). The build runs on a GCD worker thread whose stack is
    // only 512 KB, which overflowed and crashed the whole app at the
    // start of compilation on device. Run the frontend/linker on a
    // dedicated thread with a 64 MB stack and wait for it.
    __block int status = 127;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    const char *logCString = logPath.fileSystemRepresentation;
    NSThread *worker = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            status = ((ZSOtcFrontendFn)symbol)((int)arguments.count,
                                               (const char *const *)argv, logCString);
        }
        dispatch_semaphore_signal(done);
    }];
    worker.stackSize = 64 * 1024 * 1024;
    worker.name = link ? @"ZenithSwiftLinker" : @"ZenithSwiftFrontend";
    [worker start];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    for (NSUInteger i = 0; i < arguments.count; i++) free(argv[i]);
    free(argv);
    if (output) *output = [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
    [fm removeItemAtPath:logPath error:nil];
    return status;
}
int ZSRunSwiftFrontend(NSArray<NSString *> *arguments, NSString **output) {
    return ZSRunOtc(arguments, output, NO);
}
int ZSRunSwiftLinker(NSArray<NSString *> *arguments, NSString **output) {
    return ZSRunOtc(arguments, output, YES);
}
BOOL ZSSwiftLinkerCanRunAgain(void) {
    void *handle = ZSToolchainKitHandle();
    ZSOtcCanRunAgainFn fn = handle ? (ZSOtcCanRunAgainFn)dlsym(handle, "otc_link_can_run_again") : NULL;
    return fn ? fn() != 0 : NO;
}

// MARK: - .tbd transform (arm64 targets)

// iPhoneOS 27.3 .tbd files list only arm64e-ios targets; the index marks
// them `tbd-arm64`: drop arm64e.x1 entries and give every arm64e-ios list
// an arm64-ios twin, so the linker accepts plain arm64. The written
// bytes are then checked against the index SHA-256, so any deviation
// fails the download instead of installing a wrong file.
static NSData *ZSTBDAddArm64Targets(NSData *input) {
    const uint8_t *bytes = input.bytes;
    NSUInteger length = input.length;
    NSMutableData *out = [NSMutableData dataWithCapacity:length + length / 16];
    NSUInteger pos = 0, copied = 0;
    while (pos < length) {
        if (bytes[pos] != '[') { pos++; continue; }
        NSUInteger end = pos + 1;
        while (end < length && bytes[end] != ']' && bytes[end] != '[') end++;
        if (end >= length || bytes[end] != ']') { pos++; continue; }
        NSData *bodyData = [NSData dataWithBytes:bytes + pos + 1 length:end - pos - 1];
        NSString *body = [[NSString alloc] initWithData:bodyData encoding:NSUTF8StringEncoding];
        if (!body || ![body containsString:@"-ios"]) { pos++; continue; }
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        for (NSString *raw in [body componentsSeparatedByString:@","]) {
            NSString *token = [raw stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (token.length && ![token hasPrefix:@"arm64e.x1-"]) [tokens addObject:token];
        }
        if ([tokens containsObject:@"arm64e-ios"] && ![tokens containsObject:@"arm64-ios"])
            [tokens insertObject:@"arm64-ios" atIndex:0];
        NSString *rewritten = [NSString stringWithFormat:@"[ %@ ]",
            [tokens componentsJoinedByString:@", "]];
        [out appendBytes:bytes + copied length:pos - copied];
        [out appendData:[rewritten dataUsingEncoding:NSUTF8StringEncoding]];
        pos = end + 1;
        copied = pos;
    }
    [out appendBytes:bytes + copied length:length - copied];
    return out;
}

// MARK: - Staged file output

@interface ZSStagedFile : NSObject
@property (nonatomic, strong) NSDictionary *entry;
@property (nonatomic, copy) NSString *destination;
@property (nonatomic, copy) NSString *errorText;
- (BOOL)open;
- (BOOL)writeData:(NSData *)data;
- (BOOL)close;   // transform, SHA-256 verify, rename into place
- (void)discard;
@end

@implementation ZSStagedFile {
    int _fd;
    CC_SHA256_CTX _hash;
    NSMutableData *_buffer; // transform entries only
}
- (instancetype)init {
    self = [super init];
    if (self) _fd = -1;
    return self;
}
- (NSString *)partPath { return [self.destination stringByAppendingString:@".part"]; }
- (BOOL)open {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    if (![fm createDirectoryAtPath:self.destination.stringByDeletingLastPathComponent
       withIntermediateDirectories:YES attributes:nil error:&error]) {
        self.errorText = error.localizedDescription;
        return NO;
    }
    _fd = open(self.partPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (_fd < 0) { self.errorText = [NSString stringWithUTF8String:strerror(errno)]; return NO; }
    CC_SHA256_Init(&_hash);
    if (self.entry[@"transform"]) _buffer = [NSMutableData data];
    return YES;
}
- (BOOL)writeRaw:(NSData *)data {
    CC_SHA256_Update(&_hash, data.bytes, (CC_LONG)data.length);
    const uint8_t *p = data.bytes;
    NSUInteger left = data.length;
    while (left) {
        ssize_t written = write(_fd, p, left);
        if (written <= 0) { self.errorText = [NSString stringWithUTF8String:strerror(errno)]; return NO; }
        p += written;
        left -= (NSUInteger)written;
    }
    return YES;
}
- (BOOL)writeData:(NSData *)data {
    if (_buffer) {
        [_buffer appendData:data];
        if (_buffer.length > (16 << 20)) {
            self.errorText = ZSL(@"ملف .tbd أكبر من الحد المتوقع؛ توقف التنزيل.",
                                 @"A .tbd file is larger than expected; download stopped.");
            return NO;
        }
        return YES;
    }
    return [self writeRaw:data];
}
- (BOOL)close {
    if (_buffer) {
        NSData *fixed = ZSTBDAddArm64Targets(_buffer);
        _buffer = nil;
        if (![self writeRaw:fixed]) { [self discard]; return NO; }
    }
    int closed = close(_fd);
    _fd = -1;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &_hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    NSString *path = self.entry[@"path"];
    if (closed != 0) {
        self.errorText = [NSString stringWithUTF8String:strerror(errno)];
        [self discard];
        return NO;
    }
    if (![hex isEqual:self.entry[@"sha256"]]) {
        self.errorText = [NSString stringWithFormat:
            ZSL(@"لم يطابق الملف %@ بصمته في الفهرس؛ توقف التنزيل ولم يُثبَّت شيء ناقص.",
                @"File %@ did not match its index SHA-256; download stopped, nothing partial was installed."), path];
        [self discard];
        return NO;
    }
    mode_t mode = (mode_t)([self.entry[@"mode"] unsignedIntValue] & 0755);
    if (!mode) mode = 0644;
    if (chmod(self.partPath.fileSystemRepresentation, mode) != 0 ||
        rename(self.partPath.fileSystemRepresentation, self.destination.fileSystemRepresentation) != 0) {
        self.errorText = [NSString stringWithUTF8String:strerror(errno)];
        [self discard];
        return NO;
    }
    return YES;
}
- (void)discard {
    if (_fd >= 0) { close(_fd); _fd = -1; }
    unlink(self.partPath.fileSystemRepresentation);
}
- (void)dealloc { if (_fd >= 0) close(_fd); }
@end

// MARK: - pbzx + odc cpio run decoder

// Decodes one run of consecutive pbzx chunks (16-byte big-endian header
// between chunks, xz via the system Compression framework, raw chunks
// passed through) and pulls the indexed files out of the decompressed
// odc cpio stream: seek to each file's header offset, verify magic,
// name and size against the index, stream the data to staged files.
// Entries sharing a header offset (hardlinks) all receive the data.
@interface ZSRunDecoder : NSObject
@property (nonatomic, copy) NSString *errorText;
@property (nonatomic, copy) void (^fileCommitted)(NSDictionary *entry);
@property (nonatomic, copy) void (^chunkCommitted)(NSDictionary *chunk, BOOL headerReceived);
- (instancetype)initWithChunks:(NSArray<NSDictionary *> *)chunks
                         files:(NSArray<NSDictionary *> *)files
                     sdkPrefix:(NSString *)sdkPrefix
                   stagingRoot:(NSString *)stagingRoot;
- (BOOL)feedData:(NSData *)data;
- (BOOL)finish;
- (void)abort;
@end

@implementation ZSRunDecoder {
    NSArray<NSDictionary *> *_chunks;
    NSArray<NSArray<NSDictionary *> *> *_groups; // file entries by hdr
    NSArray<NSData *> *_names;                   // archive name + NUL per group
    NSString *_stagingRoot;
    // pbzx state
    NSUInteger _chunkIndex;
    BOOL _inHeader;
    NSMutableData *_headerBuffer;
    long long _chunkConsumed;
    long long _chunkProduced;
    compression_stream *_xz;
    BOOL _xzEnded;
    uint8_t *_xzOut;
    // extractor state
    NSUInteger _groupIndex;
    long long _position; // offset in decompressed stream
    int _extractState;   // 0 seek, 1 header, 2 data, 3 done
    NSMutableData *_extractHeader;
    long long _dataRemaining;
    NSArray<ZSStagedFile *> *_outputs;
}
- (instancetype)initWithChunks:(NSArray<NSDictionary *> *)chunks
                         files:(NSArray<NSDictionary *> *)files
                     sdkPrefix:(NSString *)sdkPrefix
                   stagingRoot:(NSString *)stagingRoot {
    self = [super init];
    if (!self) return nil;
    _chunks = chunks;
    _stagingRoot = stagingRoot;
    NSArray<NSDictionary *> *sorted = [files sortedArrayUsingComparator:
        ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            long long ha = [a[@"hdr"] longLongValue], hb = [b[@"hdr"] longLongValue];
            if (ha != hb) return ha < hb ? NSOrderedAscending : NSOrderedDescending;
            return [a[@"path"] compare:b[@"path"]];
        }];
    NSMutableArray *groups = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *entry in sorted) {
        NSMutableArray *last = groups.lastObject;
        if (last && [last.firstObject[@"hdr"] isEqual:entry[@"hdr"]]) {
            [last addObject:entry];
        } else {
            [groups addObject:[NSMutableArray arrayWithObject:entry]];
            NSString *src = entry[@"src"] ?: [sdkPrefix stringByAppendingPathComponent:entry[@"path"]];
            NSMutableData *name = [[NSString stringWithFormat:@"./%@", src]
                dataUsingEncoding:NSUTF8StringEncoding].mutableCopy;
            [name appendBytes:"" length:1];
            [names addObject:name];
        }
    }
    _groups = groups;
    _names = names;
    _position = chunks.count ? [chunks.firstObject[@"uoff"] longLongValue] : 0;
    _extractState = groups.count ? 0 : 3;
    _xzOut = malloc(64 * 1024);
    return self;
}
- (void)dealloc {
    if (_xz) { compression_stream_destroy(_xz); free(_xz); }
    free(_xzOut);
}
- (BOOL)fail:(NSString *)text { self.errorText = text; return NO; }

// Extractor: consume decompressed bytes at the current stream position.
- (BOOL)consumeExtracted:(NSData *)data {
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 0, length = data.length;
    while (offset < length) {
        if (_extractState == 3) { _position += (long long)(length - offset); return YES; }
        if (_extractState == 0) { // seek to next header
            long long hdr = [_groups[_groupIndex].firstObject[@"hdr"] longLongValue];
            if (_position > hdr)
                return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                                      @"SDK data does not match the index; download stopped.")];
            NSUInteger skip = (NSUInteger)MIN(hdr - _position, (long long)(length - offset));
            offset += skip;
            _position += (long long)skip;
            if (_position == hdr) { _extractState = 1; _extractHeader = [NSMutableData data]; }
            if (!skip && _position != hdr) break;
            continue;
        }
        if (_extractState == 1) { // odc header (76 bytes) + name
            NSUInteger wanted = (_extractHeader.length < 76 ? 76 : 76 + _names[_groupIndex].length)
                - _extractHeader.length;
            NSUInteger take = MIN(wanted, length - offset);
            [_extractHeader appendBytes:bytes + offset length:take];
            offset += take;
            _position += (long long)take;
            if (![self checkExtractHeader]) return NO;
            continue;
        }
        // data
        NSUInteger take = (NSUInteger)MIN(_dataRemaining, (long long)(length - offset));
        NSData *piece = [NSData dataWithBytes:bytes + offset length:take];
        for (ZSStagedFile *output in _outputs)
            if (![output writeData:piece]) { self.errorText = output.errorText; return NO; }
        offset += take;
        _position += (long long)take;
        _dataRemaining -= (long long)take;
        if (_dataRemaining == 0 && ![self closeGroup]) return NO;
    }
    return YES;
}
- (BOOL)checkExtractHeader {
    NSDictionary *entry = _groups[_groupIndex].firstObject;
    if (_extractHeader.length < 76) return YES;
    const uint8_t *b = _extractHeader.bytes;
    if (memcmp(b, "070707", 6) != 0)
        return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                              @"SDK data does not match the index; download stopped.")];
    for (int i = 6; i < 76; i++)
        if (b[i] < '0' || b[i] > '7')
            return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                                  @"SDK data does not match the index; download stopped.")];
    long long mode = 0, nameSize = 0, fileSize = 0;
    for (int i = 18; i < 24; i++) mode = mode * 8 + (b[i] - '0');
    for (int i = 59; i < 65; i++) nameSize = nameSize * 8 + (b[i] - '0');
    for (int i = 65; i < 76; i++) fileSize = fileSize * 8 + (b[i] - '0');
    if ((mode & 0170000) != 0100000 || nameSize != (long long)_names[_groupIndex].length ||
        fileSize != [entry[@"size"] longLongValue])
        return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                              @"SDK data does not match the index; download stopped.")];
    if (_extractHeader.length < 76 + (NSUInteger)nameSize) return YES;
    if (memcmp(b + 76, _names[_groupIndex].bytes, (size_t)nameSize) != 0)
        return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                              @"SDK data does not match the index; download stopped.")];
    NSMutableArray<ZSStagedFile *> *outputs = [NSMutableArray array];
    for (NSDictionary *fileEntry in _groups[_groupIndex]) {
        NSString *dest = ZSContainedPath(_stagingRoot, fileEntry[@"path"]);
        if (!dest) return [self fail:ZSL(@"مسار ملف SDK خارج مجلد التثبيت؛ توقف التنزيل.",
                                         @"An SDK file path escapes the install folder; download stopped.")];
        ZSStagedFile *output = [ZSStagedFile new];
        output.entry = fileEntry;
        output.destination = dest;
        if (![output open]) {
            for (ZSStagedFile *other in outputs) [other discard];
            self.errorText = output.errorText;
            return NO;
        }
        [outputs addObject:output];
    }
    _outputs = outputs;
    _dataRemaining = fileSize;
    _extractState = 2;
    if (fileSize == 0) return [self closeGroup];
    return YES;
}
- (BOOL)closeGroup {
    for (ZSStagedFile *output in _outputs) {
        if (![output close]) {
            self.errorText = output.errorText;
            for (ZSStagedFile *other in _outputs) [other discard];
            _outputs = nil;
            return NO;
        }
        if (self.fileCommitted) self.fileCommitted(output.entry);
    }
    _outputs = nil;
    _groupIndex++;
    _extractState = _groupIndex < _groups.count ? 0 : 3;
    return YES;
}
// pbzx/xz layer
- (BOOL)emitProduced:(NSData *)data chunk:(NSDictionary *)chunk {
    if (_chunkProduced + (long long)data.length > [chunk[@"ulen"] longLongValue])
        return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                              @"SDK data does not match the index; download stopped.")];
    _chunkProduced += (long long)data.length;
    return [self consumeExtracted:data];
}
- (BOOL)xzFeed:(NSData *)data chunk:(NSDictionary *)chunk finalize:(BOOL)finalize {
    if (!_xz) {
        _xz = calloc(1, sizeof(compression_stream));
        _xz->dst_ptr = _xzOut;
        _xz->dst_size = 64 * 1024;
        if (compression_stream_init(_xz, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA)
                != COMPRESSION_STATUS_OK)
            return [self fail:ZSL(@"تعذر فك ضغط بيانات SDK؛ توقف التنزيل.",
                                  @"Could not decompress SDK data; download stopped.")];
        _xzEnded = NO;
    }
    _xz->src_ptr = data.bytes;
    _xz->src_size = data.length;
    while (YES) {
        _xz->dst_ptr = _xzOut;
        _xz->dst_size = 64 * 1024;
        size_t inputBefore = _xz->src_size;
        compression_status status = compression_stream_process(_xz,
            finalize ? COMPRESSION_STREAM_FINALIZE : 0);
        NSUInteger produced = 64 * 1024 - _xz->dst_size;
        if (produced && ![self emitProduced:[NSData dataWithBytes:_xzOut length:produced]
                                      chunk:chunk])
            return NO;
        if (status == COMPRESSION_STATUS_END) { _xzEnded = YES; return YES; }
        if (status != COMPRESSION_STATUS_OK)
            return [self fail:ZSL(@"بيانات SDK المضغوطة تالفة؛ توقف التنزيل.",
                                  @"Compressed SDK data is corrupt; download stopped.")];
        if (_xz->dst_size == 0) continue;
        if (!finalize && _xz->src_size == 0) return YES;
        if (!produced && _xz->src_size == inputBefore)
            return [self fail:ZSL(@"بيانات SDK المضغوطة تالفة أو ناقصة؛ توقف التنزيل.",
                                  @"Compressed SDK data is corrupt or truncated; download stopped.")];
    }
}
- (BOOL)completeChunk:(NSDictionary *)chunk {
    if (![chunk[@"raw"] boolValue]) {
        if (!_xzEnded && ![self xzFeed:[NSData data] chunk:chunk finalize:YES]) return NO;
        if (!_xzEnded)
            return [self fail:ZSL(@"بيانات SDK المضغوطة ناقصة؛ توقف التنزيل.",
                                  @"Compressed SDK data is truncated; download stopped.")];
    }
    if (_xz) { compression_stream_destroy(_xz); free(_xz); _xz = NULL; }
    if (_chunkProduced != [chunk[@"ulen"] longLongValue])
        return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                              @"SDK data does not match the index; download stopped.")];
    if (self.chunkCommitted) self.chunkCommitted(chunk, _chunkIndex > 0);
    _chunkIndex++;
    _chunkConsumed = 0;
    _chunkProduced = 0;
    _xzEnded = NO;
    if (_chunkIndex < _chunks.count) { _inHeader = YES; _headerBuffer = [NSMutableData data]; }
    return YES;
}
- (BOOL)feedData:(NSData *)data {
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 0, length = data.length;
    while (offset < length) {
        if (_chunkIndex >= _chunks.count)
            return [self fail:ZSL(@"وصلت بيانات زائدة عن الفهرس؛ توقف التنزيل.",
                                  @"Received more data than the index describes; download stopped.")];
        if (_inHeader) {
            NSUInteger take = MIN(16 - _headerBuffer.length, length - offset);
            [_headerBuffer appendBytes:bytes + offset length:take];
            offset += take;
            if (_headerBuffer.length == 16) {
                const uint8_t *h = _headerBuffer.bytes;
                long long usize = 0, csize = 0;
                for (int i = 0; i < 8; i++) usize = (usize << 8) | h[i];
                for (int i = 8; i < 16; i++) csize = (csize << 8) | h[i];
                NSDictionary *next = _chunks[_chunkIndex];
                if (usize != [next[@"ulen"] longLongValue] ||
                    csize != [next[@"clen"] longLongValue])
                    return [self fail:ZSL(@"بيانات SDK لا تطابق الفهرس؛ توقف التنزيل.",
                                          @"SDK data does not match the index; download stopped.")];
                _inHeader = NO;
            }
            continue;
        }
        NSDictionary *chunk = _chunks[_chunkIndex];
        long long remaining = [chunk[@"clen"] longLongValue] - _chunkConsumed;
        NSUInteger take = (NSUInteger)MIN(remaining, (long long)(length - offset));
        NSData *piece = [NSData dataWithBytes:bytes + offset length:take];
        offset += take;
        _chunkConsumed += (long long)take;
        BOOL ok = [chunk[@"raw"] boolValue] ? [self emitProduced:piece chunk:chunk]
                                            : [self xzFeed:piece chunk:chunk finalize:NO];
        if (!ok) return NO;
        if (_chunkConsumed == [chunk[@"clen"] longLongValue] && ![self completeChunk:chunk])
            return NO;
    }
    return YES;
}
- (BOOL)finish {
    if (_chunkIndex < _chunks.count)
        return [self fail:ZSL(@"انقطع تنزيل SDK قبل اكتماله؛ استأنف من النقطة المحفوظة.",
                              @"The SDK download ended early; resume from the saved point.")];
    if (_extractState != 3)
        return [self fail:ZSL(@"بيانات SDK ناقصة؛ توقف التنزيل.",
                              @"SDK data is incomplete; download stopped.")];
    return YES;
}
- (void)abort {
    for (ZSStagedFile *output in _outputs) [output discard];
    _outputs = nil;
}
@end

// MARK: - SDK manager

typedef NS_ENUM(NSInteger, ZSSDKState) {
    ZSSDKStateMissing, ZSSDKStateDownloading, ZSSDKStatePaused,
    ZSSDKStateFailed, ZSSDKStateInstalled
};

@class ZSSwiftSDKViewController;
@class ZSAcknowledgementsViewController;
@interface ZSSwiftSDKManager () <NSURLSessionDataDelegate>
- (BOOL)hasCookie;
- (void)setCookieValue:(NSString *)value;
- (void)startOrResume;
- (void)pause;
- (void)deleteInstalled;
@end

@implementation ZSSwiftSDKManager {
    dispatch_queue_t _queue;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    ZSRunDecoder *_decoder;
    NSDictionary *_index;
    NSArray<NSDictionary *> *_runs; // each: chunks + files
    NSUInteger _runIndex;
    long long _windowStart, _windowEnd, _runEnd;
    long long _committedBytes;   // persisted: completed chunks + headers
    long long _inFlightBytes;    // received for current run, not yet committed
    long long _creditedThisRun;
    long long _receivedThisRun;
    NSMutableSet<NSString *> *_completedFiles;
    NSMutableSet<NSNumber *> *_completedChunks;
    NSString *_cookieValue;      // memory only, never persisted or logged
    ZSSDKState _state;
    NSString *_lastErrorText;
    double _rate;                // bytes/sec, EMA of this session
    NSTimeInterval _rateStamp;
    long long _rateBytes;
    NSInteger _retries;
    UIBackgroundTaskIdentifier _backgroundTask;
    NSTimeInterval _journalStamp;
}

+ (instancetype)sharedManager {
    static ZSSwiftSDKManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [ZSSwiftSDKManager new]; });
    return manager;
}
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _queue = dispatch_queue_create("zs.swift.sdk", DISPATCH_QUEUE_SERIAL);
    _completedFiles = [NSMutableSet set];
    _completedChunks = [NSMutableSet set];
    _backgroundTask = UIBackgroundTaskInvalid;
    _state = [self installedSDKPath] ? ZSSDKStateInstalled : ZSSDKStateMissing;
    [self loadJournal];
    if (_state == ZSSDKStateMissing && _completedFiles.count) _state = ZSSDKStatePaused;
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(appBecameActive)
            name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

// Paths (Application Support, not Caches: iOS must not purge the SDK).
- (NSString *)sdkRoot {
    NSString *support = NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *root = [support stringByAppendingPathComponent:@"ZenithSwiftSDK"];
    [NSFileManager.defaultManager createDirectoryAtPath:root
        withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}
- (NSString *)installPath {
    return [[self sdkRoot] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"iphoneos-%@", ZSSDKVersion]];
}
- (NSString *)stagingPath {
    return [[self sdkRoot] stringByAppendingPathComponent:
        [NSString stringWithFormat:@".staging-iphoneos-%@", ZSSDKVersion]];
}
- (NSString *)journalPath {
    return [[self stagingPath] stringByAppendingPathComponent:@".zs-journal.json"];
}
- (NSString *)installedSDKPath {
    NSString *path = [self installPath];
    NSString *manifest = [path stringByAppendingPathComponent:@".zs-sdk-manifest.json"];
    BOOL isDir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir] || !isDir)
        return nil;
    NSData *data = [NSData dataWithContentsOfFile:manifest];
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![parsed isKindOfClass:NSDictionary.class] ||
        ![parsed[@"indexSHA256"] isEqual:ZSIndexSHA256] ||
        ![parsed[@"sdkVersion"] isEqual:ZSSDKVersion])
        return nil;
    return path;
}
- (BOOL)isInstalled { return [self installedSDKPath] != nil; }
- (BOOL)isDownloading { return _state == ZSSDKStateDownloading; }
- (BOOL)isPaused { return _state == ZSSDKStatePaused; }
- (NSString *)lastErrorText { return _lastErrorText; }
- (long long)totalDownloadBytes {
    // Pinned index totals: sum of chunk clen plus one 16-byte pbzx
    // header between consecutive chunks of each run.
    if (!_index) return 385412500LL; // pinned index total incl. pbzx headers
    long long total = 0;
    for (NSDictionary *run in _runs) {
        NSArray *chunks = run[@"chunks"];
        for (NSDictionary *chunk in chunks) total += [chunk[@"clen"] longLongValue];
        if (chunks.count) total += 16 * (long long)(chunks.count - 1);
    }
    return total;
}
- (long long)downloadedBytes {
    if (_state == ZSSDKStateInstalled) return [self totalDownloadBytes];
    return MIN(_committedBytes + _inFlightBytes, [self totalDownloadBytes]);
}
- (double)bytesPerSecond { return _state == ZSSDKStateDownloading ? _rate : 0; }
- (NSString *)statusText {
    switch (_state) {
        case ZSSDKStateInstalled:
            return [NSString stringWithFormat:ZSL(@"مثبّت — iOS %@ SDK", @"Installed — iOS %@ SDK"),
                    ZSSDKVersion];
        case ZSSDKStateDownloading: return ZSL(@"جارٍ التنزيل…", @"Downloading…");
        case ZSSDKStatePaused: return ZSL(@"متوقف مؤقتاً — يمكن الاستئناف", @"Paused — can resume");
        case ZSSDKStateFailed: return ZSL(@"فشل التنزيل — يمكن الاستئناف", @"Download failed — can resume");
        default: return ZSL(@"غير منزَّل", @"Not downloaded");
    }
}
- (void)notify {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:ZSSwiftSDKStateDidChangeNotification object:self];
    });
}

// Index: bundled, hash-pinned, validated before use.
- (BOOL)loadIndex {
    if (_index) return YES;
    NSString *path = [NSBundle.mainBundle.bundlePath
        stringByAppendingPathComponent:@"SwiftSDK/iphoneos-27.3.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || ![ZSSHA256Hex(data) isEqual:ZSIndexSHA256]) {
        _lastErrorText = ZSL(@"فهرس SDK المضمّن لا يطابق بصمته المثبّتة؛ توقف التنزيل.",
                             @"The bundled SDK index does not match its pinned SHA-256; download stopped.");
        return NO;
    }
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *index = parsed;
    NSURL *url = [NSURL URLWithString:index[@"xip"][@"url"] ?: @""];
    if ([index[@"format"] integerValue] != 1 ||
        ![index[@"sdkVersion"] isEqual:ZSSDKVersion] ||
        ![url.scheme isEqual:@"https"] || ![url.host isEqual:ZSDownloadHost]) {
        _lastErrorText = ZSL(@"فهرس SDK غير صالح؛ توقف التنزيل.",
                             @"The SDK index is not valid; download stopped.");
        return NO;
    }
    _index = index;
    // Runs: maximal groups of consecutive chunk numbers, each with the
    // file entries whose header sits in those chunks.
    NSMutableArray *runs = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSNumber *> *runOfChunk = [NSMutableDictionary dictionary];
    for (NSDictionary *chunk in index[@"chunks"]) {
        NSMutableArray *last = runs.lastObject[@"chunks"];
        if (last && [last.lastObject[@"i"] integerValue] + 1 == [chunk[@"i"] integerValue]) {
            [last addObject:chunk];
        } else {
            [runs addObject:[@{@"chunks": [NSMutableArray arrayWithObject:chunk],
                                @"files": [NSMutableArray array]} mutableCopy]];
            last = runs.lastObject[@"chunks"];
        }
        runOfChunk[chunk[@"i"]] = @(runs.count - 1);
    }
    for (NSDictionary *entry in index[@"entries"]) {
        if (![entry[@"kind"] isEqual:@"file"] || !entry[@"chunk"]) continue;
        NSNumber *run = runOfChunk[entry[@"chunk"]];
        if (run) [runs[run.unsignedIntegerValue][@"files"] addObject:entry];
    }
    _runs = runs;
    return YES;
}

// Journal: completed files/chunks + committed bytes, persisted so pause,
// leaving the app, or force-quit resumes from the same point.
- (void)loadJournal {
    NSData *data = [NSData dataWithContentsOfFile:[self journalPath]];
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![parsed isKindOfClass:NSDictionary.class]) return;
    for (id path in parsed[@"completed"] ?: @[])
        if ([path isKindOfClass:NSString.class]) [_completedFiles addObject:path];
    for (id chunk in parsed[@"chunks"] ?: @[])
        if ([chunk isKindOfClass:NSNumber.class]) [_completedChunks addObject:chunk];
    _committedBytes = [parsed[@"committedBytes"] longLongValue];
}
- (void)saveJournal {
    _journalStamp = NSProcessInfo.processInfo.systemUptime;
    NSDictionary *journal = @{@"completed": _completedFiles.allObjects,
                              @"chunks": _completedChunks.allObjects,
                              @"committedBytes": @(_committedBytes)};
    NSData *data = [NSJSONSerialization dataWithJSONObject:journal options:0 error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:[self stagingPath]
        withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:[self journalPath] options:NSDataWritingAtomic error:nil];
}
- (void)saveJournalThrottled {
    if (NSProcessInfo.processInfo.systemUptime - _journalStamp > 2) [self saveJournal];
}

// Cookie: memory only. Set by the sign-in screen after the user signs
// in with their own Apple ID; cleared on session expiry.
- (BOOL)hasCookie { return _cookieValue.length > 0; }
- (void)setCookieValue:(NSString *)value { _cookieValue = [value copy]; }

// Download control. Called from the UI; work runs on _queue and the
// manager (a singleton) owns it, so leaving the screen never cancels.
- (void)startOrResume {
    dispatch_async(_queue, ^{
        if (_state == ZSSDKStateDownloading || _state == ZSSDKStateInstalled) return;
        if (![self loadIndex]) { _state = ZSSDKStateFailed; [self notify]; return; }
        if (![self hasCookie]) { [self notify]; return; } // UI presents sign-in
        _state = ZSSDKStateDownloading;
        _lastErrorText = nil;
        _retries = 0;
        _rate = 0; _rateBytes = 0; _rateStamp = NSProcessInfo.processInfo.systemUptime;
        [self beginBackgroundTask];
        [self notify];
        [self prepareStagingAndPlan];
    });
}
- (void)pause {
    dispatch_async(_queue, ^{
        if (_state != ZSSDKStateDownloading) return;
        _state = ZSSDKStatePaused;
        [_task cancel];
        _task = nil;
        [_decoder abort];
        _decoder = nil;
        _inFlightBytes = 0;
        [self saveJournal];
        [self endBackgroundTask];
        [self notify];
    });
}
- (void)deleteInstalled {
    dispatch_async(_queue, ^{
        if (_state == ZSSDKStateDownloading) return;
        [NSFileManager.defaultManager removeItemAtPath:[self installPath] error:nil];
        _state = _completedFiles.count ? ZSSDKStatePaused : ZSSDKStateMissing;
        [self notify];
    });
}
- (void)beginBackgroundTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_backgroundTask != UIBackgroundTaskInvalid) return;
        __weak typeof(self) weak = self;
        self->_backgroundTask = [UIApplication.sharedApplication
            beginBackgroundTaskWithName:@"ZenithSwiftSDKDownload" expirationHandler:^{
                // iOS ends background time: the transfer suspends with
                // the app, state stays persisted, and it resumes on
                // return. Nothing is cancelled or lost.
                [weak endBackgroundTask];
            }];
    });
}
- (void)endBackgroundTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_backgroundTask != UIBackgroundTaskInvalid) {
            [UIApplication.sharedApplication endBackgroundTask:self->_backgroundTask];
            self->_backgroundTask = UIBackgroundTaskInvalid;
        }
    });
}
- (void)appBecameActive {
    dispatch_async(_queue, ^{
        // Suspended while away and the task died: resume automatically
        // from the journal while the in-memory cookie is still valid.
        if (_state == ZSSDKStateDownloading && !_task && [self hasCookie]) {
            [self beginBackgroundTask];
            [self prepareStagingAndPlan];
        }
    });
}

- (void)prepareStagingAndPlan {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *staging = [self stagingPath];
    [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];
    // Dirs and symlinks come from the index, never from the archive.
    for (NSDictionary *entry in _index[@"entries"]) {
        NSString *dest = ZSContainedPath(staging, entry[@"path"]);
        if (!dest) continue;
        if ([entry[@"kind"] isEqual:@"dir"]) {
            [fm createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
        } else if ([entry[@"kind"] isEqual:@"symlink"] && entry[@"target"]) {
            [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
                withIntermediateDirectories:YES attributes:nil error:nil];
            [fm removeItemAtPath:dest error:nil];
            [fm createSymbolicLinkAtPath:dest withDestinationPath:entry[@"target"] error:nil];
        }
    }
    // Files already staged and verified (journal may lag a crash) count
    // as completed without re-downloading: check their SHA-256.
    for (NSDictionary *entry in _index[@"entries"]) {
        if (![entry[@"kind"] isEqual:@"file"] || [_completedFiles containsObject:entry[@"path"]])
            continue;
        NSString *dest = ZSContainedPath(staging, entry[@"path"]);
        if (dest && [fm fileExistsAtPath:dest] &&
            [ZSFileSHA256Hex(dest) isEqual:entry[@"sha256"]])
            [_completedFiles addObject:entry[@"path"]];
    }
    [self saveJournal];
    _runIndex = 0;
    [self advanceRun];
}

// Pending part of a run: from the chunk holding the first unfinished
// file's header to the last chunk an unfinished file needs.
- (NSDictionary *)pendingPlanForRun:(NSDictionary *)run {
    NSMutableArray *pending = [NSMutableArray array];
    long long firstChunk = LLONG_MAX, end = 0;
    for (NSDictionary *entry in run[@"files"]) {
        if ([_completedFiles containsObject:entry[@"path"]]) continue;
        [pending addObject:entry];
        firstChunk = MIN(firstChunk, [entry[@"chunk"] longLongValue]);
        NSString *src = entry[@"src"] ?:
            [_index[@"sdkPrefix"] stringByAppendingPathComponent:entry[@"path"]];
        long long dataEnd = [entry[@"hdr"] longLongValue] + 76 +
            (long long)[NSString stringWithFormat:@"./%@", src].length + 1 +
            [entry[@"size"] longLongValue];
        end = MAX(end, dataEnd);
    }
    if (!pending.count) return nil;
    NSMutableArray *chunks = [NSMutableArray array];
    for (NSDictionary *chunk in run[@"chunks"])
        if ([chunk[@"i"] longLongValue] >= firstChunk && [chunk[@"uoff"] longLongValue] < end)
            [chunks addObject:chunk];
    return chunks.count ? @{@"chunks": chunks, @"files": pending} : nil;
}

- (void)advanceRun {
    if (_state != ZSSDKStateDownloading) return;
    while (_runIndex < _runs.count) {
        NSDictionary *plan = [self pendingPlanForRun:_runs[_runIndex]];
        if (plan) { [self fetchPlan:plan]; return; }
        _runIndex++;
    }
    [self commitInstall];
}

- (NSURLSession *)session {
    if (!_session) {
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        config.URLCache = nil;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        config.timeoutIntervalForRequest = 60;
        config.HTTPMaximumConnectionsPerHost = 1;
        NSOperationQueue *delegateQueue = [NSOperationQueue new];
        delegateQueue.maxConcurrentOperationCount = 1;
        delegateQueue.underlyingQueue = _queue;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self
                                            delegateQueue:delegateQueue];
    }
    return _session;
}

- (void)fetchPlan:(NSDictionary *)plan {
    NSArray<NSDictionary *> *chunks = plan[@"chunks"];
    _decoder = [[ZSRunDecoder alloc] initWithChunks:chunks files:plan[@"files"]
        sdkPrefix:_index[@"sdkPrefix"] stagingRoot:[self stagingPath]];
    __weak typeof(self) weak = self;
    _decoder.fileCommitted = ^(NSDictionary *entry) {
        __strong typeof(weak) strong = weak;
        [strong->_completedFiles addObject:entry[@"path"]];
        [strong saveJournalThrottled];
    };
    _decoder.chunkCommitted = ^(NSDictionary *chunk, BOOL headerReceived) {
        __strong typeof(weak) strong = weak;
        if (![strong->_completedChunks containsObject:chunk[@"i"]]) {
            [strong->_completedChunks addObject:chunk[@"i"]];
            long long credit = [chunk[@"clen"] longLongValue] + (headerReceived ? 16 : 0);
            strong->_committedBytes += credit;
            strong->_creditedThisRun += credit;
            strong->_inFlightBytes = MAX(0, strong->_receivedThisRun - strong->_creditedThisRun);
        }
        [strong saveJournalThrottled];
        [strong notify];
    };
    _receivedThisRun = 0;
    _creditedThisRun = 0;
    _inFlightBytes = 0;
    _windowStart = [chunks.firstObject[@"off"] longLongValue];
    _runEnd = [chunks.lastObject[@"off"] longLongValue] +
              [chunks.lastObject[@"clen"] longLongValue];
    [self fetchNextWindow];
}

- (void)fetchNextWindow {
    if (_state != ZSSDKStateDownloading) return;
    if (_windowStart >= _runEnd) {
        if (![_decoder finish]) { [self failWithText:_decoder.errorText]; return; }
        _decoder = nil;
        _inFlightBytes = 0;
        [self saveJournal];
        _runIndex++;
        [self advanceRun];
        return;
    }
    _windowEnd = MIN(_windowStart + (8LL << 20), _runEnd);
    NSURL *url = [NSURL URLWithString:_index[@"xip"][@"url"]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", _windowStart, _windowEnd - 1]
        forHTTPHeaderField:@"Range"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    // The download cookie goes only to Apple's download host, exactly.
    if ([url.scheme isEqual:@"https"] && [url.host isEqual:ZSDownloadHost] && [self hasCookie])
        [request setValue:[NSString stringWithFormat:@"%@=%@", ZSCookieName, _cookieValue]
            forHTTPHeaderField:@"Cookie"];
    _task = [[self session] dataTaskWithRequest:request];
    [_task resume];
}

- (void)failWithText:(NSString *)text {
    [_decoder abort];
    _decoder = nil;
    _task = nil;
    _inFlightBytes = 0;
    _state = ZSSDKStateFailed;
    _lastErrorText = text;
    [self saveJournal];
    [self endBackgroundTask];
    [self notify];
}

// NSURLSessionDataDelegate (serial queue = _queue)
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    NSString *contentRange = [http valueForHTTPHeaderField:@"Content-Range"];
    NSString *expected = [NSString stringWithFormat:@"bytes %lld-%lld/",
                          _windowStart, _windowEnd - 1];
    if (http.statusCode == 206 && [contentRange hasPrefix:expected]) {
        completionHandler(NSURLSessionResponseAllow);
        return;
    }
    completionHandler(NSURLSessionResponseCancel);
    if (_state != ZSSDKStateDownloading) return;
    if (http.statusCode == 401 || http.statusCode == 403 ||
        (http.statusCode >= 300 && http.statusCode < 400)) {
        _cookieValue = nil;
        [self failWithText:ZSL(@"انتهت جلسة Apple أو لم تُقبل؛ سجّل الدخول من جديد ثم استأنف من النقطة المحفوظة.",
                               @"The Apple session expired or was not accepted; sign in again, then resume from the saved point.")];
    } else if (http.statusCode == 200) {
        [self failWithText:ZSL(@"أرسل خادم Apple الملف كاملاً بدل النطاق المطلوب؛ توقف التنزيل.",
                               @"Apple's server sent the whole file instead of the requested range; download stopped.")];
    } else {
        [self retryOrFailWithText:[NSString stringWithFormat:
            ZSL(@"أعاد خادم Apple خطأ HTTP %ld.", @"Apple's server returned HTTP %ld."),
            (long)http.statusCode]];
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
    if (_state != ZSSDKStateDownloading || !_decoder) return;
    _receivedThisRun += (long long)data.length;
    _inFlightBytes = MAX(0, _receivedThisRun - _creditedThisRun);
    // Measured rate (EMA), for the ETA only.
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    _rateBytes += (long long)data.length;
    if (now - _rateStamp >= 1) {
        double instant = _rateBytes / (now - _rateStamp);
        _rate = _rate > 0 ? _rate * 0.6 + instant * 0.4 : instant;
        _rateBytes = 0;
        _rateStamp = now;
    }
    if (![_decoder feedData:data]) {
        [_task cancel];
        [self failWithText:_decoder.errorText];
        return;
    }
    [self notify];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
    if (task != _task) return;
    _task = nil;
    if (_state != ZSSDKStateDownloading) return; // paused: journal already saved
    if (!error) {
        _retries = 0;
        _windowStart = _windowEnd;
        [self fetchNextWindow];
        return;
    }
    if (error.code == NSURLErrorCancelled) return;
    [self retryOrFailWithText:ZSL(@"انقطع الاتصال أثناء التنزيل؛ الاستئناف من النقطة المحفوظة.",
                                  @"The connection dropped during the download; resume from the saved point.")];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    NSURL *url = request.URL;
    NSString *host = url.host.lowercaseString;
    BOOL apple = [host isEqual:@"apple.com"] || [host hasSuffix:@".apple.com"];
    NSString *path = url.path.lowercaseString;
    BOOL signIn = [host containsString:@"idmsa.apple.com"] ||
                  [host containsString:@"appleid.apple.com"] ||
                  [path containsString:@"signin"] || [path containsString:@"/account"];
    if (![url.scheme isEqual:@"https"] || !apple || signIn) {
        completionHandler(nil); // classifier above sees the 3xx
        return;
    }
    NSMutableURLRequest *next = request.mutableCopy;
    next.HTTPShouldHandleCookies = NO;
    [next setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", _windowStart, _windowEnd - 1]
        forHTTPHeaderField:@"Range"];
    [next setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    if ([host isEqual:ZSDownloadHost] && [self hasCookie])
        [next setValue:[NSString stringWithFormat:@"%@=%@", ZSCookieName, _cookieValue]
            forHTTPHeaderField:@"Cookie"];
    else
        [next setValue:nil forHTTPHeaderField:@"Cookie"];
    completionHandler(next);
}
- (void)retryOrFailWithText:(NSString *)text {
    static const NSTimeInterval delays[] = {1, 4, 16};
    if (_retries >= 3) { [self failWithText:text]; return; }
    NSTimeInterval delay = delays[_retries++];
    _inFlightBytes = 0;
    [self saveJournal];
    [self notify];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), _queue, ^{
        if (self->_state == ZSSDKStateDownloading && !self->_task)
            [self prepareStagingAndPlan]; // re-plan from journal: chunk granularity
    });
}

- (void)commitInstall {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *staging = [self stagingPath];
    NSString *install = [self installPath];
    NSDictionary *manifest = @{@"sdkName": @"iphoneos", @"sdkVersion": ZSSDKVersion,
                               @"indexSHA256": ZSIndexSHA256,
                               @"files": @(_completedFiles.count)};
    NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil];
    [manifestData writeToFile:[staging stringByAppendingPathComponent:@".zs-sdk-manifest.json"]
                      options:NSDataWritingAtomic error:nil];
    [fm removeItemAtPath:[self journalPath] error:nil];
    NSError *error = nil;
    NSString *trash = nil;
    if ([fm fileExistsAtPath:install]) {
        trash = [[self sdkRoot] stringByAppendingPathComponent:
            [NSString stringWithFormat:@".trash-%@", NSUUID.UUID.UUIDString]];
        if (![fm moveItemAtPath:install toPath:trash error:&error]) {
            [self failWithText:error.localizedDescription];
            return;
        }
    }
    if (![fm moveItemAtPath:staging toPath:install error:&error]) {
        if (trash) [fm moveItemAtPath:trash toPath:install error:nil]; // old SDK stays
        [self failWithText:error.localizedDescription];
        return;
    }
    if (trash) [fm removeItemAtPath:trash error:nil];
    _committedBytes = [self totalDownloadBytes];
    _inFlightBytes = 0;
    _state = ZSSDKStateInstalled;
    _lastErrorText = nil;
    [self endBackgroundTask];
    [self notify];
}

- (UIViewController *)downloadViewController {
    return [NSClassFromString(@"ZSSwiftSDKViewController") new];
}
- (UIViewController *)acknowledgementsViewController {
    return [[NSClassFromString(@"ZSAcknowledgementsViewController") alloc]
        initWithStyle:UITableViewStyleInsetGrouped];
}
@end

// MARK: - Sign-in (non-persistent web view, cookie memory-only)

@interface ZSAppleSignInViewController : UIViewController <WKNavigationDelegate, WKHTTPCookieStoreObserver>
@property (nonatomic, copy) void (^completion)(NSString * _Nullable cookieValue);
@end

@implementation ZSAppleSignInViewController {
    WKWebView *_webView;
    BOOL _done;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = ZSL(@"تسجيل الدخول إلى Apple", @"Sign in to Apple");
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                             target:self action:@selector(cancel)];
    WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
    // Throwaway store: cookies and site data die with this screen.
    configuration.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
    _webView = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:configuration];
    _webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _webView.navigationDelegate = self;
    [configuration.websiteDataStore.httpCookieStore addObserver:self];
    [self.view addSubview:_webView];
    // Apple's download page for the pinned Xcode: sign-in (2FA included)
    // sets the download session cookie, then the download would start;
    // we cancel it and read only ADCDownloadAuth.
    NSString *url = @"https://developer.apple.com/services-account/download"
                    @"?path=/Developer_Tools/Xcode_27.3/Xcode_27.3.xip";
    [_webView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:url]]];
}
- (void)dealloc {
    [_webView.configuration.websiteDataStore.httpCookieStore removeObserver:self];
}
- (void)cancel { [self finishWithCookie:nil]; }
- (void)finishWithCookie:(NSString *)value {
    if (_done) return;
    _done = YES;
    [_webView stopLoading];
    void (^completion)(NSString *) = self.completion;
    [self dismissViewControllerAnimated:YES completion:^{ if (completion) completion(value); }];
}
- (void)harvest {
    if (_done) return;
    [_webView.configuration.websiteDataStore.httpCookieStore getAllCookies:
        ^(NSArray<NSHTTPCookie *> *cookies) {
            for (NSHTTPCookie *cookie in cookies) {
                NSString *domain = cookie.domain.lowercaseString;
                if ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
                BOOL apple = [domain isEqual:@"apple.com"] || [domain hasSuffix:@".apple.com"];
                if (!apple || ![cookie.name isEqual:ZSCookieName]) continue;
                // RFC 6265 cookie-octets only; anything else is rejected
                // so the value can never break out of the Cookie header.
                NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:
                    @" \",;\\"];
                BOOL printable = [cookie.value rangeOfCharacterFromSet:
                    [NSCharacterSet characterSetWithRange:NSMakeRange(0x21, 0x7f - 0x21)].invertedSet].location == NSNotFound;
                if (cookie.value.length && printable &&
                    [cookie.value rangeOfCharacterFromSet:bad].location == NSNotFound)
                    [self finishWithCookie:cookie.value];
                return;
            }
        }];
}
- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)cookieStore { [self harvest]; }
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationResponse:(WKNavigationResponse *)response
                      decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
    if ([response.response.URL.host isEqual:ZSDownloadHost]) {
        [self harvest];
        decisionHandler(WKNavigationResponsePolicyCancel);
    } else {
        decisionHandler(WKNavigationResponsePolicyAllow);
    }
}
@end

// MARK: - Download screen

@interface ZSSwiftSDKViewController : UIViewController
@end

@implementation ZSSwiftSDKViewController {
    UILabel *_statusLabel;
    UILabel *_bytesLabel;
    UILabel *_etaLabel;
    UILabel *_errorLabel;
    UIView *_track;
    UIView *_fill;
    NSLayoutConstraint *_fillWidth;
    UIButton *_primaryButton; // download / pause / resume
    UIButton *_deleteButton;
    NSTimer *_timer;
}
- (UILabel *)labelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}
- (UIButton *)calmButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    button.layer.borderColor = UIColor.separatorColor.CGColor;
    button.layer.borderWidth = 1;
    button.layer.cornerRadius = 12;
    button.contentEdgeInsets = UIEdgeInsetsMake(12, 16, 12, 16);
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Swift SDK";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
    ]];

    UILabel *title = [self labelWithFont:[UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]
                                   color:UIColor.labelColor];
    title.text = [NSString stringWithFormat:ZSL(@"iOS %@ SDK لبناء Swift", @"iOS %@ SDK for Swift builds"),
                  ZSSDKVersion];
    [stack addArrangedSubview:title];

    _statusLabel = [self labelWithFont:[UIFont systemFontOfSize:15] color:UIColor.secondaryLabelColor];
    [stack addArrangedSubview:_statusLabel];

    // Same calm bar as the build progress: label color on a secondary
    // fill track, no gradient or shimmer.
    _track = [UIView new];
    _track.backgroundColor = UIColor.secondarySystemFillColor;
    _track.layer.cornerRadius = 5;
    _track.clipsToBounds = YES;
    _track.translatesAutoresizingMaskIntoConstraints = NO;
    _fill = [UIView new];
    _fill.backgroundColor = UIColor.labelColor;
    _fill.layer.cornerRadius = 5;
    _fill.translatesAutoresizingMaskIntoConstraints = NO;
    [_track addSubview:_fill];
    _fillWidth = [_fill.widthAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [_track.heightAnchor constraintEqualToConstant:10],
        [_fill.leadingAnchor constraintEqualToAnchor:_track.leadingAnchor],
        [_fill.topAnchor constraintEqualToAnchor:_track.topAnchor],
        [_fill.bottomAnchor constraintEqualToAnchor:_track.bottomAnchor],
        _fillWidth,
    ]];
    [stack addArrangedSubview:_track];

    _bytesLabel = [self labelWithFont:[UIFont monospacedDigitSystemFontOfSize:15
        weight:UIFontWeightRegular] color:UIColor.labelColor];
    [stack addArrangedSubview:_bytesLabel];
    _etaLabel = [self labelWithFont:[UIFont monospacedDigitSystemFontOfSize:13
        weight:UIFontWeightRegular] color:UIColor.secondaryLabelColor];
    [stack addArrangedSubview:_etaLabel];
    _errorLabel = [self labelWithFont:[UIFont systemFontOfSize:14] color:UIColor.systemRedColor];
    [stack addArrangedSubview:_errorLabel];

    _primaryButton = [self calmButton];
    [_primaryButton addTarget:self action:@selector(primaryTapped)
             forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:_primaryButton];
    _deleteButton = [self calmButton];
    [_deleteButton setTitle:ZSL(@"حذف SDK من الجهاز", @"Delete SDK from device")
                   forState:UIControlStateNormal];
    [_deleteButton addTarget:self action:@selector(deleteTapped)
            forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:_deleteButton];

    UILabel *scope = [self labelWithFont:[UIFont systemFontOfSize:14]
                                   color:UIColor.secondaryLabelColor];
    scope.text = ZSL(
        @"حدود Swift الحالية: Swift وSwiftUI مع @StateObject تعمل. "
        @"@State و@Observable و#Preview و@Model غير مدعومة في الوقت الحالي لأنها تحتاج إضافات مترجم (macro plugins) غير مضمّنة، وسيتوقف البناء برسالة واضحة إن استُخدمت.",
        @"Current Swift scope: Swift and SwiftUI with @StateObject work. "
        @"@State, @Observable, #Preview and @Model are not supported yet because they need compiler macro plugins that are not bundled; a build using them stops with a clear message.");
    [stack addArrangedSubview:scope];

    UILabel *safety = [self labelWithFont:[UIFont systemFontOfSize:14]
                                    color:UIColor.secondaryLabelColor];
    safety.text = ZSL(
        @"الأمان: تسجّل الدخول بحساب Apple الخاص بك داخل صفحة Apple نفسها. "
        @"يقرأ التطبيق كوكي تنزيل واحداً فقط (ADCDownloadAuth) ويحتفظ به في الذاكرة فقط، "
        @"لا يُحفظ على الجهاز ولا يُرسل إلا إلى download.developer.apple.com لتنزيل أجزاء Xcode المطلوبة. "
        @"لا يُضمَّن SDK من Apple داخل التطبيق، ولا تُرسل كلمة مرورك إلى التطبيق. "
        @"مغادرة هذه الشاشة لا تلغي التنزيل. مغادرة التطبيق قد توقف النقل مؤقتاً بحدود iOS، "
        @"ويُستأنف تلقائياً عند العودة. إغلاق التطبيق قسراً يمسح الكوكي من الذاكرة، "
        @"فتسجّل الدخول من جديد ثم يُستأنف التنزيل من النقطة المحفوظة دون إعادة ما اكتمل.",
        @"Safety: you sign in with your own Apple ID on Apple's own page. "
        @"The app reads only one download cookie (ADCDownloadAuth), keeps it in memory only, "
        @"never stores it on the device, and sends it only to download.developer.apple.com to fetch the needed Xcode ranges. "
        @"No Apple SDK is bundled in the app, and your password never reaches the app. "
        @"Leaving this screen does not cancel the download. Leaving the app may suspend the transfer within iOS limits, "
        @"and it resumes automatically when you return. Force-quitting clears the cookie from memory, "
        @"so you sign in again and the download resumes from the saved point without redoing completed parts.");
    [stack addArrangedSubview:safety];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
        name:ZSSwiftSDKStateDidChangeNotification object:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self
        selector:@selector(refresh) userInfo:nil repeats:YES];
    [self refresh];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    ZSSwiftSDKManager *manager = ZSSwiftSDKManager.sharedManager;
    long long total = manager.totalDownloadBytes;
    double fraction = total > 0 ? (double)manager.downloadedBytes / (double)total : 0;
    _fillWidth.constant = _track.bounds.size.width * MIN(1, MAX(0, fraction));
}
- (void)dealloc {
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (NSString *)mb:(long long)bytes {
    return [NSString stringWithFormat:@"%.1f", bytes / 1000000.0];
}
- (void)refresh {
    ZSSwiftSDKManager *manager = ZSSwiftSDKManager.sharedManager;
    long long total = manager.totalDownloadBytes;
    long long done = manager.downloadedBytes;
    double fraction = total > 0 ? (double)done / (double)total : 0;
    _statusLabel.text = manager.statusText;
    _fillWidth.constant = _track.bounds.size.width * MIN(1, MAX(0, fraction));
    [UIView animateWithDuration:0.45 delay:0
        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
        animations:^{ [self.view layoutIfNeeded]; } completion:nil];
    long percent = manager.isInstalled ? 100 : MIN(99, (long)floor(fraction * 100));
    _bytesLabel.text = [NSString stringWithFormat:
        ZSL(@"تم تنزيل %@ من %@ ميغابايت · المتبقي %@ ميغابايت · %ld%%",
            @"Downloaded %@ of %@ MB · %@ MB remaining · %ld%%"),
        [self mb:done], [self mb:total], [self mb:MAX(0, total - done)], percent];
    double rate = manager.bytesPerSecond;
    if (manager.isDownloading && rate > 0 && done < total) {
        long seconds = (long)llround((total - done) / rate);
        _etaLabel.text = [NSString stringWithFormat:
            ZSL(@"السرعة %@ ميغابايت/ثانية · الوقت المتبقي تقريباً %ld:%02ld",
                @"Speed %@ MB/s · about %ld:%02ld remaining"),
            [self mb:(long long)rate], seconds / 60, seconds % 60];
    } else if (manager.isDownloading) {
        _etaLabel.text = ZSL(@"جارٍ قياس السرعة…", @"Measuring speed…");
    } else {
        _etaLabel.text = @"";
    }
    _errorLabel.text = manager.lastErrorText ?: @"";
    _errorLabel.hidden = !manager.lastErrorText.length;
    if (manager.isInstalled) {
        [_primaryButton setTitle:ZSL(@"SDK مثبّت", @"SDK installed") forState:UIControlStateNormal];
        _primaryButton.enabled = NO;
    } else if (manager.isDownloading) {
        [_primaryButton setTitle:ZSL(@"إيقاف مؤقت", @"Pause") forState:UIControlStateNormal];
        _primaryButton.enabled = YES;
    } else if (done > 0) {
        [_primaryButton setTitle:ZSL(@"استئناف التنزيل", @"Resume download") forState:UIControlStateNormal];
        _primaryButton.enabled = YES;
    } else {
        [_primaryButton setTitle:ZSL(@"تنزيل SDK بحساب Apple الخاص بي", @"Download SDK with my Apple ID")
                        forState:UIControlStateNormal];
        _primaryButton.enabled = YES;
    }
    _deleteButton.hidden = !manager.isInstalled;
}
- (void)primaryTapped {
    ZSSwiftSDKManager *manager = ZSSwiftSDKManager.sharedManager;
    if (manager.isDownloading) { [manager pause]; return; }
    if ([manager hasCookie]) { [manager startOrResume]; return; }
    ZSAppleSignInViewController *signIn = [ZSAppleSignInViewController new];
    signIn.completion = ^(NSString *cookieValue) {
        if (!cookieValue.length) return;
        [manager setCookieValue:cookieValue];
        [manager startOrResume];
    };
    UINavigationController *nav = [[UINavigationController alloc]
        initWithRootViewController:signIn];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)deleteTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:ZSL(@"حذف SDK؟", @"Delete SDK?")
        message:ZSL(@"سيحتاج بناء Swift إلى تنزيله من جديد.",
                    @"Swift builds will need it downloaded again.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ZSL(@"إلغاء", @"Cancel")
        style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:ZSL(@"حذف", @"Delete")
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
            [ZSSwiftSDKManager.sharedManager deleteInstalled];
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

// MARK: - Acknowledgements

@interface ZSAcknowledgementsViewController : UITableViewController
@end

@implementation ZSAcknowledgementsViewController {
    NSArray<NSString *> *_files;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = ZSL(@"الإقرارات والتراخيص", @"Acknowledgements");
    NSString *dir = [NSBundle.mainBundle.bundlePath
        stringByAppendingPathComponent:@"ThirdPartyNotices"];
    _files = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]
        sortedArrayUsingSelector:@selector(localizedStandardCompare:)] ?: @[];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_files.count + 1;
}
- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = indexPath.row == 0
        ? ZSL(@"Swift SDK — إشعار AGPL", @"Swift SDK — AGPL notice")
        : _files[indexPath.row - 1];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *path = indexPath.row == 0
        ? [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"SwiftSDK/NOTICE.txt"]
        : [[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"ThirdPartyNotices"]
              stringByAppendingPathComponent:_files[indexPath.row - 1]];
    UIViewController *page = [UIViewController new];
    page.title = indexPath.row == 0 ? @"Swift SDK" : _files[indexPath.row - 1];
    page.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *text = [[UITextView alloc] initWithFrame:page.view.bounds];
    text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    text.editable = NO;
    text.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    text.text = [NSString stringWithContentsOfFile:path
        encoding:NSUTF8StringEncoding error:nil] ?:
        ZSL(@"تعذر قراءة هذا الملف.", @"Could not read this file.");
    [page.view addSubview:text];
    [self.navigationController pushViewController:page animated:YES];
}
@end
