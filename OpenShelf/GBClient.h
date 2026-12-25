#import <Foundation/Foundation.h>

@class GBBook;

typedef void (^GBBooksHandler)(NSArray<GBBook *> *books, NSString *nextURL, NSError *error);
typedef void (^GBEPUBURLHandler)(NSString *epubURLString, NSError *error);

// Talks to the built-in book sources (Project Gutenberg OPDS feed and
// Standard Ebooks) and to custom OPDS sources that the user adds in Settings.
@interface GBClient : NSObject

+ (instancetype)sharedClient;

// Searches all sources and returns one merged list: Gutenberg results first,
// then Standard Ebooks, then custom sources. nextURL belongs to the Gutenberg pages.
- (NSURLSessionDataTask *)searchBooks:(NSString *)query handler:(GBBooksHandler)handler;

// Fetches one more Gutenberg page.
- (NSURLSessionDataTask *)fetchBooksAtURL:(NSString *)urlString handler:(GBBooksHandler)handler;

// Loads the home screen list: the most downloaded Gutenberg books, the most
// popular Standard Ebooks books and the first page of each custom feed.
// nextURL is always nil.
- (NSURLSessionDataTask *)fetchFeaturedBooks:(GBBooksHandler)handler;

// Fetches a Standard Ebooks book page and returns the direct EPUB link on it.
- (NSURLSessionDataTask *)resolveEPUBForStandardEbooksBook:(GBBook *)book handler:(GBEPUBURLHandler)handler;

@end
