#import "GBClient.h"
#import "GBBook.h"

static NSString *const kUserAgent = @"OpenShelf/1.0 (public-domain ebook downloader for iOS)";

@implementation GBClient

+ (instancetype)sharedClient {
    static GBClient *client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[GBClient alloc] init];
    });
    return client;
}

- (NSURLSessionDataTask *)searchBooks:(NSString *)query handler:(GBBooksHandler)handler {
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://gutendex.com/books/"];
    components.queryItems = @[[NSURLQueryItem queryItemWithName:@"search" value:query]];
    return [self fetchBooksAtURL:components.URL.absoluteString handler:handler];
}

- (NSURLSessionDataTask *)fetchBooksAtURL:(NSString *)urlString handler:(GBBooksHandler)handler {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        if (handler) {
            NSError *error = [NSError errorWithDomain:@"OpenShelf" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"Bad address."}];
            dispatch_async(dispatch_get_main_queue(), ^{ handler(nil, nil, error); });
        }
        return nil;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                       timeoutInterval:30.0];
    [request setValue:kUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSArray<GBBook *> *books = nil;
            NSString *nextURL = nil;
            NSError *resultError = error;

            if (!resultError) {
                NSInteger status = 200;
                if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
                    status = [(NSHTTPURLResponse *)response statusCode];
                }
                if (status != 200) {
                    resultError = [NSError errorWithDomain:@"OpenShelf" code:status
                        userInfo:@{NSLocalizedDescriptionKey:
                            [NSString stringWithFormat:@"The book service answered with error %ld.", (long)status]}];
                } else if (!data.length) {
                    resultError = [NSError errorWithDomain:@"OpenShelf" code:2
                        userInfo:@{NSLocalizedDescriptionKey: @"The book service sent an empty answer."}];
                } else {
                    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&resultError];
                    if (![json isKindOfClass:[NSDictionary class]]) {
                        if (!resultError) {
                            resultError = [NSError errorWithDomain:@"OpenShelf" code:3
                                userInfo:@{NSLocalizedDescriptionKey: @"The book service sent an unexpected answer."}];
                        }
                    } else {
                        id results = json[@"results"];
                        NSMutableArray *parsed = [NSMutableArray array];
                        if ([results isKindOfClass:[NSArray class]]) {
                            for (id item in (NSArray *)results) {
                                GBBook *book = [GBBook bookWithDictionary:item];
                                if (book) [parsed addObject:book];
                            }
                        }
                        id next = json[@"next"];
                        if ([next isKindOfClass:[NSString class]] && [(NSString *)next length]) {
                            nextURL = next;
                        }
                        books = parsed;
                    }
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(books, nextURL, resultError);
            });
        }];
    [task resume];
    return task;
}

@end
