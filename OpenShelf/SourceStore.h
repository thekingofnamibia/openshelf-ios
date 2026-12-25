#import <Foundation/Foundation.h>

// Posted when a custom source is added or removed.
extern NSString *const OSSourcesDidChangeNotification;

// Stores the book sources that the user adds.
// Each source is a dictionary with "name" and "url".
@interface SourceStore : NSObject

+ (NSArray<NSDictionary *> *)customSources;
+ (BOOL)addSourceWithName:(NSString *)name urlString:(NSString *)urlString error:(NSError **)error;
+ (void)removeSourceAtIndex:(NSUInteger)index;

@end
