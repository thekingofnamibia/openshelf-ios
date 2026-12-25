#import <Foundation/Foundation.h>

@interface EPUBChapter : NSObject

@property (nonatomic, assign) NSInteger index;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *filePath;

@end

@interface EPUBBook : NSObject

@property (nonatomic, copy) NSString *title;
// Folder with the unpacked EPUB files (inside the app cache).
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, strong) NSArray<EPUBChapter *> *chapters;

@end

// Opens an EPUB file: unpacks the ZIP, reads the package (OPF) and returns the
// chapters in reading order. Synchronous; call it on a background queue.
@interface EPUBReader : NSObject

+ (EPUBBook *)openEPUBAtPath:(NSString *)epubPath error:(NSError **)error;

@end
