#import <Foundation/Foundation.h>

// Reads a ZIP file (for example a GitHub archive) into memory.
// Supports stored and deflated entries. ZIP64 is not supported.
@interface OSZipArchive : NSObject

// Returns a dictionary of file path to file data. Folder entries are skipped.
+ (NSDictionary<NSString *, NSData *> *)entriesFromData:(NSData *)data error:(NSError **)error;

@end
