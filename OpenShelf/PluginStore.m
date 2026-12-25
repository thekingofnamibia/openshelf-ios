#import "PluginStore.h"
#import "ZipArchive.h"

NSString *const OSPluginsDidChangeNotification = @"OSPluginsDidChangeNotification";

static const unsigned long long kMaxPluginZipBytes = 50ULL * 1024ULL * 1024ULL;

static NSError *OSPluginStoreError(NSString *message) {
    return [NSError errorWithDomain:@"PluginStore" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation PluginStore

+ (NSString *)pluginsDirectory {
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *documents = docs.firstObject ?: NSHomeDirectory();
    NSString *directory = [documents stringByAppendingPathComponent:@"Plugins"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return directory;
}

+ (NSArray<NSString *> *)installedPluginDirectoryNames {
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self pluginsDirectory] error:nil] ?: @[];
    NSMutableArray *plugins = [NSMutableArray array];
    for (NSString *name in names) {
        if ([name.lowercaseString hasSuffix:@".koplugin"] && name.length > 9) {
            [plugins addObject:name];
        }
    }
    return [plugins sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (NSString *)pathForPluginDirectoryName:(NSString *)directoryName {
    return [[self pluginsDirectory] stringByAppendingPathComponent:directoryName];
}

+ (NSString *)archiveURLStringForURLString:(NSString *)urlString error:(NSError **)error {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *trimmed = [(urlString ?: @"") stringByTrimmingCharactersInSet:spaces];
    if (!trimmed.length) {
        if (error) *error = OSPluginStoreError(@"Enter a link to a GitHub plugin or a .zip file.");
        return nil;
    }
    if ([trimmed rangeOfString:@"://"].location == NSNotFound) {
        trimmed = [@"https://" stringByAppendingString:trimmed];
    }
    NSURLComponents *parts = [NSURLComponents componentsWithString:trimmed];
    NSString *scheme = [[parts scheme] lowercaseString];
    if ((![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) || ![parts host].length) {
        if (error) *error = OSPluginStoreError(@"The link is not valid.");
        return nil;
    }
    NSString *path = parts.path ?: @"";
    if ([path.lowercaseString hasSuffix:@".zip"]) {
        return trimmed;
    }
    if ([[parts host].lowercaseString isEqualToString:@"github.com"]) {
        NSMutableArray<NSString *> *components = [NSMutableArray array];
        for (NSString *component in [path componentsSeparatedByString:@"/"]) {
            if (component.length) [components addObject:component];
        }
        if (components.count >= 2) {
            NSString *owner = components[0];
            NSString *repo = components[1];
            if ([repo.lowercaseString hasSuffix:@".git"]) {
                repo = [repo substringToIndex:repo.length - 4];
            }
            if (components.count == 2) {
                return [NSString stringWithFormat:@"https://github.com/%@/%@/archive/HEAD.zip", owner, repo];
            }
            if (components.count >= 4 && [components[2] isEqualToString:@"tree"]) {
                NSString *branch = components[3];
                return [NSString stringWithFormat:@"https://github.com/%@/%@/archive/refs/heads/%@.zip", owner, repo, branch];
            }
        }
    }
    if (error) {
        *error = OSPluginStoreError(@"Enter a link to a GitHub repository (https://github.com/user/repo) or to a .zip file.");
    }
    return nil;
}

+ (NSArray<NSString *> *)installPluginsFromZipData:(NSData *)data error:(NSError **)error {
    NSDictionary<NSString *, NSData *> *entries = [OSZipArchive entriesFromData:data error:error];
    if (!entries) return nil;

    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSData *> *> *found = [NSMutableDictionary dictionary];
    for (NSString *entryPath in entries) {
        if ([entryPath hasPrefix:@"__MACOSX/"] || [entryPath hasPrefix:@".git/"]) continue;
        NSArray<NSString *> *parts = [entryPath componentsSeparatedByString:@"/"];
        NSInteger pluginIndex = NSNotFound;
        for (NSUInteger i = 0; i < parts.count; i++) {
            if ([parts[i].lowercaseString hasSuffix:@".koplugin"] && parts[i].length > 9) {
                pluginIndex = (NSInteger)i;
                break;
            }
        }
        if (pluginIndex == NSNotFound) continue;
        NSString *pluginDir = parts[(NSUInteger)pluginIndex];
        NSMutableArray<NSString *> *relParts = [NSMutableArray array];
        BOOL bad = NO;
        for (NSUInteger i = (NSUInteger)pluginIndex + 1; i < parts.count; i++) {
            if (!parts[i].length) continue;
            if ([parts[i] isEqualToString:@".."] || [parts[i] isEqualToString:@"."]) {
                bad = YES;
                break;
            }
            [relParts addObject:parts[i]];
        }
        if (bad || relParts.count == 0) continue;
        NSString *rel = [relParts componentsJoinedByString:@"/"];
        NSMutableDictionary<NSString *, NSData *> *files = found[pluginDir];
        if (!files) {
            files = [NSMutableDictionary dictionary];
            found[pluginDir] = files;
        }
        files[rel] = entries[entryPath];
    }

    if (found.count == 0) {
        if (error) *error = OSPluginStoreError(@"No .koplugin folder was found in the download. Check that the link points to a KOReader plugin.");
        return nil;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *installed = [NSMutableArray array];
    NSError *lastError = nil;
    for (NSString *pluginDir in found) {
        NSDictionary<NSString *, NSData *> *files = found[pluginDir];
        if (!files[@"main.lua"]) {
            lastError = OSPluginStoreError([NSString stringWithFormat:@"%@ has no main.lua file.", pluginDir]);
            continue;
        }
        NSString *destination = [[self pluginsDirectory] stringByAppendingPathComponent:pluginDir];
        [fm removeItemAtPath:destination error:nil];
        [fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:nil];
        BOOL ok = YES;
        for (NSString *rel in files) {
            NSString *filePath = [destination stringByAppendingPathComponent:rel];
            [fm createDirectoryAtPath:[filePath stringByDeletingLastPathComponent]
          withIntermediateDirectories:YES attributes:nil error:nil];
            if (![files[rel] writeToFile:filePath atomically:YES]) {
                ok = NO;
                lastError = OSPluginStoreError([NSString stringWithFormat:@"%@ could not be saved.", rel]);
            }
        }
        if (ok) [installed addObject:pluginDir];
    }

    if (installed.count == 0) {
        if (error) *error = lastError ?: OSPluginStoreError(@"The plugin could not be installed.");
        return nil;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:OSPluginsDidChangeNotification object:nil];
    return [installed sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (NSURLSessionDataTask *)installPluginFromURLString:(NSString *)urlString
                                          completion:(void (^)(NSArray<NSString *> *installed, NSError *error))completion {
    NSError *error = nil;
    NSString *archive = [self archiveURLStringForURLString:urlString error:&error];
    NSURL *url = archive ? [NSURL URLWithString:archive] : nil;
    if (!url) {
        if (!error) error = OSPluginStoreError(@"The link is not valid.");
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
        return nil;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:60.0];
    [request setValue:@"OpenShelf/1.8 (public-domain ebook downloader for iOS)" forHTTPHeaderField:@"User-Agent"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *failure) {
            NSArray<NSString *> *installed = nil;
            if (!failure && [response isKindOfClass:[NSHTTPURLResponse class]]) {
                NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                if (status != 200) {
                    failure = OSPluginStoreError([NSString stringWithFormat:@"The server answered with error %ld.", (long)status]);
                }
            }
            if (!failure && data.length > kMaxPluginZipBytes) {
                failure = OSPluginStoreError(@"The plugin file is too large.");
            }
            if (!failure && !data.length) {
                failure = OSPluginStoreError(@"The download was empty.");
            }
            if (!failure) {
                installed = [self installPluginsFromZipData:data error:&failure];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(installed, failure);
            });
        }];
    [task resume];
    return task;
}

+ (void)removePluginWithDirectoryName:(NSString *)directoryName {
    if (!directoryName.length || [directoryName rangeOfString:@"/"].location != NSNotFound ||
        ![directoryName.lowercaseString hasSuffix:@".koplugin"]) return;
    [[NSFileManager defaultManager] removeItemAtPath:[self pathForPluginDirectoryName:directoryName] error:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:OSPluginsDidChangeNotification object:nil];
}

@end
