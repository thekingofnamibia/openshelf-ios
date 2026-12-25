#import "LuaEngine.h"
#import "Lua/lua.h"
#import "Lua/lauxlib.h"
#import "Lua/lualib.h"
#import <CommonCrypto/CommonDigest.h>
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif

static NSString *const kLuaEngineUserAgent = @"OpenShelf/1.10 (public-domain ebook downloader for iOS)";

@interface LuaEngine ()
@property (nonatomic, copy, readwrite) NSString *pluginName;
@property (nonatomic, copy, readwrite) NSString *pluginDirectory;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *pluginDescription;
@property (nonatomic, assign) NSInteger topMenuID;
@property (nonatomic, assign) BOOL loaded;
// UI bridge (blocking calls from the plugin queue).
- (void)os_presentMessageWithTitle:(NSString *)title text:(NSString *)text;
- (BOOL)os_presentConfirmWithTitle:(NSString *)title text:(NSString *)text
                            okText:(NSString *)okText cancelText:(NSString *)cancelText;
- (NSString *)os_presentInputWithTitle:(NSString *)title text:(NSString *)text
                               initial:(NSString *)initial hint:(NSString *)hint;
- (NSInteger)os_presentButtonsWithTitle:(NSString *)title text:(NSString *)text
                                 labels:(NSArray<NSString *> *)labels;
@end

@implementation LuaEngine {
    lua_State *_L;
}

#pragma mark - Sandbox paths

static NSString *OSPluginDocumentsDirectory(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSHomeDirectory();
}

static NSString *OSPluginDataDirectory(void) {
    NSString *directory = [OSPluginDocumentsDirectory() stringByAppendingPathComponent:@"PluginData"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return directory;
}

static NSString *OSPluginBooksDirectory(void) {
    NSString *directory = [OSPluginDocumentsDirectory() stringByAppendingPathComponent:@"Books"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return directory;
}

#pragma mark - Bridge helpers

static LuaEngine *OSLuaEngineFromUpvalue(lua_State *L) {
    return (__bridge LuaEngine *)lua_touserdata(L, lua_upvalueindex(1));
}

static NSString *OSLuaString(lua_State *L, int index, NSString *fallback) {
    size_t len = 0;
    const char *s = lua_tolstring(L, index, &len);
    if (!s) return fallback;
    NSString *string = [[NSString alloc] initWithBytes:s length:len encoding:NSUTF8StringEncoding];
    return string ?: fallback;
}

static void OSRegisterBridge(lua_State *L, const char *name, lua_CFunction fn, LuaEngine *engine) {
    lua_pushlightuserdata(L, (__bridge void *)engine);
    lua_pushcclosure(L, fn, 1);
    lua_setglobal(L, name);
}

#pragma mark - Bridge functions

static int OSBridgeLog(lua_State *L) {
    NSString *level = OSLuaString(L, 1, @"info");
    NSString *message = OSLuaString(L, 2, @"");
    NSLog(@"[plugin][%@] %@", level, message);
    return 0;
}

static int OSBridgePaths(lua_State *L) {
    lua_newtable(L);
    lua_pushstring(L, OSLuaEngineFromUpvalue(L).pluginDirectory.UTF8String);
    lua_setfield(L, -2, "plugin_dir");
    lua_pushstring(L, OSPluginDataDirectory().UTF8String);
    lua_setfield(L, -2, "data_dir");
    lua_pushstring(L, OSPluginBooksDirectory().UTF8String);
    lua_setfield(L, -2, "books_dir");
    lua_pushstring(L, OSPluginDocumentsDirectory().UTF8String);
    lua_setfield(L, -2, "home_dir");
    return 1;
}

static int OSBridgeStat(lua_State *L) {
    NSString *path = OSLuaString(L, 1, nil);
    NSDictionary *attributes = path ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] : nil;
    if (!attributes) {
        lua_pushnil(L);
        return 1;
    }
    lua_newtable(L);
    BOOL isDir = [attributes[NSFileType] isEqualToString:NSFileTypeDirectory];
    lua_pushstring(L, isDir ? "directory" : "file");
    lua_setfield(L, -2, "mode");
    lua_pushnumber(L, [attributes[NSFileSize] doubleValue]);
    lua_setfield(L, -2, "size");
    double modified = [attributes[NSFileModificationDate] timeIntervalSince1970];
    lua_pushnumber(L, modified);
    lua_setfield(L, -2, "modification");
    lua_pushnumber(L, modified);
    lua_setfield(L, -2, "access");
    lua_pushnumber(L, modified);
    lua_setfield(L, -2, "change");
    return 1;
}

static int OSBridgeDir(lua_State *L) {
    NSString *path = OSLuaString(L, 1, nil);
    NSArray *names = path ? [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil] : nil;
    if (!names) {
        lua_pushnil(L);
        return 1;
    }
    lua_newtable(L);
    int i = 1;
    for (NSString *name in names) {
        lua_pushstring(L, name.UTF8String);
        lua_rawseti(L, -2, i++);
    }
    return 1;
}

static int OSBridgeMkdir(lua_State *L) {
    NSString *path = OSLuaString(L, 1, nil);
    BOOL ok = path ? [[NSFileManager defaultManager] createDirectoryAtPath:path
                                                   withIntermediateDirectories:YES
                                                                    attributes:nil
                                                                         error:nil] : NO;
    lua_pushboolean(L, ok ? 1 : 0);
    return 1;
}

static int OSBridgeOnline(lua_State *L) {
    lua_pushboolean(L, 1);
    return 1;
}

static int OSBridgeScreenSize(lua_State *L) {
    double width = 600.0, height = 800.0, dpi = 167.0;
#if TARGET_OS_IPHONE
    UIScreen *screen = [UIScreen mainScreen];
    CGRect bounds = screen.bounds;
    CGFloat scale = screen.nativeScale > 0 ? screen.nativeScale : screen.scale;
    if (bounds.size.width > 0 && bounds.size.height > 0 && scale > 0) {
        width = bounds.size.width * scale;
        height = bounds.size.height * scale;
        if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) {
            dpi = 264.0;
        } else if (scale >= 2.5) {
            dpi = 460.0;
        } else if (scale >= 1.5) {
            dpi = 326.0;
        } else {
            dpi = 163.0;
        }
    }
#endif
    lua_pushnumber(L, width);
    lua_pushnumber(L, height);
    lua_pushnumber(L, dpi);
    return 3;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int OSBridgeHash(lua_State *L) {
    NSString *algo = OSLuaString(L, 1, @"");
    size_t length = 0;
    const char *data = luaL_optlstring(L, 2, "", &length);
    unsigned char digest[CC_SHA512_DIGEST_LENGTH];
    size_t digestLength = 0;
    if ([algo isEqualToString:@"md5"]) {
        CC_MD5(data, (CC_LONG)length, digest);
        digestLength = CC_MD5_DIGEST_LENGTH;
    } else if ([algo isEqualToString:@"sha1"]) {
        CC_SHA1(data, (CC_LONG)length, digest);
        digestLength = CC_SHA1_DIGEST_LENGTH;
    } else if ([algo isEqualToString:@"sha224"]) {
        CC_SHA224(data, (CC_LONG)length, digest);
        digestLength = CC_SHA224_DIGEST_LENGTH;
    } else if ([algo isEqualToString:@"sha256"]) {
        CC_SHA256(data, (CC_LONG)length, digest);
        digestLength = CC_SHA256_DIGEST_LENGTH;
    } else if ([algo isEqualToString:@"sha384"]) {
        CC_SHA384(data, (CC_LONG)length, digest);
        digestLength = CC_SHA384_DIGEST_LENGTH;
    } else if ([algo isEqualToString:@"sha512"]) {
        CC_SHA512(data, (CC_LONG)length, digest);
        digestLength = CC_SHA512_DIGEST_LENGTH;
    } else {
        lua_pushnil(L);
        lua_pushstring(L, "Unknown hash name.");
        return 2;
    }
    lua_pushlstring(L, (const char *)digest, digestLength);
    return 1;
}
#pragma clang diagnostic pop

static int OSBridgeSleep(lua_State *L) {
    double seconds = luaL_optnumber(L, 1, 0);
    if (seconds > 0) [NSThread sleepForTimeInterval:MIN(seconds, 10.0)];
    return 0;
}

static NSString *OSPluginSafeTitle(NSString *title) {
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n\r\t"];
    NSString *safe = [[(title ?: @"") componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@" "];
    NSArray *parts = [safe componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    safe = [[parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
    if (safe.length > 80) safe = [[safe substringToIndex:80] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!safe.length) safe = @"Book";
    return safe;
}

static int OSBridgeSaveBook(lua_State *L) {
    NSString *source = OSLuaString(L, 1, nil);
    NSString *title = OSLuaString(L, 2, @"Book");
    NSFileManager *fm = [NSFileManager defaultManager];
    NSData *magic = nil;
    NSFileHandle *handle = source ? [NSFileHandle fileHandleForReadingAtPath:source] : nil;
    if (handle) {
        magic = [handle readDataOfLength:2];
        [handle closeFile];
    }
    const unsigned char *bytes = magic.bytes;
    if (magic.length < 2 || bytes[0] != 'P' || bytes[1] != 'K') {
        lua_pushnil(L);
        lua_pushstring(L, "The file is not an EPUB.");
        return 2;
    }
    NSString *books = OSPluginBooksDirectory();
    NSString *base = OSPluginSafeTitle(title);
    NSString *fileName = [base stringByAppendingPathExtension:@"epub"];
    NSString *destination = [books stringByAppendingPathComponent:fileName];
    NSInteger counter = 2;
    while ([fm fileExistsAtPath:destination]) {
        fileName = [[NSString stringWithFormat:@"%@ %ld", base, (long)counter] stringByAppendingPathExtension:@"epub"];
        destination = [books stringByAppendingPathComponent:fileName];
        counter++;
    }
    NSError *error = nil;
    if (![fm copyItemAtPath:source toPath:destination error:&error]) {
        lua_pushnil(L);
        lua_pushstring(L, (error.localizedDescription ?: @"The book could not be saved.").UTF8String);
        return 2;
    }
    lua_pushstring(L, destination.UTF8String);
    return 1;
}

static int OSBridgeHttp(lua_State *L) {
    NSString *urlString = OSLuaString(L, 1, @"");
    NSString *method = OSLuaString(L, 2, @"GET");
    size_t bodyLen = 0;
    const char *bodyBytes = luaL_optlstring(L, 3, "", &bodyLen);
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        lua_pushnil(L);
        lua_pushstring(L, "The URL is not valid.");
        return 2;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:60.0];
    request.HTTPMethod = method.length ? method : @"GET";
    if (bodyLen > 0) request.HTTPBody = [NSData dataWithBytes:bodyBytes length:bodyLen];
    [request setValue:kLuaEngineUserAgent forHTTPHeaderField:@"User-Agent"];
    if (lua_istable(L, 4)) {
        lua_pushnil(L);
        while (lua_next(L, 4) != 0) {
            NSString *key = OSLuaString(L, -2, nil);
            NSString *value = OSLuaString(L, -1, nil);
            if (key && value) [request setValue:value forHTTPHeaderField:key];
            lua_pop(L, 1);
        }
    }

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSData *responseData = nil;
    __block NSError *responseError = nil;
    __block NSInteger statusCode = 0;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            responseData = data;
            responseError = error;
            if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
                statusCode = [(NSHTTPURLResponse *)response statusCode];
            }
            dispatch_semaphore_signal(semaphore);
        }] resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);

    if (responseError) {
        lua_pushnil(L);
        lua_pushstring(L, (responseError.localizedDescription ?: @"The download failed.").UTF8String);
        return 2;
    }
    if (statusCode < 200 || statusCode >= 300) {
        lua_pushnil(L);
        lua_pushstring(L, [[NSString stringWithFormat:@"The server answered with error %ld.", (long)statusCode] UTF8String]);
        return 2;
    }
    lua_pushinteger(L, (lua_Integer)statusCode);
    lua_pushlstring(L, responseData.bytes ? (const char *)responseData.bytes : "", responseData.length);
    return 2;
}

static int OSBridgeMessage(lua_State *L) {
    LuaEngine *engine = OSLuaEngineFromUpvalue(L);
    [engine os_presentMessageWithTitle:OSLuaString(L, 1, @"") text:OSLuaString(L, 2, @"")];
    return 0;
}

static int OSBridgeConfirm(lua_State *L) {
    LuaEngine *engine = OSLuaEngineFromUpvalue(L);
    BOOL ok = [engine os_presentConfirmWithTitle:OSLuaString(L, 1, @"")
                                            text:OSLuaString(L, 2, @"")
                                          okText:OSLuaString(L, 3, @"OK")
                                      cancelText:OSLuaString(L, 4, @"Cancel")];
    lua_pushboolean(L, ok ? 1 : 0);
    return 1;
}

static int OSBridgeInput(lua_State *L) {
    LuaEngine *engine = OSLuaEngineFromUpvalue(L);
    NSString *result = [engine os_presentInputWithTitle:OSLuaString(L, 1, @"")
                                                   text:OSLuaString(L, 2, @"")
                                                initial:OSLuaString(L, 3, @"")
                                                   hint:OSLuaString(L, 4, @"")];
    if (result == nil) {
        lua_pushnil(L);
    } else {
        lua_pushstring(L, result.UTF8String);
    }
    return 1;
}

static int OSBridgeButtons(lua_State *L) {
    LuaEngine *engine = OSLuaEngineFromUpvalue(L);
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    if (lua_istable(L, 3)) {
        lua_Integer count = (lua_Integer)lua_objlen(L, 3);
        for (lua_Integer i = 1; i <= count; i++) {
            lua_rawgeti(L, 3, i);
            NSString *label = OSLuaString(L, -1, @"?");
            [labels addObject:label ?: @"?"];
            lua_pop(L, 1);
        }
    }
    NSInteger choice = [engine os_presentButtonsWithTitle:OSLuaString(L, 1, @"")
                                                     text:OSLuaString(L, 2, @"")
                                                   labels:labels];
    if (choice > 0) {
        lua_pushinteger(L, (lua_Integer)choice);
    } else {
        lua_pushnil(L);
    }
    return 1;
}

#pragma mark - UI bridge

#if TARGET_OS_IPHONE
static UIViewController *OSPluginTopViewController(void) {
    UIViewController *controller = [UIApplication sharedApplication].keyWindow.rootViewController;
    while (controller) {
        if (controller.presentedViewController &&
            ![controller.presentedViewController isKindOfClass:[UIAlertController class]]) {
            controller = controller.presentedViewController;
        } else if ([controller isKindOfClass:[UITabBarController class]] &&
                   [(UITabBarController *)controller selectedViewController]) {
            controller = [(UITabBarController *)controller selectedViewController];
        } else if ([controller isKindOfClass:[UINavigationController class]] &&
                   [(UINavigationController *)controller topViewController]) {
            controller = [(UINavigationController *)controller topViewController];
        } else {
            break;
        }
    }
    return controller;
}

static void OSSignalAfterDismiss(dispatch_semaphore_t semaphore) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        dispatch_semaphore_signal(semaphore);
    });
}

static UIAlertController *OSPluginAlert(NSString *title, NSString *text) {
    return [UIAlertController alertControllerWithTitle:(title.length ? title : nil)
                                               message:(text.length ? text : nil)
                                        preferredStyle:UIAlertControllerStyleAlert];
}
#endif

- (void)os_presentMessageWithTitle:(NSString *)title text:(NSString *)text {
#if TARGET_OS_IPHONE
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = OSPluginTopViewController();
        if (!host) {
            dispatch_semaphore_signal(semaphore);
            return;
        }
        UIAlertController *alert = OSPluginAlert(title, text);
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { OSSignalAfterDismiss(semaphore); }]];
        [host presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
#else
    NSLog(@"[plugin alert] %@\n%@", title, text);
#endif
}

- (BOOL)os_presentConfirmWithTitle:(NSString *)title text:(NSString *)text
                            okText:(NSString *)okText cancelText:(NSString *)cancelText {
#if TARGET_OS_IPHONE
    __block BOOL result = NO;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = OSPluginTopViewController();
        if (!host) {
            dispatch_semaphore_signal(semaphore);
            return;
        }
        UIAlertController *alert = OSPluginAlert(title, text);
        [alert addAction:[UIAlertAction actionWithTitle:(okText.length ? okText : @"OK")
            style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                result = YES;
                OSSignalAfterDismiss(semaphore);
            }]];
        [alert addAction:[UIAlertAction actionWithTitle:(cancelText.length ? cancelText : @"Cancel")
            style:UIAlertActionStyleCancel
            handler:^(UIAlertAction *action) {
                result = NO;
                OSSignalAfterDismiss(semaphore);
            }]];
        [host presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return result;
#else
    return YES;
#endif
}

- (NSString *)os_presentInputWithTitle:(NSString *)title text:(NSString *)text
                               initial:(NSString *)initial hint:(NSString *)hint {
#if TARGET_OS_IPHONE
    __block NSString *result = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = OSPluginTopViewController();
        if (!host) {
            dispatch_semaphore_signal(semaphore);
            return;
        }
        UIAlertController *alert = OSPluginAlert(title, text);
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.text = initial;
            field.placeholder = hint;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel
            handler:^(UIAlertAction *action) { OSSignalAfterDismiss(semaphore); }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                result = [alert.textFields.firstObject.text copy];
                OSSignalAfterDismiss(semaphore);
            }]];
        [host presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return result;
#else
    return @"test input";
#endif
}

- (NSInteger)os_presentButtonsWithTitle:(NSString *)title text:(NSString *)text
                                 labels:(NSArray<NSString *> *)labels {
#if TARGET_OS_IPHONE
    if (!labels.count) return 0;
    __block NSInteger selected = 0;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = OSPluginTopViewController();
        if (!host) {
            dispatch_semaphore_signal(semaphore);
            return;
        }
        UIAlertController *alert = OSPluginAlert(title, text);
        [labels enumerateObjectsUsingBlock:^(NSString *label, NSUInteger index, BOOL *stop) {
            [alert addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *action) {
                    selected = (NSInteger)index + 1;
                    OSSignalAfterDismiss(semaphore);
                }]];
        }];
        [host presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return selected;
#else
    return labels.count ? 1 : 0;
#endif
}

#pragma mark - Lua values

static id OSLuaObject(lua_State *L, int index) {
    if (index < 0) index = lua_gettop(L) + index + 1;
    switch (lua_type(L, index)) {
        case LUA_TSTRING: {
            size_t len = 0;
            const char *s = lua_tolstring(L, index, &len);
            NSString *string = [[NSString alloc] initWithBytes:s length:len encoding:NSUTF8StringEncoding];
            return string ?: @"";
        }
        case LUA_TNUMBER:
            return @(lua_tonumber(L, index));
        case LUA_TBOOLEAN:
            return @(lua_toboolean(L, index) ? YES : NO);
        case LUA_TTABLE: {
            NSMutableArray *array = [NSMutableArray array];
            NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
            BOOL hasStringKey = NO;
            lua_pushnil(L);
            while (lua_next(L, index) != 0) {
                if (lua_type(L, -2) == LUA_TNUMBER) {
                    [array addObject:OSLuaObject(L, -1)];
                } else {
                    hasStringKey = YES;
                    NSString *key = OSLuaString(L, -2, nil);
                    if (key) {
                        id value = OSLuaObject(L, -1);
                        if (value) dictionary[key] = value;
                    }
                }
                lua_pop(L, 1);
            }
            if (hasStringKey) return dictionary;
            return array;
        }
        default:
            return [NSNull null];
    }
}

#pragma mark - Engine

- (instancetype)initWithPluginDirectory:(NSString *)pluginDirectory {
    self = [super init];
    if (self) {
        _pluginDirectory = [pluginDirectory copy];
        NSString *folder = [pluginDirectory lastPathComponent] ?: @"plugin.koplugin";
        _pluginName = [[folder stringByDeletingPathExtension] copy];
        _queue = dispatch_queue_create("com.openshelf.plugin", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    if (_L) {
        lua_close(_L);
        _L = NULL;
    }
}

// Calls the function below the nargs arguments on the stack.
- (BOOL)pcallWithNArgs:(int)nargs nresults:(int)nresults error:(NSString **)error {
    lua_State *L = _L;
    // Number of stack items below the function that is called.
    int prefix = lua_gettop(L) - nargs - 1;
    lua_getglobal(L, "debug");
    lua_getfield(L, -1, "traceback");
    lua_remove(L, -2);
    // Lua 5.1 takes the called function from the top of the stack, so the
    // error handler must be moved below the function and its arguments.
    lua_insert(L, prefix + 1);
    int status = lua_pcall(L, nargs, nresults, prefix + 1);
    if (status != 0) {
        if (error) {
            const char *message = lua_tostring(L, -1);
            *error = message ? ([NSString stringWithUTF8String:message] ?: @"Unknown Lua error.") : @"Unknown Lua error.";
        }
        lua_settop(L, prefix);
        return NO;
    }
    // lua_pcall removed the function and its arguments, so the error handler
    // is now directly above the items that were on the stack before the call.
    lua_remove(L, prefix + 1);
    return YES;
}

- (NSString *)globalString:(const char *)name {
    lua_getglobal(_L, name);
    NSString *value = OSLuaString(_L, -1, nil);
    lua_pop(_L, 1);
    return value;
}

- (NSInteger)globalInteger:(const char *)name {
    lua_getglobal(_L, name);
    NSInteger value = lua_isnumber(_L, -1) ? (NSInteger)lua_tointeger(_L, -1) : 0;
    lua_pop(_L, 1);
    return value;
}

- (BOOL)loadLockedWithError:(NSString **)error {
    if (self.loaded) return YES;
    if (_L) {
        lua_close(_L);
        _L = NULL;
    }
    lua_State *L = luaL_newstate();
    if (!L) {
        if (error) *error = @"The Lua runtime could not start.";
        return NO;
    }
    _L = L;
    luaL_openlibs(L);

    NSString *directory = self.pluginDirectory;
    lua_getglobal(L, "package");
    lua_getfield(L, -1, "path");
    const char *originalPath = lua_tostring(L, -1);
    NSString *path = [NSString stringWithFormat:@"%@/?.lua;%@/?/init.lua;%s",
                      directory, directory, originalPath ?: ""];
    lua_pop(L, 1);
    lua_pushstring(L, path.UTF8String);
    lua_setfield(L, -2, "path");
    lua_pushstring(L, "");
    lua_setfield(L, -2, "cpath");
    lua_pop(L, 1);

    OSRegisterBridge(L, "os_bridge_log", OSBridgeLog, self);
    OSRegisterBridge(L, "os_bridge_paths", OSBridgePaths, self);
    OSRegisterBridge(L, "os_bridge_stat", OSBridgeStat, self);
    OSRegisterBridge(L, "os_bridge_dir", OSBridgeDir, self);
    OSRegisterBridge(L, "os_bridge_screen_size", OSBridgeScreenSize, self);
    OSRegisterBridge(L, "os_bridge_hash", OSBridgeHash, self);
    OSRegisterBridge(L, "os_bridge_mkdir", OSBridgeMkdir, self);
    OSRegisterBridge(L, "os_bridge_online", OSBridgeOnline, self);
    OSRegisterBridge(L, "os_bridge_sleep", OSBridgeSleep, self);
    OSRegisterBridge(L, "os_bridge_save_book", OSBridgeSaveBook, self);
    OSRegisterBridge(L, "os_bridge_http", OSBridgeHttp, self);
    OSRegisterBridge(L, "os_bridge_message", OSBridgeMessage, self);
    OSRegisterBridge(L, "os_bridge_confirm", OSBridgeConfirm, self);
    OSRegisterBridge(L, "os_bridge_input", OSBridgeInput, self);
    OSRegisterBridge(L, "os_bridge_buttons", OSBridgeButtons, self);

    NSString *compatPath = [[NSBundle mainBundle] pathForResource:@"koreader" ofType:@"lua"];
    if (!compatPath.length) {
        if (error) *error = @"koreader.lua is missing from the app bundle.";
        lua_close(L);
        _L = NULL;
        return NO;
    }
    if (luaL_loadfile(L, compatPath.UTF8String) != 0) {
        if (error) *error = OSLuaString(L, -1, @"koreader.lua could not be loaded.");
        lua_close(L);
        _L = NULL;
        return NO;
    }
    if (![self pcallWithNArgs:0 nresults:0 error:error]) {
        if (error) *error = [NSString stringWithFormat:@"koreader.lua failed: %@", *error ?: @"Unknown error."];
        lua_close(L);
        _L = NULL;
        return NO;
    }

    lua_getglobal(L, "OS_Prepare");
    lua_pushstring(L, directory.UTF8String);
    lua_pushstring(L, self.pluginName.UTF8String);
    if (![self pcallWithNArgs:2 nresults:2 error:error]) {
        lua_close(L);
        _L = NULL;
        return NO;
    }
    BOOL ok = lua_toboolean(L, -2) ? YES : NO;
    if (!ok) {
        if (error) *error = OSLuaString(L, -1, @"The plugin could not load.");
        lua_pop(L, 2);
        lua_close(L);
        _L = NULL;
        return NO;
    }
    lua_pop(L, 2);

    self.displayName = [self globalString:"OS_META_FULLNAME"] ?: self.pluginName;
    self.pluginDescription = [self globalString:"OS_META_DESCRIPTION"] ?: @"";
    self.topMenuID = [self globalInteger:"OS_TopMenuID"];
    self.loaded = YES;
    return YES;
}

- (NSArray<NSDictionary *> *)menuByIDLocked:(NSInteger)tableID error:(NSString **)error {
    if (!self.loaded) {
        if (error) *error = @"The plugin is not loaded.";
        return nil;
    }
    lua_State *L = _L;
    lua_getglobal(L, "OS_MenuByID");
    lua_pushnumber(L, (lua_Number)tableID);
    if (![self pcallWithNArgs:1 nresults:1 error:error]) return nil;
    id result = OSLuaObject(L, -1);
    lua_pop(L, 1);
    if (![result isKindOfClass:[NSArray class]]) return @[];
    return (NSArray<NSDictionary *> *)result;
}

- (void)loadWithCompletion:(void (^)(NSString *, NSString *, NSInteger, NSString *))completion {
    dispatch_async(self.queue, ^{
        NSString *error = nil;
        if (![self loadLockedWithError:&error]) {
            NSString *message = error ?: @"The plugin could not load.";
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, nil, 0, message);
            });
            return;
        }
        NSString *name = self.displayName ?: self.pluginName;
        NSString *description = self.pluginDescription ?: @"";
        NSInteger topID = self.topMenuID;
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(name, description, topID, nil);
        });
    });
}

- (void)fetchMenuByID:(NSInteger)tableID completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion {
    dispatch_async(self.queue, ^{
        NSString *error = nil;
        NSArray *items = [self menuByIDLocked:tableID error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(items, error);
        });
    });
}

- (void)evaluateMenuRef:(NSInteger)ref completion:(void (^)(NSArray<NSDictionary *> *, NSInteger, NSString *))completion {
    dispatch_async(self.queue, ^{
        NSString *error = nil;
        NSArray *items = nil;
        NSInteger tableID = 0;
        if (!self.loaded) {
            error = @"The plugin is not loaded.";
        } else {
            lua_State *L = _L;
            lua_getglobal(L, "OS_EvalMenuRef");
            lua_pushnumber(L, (lua_Number)ref);
            if (![self pcallWithNArgs:1 nresults:2 error:&error]) {
                items = nil;
            } else if (lua_isnumber(L, -2)) {
                tableID = (NSInteger)lua_tointeger(L, -2);
                lua_pop(L, 2);
                items = [self menuByIDLocked:tableID error:&error];
            } else {
                error = OSLuaString(L, -1, @"The submenu could not be opened.");
                lua_pop(L, 2);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(items, tableID, error);
        });
    });
}

- (void)runRef:(NSInteger)ref completion:(void (^)(NSString *))completion {
    dispatch_async(self.queue, ^{
        NSString *error = nil;
        if (!self.loaded) {
            error = @"The plugin is not loaded.";
        } else {
            lua_State *L = _L;
            lua_getglobal(L, "OS_CallRef");
            lua_pushnumber(L, (lua_Number)ref);
            if (![self pcallWithNArgs:1 nresults:2 error:&error]) {
                error = error ?: @"The action failed.";
            } else {
                BOOL ok = lua_toboolean(L, -2) ? YES : NO;
                if (!ok) error = OSLuaString(L, -1, @"The action failed.");
                lua_pop(L, 2);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(error);
        });
    });
}

@end
