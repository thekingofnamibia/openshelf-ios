#import "ZipArchive.h"
#include <zlib.h>
#include <string.h>

static NSError *OSZipError(NSString *message) {
    return [NSError errorWithDomain:@"OSZipArchive" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static uint16_t OSZipRead16(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t OSZipRead32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSData *OSZipInflate(const uint8_t *src, size_t srcLen, size_t expected, NSError **error) {
    if (expected > 40 * 1024 * 1024) {
        if (error) *error = OSZipError(@"A file in the zip is too large.");
        return nil;
    }
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
        if (error) *error = OSZipError(@"The zip file could not be unpacked.");
        return nil;
    }
    NSMutableData *out = [NSMutableData dataWithLength:expected ? expected : 1];
    zs.next_in = (Bytef *)src;
    zs.avail_in = (uInt)srcLen;
    zs.next_out = (Bytef *)out.mutableBytes;
    zs.avail_out = (uInt)out.length;
    int ret = inflate(&zs, Z_FINISH);
    NSUInteger produced = (NSUInteger)zs.total_out;
    inflateEnd(&zs);
    if (ret != Z_STREAM_END || produced > out.length) {
        if (error) *error = OSZipError(@"A file in the zip could not be unpacked.");
        return nil;
    }
    out.length = produced;
    return [out copy];
}

@implementation OSZipArchive

+ (NSDictionary<NSString *, NSData *> *)entriesFromData:(NSData *)data error:(NSError **)error {
    if (data.length < 22) {
        if (error) *error = OSZipError(@"The download is not a zip file.");
        return nil;
    }
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    size_t len = data.length;

    // Find the end of central directory record.
    NSUInteger eocd = NSNotFound;
    NSUInteger minPos = len > 65557 ? len - 65557 : 0;
    for (NSUInteger pos = len - 22; ; pos--) {
        if (bytes[pos] == 'P' && bytes[pos + 1] == 'K' && bytes[pos + 2] == 5 && bytes[pos + 3] == 6) {
            eocd = pos;
            break;
        }
        if (pos <= minPos) break;
    }
    if (eocd == NSNotFound) {
        if (error) *error = OSZipError(@"The download is not a zip file.");
        return nil;
    }

    uint16_t count = OSZipRead16(bytes + eocd + 10);
    uint32_t cdSize = OSZipRead32(bytes + eocd + 12);
    uint32_t cdOffset = OSZipRead32(bytes + eocd + 16);
    if (count == 0xFFFF || cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF) {
        if (error) *error = OSZipError(@"ZIP64 files are not supported.");
        return nil;
    }
    if ((uint64_t)cdOffset + cdSize > len) {
        if (error) *error = OSZipError(@"The zip file is broken.");
        return nil;
    }

    NSMutableDictionary<NSString *, NSData *> *entries = [NSMutableDictionary dictionary];
    NSUInteger pos = cdOffset;
    for (uint16_t i = 0; i < count; i++) {
        if (pos + 46 > len || OSZipRead32(bytes + pos) != 0x02014b50) {
            if (error) *error = OSZipError(@"The zip file is broken.");
            return nil;
        }
        const uint8_t *entry = bytes + pos;
        uint16_t method = OSZipRead16(entry + 10);
        uint32_t compSize = OSZipRead32(entry + 20);
        uint32_t uncompSize = OSZipRead32(entry + 24);
        uint16_t nameLen = OSZipRead16(entry + 28);
        uint16_t extraLen = OSZipRead16(entry + 30);
        uint16_t commentLen = OSZipRead16(entry + 32);
        uint32_t localOffset = OSZipRead32(entry + 42);
        if (pos + 46 + nameLen > len) {
            if (error) *error = OSZipError(@"The zip file is broken.");
            return nil;
        }
        NSString *name = [[NSString alloc] initWithBytes:entry + 46 length:nameLen encoding:NSUTF8StringEncoding];
        pos += 46 + nameLen + extraLen + commentLen;
        if (!name.length || [name hasSuffix:@"/"]) continue;

        if ((uint64_t)localOffset + 30 > len || OSZipRead32(bytes + localOffset) != 0x04034b50) {
            if (error) *error = OSZipError(@"The zip file is broken.");
            return nil;
        }
        uint16_t localNameLen = OSZipRead16(bytes + localOffset + 26);
        uint16_t localExtraLen = OSZipRead16(bytes + localOffset + 28);
        uint64_t dataStart = (uint64_t)localOffset + 30 + localNameLen + localExtraLen;
        if (dataStart + compSize > len) {
            if (error) *error = OSZipError(@"The zip file is broken.");
            return nil;
        }
        NSData *fileData = nil;
        if (method == 0) {
            fileData = [data subdataWithRange:NSMakeRange((NSUInteger)dataStart, compSize)];
        } else if (method == 8) {
            fileData = OSZipInflate(bytes + dataStart, compSize, uncompSize, error);
            if (!fileData) return nil;
        } else {
            if (error) *error = OSZipError(@"The zip uses an unsupported compression method.");
            return nil;
        }
        entries[name] = fileData;
    }
    return entries;
}

@end
