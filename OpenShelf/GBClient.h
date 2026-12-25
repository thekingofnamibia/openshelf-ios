#import <Foundation/Foundation.h>

@class GBBook;

typedef void (^GBBooksHandler)(NSArray<GBBook *> *books, NSString *nextURL, NSError *error);
typedef void (^GBEPUBURLHandler)(NSString *epubURLString, NSError *error);

// Talks to the two legal book sources:
// - Gutendex (gutendex.com), a JSON interface to Project Gutenberg.
// - Standard Ebooks (standardebooks.org), English public-domain books.
// Every book from both sources is in the public domain.
@interface GBClient : NSObject

+ (instancetype)sharedClient;

// Searches both sources and returns one merged list: Gutenberg results first,
// then Standard Ebooks. nextURL belongs to the Gutenberg pages.
- (NSURLSessionDataTask *)searchBooks:(NSString *)query handler:(GBBooksHandler)handler;

// Fetches one more Gutenberg page.
- (NSURLSessionDataTask *)fetchBooksAtURL:(NSString *)urlString handler:(GBBooksHandler)handler;

// Fetches a Standard Ebooks book page and returns the direct EPUB link on it.
- (NSURLSessionDataTask *)resolveEPUBForStandardEbooksBook:(GBBook *)book handler:(GBEPUBURLHandler)handler;

@end
