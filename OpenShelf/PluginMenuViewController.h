#import <UIKit/UIKit.h>

// Shows the menu items of an installed KOReader plugin.
// The folder name ends with ".koplugin" (for example "bookdrop.koplugin").
@interface PluginMenuViewController : UITableViewController

- (instancetype)initWithPluginDirectoryName:(NSString *)directoryName displayName:(NSString *)displayName;

@end
