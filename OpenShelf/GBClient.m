#import "GBClient.h"
#import "GBBook.h"
#include <stdlib.h>

static NSString *const kUserAgent = @"OpenShelf/1.4 (public-domain ebook downloader for iOS)";
static NSString *const kBrowserUserAgent =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 10_3 like Mac OS X) AppleWebKit/603.1.30 "
    @"(KHTML, like Gecko) Version/10.0 Mobile/15E148 Safari/604.1 OpenShelf/1.4";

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
    return [self fetchMergedWithGutenbergRequest:gutRequest seRequest:seRequest handler:handler];
}

- (NSURLSessionDataTask *)fetchFeaturedBooks:(GBBooksHandler)handler {
    NSURL *gutURL = [NSURL URLWithString:@"https://www.gutenberg.org/ebooks/search.opds/?sort_order=downloads"];
    NSURL *seURL = [NSURL URLWithString:@"https://standardebooks.org/ebooks?sort=popularity"];
    NSMutableURLRequest *gutRequest = GBRequestWithURL(gutURL, @"application/atom+xml;profile=opds-catalog", kUserAgent);
    NSMutableURLRequest *seRequest = GBRequestWithURL(seURL, @"text/html", kBrowserUserAgent);
    return [self fetchMergedWithGutenbergRequest:gutRequest seRequest:seRequest handler:handler];
}

// Runs one Gutenberg (OPDS) request and one Standard Ebooks (HTML) request in
// parallel and merges what worked. A failed source does not hide the books
// from the other source. An error is returned only when both sources fail.
- (NSURLSessionDataTask *)fetchMergedWithGutenbergRequest:(NSURLRequest *)gutRequest
                                                seRequest:(NSURLRequest *)seRequest
                                                  handler:(GBBooksHandler)handler {
    dispatch_queue_t stateQueue = dispatch_queue_create("com.openshelf.merge", DISPATCH_QUEUE_SERIAL);
    __block NSArray *gutBooks = nil;
    __block NSString *gutNext = nil;
    __block NSError *gutError = nil;
    __block NSArray *seBooks = nil;
    __block NSError *seError = nil;
    __block BOOL gutDone = NO;
    __block BOOL seDone = NO;
    __block BOOL finished = NO;

    void (^finish)(void) = ^{
        if (finished || !gutDone || !seDone) return;
        finished = YES;

        NSArray *merged = nil;
        NSString *nextURL = nil;
        NSError *resultError = nil;

        BOOL cancelled = (gutError && [gutError.domain isEqualToString:NSURLErrorDomain] &&
                          gutError.code == NSURLErrorCancelled);
        if (cancelled) {
            resultError = gutError;
        } else if (!gutError || !seError) {
            NSMutableArray *all = [NSMutableArray array];
            if (gutBooks) [all addObjectsFromArray:gutBooks];
            if (seBooks) [all addObjectsFromArray:seBooks];
            merged = all;
            if (!gutError) nextURL = gutNext;
        } else {
            resultError = gutError ?: seError;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (handler) handler(merged, nextURL, resultError);
        });
    };

    NSURLSessionDataTask *gutTask = [[NSURLSession sharedSession] dataTaskWithRequest:gutRequest
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSArray *books = nil;
            NSString *next = nil;
            NSError *resultError = error;
            if (!resultError) books = GBParseGutenbergOPDS(data, response, &resultError, &next);
            dispatch_async(stateQueue, ^{
                gutBooks = books;
                gutNext = next;
                gutError = resultError;
                gutDone = YES;
                finish();
            });
        }];

    NSURLSessionDataTask *seTask = [[NSURLSession sharedSession] dataTaskWithRequest:seRequest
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
            dispatch_async(stateQueue, ^{
                seBooks = books;
                seError = resultError;
                seDone = YES;
                finish();
            });
        }];

    [gutTask resume];
    [seTask resume];
    return gutTask;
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
