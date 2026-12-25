#import "GBBook.h"

@implementation GBBook

+ (NSString *)languageNameForCode:(NSString *)code {
    static NSDictionary *names = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = @{
            @"en": @"English", @"fr": @"French", @"de": @"German", @"es": @"Spanish",
            @"it": @"Italian", @"pt": @"Portuguese", @"nl": @"Dutch", @"ru": @"Russian",
            @"fi": @"Finnish", @"sv": @"Swedish", @"da": @"Danish", @"no": @"Norwegian",
            @"la": @"Latin", @"el": @"Greek", @"hu": @"Hungarian", @"eo": @"Esperanto",
            @"zh": @"Chinese", @"ja": @"Japanese", @"pl": @"Polish", @"cs": @"Czech",
            @"ro": @"Romanian", @"tr": @"Turkish", @"ar": @"Arabic", @"he": @"Hebrew",
            @"ko": @"Korean", @"uk": @"Ukrainian", @"ca": @"Catalan", @"et": @"Estonian",
            @"lt": @"Lithuanian", @"lv": @"Latvian", @"sl": @"Slovenian", @"sr": @"Serbian",
            @"hr": @"Croatian", @"bg": @"Bulgarian", @"is": @"Icelandic", @"ga": @"Irish",
            @"cy": @"Welsh", @"gd": @"Gaelic", @"hi": @"Hindi", @"te": @"Telugu",
            @"ta": @"Tamil", @"bn": @"Bengali", @"vi": @"Vietnamese", @"th": @"Thai",
            @"id": @"Indonesian", @"ms": @"Malay", @"af": @"Afrikaans"
        };
    });
    NSString *lower = [code lowercaseString];
    NSString *name = names[lower];
    return name ?: [code uppercaseString];
}

+ (instancetype)bookWithDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    GBBook *book = [[GBBook alloc] init];
    book.source = GBBookSourceGutenberg;
    id bookID = dict[@"id"];
    if ([bookID isKindOfClass:[NSNumber class]]) {
        book.bookID = bookID;
        book.identifier = [bookID stringValue];
    }

    id title = dict[@"title"];
    book.title = ([title isKindOfClass:[NSString class]] && [(NSString *)title length]) ? title : @"Untitled";

    id authors = dict[@"authors"];
    NSMutableArray *authorNames = [NSMutableArray array];
    if ([authors isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)authors) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                id name = item[@"name"];
                if ([name isKindOfClass:[NSString class]] && [(NSString *)name length]) {
                    [authorNames addObject:name];
                }
            }
        }
    }
    book.authors = authorNames.count ? [authorNames componentsJoinedByString:@", "] : @"Unknown author";

    id languages = dict[@"languages"];
    NSMutableArray *languageNames = [NSMutableArray array];
    if ([languages isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)languages) {
            if ([item isKindOfClass:[NSString class]] && [(NSString *)item length]) {
                [languageNames addObject:[self languageNameForCode:item]];
            }
        }
    }
    book.languages = languageNames.count ? [languageNames componentsJoinedByString:@", "] : @"";

    id subjects = dict[@"subjects"];
    NSMutableArray *subjectNames = [NSMutableArray array];
    if ([subjects isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)subjects) {
            if ([item isKindOfClass:[NSString class]] && [(NSString *)item length]) {
                [subjectNames addObject:item];
                if (subjectNames.count >= 4) break;
            }
        }
    }
    book.subjects = [subjectNames componentsJoinedByString:@" · "];

    id formats = dict[@"formats"];
    if ([formats isKindOfClass:[NSDictionary class]]) {
        id epub = formats[@"application/epub+zip"];
        if ([epub isKindOfClass:[NSString class]]) book.epubURLString = epub;
        id cover = formats[@"image/jpeg"];
        if ([cover isKindOfClass:[NSString class]]) book.coverURLString = cover;
    }

    id downloads = dict[@"download_count"];
    if ([downloads isKindOfClass:[NSNumber class]]) book.downloadCount = [downloads integerValue];

    return book;
}

- (NSString *)sourceName {
    if (self.source == GBBookSourceStandardEbooks) return @"Standard Ebooks";
    if (self.source == GBBookSourceCustom) {
        return self.customSourceName.length ? self.customSourceName : @"Custom Source";
    }
    return @"Project Gutenberg";
}

@end
