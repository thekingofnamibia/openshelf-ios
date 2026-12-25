#import "ReaderViewController.h"
#import "EPUBReader.h"
#import "Style.h"
#import <WebKit/WebKit.h>

#pragma mark - Contents list

@interface ReaderContentsViewController : UITableViewController
@property (nonatomic, strong) EPUBBook *book;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, copy) void (^onSelect)(NSInteger index);
@end

@implementation ReaderContentsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Contents";
    self.tableView.rowHeight = 48.0;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                         target:self
                                                                                         action:@selector(close)];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.book.chapters.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ChapterCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        cell.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    EPUBChapter *chapter = self.book.chapters[(NSUInteger)indexPath.row];
    cell.textLabel.text = chapter.title;
    cell.accessoryType = (indexPath.row == self.currentIndex) ?
        UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger index = indexPath.row;
    if (self.onSelect) self.onSelect(index);
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Reader

@interface ReaderViewController () <WKNavigationDelegate>

@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, copy) NSString *bookTitle;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) UIBarButtonItem *prevItem;
@property (nonatomic, strong) UIBarButtonItem *nextItem;
@property (nonatomic, strong) UIBarButtonItem *contentsItem;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *loadingLabel;
@property (nonatomic, strong) EPUBBook *book;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, assign) CGFloat zoom;

@end

@implementation ReaderViewController

- (instancetype)initWithFilePath:(NSString *)filePath title:(NSString *)title {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _filePath = [filePath copy];
        _bookTitle = [title copy];
        self.hidesBottomBarWhenPushed = YES;
        CGFloat savedZoom = [[NSUserDefaults standardUserDefaults] doubleForKey:@"ReaderTextZoom"];
        if (savedZoom < 0.7 || savedZoom > 2.0) savedZoom = 1.0;
        _zoom = savedZoom;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.title = self.bookTitle ?: @"Read";

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    self.webView.navigationDelegate = self;
    self.webView.backgroundColor = [UIColor whiteColor];
    self.webView.opaque = YES;
    self.webView.hidden = YES;
    [self.view addSubview:self.webView];

    self.toolbar = [[UIToolbar alloc] initWithFrame:CGRectZero];
    self.toolbar.tintColor = OSInkColor();
    self.prevItem = [[UIBarButtonItem alloc] initWithTitle:@"‹ Prev" style:UIBarButtonItemStylePlain
                                                     target:self action:@selector(previousChapter)];
    self.contentsItem = [[UIBarButtonItem alloc] initWithTitle:@"Contents" style:UIBarButtonItemStylePlain
                                                         target:self action:@selector(contentsTapped)];
    self.nextItem = [[UIBarButtonItem alloc] initWithTitle:@"Next ›" style:UIBarButtonItemStylePlain
                                                     target:self action:@selector(nextChapter)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
                                                                          target:nil action:nil];
    self.toolbar.items = @[self.prevItem, flex, self.contentsItem, flex, self.nextItem];
    self.prevItem.enabled = NO;
    self.nextItem.enabled = NO;
    self.contentsItem.enabled = NO;
    [self.view addSubview:self.toolbar];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Aa"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(textSizeTapped:)];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped = NO;
    [self.view addSubview:self.spinner];

    self.loadingLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.loadingLabel.text = @"Opening book…";
    self.loadingLabel.textAlignment = NSTextAlignmentCenter;
    self.loadingLabel.font = [UIFont systemFontOfSize:15.0];
    self.loadingLabel.textColor = OSSecondaryTextColor();
    [self.view addSubview:self.loadingLabel];

    [self.spinner startAnimating];
    [self openBook];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat barHeight = 44.0;
    self.webView.frame = CGRectMake(0.0, 0.0, bounds.size.width, bounds.size.height - barHeight);
    self.toolbar.frame = CGRectMake(0.0, bounds.size.height - barHeight, bounds.size.width, barHeight);
    CGFloat centerY = floor(bounds.size.height * 0.45);
    self.spinner.center = CGPointMake(bounds.size.width / 2.0, centerY - 16.0);
    self.loadingLabel.frame = CGRectMake(20.0, centerY + 4.0, bounds.size.width - 40.0, 24.0);
}

#pragma mark - Opening

- (void)openBook {
    NSString *path = self.filePath;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        EPUBBook *book = [EPUBReader openEPUBAtPath:path error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            ReaderViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.spinner stopAnimating];
            if (!book || !book.chapters.count) {
                strongSelf.loadingLabel.text = @"Could not open this book.";
                [strongSelf showOpenError:error];
                return;
            }
            strongSelf.book = book;
            if (!strongSelf.bookTitle.length) strongSelf.bookTitle = book.title;
            NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:[strongSelf positionKey]];
            if (saved < 0 || saved >= (NSInteger)book.chapters.count) saved = 0;
            strongSelf.currentIndex = saved;
            strongSelf.webView.hidden = NO;
            strongSelf.loadingLabel.hidden = YES;
            strongSelf.spinner.hidden = YES;
            [strongSelf loadCurrentChapter];
        });
    });
}

- (void)showOpenError:(NSError *)error {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Could Not Open Book"
                         message:error.localizedDescription ?: @"The EPUB file could not be read."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        ReaderViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (strongSelf.navigationController.topViewController == strongSelf) {
            [strongSelf.navigationController popViewControllerAnimated:YES];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Chapter handling

- (NSString *)positionKey {
    return [NSString stringWithFormat:@"ReaderPosition.%@", [self.filePath lastPathComponent]];
}

- (void)loadCurrentChapter {
    if (!self.book || self.currentIndex < 0 || self.currentIndex >= (NSInteger)self.book.chapters.count) return;
    EPUBChapter *chapter = self.book.chapters[(NSUInteger)self.currentIndex];
    NSURL *fileURL = [NSURL fileURLWithPath:chapter.filePath];
    NSURL *rootURL = [NSURL fileURLWithPath:self.book.directory];
    [self.webView loadFileURL:fileURL allowingReadAccessToURL:rootURL];
    [self updateChrome];
    [self savePosition];
}

- (void)updateChrome {
    if (!self.book || self.currentIndex < 0 || self.currentIndex >= (NSInteger)self.book.chapters.count) return;
    EPUBChapter *chapter = self.book.chapters[(NSUInteger)self.currentIndex];
    self.navigationItem.title = chapter.title.length ? chapter.title : (self.bookTitle ?: @"Read");
    self.prevItem.enabled = self.currentIndex > 0;
    self.nextItem.enabled = self.currentIndex + 1 < (NSInteger)self.book.chapters.count;
    self.contentsItem.enabled = YES;
    self.contentsItem.title = [NSString stringWithFormat:@"Contents (%ld/%lu)",
                               (long)(self.currentIndex + 1), (unsigned long)self.book.chapters.count];
}

- (void)savePosition {
    [[NSUserDefaults standardUserDefaults] setInteger:self.currentIndex forKey:[self positionKey]];
}

- (NSInteger)chapterIndexForPath:(NSString *)path {
    if (!self.book || !path.length) return NSNotFound;
    NSString *wanted = [path stringByStandardizingPath];
    for (EPUBChapter *chapter in self.book.chapters) {
        if ([[chapter.filePath stringByStandardizingPath] isEqualToString:wanted]) {
            return chapter.index;
        }
    }
    return NSNotFound;
}

#pragma mark - Actions

- (void)previousChapter {
    if (!self.book || self.currentIndex <= 0) return;
    self.currentIndex -= 1;
    [self loadCurrentChapter];
}

- (void)nextChapter {
    if (!self.book || self.currentIndex + 1 >= (NSInteger)self.book.chapters.count) return;
    self.currentIndex += 1;
    [self loadCurrentChapter];
}

- (void)contentsTapped {
    if (!self.book) return;
    ReaderContentsViewController *contents = [[ReaderContentsViewController alloc] initWithStyle:UITableViewStylePlain];
    contents.book = self.book;
    contents.currentIndex = self.currentIndex;
    __weak typeof(self) weakSelf = self;
    contents.onSelect = ^(NSInteger index) {
        ReaderViewController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.book) return;
        if (index < 0 || index >= (NSInteger)strongSelf.book.chapters.count) return;
        strongSelf.currentIndex = index;
        [strongSelf loadCurrentChapter];
    };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:contents];
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) {
        navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    }
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)textSizeTapped:(UIBarButtonItem *)sender {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Text Size" message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Smaller Text" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf changeZoomBy:-0.1]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Larger Text" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf changeZoomBy:0.1]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Reset Text Size" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf setZoom:1.0]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = sender;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)changeZoomBy:(CGFloat)delta {
    [self setZoom:self.zoom + delta];
}

- (void)setZoom:(CGFloat)zoom {
    CGFloat clamped = MIN(2.0, MAX(0.7, zoom));
    self.zoom = (CGFloat)round(clamped * 10.0) / 10.0;
    [[NSUserDefaults standardUserDefaults] setDouble:self.zoom forKey:@"ReaderTextZoom"];
    [self applyZoom];
}

- (void)applyZoom {
    if (!self.book || self.webView.hidden) return;
    NSString *script = [NSString stringWithFormat:@"if (document.body) { document.body.style.zoom = '%.2f'; }", self.zoom];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    if (navigationAction.navigationType == WKNavigationTypeLinkActivated && url) {
        if ([url isFileURL]) {
            NSInteger index = [self chapterIndexForPath:url.path];
            if (index != NSNotFound && index != self.currentIndex) {
                self.currentIndex = index;
                [self updateChrome];
                [self savePosition];
            }
            decisionHandler(WKNavigationActionPolicyAllow);
            return;
        }
        NSString *scheme = [[url scheme] lowercaseString];
        if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
            [[UIApplication sharedApplication] openURL:url];
            decisionHandler(WKNavigationActionPolicyCancel);
            return;
        }
    }
    decisionHandler(WKNavigationActionPolicyAllow);
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [self applyZoom];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled) return;
    self.navigationItem.title = @"Read Error";
}

@end
