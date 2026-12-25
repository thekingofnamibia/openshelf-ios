#import "SourceStore.h"

NSString *const OSSourcesDidChangeNotification = @"OSSourcesDidChangeNotification";

static NSString *const kCustomSourcesKey = @"CustomSources";
static const NSUInteger kMaxCustomSources = 25;

@implementation SourceStore

+ (NSArray<NSDictionary *> *)customSources {
    NSArray *stored = [[NSUserDefaults standardUserDefaults] arrayForKey:kCustomSourcesKey];
    NSMutableArray *clean = [NSMutableArray array];
    for (id item in stored) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        id name = item[@"name"];
        id url = item[@"url"];
        if (![name isKindOfClass:[NSString class]] || ![url isKindOfClass:[NSString class]]) continue;
        if (![(NSString *)url length]) continue;
        [clean addObject:@{@"name": name, @"url": url}];
    }
    return clean;
}

+ (BOOL)addSourceWithName:(NSString *)rawName urlString:(NSString *)rawURL error:(NSError **)error {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *urlString = [(rawURL ?: @"") stringByTrimmingCharactersInSet:spaces];
    if (!urlString.length) {
        if (error) {
            *error = [NSError errorWithDomain:@"SourceStore" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"Enter a URL for the source."}];
        }
        return NO;
    }
    if ([urlString rangeOfString:@"://"].location == NSNotFound) {
        urlString = [@"https://" stringByAppendingString:urlString];
    }
    NSURLComponents *parts = [NSURLComponents componentsWithString:urlString];
    NSString *scheme = [[parts scheme] lowercaseString];
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        if (error) {
            *error = [NSError errorWithDomain:@"SourceStore" code:2
                userInfo:@{NSLocalizedDescriptionKey: @"The URL must start with http:// or https://."}];
        }
        return NO;
    }
    if (![parts host].length) {
        if (error) {
            *error = [NSError errorWithDomain:@"SourceStore" code:3
                userInfo:@{NSLocalizedDescriptionKey: @"The URL is not valid."}];
        }
        return NO;
    }

    NSString *name = [(rawName ?: @"") stringByTrimmingCharactersInSet:spaces];
    if (!name.length) name = [parts host];
    if (name.length > 40) name = [name substringToIndex:40];

    NSArray *existing = [self customSources];
    if (existing.count >= kMaxCustomSources) {
        if (error) {
            *error = [NSError errorWithDomain:@"SourceStore" code:4
                userInfo:@{NSLocalizedDescriptionKey: @"You can add up to 25 sources."}];
        }
        return NO;
    }
    for (NSDictionary *item in existing) {
        if ([item[@"url"] caseInsensitiveCompare:urlString] == NSOrderedSame) {
            if (error) {
                *error = [NSError errorWithDomain:@"SourceStore" code:5
                    userInfo:@{NSLocalizedDescriptionKey: @"This source is already in the list."}];
            }
            return NO;
        }
    }

    NSMutableArray *updated = [existing mutableCopy];
    [updated addObject:@{@"name": [name copy], @"url": [urlString copy]}];
    [[NSUserDefaults standardUserDefaults] setObject:updated forKey:kCustomSourcesKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:OSSourcesDidChangeNotification object:nil];
    return YES;
}

+ (void)removeSourceAtIndex:(NSUInteger)index {
    NSMutableArray *updated = [[self customSources] mutableCopy];
    if (index >= updated.count) return;
    [updated removeObjectAtIndex:index];
    [[NSUserDefaults standardUserDefaults] setObject:updated forKey:kCustomSourcesKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:OSSourcesDidChangeNotification object:nil];
}

@end
