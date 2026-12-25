#import "LibraryViewController.h"
#import "DownloadStore.h"
#import "ReaderViewController.h"
#import "Style.h"

@interface LibraryViewController () <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<NSString *> *files;
@property (nonatomic, strong) UILabel *emptyLabel;

@end

@implementation LibraryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Library";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.files = @[];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 72.0 : 68.0;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:self.tableView];

    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:15.0];
    self.emptyLabel.textColor = OSSecondaryTextColor();
    self.emptyLabel.text = @"No books yet.\nSearch for a book and tap Download EPUB.\nIt will appear here.";
    [self.view addSubview:self.emptyLabel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadFiles];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    // Same centred column as the Search tab on iPad.
    CGFloat width = MIN(bounds.size.width, 760.0);
    self.tableView.frame = CGRectMake(floor((bounds.size.width - width) / 2.0), 0.0, width, bounds.size.height);
    CGFloat emptyHeight = 120.0;
    CGFloat emptyWidth = MIN(bounds.size.width - 60.0, 460.0);
    self.emptyLabel.frame = CGRectMake(floor((bounds.size.width - emptyWidth) / 2.0),
                                       floor(bounds.size.height * 0.38) - emptyHeight / 2.0,
                                       emptyWidth, emptyHeight);
}

- (void)reloadFiles {
    self.files = [DownloadStore downloadedFiles];
    self.emptyLabel.hidden = self.files.count > 0;
    self.tableView.separatorStyle = self.files.count ? UITableViewCellSeparatorStyleSingleLine : UITableViewCellSeparatorStyleNone;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [self.tableView reloadData];
    [self.view bringSubviewToFront:self.emptyLabel];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.files.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"FileCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.detailTextLabel.textColor = OSSecondaryTextColor();
    }

    NSString *fileName = self.files[(NSUInteger)indexPath.row];
    NSString *path = [[DownloadStore booksDirectory] stringByAppendingPathComponent:fileName];
    unsigned long long bytes = [DownloadStore fileSizeAtPath:path];

    cell.textLabel.text = [DownloadStore titleForFileName:fileName];
    NSString *sizeText = [NSByteCountFormatter stringFromByteCount:(long long)bytes
                                                         countStyle:NSByteCountFormatterCountStyleFile];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"EPUB · %@", sizeText ?: @"?"];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= self.files.count) return;

    NSString *fileName = self.files[(NSUInteger)indexPath.row];
    NSString *path = [[DownloadStore booksDirectory] stringByAppendingPathComponent:fileName];
    ReaderViewController *reader = [[ReaderViewController alloc]
        initWithFilePath:path
                   title:[DownloadStore titleForFileName:fileName]];
    [self.navigationController pushViewController:reader animated:YES];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    NSString *fileName = self.files[(NSUInteger)indexPath.row];
    NSError *error = nil;
    if (![DownloadStore deleteFileNamed:fileName error:&error]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Could Not Remove"
                             message:error.localizedDescription ?: @"Unknown error."
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
    [self reloadFiles];
}

@end
