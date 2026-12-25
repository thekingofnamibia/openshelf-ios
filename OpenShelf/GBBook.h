#import <Foundation/Foundation.h>

// One public-domain book from the Gutendex (Project Gutenberg) API.
@interface GBBook : NSObject

@property (nonatomic, strong) NSNumber *bookID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *authors;
@property (nonatomic, copy) NSString *languages;
@property (nonatomic, copy) NSString *subjects;
@property (nonatomic, copy) NSString *coverURLString;
@property (nonatomic, copy) NSString *epubURLString;
@property (nonatomic, assign) NSInteger downloadCount;

+ (instancetype)bookWithDictionary:(NSDictionary *)dict;

@end
