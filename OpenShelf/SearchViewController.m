#import "SearchViewController.h"
#import "GBClient.h"
#import "GBBook.h"
#import "BookCell.h"
#import "DetailViewController.h"
#import "SourceStore.h"
#import "Style.h"

@interface SearchViewController () <UISearchBarDelegate, UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray<GBBook *> *books;
@property (nonatomic, strong) NSMutableArray<GBBook *> *featuredBooks;
@property (nonatomic, copy) NSString *nextURL;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL featuredLoading;
@property (nonatomic, assign) BOOL hasSearched;
@property (nonatomic, assign) NSUInteger searchSeq;

@end

@implementation SearchViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Open Shelf";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.books = [NSMutableArray array];
    self.featuredBooks = [NSMutableArray array];

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, 52.0)];
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"Title, author or keyword";
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 112.0 : 100.0;
    self.tableView.tableHeaderView = self.searchBar;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:[BookCell class] forCellReuseIdentifier:@"BookCell"];
    [self.view addSubview:self.tableView];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    [self.spinner sizeToFit];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:15.0];
    self.emptyLabel.textColor = OSSecondaryTextColor();
    [self.view addSubview:self.emptyLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sourcesChanged:)
                                                 name:OSSourcesDidChangeNotification
                                               object:nil];

    [self loadFeatured];
    [self updateEmptyState];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)sourcesChanged:(NSNotification *)notification {
    [self showFeatured];
    self.featuredLoading = NO;
    [self.featuredBooks removeAllObjects];
    [self.tableView reloadData];
    [self updateEmptyState];
    [self loadFeatured];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    // On iPad the list sits in a centred column instead of stretching edge to edge.
    CGFloat width = MIN(bounds.size.width, 760.0);
    self.tableView.frame = CGRectMake(floor((bounds.size.width - width) / 2.0), 0.0, width, bounds.size.height);

    if (fabs(self.searchBar.frame.size.width - width) > 0.5) {
        CGRect barFrame = self.searchBar.frame;
        barFrame.size.width = width;
        self.searchBar.frame = barFrame;
        self.tableView.tableHeaderView = self.searchBar;
    }

    CGFloat emptyHeight = 120.0;
    CGFloat emptyWidth = MIN(bounds.size.width - 60.0, 460.0);
    self.emptyLabel.frame = CGRectMake(floor((bounds.size.width - emptyWidth) / 2.0),
                                       floor(bounds.size.height * 0.40) - emptyHeight / 2.0,
                                       emptyWidth, emptyHeight);
}

#pragma mark - Featured home list

- (void)loadFeatured {
    if (self.featuredBooks.count || self.featuredLoading) return;
    self.featuredLoading = YES;
    [self updateEmptyState];

    __weak typeof(self) weakSelf = self;
    [[GBClient sharedClient] fetchFeaturedBooks:^(NSArray<GBBook *> *books, NSString *nextURL, NSError *error) {
        SearchViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.featuredLoading = NO;
        if (!error && books.count) {
            [strongSelf.featuredBooks addObjectsFromArray:books];
        }
        if (!strongSelf.hasSearched) {
            [strongSelf.tableView reloadData];
            [strongSelf updateEmptyState];
        } else {
            [strongSelf updateEmptyState];
        }
    }];
}

#pragma mark - Search

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:YES animated:YES];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = @"";
    [searchBar setShowsCancelButton:NO animated:YES];
    [searchBar resignFirstResponder];
    [self showFeatured];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:NO animated:YES];
    [searchBar resignFirstResponder];
    [self startSearch:searchBar.text];
}

- (void)showFeatured {
    [self.task cancel];
    self.task = nil;
    self.loading = NO;
    self.hasSearched = NO;
    self.nextURL = nil;
    self.searchSeq++;
    [self.books removeAllObjects];
    [self.tableView reloadData];
    [self updateEmptyState];
}

- (void)startSearch:(NSString *)rawQuery {
    NSString *query = [(rawQuery ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!query.length) {
        [self showFeatured];
        return;
    }

    [self.task cancel];
    self.task = nil;
    [self.books removeAllObjects];
    self.nextURL = nil;
    self.hasSearched = YES;
    self.loading = YES;
    NSUInteger seq = ++self.searchSeq;
    [self.spinner startAnimating];
    [self.tableView reloadData];
    [self updateEmptyState];

    __weak typeof(self) weakSelf = self;
    self.task = [[GBClient sharedClient] searchBooks:query
        handler:^(NSArray<GBBook *> *books, NSString *nextURL, NSError *error) {
            SearchViewController *strongSelf = weakSelf;
            if (!strongSelf || seq != strongSelf.searchSeq) return;
            strongSelf.loading = NO;
            strongSelf.task = nil;
            if (error) {
                [strongSelf updateEmptyState];
                [strongSelf showError:error];
                return;
            }
            [strongSelf.books addObjectsFromArray:books ?: @[]];
            strongSelf.nextURL = nextURL;
            [strongSelf.tableView reloadData];
            [strongSelf updateEmptyState];
        }];
}

- (void)loadMore {
    if (self.loading || !self.nextURL.length) return;
    NSString *urlString = self.nextURL;
    self.loading = YES;
    NSUInteger seq = ++self.searchSeq;
    [self.spinner startAnimating];
    [self updateEmptyState];
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    self.task = [[GBClient sharedClient] fetchBooksAtURL:urlString
        handler:^(NSArray<GBBook *> *books, NSString *nextURL, NSError *error) {
            SearchViewController *strongSelf = weakSelf;
            if (!strongSelf || seq != strongSelf.searchSeq) return;
            strongSelf.loading = NO;
            strongSelf.task = nil;
            if (error) {
                [strongSelf showError:error];
            } else {
                [strongSelf.books addObjectsFromArray:books ?: @[]];
                strongSelf.nextURL = nextURL;
            }
            [strongSelf.tableView reloadData];
            [strongSelf updateEmptyState];
        }];
}

#pragma mark - State

- (NSArray<GBBook *> *)displayedBooks {
    return self.hasSearched ? self.books : self.featuredBooks;
}

- (BOOL)isBusy {
    return self.loading || (!self.hasSearched && self.featuredLoading);
}

- (void)updateEmptyState {
    if ([self isBusy]) {
        [self.spinner startAnimating];
    } else {
        [self.spinner stopAnimating];
    }

    NSArray<GBBook *> *shown = [self displayedBooks];
    BOOL showEmpty = (shown.count == 0 && ![self isBusy]);
    self.emptyLabel.hidden = !showEmpty;
    if (showEmpty) {
        if (self.hasSearched) {
            self.emptyLabel.text = @"No books found.\nTry another title, author or keyword.";
        } else {
            self.emptyLabel.text = @"Search Project Gutenberg and Standard Ebooks for free public-domain ebooks.";
        }
    } else if (shown.count == 0 && !self.hasSearched && self.featuredLoading) {
        self.emptyLabel.text = @"Loading featured books…";
        self.emptyLabel.hidden = NO;
        [self.view bringSubviewToFront:self.emptyLabel];
    }
    self.tableView.separatorStyle = shown.count ? UITableViewCellSeparatorStyleSingleLine : UITableViewCellSeparatorStyleNone;
    [self.view bringSubviewToFront:self.emptyLabel];
}

- (void)showError:(NSError *)error {
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) return;

    NSString *message = error.localizedDescription ?: @"Unknown error.";
    if ([error.domain isEqualToString:NSURLErrorDomain]) {
        message = [message stringByAppendingString:@"\nCheck your internet connection and try again."];
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Could Not Load Books"
                         message:message
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSArray<GBBook *> *shown = [self displayedBooks];
    return (NSInteger)shown.count + ((self.hasSearched && self.nextURL.length) ? 1 : 0);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.hasSearched) {
        return self.featuredBooks.count ? @"Featured Books" : nil;
    }
    return self.books.count ? @"Search Results" : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray<GBBook *> *shown = [self displayedBooks];
    if (indexPath.row < (NSInteger)shown.count) {
        BookCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BookCell" forIndexPath:indexPath];
        [cell configureWithBook:shown[(NSUInteger)indexPath.row]];
        return cell;
    }

    static NSString *moreIdentifier = @"MoreCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:moreIdentifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:moreIdentifier];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        cell.textLabel.textColor = OSInkColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    cell.textLabel.text = self.loading ? @"Loading…" : @"Load more results";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray<GBBook *> *shown = [self displayedBooks];
    if (indexPath.row < (NSInteger)shown.count) {
        [self.searchBar resignFirstResponder];
        DetailViewController *detail = [[DetailViewController alloc] initWithBook:shown[(NSUInteger)indexPath.row]];
        [self.navigationController pushViewController:detail animated:YES];
    } else {
        [self loadMore];
    }
}

@end
