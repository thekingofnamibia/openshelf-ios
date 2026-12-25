#import "PluginMenuViewController.h"
#import "LuaEngine.h"
#import "PluginStore.h"
#import "Style.h"

@interface PluginMenuViewController ()
@property (nonatomic, strong) LuaEngine *engine;
@property (nonatomic, assign) NSInteger tableID;
@property (nonatomic, copy) NSString *menuTitle;
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, copy) NSString *errorText;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL isRoot;
@property (nonatomic, assign) BOOL appeared;
- (instancetype)initWithEngine:(LuaEngine *)engine tableID:(NSInteger)tableID
                         items:(NSArray<NSDictionary *> *)items title:(NSString *)title;
@end

@implementation PluginMenuViewController

- (instancetype)initWithPluginDirectoryName:(NSString *)directoryName displayName:(NSString *)displayName {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _engine = [[LuaEngine alloc] initWithPluginDirectory:[PluginStore pathForPluginDirectoryName:directoryName]];
        _menuTitle = displayName.length ? displayName : [directoryName stringByDeletingPathExtension];
        _isRoot = YES;
        _loading = YES;
        _items = nil;
    }
    return self;
}

- (instancetype)initWithEngine:(LuaEngine *)engine tableID:(NSInteger)tableID
                         items:(NSArray<NSDictionary *> *)items title:(NSString *)title {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _engine = engine;
        _tableID = tableID;
        _items = items;
        _menuTitle = title ?: @"";
        _isRoot = NO;
        _loading = (items == nil);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.menuTitle;
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.tableView.backgroundColor = [UIColor whiteColor];
    self.tableView.separatorColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    self.tableView.rowHeight = 48.0;
    if (self.isRoot) {
        [self loadPlugin];
    } else if (!self.items) {
        [self refreshItems];
    }
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.appeared) {
        [self refreshItems];
    }
    self.appeared = YES;
}

- (void)loadPlugin {
    __weak typeof(self) weakSelf = self;
    [self.engine loadWithCompletion:^(NSString *displayName, NSString *pluginDescription,
                                      NSInteger topMenuID, NSString *error) {
        PluginMenuViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.loading = NO;
        if (error) {
            strongSelf.errorText = error;
            strongSelf.items = @[];
            [strongSelf.tableView reloadData];
            return;
        }
        strongSelf.errorText = nil;
        strongSelf.tableID = topMenuID;
        if (displayName.length) {
            strongSelf.menuTitle = displayName;
            strongSelf.title = displayName;
        }
        [strongSelf refreshItems];
    }];
}

- (void)refreshItems {
    __weak typeof(self) weakSelf = self;
    [self.engine fetchMenuByID:self.tableID completion:^(NSArray<NSDictionary *> *items, NSString *error) {
        PluginMenuViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.loading = NO;
        if (error) {
            strongSelf.errorText = error;
            strongSelf.items = @[];
        } else {
            strongSelf.errorText = nil;
            strongSelf.items = items ?: @[];
        }
        [strongSelf.tableView reloadData];
    }];
}

- (void)showError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Plugin Error"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.loading || self.errorText || self.items.count == 0) return 1;
    return (NSInteger)self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"PluginMenuCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
        cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        cell.textLabel.numberOfLines = 0;
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.textColor = [UIColor colorWithWhite:0.08 alpha:1.0];

    if (self.loading) {
        cell.textLabel.text = @"Loading plugin…";
        cell.textLabel.textColor = OSSecondaryTextColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (self.errorText) {
        cell.textLabel.text = [NSString stringWithFormat:@"Could not load plugin:\n%@", self.errorText];
        cell.textLabel.numberOfLines = 0;
        cell.textLabel.textColor = [UIColor colorWithRed:0.72 green:0.16 blue:0.13 alpha:1.0];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (self.items.count == 0) {
        cell.textLabel.text = @"This plugin has no menu items.";
        cell.textLabel.textColor = OSSecondaryTextColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSDictionary *item = self.items[(NSUInteger)indexPath.row];
    if ([item[@"separator"] boolValue]) {
        cell.textLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    cell.textLabel.text = item[@"title"] ?: @"?";
    BOOL enabled = [item[@"enabled"] boolValue];
    cell.textLabel.textColor = enabled ? [UIColor colorWithWhite:0.08 alpha:1.0] : [UIColor colorWithWhite:0.65 alpha:1.0];
    cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    if ([item[@"checked"] boolValue]) {
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if (item[@"submenu"] || item[@"submenu_func"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.loading || self.errorText) return;
    if ((NSUInteger)indexPath.row >= self.items.count) return;
    NSDictionary *item = self.items[(NSUInteger)indexPath.row];
    if (![item[@"enabled"] boolValue]) return;
    NSString *title = item[@"title"] ?: @"";
    NSNumber *submenu = [item[@"submenu"] isKindOfClass:[NSNumber class]] ? item[@"submenu"] : nil;
    NSNumber *submenuFunc = [item[@"submenu_func"] isKindOfClass:[NSNumber class]] ? item[@"submenu_func"] : nil;
    NSNumber *callback = [item[@"callback"] isKindOfClass:[NSNumber class]] ? item[@"callback"] : nil;

    if (submenu) {
        PluginMenuViewController *sub = [[PluginMenuViewController alloc] initWithEngine:self.engine
            tableID:submenu.integerValue items:nil title:title];
        [self.navigationController pushViewController:sub animated:YES];
    } else if (submenuFunc) {
        __weak typeof(self) weakSelf = self;
        [self.engine evaluateMenuRef:submenuFunc.integerValue
            completion:^(NSArray<NSDictionary *> *items, NSInteger tableID, NSString *error) {
                PluginMenuViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (error) {
                    [strongSelf showError:error];
                    return;
                }
                PluginMenuViewController *sub = [[PluginMenuViewController alloc] initWithEngine:strongSelf.engine
                    tableID:tableID items:(items ?: @[]) title:title];
                [strongSelf.navigationController pushViewController:sub animated:YES];
            }];
    } else if (callback) {
        __weak typeof(self) weakSelf = self;
        [self.engine runRef:callback.integerValue completion:^(NSString *error) {
            PluginMenuViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (error) [strongSelf showError:error];
            [strongSelf refreshItems];
        }];
    }
}

@end
