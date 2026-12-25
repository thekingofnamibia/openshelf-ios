#import <Foundation/Foundation.h>

@class GBBook;

// Files live in <Documents>/Books. Each file is named "<book id> - <title>.epub".
@interface DownloadStore : NSObject

+ (NSString *)booksDirectory;
+ (NSString *)fileNameForBook:(GBBook *)book;
+ (NSString *)pathForBook:(GBBook *)book;
+ (BOOL)isDownloaded:(GBBook *)book;

// Moves a freshly downloaded temp file into Documents/Books. It checks that
// the file really is an EPUB (a ZIP archive) before it is kept.
+ (BOOL)storeDownloadedFileAtURL:(NSURL *)sourceURL forBook:(GBBook *)book error:(NSError **)error;

// File names (not full paths) of all downloaded books, sorted by name.
+ (NSArray<NSString *> *)downloadedFiles;
+ (NSString *)titleForFileName:(NSString *)fileName;
+ (unsigned long long)fileSizeAtPath:(NSString *)path;
+ (BOOL)deleteFileNamed:(NSString *)fileName error:(NSError **)error;

@end
