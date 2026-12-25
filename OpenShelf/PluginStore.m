#import "PluginStore.h"
#import "ZipArchive.h"

NSString *const OSPluginsDidChangeNotification = @"OSPluginsDidChangeNotification";

static const unsigned long long kMaxPluginZipBytes = 50ULL * 1024ULL * 1024ULL;

static NSError *OSPluginStoreError(NSString *message) {
    return [NSError errorWithDomain:@"PluginStore" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// Splits a zip entry path into parts. Returns nil when the path has a ".." part.
static NSArray<NSString *> *OSPluginZipParts(NSString *path) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (!part.length || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."]) return nil;
        [parts addObject:part];
    }
    return parts;
}

static BOOL OSPluginZipEntryIgnored(NSString *entryPath) {
    if ([entryPath hasPrefix:@"__MACOSX/"] || [entryPath hasPrefix:@".git/"] ||
        [entryPath hasPrefix:@".github/"]) return YES;
    return [[entryPath lastPathComponent] isEqualToString:@".DS_Store"];
}

@interface PluginStore ()
+ (NSString *)sanitizedPluginBaseName:(NSString *)name;
+ (NSString *)pluginDirectoryNameFromBaseName:(NSString *)base;
+ (NSString *)pluginDirectoryNameForRootFolder:(NSString *)rootFolder suggestedName:(NSString *)suggestedName;
@end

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

+ (NSString *)suggestedPluginNameForURLString:(NSString *)urlString {
    NSString *trimmed = [(urlString ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return nil;
    if ([trimmed rangeOfString:@"://"].location == NSNotFound) {
        trimmed = [@"https://" stringByAppendingString:trimmed];
    }
    NSURLComponents *parts = [NSURLComponents componentsWithString:trimmed];
    if (!parts) return nil;
    NSMutableArray<NSString *> *components = [NSMutableArray array];
    for (NSString *component in [(parts.path ?: @"") componentsSeparatedByString:@"/"]) {
        if (component.length) [components addObject:component];
    }
    if (components.count == 0) return nil;
    NSString *name = nil;
    BOOL isZip = [components.lastObject.lowercaseString hasSuffix:@".zip"];
    if ([[parts.host lowercaseString] isEqualToString:@"github.com"] && components.count >= 2) {
        // Any GitHub link (repository, branch, archive zip, release asset) uses
        // the repository name, so ".../archive/HEAD.zip" becomes the repo name.
        name = components[1];
        if ([name.lowercaseString hasSuffix:@".zip"]) name = [name substringToIndex:name.length - 4];
    } else {
        name = components.lastObject;
        if (isZip) name = [name substringToIndex:name.length - 4];
    }
    if ([name.lowercaseString hasSuffix:@".git"]) name = [name substringToIndex:name.length - 4];
    return name.length ? name : nil;
}

+ (NSString *)sanitizedPluginBaseName:(NSString *)name {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    NSMutableString *out = [NSMutableString stringWithCapacity:name.length];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (![allowed characterIsMember:c]) c = '-';

        [out appendString:[NSString stringWithCharacters:&c length:1]];
    }
    while ([out rangeOfString:@"--"].location != NSNotFound) {
        [out replaceOccurrencesOfString:@"--" withString:@"-" options:0 range:NSMakeRange(0, out.length)];
    }
    NSString *trimmed = [out stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@".-_"]];
    return trimmed.length ? trimmed : nil;
}

+ (NSString *)pluginDirectoryNameFromBaseName:(NSString *)base {
    if (!base.length) return nil;
    if (base.length > 9 && [base.lowercaseString hasSuffix:@".koplugin"]) return base;
    NSString *directory = [base stringByAppendingString:@".koplugin"];
    return directory.length > 9 ? directory : nil;
}

+ (NSString *)pluginDirectoryNameForRootFolder:(NSString *)rootFolder suggestedName:(NSString *)suggestedName {
    NSString *folder = [self sanitizedPluginBaseName:rootFolder];
    if (folder) {
        NSRange marker = [folder.lowercaseString rangeOfString:@".koplugin"];
        if (marker.location != NSNotFound && marker.location > 0) {
            // "name.koplugin-main": a GitHub archive of a plugin repo.
            return [folder substringToIndex:marker.location + marker.length];
        }
        for (NSString *suffix in @[@"-main", @"-master"]) {
            if ([folder.lowercaseString hasSuffix:suffix] && folder.length > suffix.length) {
                folder = [folder substringToIndex:folder.length - suffix.length];
                break;
            }
        }
    }
    NSString *hint = [self pluginDirectoryNameFromBaseName:[self sanitizedPluginBaseName:suggestedName]];
    if (rootFolder.length == 0) return hint ?: @"plugin.koplugin";
    return hint ?: [self pluginDirectoryNameFromBaseName:folder] ?: @"plugin.koplugin";
}

+ (NSArray<NSString *> *)installPluginsFromZipData:(NSData *)data error:(NSError **)error {
    return [self installPluginsFromZipData:data suggestedName:nil error:error];
}

+ (NSArray<NSString *> *)installPluginsFromZipData:(NSData *)data
                                     suggestedName:(NSString *)suggestedName
                                             error:(NSError **)error {
    NSDictionary<NSString *, NSData *> *entries = [OSZipArchive entriesFromData:data error:error];
    if (!entries) return nil;

    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSData *> *> *found = [NSMutableDictionary dictionary];

    // Layout 1: one or more "<name>.koplugin" folders anywhere in the zip.
    for (NSString *entryPath in entries) {
        if (OSPluginZipEntryIgnored(entryPath)) continue;
        NSArray<NSString *> *parts = OSPluginZipParts(entryPath);
        NSInteger pluginIndex = NSNotFound;
        for (NSUInteger i = 0; i < parts.count; i++) {
            if ([parts[i].lowercaseString hasSuffix:@".koplugin"] && parts[i].length > 9) {
                pluginIndex = (NSInteger)i;
                break;
            }
        }
        if (pluginIndex == NSNotFound) continue;
        NSUInteger first = (NSUInteger)pluginIndex + 1;
        if (first >= parts.count) continue;
        NSString *pluginDir = parts[(NSUInteger)pluginIndex];
        NSString *rel = [[parts subarrayWithRange:NSMakeRange(first, parts.count - first)] componentsJoinedByString:@"/"];
        NSMutableDictionary<NSString *, NSData *> *files = found[pluginDir];
        if (!files) {
            files = [NSMutableDictionary dictionary];
            found[pluginDir] = files;
        }
        files[rel] = entries[entryPath];
    }

    // Layout 2: a single plugin whose files do not sit in a .koplugin folder:
    // main.lua at the top of the zip, or inside one top-level folder (the
    // layout of GitHub archive downloads, such as "myplugin-main/main.lua").
    if (found.count == 0) {
        BOOL hasRootMain = NO;
        for (NSString *entryPath in entries) {
            if (OSPluginZipEntryIgnored(entryPath)) continue;
            NSArray<NSString *> *parts = OSPluginZipParts(entryPath);
            if (parts.count == 1 && [parts[0] isEqualToString:@"main.lua"]) {
                hasRootMain = YES;
                break;
            }
        }
        if (hasRootMain) {
            NSMutableDictionary<NSString *, NSData *> *files = [NSMutableDictionary dictionary];
            for (NSString *entryPath in entries) {
                if (OSPluginZipEntryIgnored(entryPath)) continue;
                NSArray<NSString *> *parts = OSPluginZipParts(entryPath);
                if (!parts.count) continue;
                files[[parts componentsJoinedByString:@"/"]] = entries[entryPath];
            }
            NSString *directory = [self pluginDirectoryNameFromBaseName:[self sanitizedPluginBaseName:suggestedName]] ?: @"plugin.koplugin";
            found[directory] = files;
        } else {
            NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSData *> *> *folders = [NSMutableDictionary dictionary];
            for (NSString *entryPath in entries) {
                if (OSPluginZipEntryIgnored(entryPath)) continue;
                NSArray<NSString *> *parts = OSPluginZipParts(entryPath);
                if (parts.count < 2) continue;
                NSString *folder = parts[0];
                NSString *rel = [[parts subarrayWithRange:NSMakeRange(1, parts.count - 1)] componentsJoinedByString:@"/"];
                if ([rel isEqualToString:@".github"] || [rel hasPrefix:@".github/"]) continue;
                NSMutableDictionary<NSString *, NSData *> *files = folders[folder];
                if (!files) {
                    files = [NSMutableDictionary dictionary];
                    folders[folder] = files;
                }
                files[rel] = entries[entryPath];
            }
            for (NSString *folder in folders) {
                if (!folders[folder][@"main.lua"]) continue;
                NSString *directory = [self pluginDirectoryNameForRootFolder:folder suggestedName:suggestedName];
                if (found[directory]) {
                    NSString *base = [directory substringToIndex:directory.length - 9];
                    NSString *unique = nil;
                    NSUInteger n = 2;
                    do {
                        unique = [NSString stringWithFormat:@"%@-%lu.koplugin", base, (unsigned long)n];
                        n++;
                    } while (found[unique]);
                    directory = unique;
                }
                found[directory] = folders[folder];
            }
        }
    }

    if (found.count == 0) {
        if (error) *error = OSPluginStoreError(@"No KOReader plugin was found in the download. The zip needs a .koplugin folder, or main.lua at the top of the plugin.");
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
    [request setValue:@"OpenShelf/1.10 (public-domain ebook downloader for iOS)" forHTTPHeaderField:@"User-Agent"];

    NSString *suggestedName = [self suggestedPluginNameForURLString:urlString];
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
                installed = [self installPluginsFromZipData:data suggestedName:suggestedName error:&failure];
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
