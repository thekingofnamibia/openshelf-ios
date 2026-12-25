#import "SettingsViewController.h"
#import "SourceStore.h"
#import "Style.h"
#import "PluginStore.h"
#import "PluginMenuViewController.h"

@interface SettingsViewController () <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISlider *textSizeSlider;
@property (nonatomic, strong) UILabel *textSizeLabel;
@property (nonatomic, strong) NSArray<NSDictionary *> *customSources;
@property (nonatomic, strong) NSArray<NSString *> *plugins;

@end

@implementation SettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Settings";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.customSources = @[];
    self.plugins = @[];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor whiteColor];
    self.tableView.separatorColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    [self.view addSubview:self.tableView];

    self.textSizeSlider = [[UISlider alloc] initWithFrame:CGRectMake(0.0, 0.0, 140.0, 44.0)];
    self.textSizeSlider.minimumValue = 0.7;
    self.textSizeSlider.maximumValue = 2.0;
    self.textSizeSlider.value = (float)OSReaderZoomValue();
    self.textSizeSlider.minimumTrackTintColor = OSAccentColor();
    self.textSizeSlider.maximumTrackTintColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    [self.textSizeSlider addTarget:self action:@selector(textSizeChanged:) forControlEvents:UIControlEventValueChanged];

    self.textSizeLabel = [[UILabel alloc] initWithFrame:CGRectMake(144.0, 0.0, 46.0, 44.0)];
    self.textSizeLabel.font = [UIFont systemFontOfSize:13.0];
    self.textSizeLabel.textColor = OSSecondaryTextColor();
    self.textSizeLabel.textAlignment = NSTextAlignmentRight;
    [self updateTextSizeLabel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.textSizeSlider.value = (float)OSReaderZoomValue();
    [self updateTextSizeLabel];
    self.customSources = [SourceStore customSources];
    self.plugins = [PluginStore installedPluginDirectoryNames];
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    // Same centred column as the other tabs on iPad.
    CGFloat width = MIN(bounds.size.width, 760.0);
    self.tableView.frame = CGRectMake(floor((bounds.size.width - width) / 2.0), 0.0, width, bounds.size.height);
}

#pragma mark - Text size

- (void)updateTextSizeLabel {
    NSInteger percent = (NSInteger)round(OSReaderZoomValue() * 100.0);
    self.textSizeLabel.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
}

- (void)textSizeChanged:(UISlider *)slider {
    OSSetReaderZoomValue(slider.value);
    self.textSizeSlider.value = (float)OSReaderZoomValue();
    [self updateTextSizeLabel];
}

#pragma mark - Theme

- (NSString *)themeTitle {
    NSString *theme = OSReaderThemeName();
    if ([theme isEqualToString:@"sepia"]) return @"Sepia";
    if ([theme isEqualToString:@"dark"]) return @"Dark";
    return @"Light";
}

- (void)themeTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Page Theme" message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *themes = @[@"light", @"sepia", @"dark"];
    NSArray *titles = @[@"Light", @"Sepia", @"Dark"];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < themes.count; i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                OSSetReaderThemeName(themes[i]);
                [weakSelf.tableView reloadData];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
    if (sheet.popoverPresentationController && cell) {
        sheet.popoverPresentationController.sourceView = cell;
        sheet.popoverPresentationController.sourceRect = cell.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Sources

- (void)showMessageTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)addSourceTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Add Source"
                         message:@"Enter a name and the URL of an OPDS book feed. To search the source, the feed must have OpenSearch, or put {query} in the URL."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Name";
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://example.com/opds";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeURL;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            SettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *name = alert.textFields.firstObject.text ?: @"";
            NSString *urlString = alert.textFields.lastObject.text ?: @"";
            NSError *error = nil;
            if (![SourceStore addSourceWithName:name urlString:urlString error:&error]) {
                NSString *message = error.localizedDescription ?: @"The source could not be added.";
                dispatch_async(dispatch_get_main_queue(), ^{
                    [strongSelf showMessageTitle:@"Could Not Add Source" message:message];
                });
                return;
            }
            strongSelf.customSources = [SourceStore customSources];
            [strongSelf.tableView reloadData];
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)sourceTappedAtIndex:(NSUInteger)index {
    if (index >= self.customSources.count) return;
    NSDictionary *source = self.customSources[index];
    NSString *name = source[@"name"] ?: @"Source";
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:name
                         message:source[@"url"]
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Remove Source" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            [SourceStore removeSourceAtIndex:index];
            SettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.customSources = [SourceStore customSources];
            [strongSelf.tableView reloadData];
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)(2 + index) inSection:1]];
    if (sheet.popoverPresentationController && cell) {
        sheet.popoverPresentationController.sourceView = cell;
        sheet.popoverPresentationController.sourceRect = cell.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Plugins

- (void)addPluginTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Add Plugin"
                         message:@"Enter a link to a KOReader plugin on GitHub (a repository with a .koplugin folder, or a plugin with main.lua at the top level) or a direct link to a .zip file."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://github.com/user/plugin";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeURL;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSString *urlString = alert.textFields.firstObject.text ?: @"";
            SettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [strongSelf installPluginFromURL:urlString];
            });
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)installPluginFromURL:(NSString *)urlString {
    UIAlertController *loading = [UIAlertController alertControllerWithTitle:@"Downloading Plugin…"
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [self presentViewController:loading animated:YES completion:^{
        [PluginStore installPluginFromURLString:urlString completion:^(NSArray<NSString *> *installed, NSError *error) {
            SettingsViewController *strongSelf = weakSelf;
            [loading dismissViewControllerAnimated:YES completion:^{
                if (!strongSelf) return;
                if (error || installed.count == 0) {
                    NSString *message = error.localizedDescription ?: @"The plugin could not be added.";
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        [strongSelf showMessageTitle:@"Could Not Add Plugin" message:message];
                    });
                    return;
                }
                strongSelf.plugins = [PluginStore installedPluginDirectoryNames];
                [strongSelf.tableView reloadData];
                NSString *directoryName = installed.firstObject;
                NSString *displayName = [directoryName stringByDeletingPathExtension];
                PluginMenuViewController *menu = [[PluginMenuViewController alloc]
                    initWithPluginDirectoryName:directoryName displayName:displayName];
                [strongSelf.navigationController pushViewController:menu animated:YES];
            }];
        }];
    }];
}

- (void)pluginTappedAtIndex:(NSUInteger)index {
    if (index >= self.plugins.count) return;
    NSString *directoryName = self.plugins[index];
    NSString *displayName = [directoryName stringByDeletingPathExtension];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:displayName
                         message:@"KOReader plugin"
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Open" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            SettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            PluginMenuViewController *menu = [[PluginMenuViewController alloc]
                initWithPluginDirectoryName:directoryName displayName:displayName];
            [strongSelf.navigationController pushViewController:menu animated:YES];
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Remove Plugin" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            [PluginStore removePluginWithDirectoryName:directoryName];
            SettingsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.plugins = [PluginStore installedPluginDirectoryNames];
            [strongSelf.tableView reloadData];
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)index inSection:2]];
    if (sheet.popoverPresentationController && cell) {
        sheet.popoverPresentationController.sourceView = cell;
        sheet.popoverPresentationController.sourceRect = cell.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Cache

- (NSString *)cacheDirectory {
    return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject]
            stringByAppendingPathComponent:@"Reader"];
}

- (NSString *)cacheSizeText {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [self cacheDirectory];
    unsigned long long total = 0;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
    for (NSString *relative in enumerator) {
        NSDictionary *attributes = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:relative] error:nil];
        if ([attributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [attributes[NSFileSize] unsignedLongLongValue];
        }
    }
    return [NSByteCountFormatter stringFromByteCount:(long long)total
                                            countStyle:NSByteCountFormatterCountStyleFile] ?: @"0 bytes";
}

- (void)clearCacheTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Clear Book Cache"
                         message:@"Unpacked books are removed. Your downloaded books in the Library stay. The next time you open a book it is unpacked again."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Clear" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            NSFileManager *fm = [NSFileManager defaultManager];
            [fm removeItemAtPath:[weakSelf cacheDirectory] error:nil];
            [weakSelf.tableView reloadData];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 5;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return (NSInteger)self.customSources.count + 3;
    if (section == 2) return (NSInteger)self.plugins.count + 1;
    if (section == 3) return 1;
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Reading";
    if (section == 1) return @"Book Sources";
    if (section == 2) return @"Plugins";
    if (section == 3) return @"Storage";
    return @"About";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"Tap a page in the reader to hide the bars. Tap again to show them.";
    if (section == 1) return @"Search and the home screen include all sources in this list. A custom source must be an OPDS feed. Books from a custom source are downloaded from that source.";
    if (section == 2) return @"Plugins are add-ons made for KOReader. Add one from a GitHub link or a .zip file. Open Shelf supports a part of the KOReader plugin API: menus, messages, dialogs, a path chooser, hashes, screen size, JSON, URL parsing, settings, downloads and files. A plugin that draws its own full-screen screen will not show that screen.";
    if (section == 4) return @"Built-in books come from Project Gutenberg and Standard Ebooks. Open Shelf has no account and no tracking.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"SettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
        cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:15.0];
        cell.detailTextLabel.textColor = OSSecondaryTextColor();
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.detailTextLabel.text = nil;
    cell.textLabel.textColor = [UIColor colorWithWhite:0.08 alpha:1.0];

    if (indexPath.section == 0 && indexPath.row == 0) {
        cell.textLabel.text = @"Text Size";
        UIView *accessory = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 190.0, 44.0)];
        [accessory addSubview:self.textSizeSlider];
        [accessory addSubview:self.textSizeLabel];
        cell.accessoryView = accessory;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        cell.textLabel.text = @"Page Theme";
        cell.detailTextLabel.text = [self themeTitle];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 1 && indexPath.row == 0) {
        cell.textLabel.text = @"Project Gutenberg";
        cell.detailTextLabel.text = @"Built in";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        cell.textLabel.text = @"Standard Ebooks";
        cell.detailTextLabel.text = @"Built in";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 1 && indexPath.row < 2 + (NSInteger)self.customSources.count) {
        NSDictionary *source = self.customSources[(NSUInteger)(indexPath.row - 2)];
        cell.textLabel.text = source[@"name"] ?: @"Source";
        cell.detailTextLabel.text = source[@"url"] ?: @"";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 1) {
        cell.textLabel.text = @"Add Source…";
        cell.textLabel.textColor = OSInkColor();
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (indexPath.section == 2 && indexPath.row < (NSInteger)self.plugins.count) {
        NSString *directoryName = self.plugins[(NSUInteger)indexPath.row];
        cell.textLabel.text = [directoryName stringByDeletingPathExtension];
        cell.detailTextLabel.text = @"KOReader";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 2) {
        cell.textLabel.text = @"Add Plugin from GitHub…";
        cell.textLabel.textColor = OSInkColor();
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (indexPath.section == 3 && indexPath.row == 0) {
        cell.textLabel.text = @"Clear Book Cache";
        cell.detailTextLabel.text = [self cacheSizeText];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 4 && indexPath.row == 0) {
        cell.textLabel.text = @"Version";
        NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
        NSString *build = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"?";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (%@)", version, build];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = @"Privacy";
        cell.detailTextLabel.text = @"No account, no tracking";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        [self themeTapped];
    } else if (indexPath.section == 1) {
        if (indexPath.row >= 2 && indexPath.row < 2 + (NSInteger)self.customSources.count) {
            [self sourceTappedAtIndex:(NSUInteger)(indexPath.row - 2)];
        } else if (indexPath.row == 2 + (NSInteger)self.customSources.count) {
            [self addSourceTapped];
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row < (NSInteger)self.plugins.count) {
            [self pluginTappedAtIndex:(NSUInteger)indexPath.row];
        } else {
            [self addPluginTapped];
        }
    } else if (indexPath.section == 3 && indexPath.row == 0) {
        [self clearCacheTapped];
    }
}

@end
