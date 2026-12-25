#import <Foundation/Foundation.h>

@class GBBook;

typedef void (^GBBooksHandler)(NSArray<GBBook *> *books, NSString *nextURL, NSError *error);

// Talks to Gutendex (gutendex.com), a JSON interface to Project Gutenberg.
// Every book there is in the public domain.
@interface GBClient : NSObject

+ (instancetype)sharedClient;

- (NSURLSessionDataTask *)searchBooks:(NSString *)query handler:(GBBooksHandler)handler;
- (NSURLSessionDataTask *)fetchBooksAtURL:(NSString *)urlString handler:(GBBooksHandler)handler;

@end
