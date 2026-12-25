#import <Foundation/Foundation.h>

// Posted when a plugin is installed or removed.
extern NSString *const OSPluginsDidChangeNotification;

// KOReader plugins are folders named "<name>.koplugin" with _meta.lua and main.lua.
// Installed plugins live in Documents/Plugins.
@interface PluginStore : NSObject

+ (NSString *)pluginsDirectory;
// Folder names that end in ".koplugin", sorted.
+ (NSArray<NSString *> *)installedPluginDirectoryNames;
+ (NSString *)pathForPluginDirectoryName:(NSString *)directoryName;
// Turns a GitHub repository link or a .zip link into a download link.
+ (NSString *)archiveURLStringForURLString:(NSString *)urlString error:(NSError **)error;
// Installs every .koplugin folder in the zip. Also installs a single plugin
// whose main.lua is at the zip root, or in one top-level folder (GitHub
// archive layout). Returns the installed folder names.
+ (NSArray<NSString *> *)installPluginsFromZipData:(NSData *)data error:(NSError **)error;
// Same, but uses suggestedName for the folder name when the zip has no
// .koplugin folder of its own (for example the GitHub repository name).
+ (NSArray<NSString *> *)installPluginsFromZipData:(NSData *)data
                                     suggestedName:(NSString *)suggestedName
                                             error:(NSError **)error;
// The name to use for a plugin, taken from a GitHub or .zip link.
+ (NSString *)suggestedPluginNameForURLString:(NSString *)urlString;
// Downloads the plugin and installs it. completion runs on the main thread.
+ (NSURLSessionDataTask *)installPluginFromURLString:(NSString *)urlString
                                          completion:(void (^)(NSArray<NSString *> *installed, NSError *error))completion;
+ (void)removePluginWithDirectoryName:(NSString *)directoryName;

@end
