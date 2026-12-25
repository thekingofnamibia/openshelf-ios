#import <Foundation/Foundation.h>

// Runs a KOReader plugin (a .koplugin folder with main.lua and _meta.lua)
// with the KOReader compatibility layer in koreader.lua.
// Call the methods from the main thread. Lua runs on a private serial queue.
@interface LuaEngine : NSObject

@property (nonatomic, copy, readonly) NSString *pluginName;
@property (nonatomic, copy, readonly) NSString *pluginDirectory;

- (instancetype)initWithPluginDirectory:(NSString *)pluginDirectory;

// Loads _meta.lua and main.lua and prepares the plugin menu.
// Returns the plugin display name, description and the top menu table ID.
- (void)loadWithCompletion:(void (^)(NSString *displayName, NSString *pluginDescription, NSInteger topMenuID, NSString *error))completion;

// Converts a menu table (see OS_MenuByID in koreader.lua) to an array of
// item dictionaries: title, enabled, checked, callback, submenu, submenu_func.
- (void)fetchMenuByID:(NSInteger)tableID completion:(void (^)(NSArray<NSDictionary *> *items, NSString *error))completion;

// Calls a sub_item_table_func and returns the new menu table.
- (void)evaluateMenuRef:(NSInteger)ref completion:(void (^)(NSArray<NSDictionary *> *items, NSInteger tableID, NSString *error))completion;

// Calls a menu callback. error is nil when the callback ran without an error.
- (void)runRef:(NSInteger)ref completion:(void (^)(NSString *error))completion;

@end
