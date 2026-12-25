#import "GBClient.h"
#import "GBBook.h"
#import "SourceStore.h"
#include <stdlib.h>

static NSString *const kUserAgent = @"OpenShelf/1.10 (public-domain ebook downloader for iOS)";
static NSString *const kBrowserUserAgent =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 10_3 like Mac OS X) AppleWebKit/603.1.30 "
    @"(KHTML, like Gecko) Version/10.0 Mobile/15E148 Safari/604.1 OpenShelf/1.10";

typedef void (^GBSourceJobDone)(NSArray<GBBook *> *books, NSString *nextURL, NSError *error);
typedef NSURLSessionDataTask *(^GBSourceJob)(GBSourceJobDone done);

static NSError *GBCustomError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"OpenShelf" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unknown error."}];
}

static NSString *GBTrim(NSString *text) {
    return [(text ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSMutableURLRequest *GBRequestWithURL(NSURL *url, NSString *accept, NSString *userAgent) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                       timeoutInterval:30.0];
    [request setValue:userAgent forHTTPHeaderField:@"User-Agent"];
    if (accept.length) [request setValue:accept forHTTPHeaderField:@"Accept"];
    return request;
}

static NSInteger GBStatusCode(NSURLResponse *response) {
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        return [(NSHTTPURLResponse *)response statusCode];
    }
    return 200;
}

// Decodes the HTML entities that appear in book titles and author names.
static NSString *GBDecodeHTMLEntities(NSString *input) {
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

// Returns the text between start and the next end marker, searching from `from`.
// The returned range includes the markers, so the caller can continue after it.
static NSString *GBStringBetween(NSString *source, NSString *start, NSString *end,
                                 NSUInteger from, NSRange *outRange) {
    if (from >= source.length) return nil;
    NSRange startRange = [source rangeOfString:start options:NSLiteralSearch
                                         range:NSMakeRange(from, source.length - from)];
    if (startRange.location == NSNotFound) return nil;
    NSUInteger textFrom = NSMaxRange(startRange);
    if (textFrom > source.length) return nil;
    NSRange endRange = [source rangeOfString:end options:NSLiteralSearch
                                       range:NSMakeRange(textFrom, source.length - textFrom)];
    if (endRange.location == NSNotFound) return nil;
    if (outRange) *outRange = NSMakeRange(startRange.location, NSMaxRange(endRange) - startRange.location);
    return [source substringWithRange:NSMakeRange(textFrom, endRange.location - textFrom)];
}

#pragma mark - Project Gutenberg (OPDS)

// The Gutenberg OPDS feed lists one <entry> per book, for example:
//   <id>https://www.gutenberg.org/ebooks/2701.opds</id>
//   <title>Moby Dick; Or, The Whale</title>
//   <content type="text">Melville, Herman</content>
// The feed also holds "Authors" and "Subjects" subsection entries. Only
// entries with an ebooks/<number>.opds id become books.
@interface GBOPDSFeedParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<GBBook *> *books;
@property (nonatomic, copy) NSString *nextHref;
@end

@implementation GBOPDSFeedParser {
    BOOL _inEntry;
    NSString *_element;
    NSMutableString *_buffer;
    NSString *_title;
    NSString *_content;
    NSString *_entryID;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _books = [NSMutableArray array];
    }
    return self;
}

static NSString *GBXMLLocalName(NSString *name) {
    NSRange colon = [name rangeOfString:@":"];
    if (colon.location != NSNotFound) return [name substringFromIndex:colon.location + 1];
    return name;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName
    attributes:(NSDictionary *)attributeDict {
    NSString *local = GBXMLLocalName(elementName);
    if ([local isEqualToString:@"entry"]) {
        _inEntry = YES;
        _title = nil;
        _content = nil;
        _entryID = nil;
        return;
    }
    if (!_inEntry) {
        if ([local isEqualToString:@"link"]) {
            NSString *rel = attributeDict[@"rel"];
            NSString *href = attributeDict[@"href"];
            if ([rel isEqualToString:@"next"] && href.length) self.nextHref = href;
        }
        return;
    }
    if ([local isEqualToString:@"title"] || [local isEqualToString:@"content"] ||
        [local isEqualToString:@"id"]) {
        _element = local;
        _buffer = [NSMutableString string];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    [_buffer appendString:string ?: @""];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName {
    NSString *local = GBXMLLocalName(elementName);
    if (_inEntry && _element && [local isEqualToString:_element]) {
        NSString *value = GBTrim(_buffer);
        if ([local isEqualToString:@"title"]) _title = value;
        else if ([local isEqualToString:@"content"]) _content = value;
        else if ([local isEqualToString:@"id"]) _entryID = value;
        _element = nil;
        _buffer = nil;
    } else if (_inEntry && [local isEqualToString:@"entry"]) {
        _inEntry = NO;
        [self finishEntry];
    }
}

- (void)finishEntry {
    // id: https://www.gutenberg.org/ebooks/2701.opds -> 2701
    if (!_entryID.length) return;
    NSRange prefix = [_entryID rangeOfString:@"/ebooks/"];
    if (prefix.location == NSNotFound) return;
    NSString *rest = [_entryID substringFromIndex:NSMaxRange(prefix)];
    if (![rest hasSuffix:@".opds"]) return;
    NSString *number = [rest substringToIndex:rest.length - 5];
    if (!number.length) return;
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    if ([number rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return;

    GBBook *book = [[GBBook alloc] init];
    book.source = GBBookSourceGutenberg;
    book.bookID = @([number longLongValue]);
    book.identifier = number;
    book.title = _title.length ? _title : @"Untitled";
    book.authors = _content.length ? _content : @"Unknown author";
    book.languages = @"";
    book.subjects = @"";
    book.epubURLString = [NSString stringWithFormat:@"https://www.gutenberg.org/ebooks/%@.epub.images", number];
    book.bookPageURLString = [NSString stringWithFormat:@"https://www.gutenberg.org/ebooks/%@", number];
    book.coverURLString = [NSString stringWithFormat:@"https://www.gutenberg.org/cache/epub/%@/pg%@.cover.medium.jpg", number, number];
    [self.books addObject:book];
}

@end

static NSArray<GBBook *> *GBParseGutenbergOPDS(NSData *data, NSURLResponse *response,
                                               NSError **error, NSString **nextURL) {
    NSInteger status = GBStatusCode(response);
    if (status != 200) {
        if (error) {
            *error = GBCustomError(status, [NSString stringWithFormat:@"Project Gutenberg answered with error %ld.", (long)status]);
        }
        return nil;
    }
    if (!data.length) {
        if (error) *error = GBCustomError(2, @"Project Gutenberg sent an empty answer.");
        return nil;
    }

    GBOPDSFeedParser *feed = [[GBOPDSFeedParser alloc] init];
    NSXMLParser *xmlParser = [[NSXMLParser alloc] initWithData:data];
    xmlParser.delegate = feed;
    if (![xmlParser parse]) {
        if (error) *error = GBCustomError(3, @"Project Gutenberg sent an unexpected answer.");
        return nil;
    }

    if (nextURL && feed.nextHref.length) {
        NSString *href = feed.nextHref;
        if ([href hasPrefix:@"/"]) href = [@"https://www.gutenberg.org" stringByAppendingString:href];
        if ([href hasPrefix:@"http://"] || [href hasPrefix:@"https://"]) *nextURL = href;
    }
    return feed.books;
}

#pragma mark - Custom OPDS sources

// A general OPDS feed from a source the user added. It reads the book title,
// author, EPUB link and cover from each <entry>.
@interface GBCustomOPDSFeedParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<GBBook *> *books;
@property (nonatomic, copy) NSString *sourceName;
@property (nonatomic, strong) NSURL *baseURL;
@end

@implementation GBCustomOPDSFeedParser {
    BOOL _inEntry;
    BOOL _inAuthor;
    NSString *_element;
    NSMutableString *_buffer;
    NSString *_title;
    NSString *_summary;
    NSString *_entryID;
    NSString *_epubHref;
    NSString *_coverHref;
    NSString *_pageHref;
    NSMutableArray<NSString *> *_authors;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _books = [NSMutableArray array];
        _authors = [NSMutableArray array];
    }
    return self;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName
    attributes:(NSDictionary *)attributeDict {
    NSString *local = GBXMLLocalName(elementName);
    if ([local isEqualToString:@"entry"]) {
        _inEntry = YES;
        _inAuthor = NO;
        _element = nil;
        _buffer = nil;
        _title = nil;
        _summary = nil;
        _entryID = nil;
        _epubHref = nil;
        _coverHref = nil;
        _pageHref = nil;
        [_authors removeAllObjects];
        return;
    }
    if (!_inEntry) return;
    if ([local isEqualToString:@"link"]) {
        NSString *rel = attributeDict[@"rel"] ?: @"";
        NSString *href = attributeDict[@"href"];
        NSString *type = [attributeDict[@"type"] ?: @"" lowercaseString];
        if (!href.length || [href hasPrefix:@"data:"]) return;
        BOOL epubType = [type rangeOfString:@"epub"].location != NSNotFound;
        if (epubType && ([rel rangeOfString:@"acquisition"].location != NSNotFound || [rel isEqualToString:@"alternate"])) {
            if (!_epubHref.length || [rel rangeOfString:@"open-access"].location != NSNotFound) _epubHref = href;
        }
        if ([rel hasPrefix:@"http://opds-spec.org/image"]) {
            if ([rel hasSuffix:@"thumbnail"]) {
                if (!_coverHref.length) _coverHref = href;
            } else {
                _coverHref = href;
            }
        }
        if ([rel isEqualToString:@"alternate"] && [type rangeOfString:@"html"].location != NSNotFound && !_pageHref.length) {
            _pageHref = href;
        }
        return;
    }
    if ([local isEqualToString:@"author"]) {
        _inAuthor = YES;
        return;
    }
    if ([local isEqualToString:@"name"] && _inAuthor) {
        _element = @"name";
        _buffer = [NSMutableString string];
        return;
    }
    if ([local isEqualToString:@"title"] || [local isEqualToString:@"summary"] ||
        [local isEqualToString:@"content"] || [local isEqualToString:@"id"]) {
        _element = local;
        _buffer = [NSMutableString string];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (_buffer && string.length) [_buffer appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName {
    NSString *local = GBXMLLocalName(elementName);
    if (_inEntry && _element && [local isEqualToString:_element]) {
        NSString *value = GBTrim(_buffer);
        if ([local isEqualToString:@"title"]) {
            _title = value;
        } else if ([local isEqualToString:@"summary"] || [local isEqualToString:@"content"]) {
            if (!_summary.length) _summary = value;
        } else if ([local isEqualToString:@"id"]) {
            _entryID = value;
        } else if ([local isEqualToString:@"name"] && _inAuthor) {
            if (value.length) [_authors addObject:value];
        }
        _element = nil;
        _buffer = nil;
        return;
    }
    if (!_inEntry) return;
    if ([local isEqualToString:@"author"]) {
        _inAuthor = NO;
    } else if ([local isEqualToString:@"entry"]) {
        _inEntry = NO;
        [self finishEntry];
    }
}

- (void)finishEntry {
    if (!_epubHref.length && !_pageHref.length) return;
    NSURL *base = self.baseURL;
    NSString *(^resolve)(NSString *) = ^NSString *(NSString *href) {
        if (!href.length) return (NSString *)nil;
        NSURL *url = [NSURL URLWithString:href relativeToURL:base];
        NSString *absolute = [[url absoluteURL] absoluteString];
        return absolute.length ? absolute : href;
    };

    GBBook *book = [[GBBook alloc] init];
    book.source = GBBookSourceCustom;
    book.customSourceName = self.sourceName;
    book.title = _title.length ? _title : @"Untitled";
    book.authors = _authors.count ? [_authors componentsJoinedByString:@", "]
                                  : (_summary.length ? _summary : @"Unknown author");
    book.epubURLString = resolve(_epubHref);
    book.coverURLString = resolve(_coverHref);
    NSString *page = resolve(_pageHref);
    if (!page.length && [_entryID hasPrefix:@"http"]) page = _entryID;
    book.bookPageURLString = page;
    NSString *identifier = _entryID.length ? _entryID : (book.epubURLString ?: book.title);
    book.identifier = identifier;
    [self.books addObject:book];
}

@end

static NSString *GBEncodeQuery(NSString *query) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&=?+#;"];
    return [(query ?: @"") stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

// Blocks the current (background) thread until the request ends.
static NSData *GBFetchSync(NSURLRequest *request, NSURLResponse **outResponse, NSError **outError) {
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSData *resultData = nil;
    __block NSURLResponse *resultResponse = nil;
    __block NSError *resultError = nil;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            resultData = data;
            resultResponse = response;
            resultError = error;
            dispatch_semaphore_signal(semaphore);
        }];
    [task resume];
    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(22 * NSEC_PER_SEC))) != 0) {
        [task cancel];
        if (outError) {
            *outError = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut
                userInfo:@{NSLocalizedDescriptionKey: @"The server did not answer in time."}];
        }
        return nil;
    }
    if (outResponse) *outResponse = resultResponse;
    if (outError) *outError = resultError;
    return resultData;
}

// Finds the OpenSearch description link on a catalog page.
static NSString *GBOpenSearchDescriptionURL(NSData *data, NSURL *baseURL) {
    if (!data.length) return nil;
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text.length) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (!text.length) return nil;
    NSRange marker = [text rangeOfString:@"opensearchdescription" options:NSCaseInsensitiveSearch];
    if (marker.location == NSNotFound || marker.location > text.length) return nil;
    NSRange tagStart = [text rangeOfString:@"<link" options:NSBackwardsSearch range:NSMakeRange(0, marker.location)];
    if (tagStart.location == NSNotFound) return nil;
    NSRange tagEnd = [text rangeOfString:@">" options:0 range:NSMakeRange(marker.location, text.length - marker.location)];
    if (tagEnd.location == NSNotFound) return nil;
    NSString *tag = [text substringWithRange:NSMakeRange(tagStart.location, NSMaxRange(tagEnd) - tagStart.location)];
    NSString *href = GBStringBetween(tag, @"href=\"", @"\"", 0, NULL);
    if (!href.length) href = GBStringBetween(tag, @"href='", @"'", 0, NULL);
    href = GBTrim(href);
    if (!href.length) return nil;
    NSURL *url = [NSURL URLWithString:href relativeToURL:baseURL];
    return [[url absoluteURL] absoluteString];
}

@interface GBOpenSearchParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, copy) NSString *atomTemplate;
@property (nonatomic, copy) NSString *anyTemplate;
@end

@implementation GBOpenSearchParser

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName
    attributes:(NSDictionary *)attributeDict {
    if (![[GBXMLLocalName(elementName) lowercaseString] isEqualToString:@"url"]) return;
    NSString *template = attributeDict[@"template"];
    if (!template.length) return;
    if (!self.anyTemplate.length) self.anyTemplate = template;
    NSString *type = [attributeDict[@"type"] ?: @"" lowercaseString];
    if (!self.atomTemplate.length &&
        ([type rangeOfString:@"atom"].location != NSNotFound || [type rangeOfString:@"opds"].location != NSNotFound)) {
        self.atomTemplate = template;
    }
}

@end

static NSString *GBOpenSearchTemplate(NSData *data) {
    if (!data.length) return nil;
    GBOpenSearchParser *parser = [[GBOpenSearchParser alloc] init];
    NSXMLParser *xmlParser = [[NSXMLParser alloc] initWithData:data];
    xmlParser.delegate = parser;
    xmlParser.shouldResolveExternalEntities = NO;
    [xmlParser parse];
    return parser.atomTemplate.length ? parser.atomTemplate : parser.anyTemplate;
}

static NSArray<GBBook *> *GBParseCustomOPDS(NSData *data, NSURLResponse *response,
                                            NSString *sourceName, NSURL *baseURL, NSError **error) {
    NSInteger status = GBStatusCode(response);
    if (status != 200) {
        if (error) {
            *error = GBCustomError(status, [NSString stringWithFormat:@"%@ answered with error %ld.", sourceName, (long)status]);
        }
        return nil;
    }
    if (!data.length) {
        if (error) *error = GBCustomError(2, [NSString stringWithFormat:@"%@ sent an empty answer.", sourceName]);
        return nil;
    }
    GBCustomOPDSFeedParser *feed = [[GBCustomOPDSFeedParser alloc] init];
    feed.sourceName = sourceName;
    feed.baseURL = baseURL ?: response.URL;
    NSXMLParser *xmlParser = [[NSXMLParser alloc] initWithData:data];
    xmlParser.delegate = feed;
    xmlParser.shouldResolveExternalEntities = NO;
    BOOL parsed = [xmlParser parse];
    if (!parsed && feed.books.count == 0) {
        if (error) *error = GBCustomError(3, [NSString stringWithFormat:@"%@ sent an unexpected answer.", sourceName]);
        return nil;
    }
    return feed.books;
}

#pragma mark - Standard Ebooks (HTML)

// The search page lists each book in an <li typeof="schema:Book" about="/ebooks/..."> block.
static NSArray<GBBook *> *GBParseStandardEbooksSearch(NSString *html) {
    NSMutableArray *books = [NSMutableArray array];
    if (!html.length) return books;

    NSUInteger pos = 0;
    while (pos < html.length) {
        NSRange marker = [html rangeOfString:@"typeof=\"schema:Book\"" options:NSLiteralSearch
                                       range:NSMakeRange(pos, html.length - pos)];
        if (marker.location == NSNotFound) break;
        NSRange endRange = [html rangeOfString:@"</li>" options:NSLiteralSearch
                                         range:NSMakeRange(NSMaxRange(marker), html.length - NSMaxRange(marker))];
        if (endRange.location == NSNotFound) break;
        NSString *block = [html substringWithRange:NSMakeRange(marker.location, NSMaxRange(endRange) - marker.location)];
        pos = NSMaxRange(endRange);

        NSString *about = GBStringBetween(block, @"about=\"/ebooks/", @"\"", 0, NULL);
        about = GBTrim(about);
        if (!about.length) continue;

        NSString *title = GBStringBetween(block,
            @"property=\"schema:url\"><span property=\"schema:name\">", @"</span>", 0, NULL);
        if (!title.length) {
            title = GBStringBetween(block, @"property=\"schema:name\">", @"</span>", 0, NULL);
        }
        title = GBTrim(GBDecodeHTMLEntities(title));
        if (!title.length) continue;

        NSMutableArray *authors = [NSMutableArray array];
        NSUInteger authorPos = 0;
        while (authorPos < block.length) {
            NSRange authorMarker = [block rangeOfString:@"class=\"author\"" options:NSLiteralSearch
                                                  range:NSMakeRange(authorPos, block.length - authorPos)];
            if (authorMarker.location == NSNotFound) break;
            NSRange nameRange = NSMakeRange(0, 0);
            NSString *name = GBStringBetween(block, @"property=\"schema:name\">", @"</span>",
                                             NSMaxRange(authorMarker), &nameRange);
            if (!name.length) break;
            name = GBTrim(GBDecodeHTMLEntities(name));
            if (name.length) [authors addObject:name];
            authorPos = NSMaxRange(nameRange);
        }

        NSString *coverPath = GBStringBetween(block, @"src=\"/images/covers/", @"\"", 0, NULL);

        GBBook *book = [[GBBook alloc] init];
        book.source = GBBookSourceStandardEbooks;
        book.identifier = [about stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
        book.title = title;
        book.authors = authors.count ? [authors componentsJoinedByString:@", "] : @"Unknown author";
        book.languages = @"English";
        book.subjects = @"";
        book.bookPageURLString = [@"https://standardebooks.org/ebooks/" stringByAppendingString:about];
        if (coverPath.length) {
            book.coverURLString = [@"https://standardebooks.org/images/covers/" stringByAppendingString:coverPath];
        }
        [books addObject:book];
    }
    return books;
}

// Standard Ebooks hands out the EPUB through a short-lived token URL. The download
// link returns a small HTML page with `url=...?download-token=...` in a refresh tag.
static NSString *GBStandardEbooksTokenURL(NSString *html) {
    NSRange tokenRange = [html rangeOfString:@"download-token=" options:NSLiteralSearch];
    if (tokenRange.location == NSNotFound) return nil;
    NSRange urlRange = [html rangeOfString:@"url=" options:NSBackwardsSearch
                                     range:NSMakeRange(0, tokenRange.location)];
    if (urlRange.location == NSNotFound) return nil;
    NSUInteger valueFrom = NSMaxRange(urlRange);
    NSCharacterSet *terminators = [NSCharacterSet characterSetWithCharactersInString:@"\"' >"];
    NSRange endRange = [html rangeOfCharacterFromSet:terminators options:NSLiteralSearch
                                               range:NSMakeRange(valueFrom, html.length - valueFrom)];
    if (endRange.location == NSNotFound) return nil;
    NSString *link = [html substringWithRange:NSMakeRange(valueFrom, endRange.location - valueFrom)];
    link = [link stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    link = GBTrim(link);
    if (!link.length) return nil;
    if ([link hasPrefix:@"/"]) return [@"https://standardebooks.org" stringByAppendingString:link];
    if ([link hasPrefix:@"http://"] || [link hasPrefix:@"https://"]) return link;
    return nil;
}

// Finds the first normal EPUB download link on a Standard Ebooks book page.
static NSString *GBStandardEbooksEPUBURL(NSString *html) {
    NSUInteger pos = 0;
    while (pos < html.length) {
        NSRange hrefStart = [html rangeOfString:@"href=\"" options:NSLiteralSearch
                                          range:NSMakeRange(pos, html.length - pos)];
        if (hrefStart.location == NSNotFound) return nil;
        NSUInteger valueFrom = NSMaxRange(hrefStart);
        NSRange hrefEnd = [html rangeOfString:@"\"" options:NSLiteralSearch
                                        range:NSMakeRange(valueFrom, html.length - valueFrom)];
        if (hrefEnd.location == NSNotFound) return nil;
        NSString *href = [html substringWithRange:NSMakeRange(valueFrom, hrefEnd.location - valueFrom)];
        pos = NSMaxRange(hrefEnd);

        if (![href containsString:@".epub"]) continue;
        if ([href containsString:@"_advanced.epub"] || [href containsString:@".kepub."] ||
            [href containsString:@"_sample.epub"]) continue;
        if ([href hasPrefix:@"/"]) {
            return [@"https://standardebooks.org" stringByAppendingString:href];
        }
        if ([href hasPrefix:@"http://"] || [href hasPrefix:@"https://"]) return href;
    }
    return nil;
}

@interface GBClient ()
- (void)resolveStandardEbooksDownloadURL:(NSString *)downloadsURLString handler:(GBEPUBURLHandler)handler;
@end

@implementation GBClient

+ (instancetype)sharedClient {
    static GBClient *client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[GBClient alloc] init];
    });
    return client;
}

- (NSURLSessionDataTask *)searchBooks:(NSString *)query handler:(GBBooksHandler)handler {
    NSURLComponents *gutComponents = [NSURLComponents componentsWithString:@"https://www.gutenberg.org/ebooks/search.opds/"];
    gutComponents.queryItems = @[[NSURLQueryItem queryItemWithName:@"query" value:query]];
    NSURLComponents *seComponents = [NSURLComponents componentsWithString:@"https://standardebooks.org/ebooks"];
    seComponents.queryItems = @[[NSURLQueryItem queryItemWithName:@"query" value:query]];

    NSMutableURLRequest *gutRequest = GBRequestWithURL(gutComponents.URL, @"application/atom+xml;profile=opds-catalog", kUserAgent);
    NSMutableURLRequest *seRequest = GBRequestWithURL(seComponents.URL, @"text/html", kBrowserUserAgent);

    NSMutableArray *jobs = [NSMutableArray array];
    [jobs addObject:[self gutenbergJobForRequest:gutRequest]];
    [jobs addObject:[self standardEbooksJobForRequest:seRequest]];
    for (NSDictionary *source in [SourceStore customSources]) {
        [jobs addObject:[self customSourceJob:source query:query]];
    }
    return [self runSourceJobs:jobs handler:handler];
}

- (NSURLSessionDataTask *)fetchFeaturedBooks:(GBBooksHandler)handler {
    NSURL *gutURL = [NSURL URLWithString:@"https://www.gutenberg.org/ebooks/search.opds/?sort_order=downloads"];
    NSURL *seURL = [NSURL URLWithString:@"https://standardebooks.org/ebooks?sort=popularity"];
    NSMutableURLRequest *gutRequest = GBRequestWithURL(gutURL, @"application/atom+xml;profile=opds-catalog", kUserAgent);
    NSMutableURLRequest *seRequest = GBRequestWithURL(seURL, @"text/html", kBrowserUserAgent);

    NSMutableArray *jobs = [NSMutableArray array];
    [jobs addObject:[self gutenbergJobForRequest:gutRequest]];
    [jobs addObject:[self standardEbooksJobForRequest:seRequest]];
    for (NSDictionary *source in [SourceStore customSources]) {
        NSString *urlString = source[@"url"] ?: @"";
        // A search template is not a feed, so it has no home list.
        if ([urlString rangeOfString:@"{query}"].location != NSNotFound) continue;
        [jobs addObject:[self customSourceJob:source query:nil]];
    }
    return [self runSourceJobs:jobs handler:handler];
}

#pragma mark - Source jobs

// Starts every source request at the same time and merges the books from the
// sources that worked. A failed source does not hide the books from the other
// sources. An error is returned only when every source fails.
- (NSURLSessionDataTask *)runSourceJobs:(NSArray *)jobs handler:(GBBooksHandler)handler {
    if (!jobs.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (handler) handler(nil, nil, GBCustomError(0, @"No book sources are set up."));
        });
        return nil;
    }
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:jobs.count];
    for (NSUInteger i = 0; i < jobs.count; i++) [results addObject:[NSNull null]];
    __block NSInteger remaining = (NSInteger)jobs.count;
    __block BOOL finished = NO;
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *firstTask = nil;
    for (NSUInteger i = 0; i < jobs.count; i++) {
        GBSourceJob job = jobs[i];
        NSURLSessionDataTask *task = job(^(NSArray *books, NSString *nextURL, NSError *error) {
            if (finished) return;
            results[i] = @{@"books": books ?: @[], @"next": nextURL ?: @"", @"error": error ?: [NSNull null]};
            remaining -= 1;
            if (remaining > 0) return;
            finished = YES;
            [weakSelf finishSourceJobs:results handler:handler];
        });
        if (!firstTask) firstTask = task;
    }
    return firstTask;
}

- (void)finishSourceJobs:(NSArray *)results handler:(GBBooksHandler)handler {
    NSMutableArray *merged = [NSMutableArray array];
    NSString *nextURL = nil;
    NSError *firstError = nil;
    NSError *cancelError = nil;
    NSInteger succeeded = 0;
    for (NSDictionary *result in results) {
        NSError *error = result[@"error"];
        if ([error isKindOfClass:[NSError class]]) {
            if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
                if (!cancelError) cancelError = error;
            }
            if (!firstError) firstError = error;
            continue;
        }
        succeeded += 1;
        [merged addObjectsFromArray:result[@"books"]];
        if (!nextURL.length && [(NSString *)result[@"next"] length]) nextURL = result[@"next"];
    }
    NSArray *books = succeeded > 0 ? merged : nil;
    NSError *resultError = nil;
    if (succeeded == 0) {
        resultError = cancelError ?: firstError ?: GBCustomError(0, @"No books were found.");
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (handler) handler(books, nextURL, resultError);
    });
}

- (GBSourceJob)gutenbergJobForRequest:(NSURLRequest *)request {
    return ^NSURLSessionDataTask *(GBSourceJobDone done) {
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                NSArray *books = nil;
                NSString *next = nil;
                NSError *resultError = error;
                if (!resultError) books = GBParseGutenbergOPDS(data, response, &resultError, &next);
                dispatch_async(dispatch_get_main_queue(), ^{
                    done(books, next, resultError);
                });
            }];
        [task resume];
        return task;
    };
}

- (GBSourceJob)standardEbooksJobForRequest:(NSURLRequest *)request {
    return ^NSURLSessionDataTask *(GBSourceJobDone done) {
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                NSArray *books = nil;
                NSError *resultError = error;
                if (!resultError) {
                    NSInteger status = GBStatusCode(response);
                    if (status != 200) {
                        resultError = GBCustomError(status, [NSString stringWithFormat:@"Standard Ebooks answered with error %ld.", (long)status]);
                    } else {
                        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                        if (!html.length) {
                            resultError = GBCustomError(4, @"Standard Ebooks sent an empty answer.");
                        } else {
                            books = GBParseStandardEbooksSearch(html);
                        }
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    done(books, nil, resultError);
                });
            }];
        [task resume];
        return task;
    };
}

// One job for a custom OPDS source. With a query it searches the source, with a
// nil query it loads the catalog feed for the home screen.
- (GBSourceJob)customSourceJob:(NSDictionary *)source query:(NSString *)query {
    NSString *sourceName = source[@"name"] ?: @"Custom Source";
    NSString *urlString = source[@"url"] ?: @"";
    BOOL featured = (query == nil);
    __weak typeof(self) weakSelf = self;
    return ^NSURLSessionDataTask *(GBSourceJobDone done) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            GBClient *strongSelf = weakSelf;
            NSArray *books = nil;
            NSError *resultError = nil;
            NSURL *feedURL = nil;
            if (featured) {
                feedURL = [NSURL URLWithString:urlString];
                if (!feedURL) {
                    resultError = GBCustomError(34, [NSString stringWithFormat:@"The address of %@ is not valid.", sourceName]);
                }
            } else if ([urlString rangeOfString:@"{query}"].location != NSNotFound) {
                NSString *filled = [urlString stringByReplacingOccurrencesOfString:@"{query}"
                                                                       withString:GBEncodeQuery(query)];
                feedURL = [NSURL URLWithString:filled];
                if (!feedURL) {
                    resultError = GBCustomError(34, [NSString stringWithFormat:@"The address of %@ is not valid.", sourceName]);
                }
            } else if (strongSelf) {
                feedURL = [strongSelf resolveCustomSearchURLForSourceURL:[NSURL URLWithString:urlString]
                                                                   query:query
                                                              sourceName:sourceName
                                                                   error:&resultError];
            } else {
                resultError = GBCustomError(35, @"The source could not be used.");
            }

            if (feedURL && !resultError) {
                NSMutableURLRequest *request = GBRequestWithURL(feedURL,
                    @"application/atom+xml;profile=opds-catalog, application/atom+xml, application/xml, */*", kUserAgent);
                request.timeoutInterval = 20.0;
                NSURLResponse *response = nil;
                NSError *fetchError = nil;
                NSData *data = GBFetchSync(request, &response, &fetchError);
                if (fetchError) {
                    resultError = fetchError;
                } else {
                    books = GBParseCustomOPDS(data, response, sourceName, feedURL, &resultError);
                    if (books && featured && books.count > 20) {
                        books = [books subarrayWithRange:NSMakeRange(0, 20)];
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                done(books, nil, resultError);
            });
        });
        return nil;
    };
}

// Finds the search URL of a custom OPDS source. First it looks for an
// OpenSearch description on the catalog page. Without one, the user can put
// {query} in the source URL instead.
- (NSURL *)resolveCustomSearchURLForSourceURL:(NSURL *)catalogURL query:(NSString *)query
                                   sourceName:(NSString *)sourceName error:(NSError **)outError {
    if (!catalogURL) {
        if (outError) *outError = GBCustomError(34, [NSString stringWithFormat:@"The address of %@ is not valid.", sourceName]);
        return nil;
    }
    NSMutableURLRequest *catalogRequest = GBRequestWithURL(catalogURL,
        @"application/atom+xml, application/xml, text/xml, */*", kUserAgent);
    catalogRequest.timeoutInterval = 20.0;
    NSURLResponse *catalogResponse = nil;
    NSError *catalogError = nil;
    NSData *catalogData = GBFetchSync(catalogRequest, &catalogResponse, &catalogError);
    if (catalogError) {
        if (outError) *outError = catalogError;
        return nil;
    }
    NSString *descriptionString = GBOpenSearchDescriptionURL(catalogData, catalogResponse.URL ?: catalogURL);
    if (descriptionString.length) {
        NSURL *descriptionURL = [NSURL URLWithString:descriptionString];
        if (descriptionURL) {
            NSMutableURLRequest *descriptionRequest = GBRequestWithURL(descriptionURL,
                @"application/opensearchdescription+xml, application/xml, text/xml, */*", kUserAgent);
            descriptionRequest.timeoutInterval = 20.0;
            NSURLResponse *descriptionResponse = nil;
            NSError *descriptionError = nil;
            NSData *descriptionData = GBFetchSync(descriptionRequest, &descriptionResponse, &descriptionError);
            NSString *template = GBOpenSearchTemplate(descriptionData);
            if (template.length) {
                NSString *encoded = GBEncodeQuery(query ?: @"");
                NSString *filled = [template stringByReplacingOccurrencesOfString:@"{searchTerms?}" withString:encoded];
                filled = [filled stringByReplacingOccurrencesOfString:@"{searchTerms}" withString:encoded];
                NSURL *searchURL = [[NSURL URLWithString:filled relativeToURL:descriptionURL] absoluteURL];
                if (searchURL.absoluteString.length) return searchURL;
            }
        }
    }
    if (outError) {
        *outError = GBCustomError(36, [NSString stringWithFormat:@"%@ has no search link. Put {query} in the source URL.", sourceName]);
    }
    return nil;
}

- (NSURLSessionDataTask *)fetchBooksAtURL:(NSString *)urlString handler:(GBBooksHandler)handler {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        if (handler) {
            dispatch_async(dispatch_get_main_queue(), ^{
                handler(nil, nil, GBCustomError(1, @"Bad address."));
            });
        }
        return nil;
    }

    NSMutableURLRequest *request = GBRequestWithURL(url, @"application/atom+xml;profile=opds-catalog", kUserAgent);
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSArray *books = nil;
            NSString *next = nil;
            NSError *resultError = error;
            if (!resultError) books = GBParseGutenbergOPDS(data, response, &resultError, &next);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(books, next, resultError);
            });
        }];
    [task resume];
    return task;
}

- (NSURLSessionDataTask *)resolveEPUBForStandardEbooksBook:(GBBook *)book handler:(GBEPUBURLHandler)handler {
    NSURL *pageURL = [NSURL URLWithString:book.bookPageURLString];
    if (!pageURL) {
        if (handler) {
            dispatch_async(dispatch_get_main_queue(), ^{
                handler(nil, GBCustomError(5, @"The Standard Ebooks page address is not valid."));
            });
        }
        return nil;
    }

    NSMutableURLRequest *pageRequest = GBRequestWithURL(pageURL, @"text/html", kBrowserUserAgent);
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:pageRequest
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSString *epubURL = nil;
            NSError *resultError = error;
            if (!resultError) {
                NSInteger status = GBStatusCode(response);
                if (status != 200) {
                    resultError = GBCustomError(status, [NSString stringWithFormat:@"Standard Ebooks answered with error %ld.", (long)status]);
                } else {
                    NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    epubURL = GBStandardEbooksEPUBURL(html);
                    if (!epubURL.length) {
                        resultError = GBCustomError(6, @"No EPUB download link was found on the Standard Ebooks page.");
                    }
                }
            }
            if (resultError || !epubURL.length) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (handler) handler(nil, resultError ?: GBCustomError(6, @"No EPUB download link was found."));
                });
                return;
            }
            if (weakSelf) {
                [weakSelf resolveStandardEbooksDownloadURL:epubURL handler:handler];
            }
        }];
    [task resume];
    return task;
}

// Turns the downloads/...epub link into the final token URL that serves the EPUB.
- (void)resolveStandardEbooksDownloadURL:(NSString *)downloadsURLString handler:(GBEPUBURLHandler)handler {
    NSURL *url = [NSURL URLWithString:downloadsURLString];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (handler) handler(nil, GBCustomError(7, @"The Standard Ebooks download address is not valid."));
        });
        return;
    }
    NSMutableURLRequest *request = GBRequestWithURL(url, @"text/html", kBrowserUserAgent);
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSString *epubURL = nil;
            NSError *resultError = error;
            if (!resultError) {
                NSInteger status = GBStatusCode(response);
                if (status != 200) {
                    resultError = GBCustomError(status, [NSString stringWithFormat:@"Standard Ebooks answered with error %ld.", (long)status]);
                } else if (data.length >= 2 && ((const unsigned char *)data.bytes)[0] == 'P' && ((const unsigned char *)data.bytes)[1] == 'K') {
                    // The server sent the EPUB directly.
                    epubURL = downloadsURLString;
                } else {
                    NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    epubURL = GBStandardEbooksTokenURL(html);
                    if (!epubURL.length) {
                        resultError = GBCustomError(8, @"No EPUB download link was found on the Standard Ebooks page.");
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(epubURL, resultError);
            });
        }] resume];
}

@end
