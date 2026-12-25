#import "EPUBReader.h"
#import <stdlib.h>
#import <zlib.h>

@implementation EPUBChapter
@end

@implementation EPUBBook
@end

static NSError *EPUBError(NSString *message) {
    return [NSError errorWithDomain:@"EPUBReader" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"The EPUB could not be read."}];
}

static NSString *EPUBTrim(NSString *text) {
    return [(text ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// OPF elements often carry a prefix, for example dc:title.
static NSString *EPUBLocalName(NSString *name) {
    NSRange colon = [name rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location == NSNotFound) return name;
    return [name substringFromIndex:NSMaxRange(colon)];
}

#pragma mark - ZIP reader

static uint16_t EPUBReadUInt16(const uint8_t *bytes, NSUInteger offset) {
    return (uint16_t)(bytes[offset] | ((uint16_t)bytes[offset + 1] << 8));
}

static uint32_t EPUBReadUInt32(const uint8_t *bytes, NSUInteger offset) {
    return (uint32_t)bytes[offset]
         | ((uint32_t)bytes[offset + 1] << 8)
         | ((uint32_t)bytes[offset + 2] << 16)
         | ((uint32_t)bytes[offset + 3] << 24);
}

static BOOL EPUBHasBytes(NSData *data, NSUInteger offset, NSUInteger length) {
    return offset <= data.length && length <= data.length - offset;
}

static NSData *EPUBInflateRaw(NSData *compressed, NSError **error) {
    if (!compressed.length) return [NSData data];
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
        if (error) *error = EPUBError(@"Could not start the EPUB decompressor.");
        return nil;
    }

    NSMutableData *output = [NSMutableData data];
    const NSUInteger limit = 64 * 1024 * 1024;
    unsigned char buffer[32768];
    stream.next_in = (Bytef *)compressed.bytes;
    stream.avail_in = (uInt)compressed.length;

    int status = Z_OK;
    while (status == Z_OK) {
        stream.next_out = buffer;
        stream.avail_out = (uInt)sizeof(buffer);
        status = inflate(&stream, Z_NO_FLUSH);
        NSUInteger produced = sizeof(buffer) - stream.avail_out;
        if (produced > 0) {
            if (output.length + produced > limit) {
                inflateEnd(&stream);
                if (error) *error = EPUBError(@"A file inside the EPUB is too large.");
                return nil;
            }
            [output appendBytes:buffer length:produced];
        }
        if (status == Z_STREAM_END) break;
        if (status != Z_OK) break;
        if (produced == 0 && stream.avail_in == 0) {
            status = Z_BUF_ERROR;
            break;
        }
    }
    inflateEnd(&stream);

    if (status != Z_STREAM_END) {
        if (error) *error = EPUBError(@"The EPUB archive is damaged.");
        return nil;
    }
    return output;
}

// Turns a ZIP entry name into a safe relative path, or nil when it leaves the folder.
static NSString *EPUBSafePath(NSString *entryName) {
    if (!entryName.length) return nil;
    NSArray *parts = [entryName componentsSeparatedByString:@"/"];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *part in parts) {
        if (!part.length || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."]) return nil;
        if ([part rangeOfString:@"\\"].location != NSNotFound) return nil;
        [clean addObject:part];
    }
    if (!clean.count) return nil;
    return [clean componentsJoinedByString:@"/"];
}

static NSInteger EPUBFindEOCD(NSData *data) {
    if (data.length < 22) return -1;
    const uint8_t *bytes = data.bytes;
    NSUInteger searchLength = MIN(data.length, (NSUInteger)65557);
    NSUInteger lowest = data.length - searchLength;
    for (NSInteger i = (NSInteger)(data.length - 22); i >= (NSInteger)lowest; i--) {
        if (EPUBReadUInt32(bytes, (NSUInteger)i) == 0x06054b50u) return i;
        if (i == 0) break;
    }
    return -1;
}

static BOOL EPUBExtractZip(NSData *data, NSString *destinationDirectory, NSError **error) {
    NSInteger eocd = EPUBFindEOCD(data);
    if (eocd < 0) {
        if (error) *error = EPUBError(@"The EPUB is not a valid ZIP archive.");
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    NSUInteger eocdOffset = (NSUInteger)eocd;
    uint16_t entryCount = EPUBReadUInt16(bytes, eocdOffset + 10);
    uint32_t directorySize = EPUBReadUInt32(bytes, eocdOffset + 12);
    uint32_t directoryOffset = EPUBReadUInt32(bytes, eocdOffset + 16);
    if ((uint64_t)directoryOffset + directorySize > data.length) {
        if (error) *error = EPUBError(@"The EPUB archive is damaged.");
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger position = directoryOffset;
    for (NSUInteger n = 0; n < entryCount; n++) {
        if (!EPUBHasBytes(data, position, 46)) {
            if (error) *error = EPUBError(@"The EPUB archive is damaged.");
            return NO;
        }
        if (EPUBReadUInt32(bytes, position) != 0x02014b50u) {
            if (error) *error = EPUBError(@"The EPUB archive is damaged.");
            return NO;
        }
        uint16_t flags = EPUBReadUInt16(bytes, position + 8);
        uint16_t method = EPUBReadUInt16(bytes, position + 10);
        uint32_t compressedSize = EPUBReadUInt32(bytes, position + 20);
        uint32_t uncompressedSize = EPUBReadUInt32(bytes, position + 24);
        uint16_t nameLength = EPUBReadUInt16(bytes, position + 28);
        uint16_t extraLength = EPUBReadUInt16(bytes, position + 30);
        uint16_t commentLength = EPUBReadUInt16(bytes, position + 32);
        uint32_t localOffset = EPUBReadUInt32(bytes, position + 42);
        if (!EPUBHasBytes(data, position + 46, nameLength)) {
            if (error) *error = EPUBError(@"The EPUB archive is damaged.");
            return NO;
        }
        NSString *entryName = [[NSString alloc] initWithBytes:bytes + position + 46
                                                       length:nameLength
                                                     encoding:NSUTF8StringEncoding];
        if (!entryName.length) {
            entryName = [[NSString alloc] initWithBytes:bytes + position + 46
                                                 length:nameLength
                                               encoding:NSISOLatin1StringEncoding];
        }
        position += 46 + (NSUInteger)nameLength + extraLength + commentLength;

        if (!entryName.length || [entryName hasSuffix:@"/"]) continue;
        if (flags & 0x1) {
            if (error) *error = EPUBError(@"Books with password protection are not supported.");
            return NO;
        }
        NSString *relativePath = EPUBSafePath(entryName);
        if (!relativePath.length) continue;
        if (method != 0 && method != 8) continue;
        if (compressedSize > 64 * 1024 * 1024 || uncompressedSize > 64 * 1024 * 1024) continue;

        if (!EPUBHasBytes(data, localOffset, 30)) continue;
        if (EPUBReadUInt32(bytes, localOffset) != 0x04034b50u) continue;
        uint16_t localNameLength = EPUBReadUInt16(bytes, localOffset + 26);
        uint16_t localExtraLength = EPUBReadUInt16(bytes, localOffset + 28);
        uint64_t dataOffset = (uint64_t)localOffset + 30 + localNameLength + localExtraLength;
        if (dataOffset + compressedSize > data.length) {
            if (error) *error = EPUBError(@"The EPUB archive is damaged.");
            return NO;
        }
        NSData *compressed = [data subdataWithRange:NSMakeRange((NSUInteger)dataOffset, compressedSize)];

        NSData *fileData = nil;
        if (method == 0) {
            fileData = compressed;
        } else {
            fileData = EPUBInflateRaw(compressed, error);
        }
        if (!fileData) return NO;

        NSString *destination = [destinationDirectory stringByAppendingPathComponent:relativePath];
        NSString *parent = [destination stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];
        NSError *writeError = nil;
        if (![fileData writeToFile:destination options:NSDataWritingAtomic error:&writeError]) {
            if (error) *error = writeError ?: EPUBError(@"Could not unpack a file from the EPUB.");
            return NO;
        }
    }
    return YES;
}

#pragma mark - XML

static NSString *EPUBDecodeEntities(NSString *input) {
    if (!input.length) return @"";
    NSMutableString *text = [input mutableCopy];
    NSRegularExpression *numeric = [NSRegularExpression regularExpressionWithPattern:@"&#(x?[0-9A-Fa-f]+);"
                                                                              options:0
                                                                                error:nil];
    NSArray *matches = [numeric matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        NSString *token = [text substringWithRange:[match rangeAtIndex:1]];
        unsigned int value = 0;
        if ([[token lowercaseString] hasPrefix:@"x"]) {
            value = (unsigned int)strtoul([[token substringFromIndex:1] UTF8String], NULL, 16);
        } else {
            value = (unsigned int)strtoul([token UTF8String], NULL, 10);
        }
        if (value == 0 || value > 0x10FFFF) continue;
        NSString *character = nil;
        if (value <= 0xFFFF) {
            unichar one = (unichar)value;
            character = [NSString stringWithCharacters:&one length:1];
        } else {
            unsigned int cp = value - 0x10000;
            unichar pair[2] = {(unichar)(0xD800 + (cp >> 10)), (unichar)(0xDC00 + (cp & 0x3FF))};
            character = [NSString stringWithCharacters:pair length:2];
        }
        if (character) [text replaceCharactersInRange:match.range withString:character];
    }
    NSArray *pairs = @[
        @[@"&quot;", @"\""], @[@"&apos;", @"'"], @[@"&lt;", @"<"], @[@"&gt;", @">"],
        @[@"&nbsp;", @" "], @[@"&mdash;", @"—"], @[@"&ndash;", @"–"],
        @[@"&rsquo;", @"’"], @[@"&lsquo;", @"‘"], @[@"&ldquo;", @"“"], @[@"&rdquo;", @"”"],
        @[@"&hellip;", @"…"], @[@"&amp;", @"&"]
    ];
    for (NSArray *pair in pairs) {
        [text replaceOccurrencesOfString:pair[0] withString:pair[1] options:0 range:NSMakeRange(0, text.length)];
    }
    return text;
}

@interface EPUBContainerParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, copy) NSString *rootPath;
@end

@implementation EPUBContainerParser

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
    namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName
    attributes:(NSDictionary<NSString *, NSString *> *)attributeDict {
    if ([EPUBLocalName(elementName) isEqualToString:@"rootfile"] && !self.rootPath.length) {
        NSString *path = attributeDict[@"full-path"];
        if (path.length) self.rootPath = path;
    }
}

@end

@interface EPUPPackageParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *manifest;
@property (nonatomic, strong) NSMutableArray<NSString *> *spine;
@property (nonatomic, copy) NSString *bookTitle;
@property (nonatomic, assign) BOOL inTitle;
@property (nonatomic, strong) NSMutableString *textBuffer;
@end

@implementation EPUPPackageParser

- (instancetype)init {
    self = [super init];
    if (self) {
        _manifest = [NSMutableDictionary dictionary];
        _spine = [NSMutableArray array];
        _textBuffer = [NSMutableString string];
    }
    return self;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
    namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName
    attributes:(NSDictionary<NSString *, NSString *> *)attributeDict {
    NSString *name = EPUBLocalName(elementName);
    if ([name isEqualToString:@"item"]) {
        NSString *itemID = attributeDict[@"id"];
        NSString *href = attributeDict[@"href"];
        if (itemID.length && href.length) {
            NSString *media = attributeDict[@"media-type"];
            self.manifest[itemID] = @{@"href": href, @"media": media ?: @""};
        }
    } else if ([name isEqualToString:@"itemref"]) {
        NSString *idref = attributeDict[@"idref"];
        NSString *linear = attributeDict[@"linear"];
        if (idref.length && ![linear isEqualToString:@"no"]) {
            [self.spine addObject:idref];
        }
    } else if ([name isEqualToString:@"title"] && !self.bookTitle.length) {
        self.inTitle = YES;
        [self.textBuffer setString:@""];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.inTitle && string.length) [self.textBuffer appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName
    namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName {
    if (self.inTitle && [EPUBLocalName(elementName) isEqualToString:@"title"]) {
        self.inTitle = NO;
        NSString *title = EPUBTrim(EPUBDecodeEntities(self.textBuffer));
        if (title.length) self.bookTitle = title;
    }
}

@end

static BOOL EPUBParseXML(NSData *data, id<NSXMLParserDelegate> delegate) {
    if (!data.length || !delegate) return NO;
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    parser.delegate = delegate;
    parser.shouldResolveExternalEntities = NO;
    return [parser parse];
}

#pragma mark - Chapter titles

static NSString *EPUBFirstTagText(NSString *html, NSString *tag) {
    if (!html.length || !tag.length) return nil;
    NSRange open = [html rangeOfString:[NSString stringWithFormat:@"<%@", tag] options:NSCaseInsensitiveSearch];
    if (open.location == NSNotFound) return nil;
    NSRange openEnd = [html rangeOfString:@">" options:0
                                    range:NSMakeRange(NSMaxRange(open), html.length - NSMaxRange(open))];
    if (openEnd.location == NSNotFound) return nil;
    NSRange close = [html rangeOfString:[NSString stringWithFormat:@"</%@>", tag] options:NSCaseInsensitiveSearch
                                  range:NSMakeRange(NSMaxRange(openEnd), html.length - NSMaxRange(openEnd))];
    if (close.location == NSNotFound) return nil;
    NSString *raw = [html substringWithRange:NSMakeRange(NSMaxRange(openEnd), close.location - NSMaxRange(openEnd))];
    raw = [raw stringByReplacingOccurrencesOfString:@"<[^>]+>" withString:@"" options:NSRegularExpressionSearch
                                           range:NSMakeRange(0, raw.length)];
    raw = EPUBDecodeEntities(raw);
    raw = [raw stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    raw = [raw stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    raw = [raw stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    NSArray *words = [[raw componentsSeparatedByString:@" "] filteredArrayUsingPredicate:
                      [NSPredicate predicateWithFormat:@"length > 0"]];
    return EPUBTrim([words componentsJoinedByString:@" "]);
}

static NSString *EPUBChapterTitle(NSString *path, NSInteger number, NSString *bookTitle) {
    NSString *fallback = [NSString stringWithFormat:@"Chapter %ld", (long)number];
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:nil];
    if (!data.length || data.length > 2 * 1024 * 1024) return fallback;
    NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!html.length) html = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (!html.length) return fallback;

    NSString *title = EPUBFirstTagText(html, @"title");
    if (title.length && bookTitle.length && [title caseInsensitiveCompare:bookTitle] == NSOrderedSame) {
        title = nil;
    }
    if (!title.length) title = EPUBFirstTagText(html, @"h1");
    if (!title.length) title = EPUBFirstTagText(html, @"h2");
    if (!title.length) title = EPUBFirstTagText(html, @"h3");
    if (!title.length) return fallback;
    // Some illustrated Gutenberg books put an image caption in <title> before
    // the chapter heading, for example "I hope Mr. Bingley will like it. CHAPTER II.".
    NSRange chapterWord = [title rangeOfString:@"CHAPTER" options:NSCaseInsensitiveSearch];
    if (chapterWord.location != NSNotFound && chapterWord.location > 0) {
        title = EPUBTrim([title substringFromIndex:chapterWord.location]);
    }
    if (title.length > 90) {
        title = EPUBTrim([title substringToIndex:90]);
    }
    return title.length ? title : fallback;
}

// Gives the chapter a phone-sized layout viewport so the text uses the full
// screen width. The meta tag is added as raw bytes, so the file encoding stays
// the same.
static void EPUBEnsureViewportMeta(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length || data.length > 4 * 1024 * 1024) return;
    const uint8_t *bytes = data.bytes;
    if (data.length >= 2 && ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF))) return;
    NSData *viewportNeedle = [@"name=\"viewport\"" dataUsingEncoding:NSASCIIStringEncoding];
    if ([data rangeOfData:viewportNeedle options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) return;

    NSUInteger limit = MIN(data.length, (NSUInteger)8192);
    NSString *prefix = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, limit)]
                                             encoding:NSISOLatin1StringEncoding];
    if (!prefix.length) return;
    NSRange search = NSMakeRange(0, prefix.length);
    NSRange head = NSMakeRange(NSNotFound, 0);
    while (search.length > 0) {
        NSRange found = [prefix rangeOfString:@"<head" options:NSCaseInsensitiveSearch range:search];
        if (found.location == NSNotFound || found.location + 5 >= prefix.length) break;
        unichar next = [prefix characterAtIndex:found.location + 5];
        if (next == '>' || next == ' ' || next == '\t' || next == '\n' || next == '\r' || next == '/') {
            head = found;
            break;
        }
        NSUInteger start = found.location + 5;
        search = NSMakeRange(start, prefix.length - start);
    }
    if (head.location == NSNotFound) return;
    NSRange close = [prefix rangeOfString:@">" options:0
                                     range:NSMakeRange(head.location, prefix.length - head.location)];
    if (close.location == NSNotFound) return;
    NSUInteger insertAt = NSMaxRange(close);

    NSData *meta = [@"<meta name=\"viewport\" content=\"width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no\"/>"
                    dataUsingEncoding:NSASCIIStringEncoding];
    if (!meta.length) return;
    NSMutableData *output = [NSMutableData dataWithData:data];
    [output replaceBytesInRange:NSMakeRange(insertAt, 0) withBytes:meta.bytes length:meta.length];
    [output writeToFile:path options:NSDataWritingAtomic error:nil];
}

#pragma mark - Open

@implementation EPUBReader

+ (EPUBBook *)openEPUBAtPath:(NSString *)epubPath error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSData *zipData = [NSData dataWithContentsOfFile:epubPath options:0 error:error];
    if (!zipData.length) {
        if (error && !*error) *error = EPUBError(@"The book file is empty.");
        return nil;
    }

    NSString *cacheRoot = [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject]
                           stringByAppendingPathComponent:@"Reader"];
    NSString *folder = [[epubPath lastPathComponent] stringByDeletingPathExtension];
    if (!folder.length) folder = @"book";
    NSString *directory = [cacheRoot stringByAppendingPathComponent:folder];
    [fm removeItemAtPath:directory error:nil];
    if (![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    if (!EPUBExtractZip(zipData, directory, error)) {
        [fm removeItemAtPath:directory error:nil];
        return nil;
    }

    NSData *containerData = [NSData dataWithContentsOfFile:
        [directory stringByAppendingPathComponent:@"META-INF/container.xml"]];
    EPUBContainerParser *containerParser = [[EPUBContainerParser alloc] init];
    if (!containerData.length || !EPUBParseXML(containerData, containerParser) || !containerParser.rootPath.length) {
        if (error) *error = EPUBError(@"This EPUB is missing its container file.");
        return nil;
    }
    NSString *opfRelative = [containerParser.rootPath stringByRemovingPercentEncoding] ?: containerParser.rootPath;
    NSString *opfPath = [directory stringByAppendingPathComponent:opfRelative];
    NSData *opfData = [NSData dataWithContentsOfFile:opfPath];
    EPUPPackageParser *package = [[EPUPPackageParser alloc] init];
    if (!opfData.length || !EPUBParseXML(opfData, package)) {
        if (error) *error = EPUBError(@"This EPUB package cannot be read.");
        return nil;
    }

    EPUBBook *book = [[EPUBBook alloc] init];
    book.directory = directory;
    book.title = package.bookTitle.length ? package.bookTitle : folder;

    NSString *opfDirectory = [opfRelative stringByDeletingLastPathComponent];
    NSMutableArray<EPUBChapter *> *chapters = [NSMutableArray array];
    for (NSString *idref in package.spine) {
        NSDictionary *item = package.manifest[idref];
        if (!item) continue;
        NSString *media = item[@"media"];
        if (media.length && [media.lowercaseString rangeOfString:@"html"].location == NSNotFound) continue;
        NSString *href = [item[@"href"] stringByRemovingPercentEncoding] ?: item[@"href"];
        if (!href.length) continue;
        NSString *relative = opfDirectory.length ? [opfDirectory stringByAppendingPathComponent:href] : href;
        NSString *fullPath = [[directory stringByAppendingPathComponent:relative] stringByStandardizingPath];
        if (![fm fileExistsAtPath:fullPath]) continue;

        EPUBChapter *chapter = [[EPUBChapter alloc] init];
        chapter.index = (NSInteger)chapters.count;
        chapter.filePath = fullPath;
        chapter.title = EPUBChapterTitle(fullPath, chapter.index + 1, book.title);
        EPUBEnsureViewportMeta(fullPath);
        [chapters addObject:chapter];
    }
    if (!chapters.count) {
        if (error) *error = EPUBError(@"This EPUB has no readable chapters.");
        return nil;
    }
    book.chapters = chapters;
    return book;
}

@end
