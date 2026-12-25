#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, GBBookSource) {
    GBBookSourceGutenberg = 0,
    GBBookSourceStandardEbooks = 1
};

// One book from a legal public-domain source (Project Gutenberg or Standard Ebooks).
@interface GBBook : NSObject

@property (nonatomic, assign) GBBookSource source;
// Stable id inside the source: Gutenberg number as text, or the Standard Ebooks path with "_".
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, strong) NSNumber *bookID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *authors;
@property (nonatomic, copy) NSString *languages;
@property (nonatomic, copy) NSString *subjects;
@property (nonatomic, copy) NSString *coverURLString;
// Direct EPUB link when known. Standard Ebooks books fill this in when the download starts.
@property (nonatomic, copy) NSString *epubURLString;
// Standard Ebooks book page, used to find the EPUB link on download.
@property (nonatomic, copy) NSString *bookPageURLString;
@property (nonatomic, assign) NSInteger downloadCount;

+ (instancetype)bookWithDictionary:(NSDictionary *)dict;
- (NSString *)sourceName;

@end
