#import "DownloadStore.h"
#import "GBBook.h"

@implementation DownloadStore

+ (NSString *)booksDirectory {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *documents = docs.firstObject ?: NSHomeDirectory();
    NSString *directory = [documents stringByAppendingPathComponent:@"Books"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return directory;
}

+ (NSString *)safeTitle:(NSString *)title {
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n\r\t"];
    NSString *safe = [[title componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@" "];
    NSArray *parts = [safe componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    safe = [[parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
    if (safe.length > 80) safe = [[safe substringToIndex:80] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!safe.length) safe = @"Book";
    return safe;
}

+ (NSString *)prefixForBook:(GBBook *)book {
    NSString *identifier = book.identifier;
    if (!identifier.length) identifier = book.bookID ? [book.bookID stringValue] : @"book";
    if (book.source == GBBookSourceStandardEbooks) {
        return [@"se-" stringByAppendingString:identifier];
    }
    if (book.source == GBBookSourceCustom) {
        NSMutableString *clean = [NSMutableString string];
        for (NSUInteger i = 0; i < identifier.length && clean.length < 24; i++) {
            unichar c = [identifier characterAtIndex:i];
            if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
                [clean appendFormat:@"%C", c];
            }
        }
        if (!clean.length) clean = [NSMutableString stringWithString:@"book"];
        return [@"src-" stringByAppendingString:clean];
    }
    return identifier;
}

+ (NSString *)fileNameForBook:(GBBook *)book {
    NSString *title = [self safeTitle:book.title ?: @"Book"];
    return [NSString stringWithFormat:@"%@ - %@.epub", [self prefixForBook:book], title];
}

+ (NSString *)pathForBook:(GBBook *)book {
    return [[self booksDirectory] stringByAppendingPathComponent:[self fileNameForBook:book]];
}

+ (BOOL)isDownloaded:(GBBook *)book {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self pathForBook:book]];
}

+ (BOOL)storeDownloadedFileAtURL:(NSURL *)sourceURL forBook:(GBBook *)book error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *destination = [self pathForBook:book];

    // An EPUB is a ZIP file, so it starts with "PK". This catches an HTML error page.
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:[sourceURL path]];
    NSData *magic = handle ? [handle readDataOfLength:2] : nil;
    [handle closeFile];
    const unsigned char *magicBytes = magic.bytes;
    if (magic.length < 2 || magicBytes[0] != 'P' || magicBytes[1] != 'K') {
        if (error) {
            *error = [NSError errorWithDomain:@"OpenShelf" code:10
                userInfo:@{NSLocalizedDescriptionKey: @"The downloaded file is not a valid EPUB."}];
        }
        return NO;
    }

    if ([fm fileExistsAtPath:destination]) {
        [fm removeItemAtPath:destination error:nil];
    }
    return [fm moveItemAtURL:sourceURL toURL:[NSURL fileURLWithPath:destination] error:error];
}

+ (NSArray<NSString *> *)downloadedFiles {
    NSString *directory = [self booksDirectory];
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:nil] ?: @[];
    NSArray *epubs = [names filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary *bindings) {
            return [[obj lowercaseString] hasSuffix:@".epub"];
        }]];
    return [epubs sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (NSString *)titleForFileName:(NSString *)fileName {
    NSString *base = [fileName stringByDeletingPathExtension];
    NSRange dash = [base rangeOfString:@" - "];
    if (dash.location != NSNotFound && dash.location > 0) {
        NSString *prefix = [base substringToIndex:dash.location];
        BOOL knownPrefix = [prefix hasPrefix:@"se-"] || [prefix hasPrefix:@"src-"];
        if (!knownPrefix) {
            knownPrefix = YES;
            for (NSUInteger i = 0; i < prefix.length; i++) {
                unichar c = [prefix characterAtIndex:i];
                if (c < '0' || c > '9') { knownPrefix = NO; break; }
            }
        }
        if (knownPrefix) return [base substringFromIndex:dash.location + dash.length];
    }
    return base;
}

+ (unsigned long long)fileSizeAtPath:(NSString *)path {
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    if (!attributes) return 0;
    return [attributes fileSize];
}

+ (BOOL)deleteFileNamed:(NSString *)fileName error:(NSError **)error {
    NSString *path = [[self booksDirectory] stringByAppendingPathComponent:fileName];
    return [[NSFileManager defaultManager] removeItemAtPath:path error:error];
}

@end
