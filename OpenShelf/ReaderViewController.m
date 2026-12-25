#import "ReaderViewController.h"
#import "EPUBReader.h"
#import "Style.h"
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>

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

#pragma mark - Page layout script

// WKWebView can load a local file with a read-access folder from iOS 9 on.
// iOS 8 uses UIWebView for the reader.
static BOOL OSWebViewCanLoadLocalFiles(void) {
    return [[WKWebView class] instancesRespondToSelector:@selector(loadFileURL:allowingReadAccessToURL:)];
}

// Turns the chapter into pages that are one screen wide. The pages sit side by
// side, so a finger drag moves the paper and the scroll view snaps to the next
// page. Returns the page count.
static NSString *OSReaderLayoutScript(void) {
    return @"(function () {\n"
        "  window.OSReaderLayout = function (theme, zoom) {\n"
        "    var vw = Math.max(1, Math.round(window.innerWidth));\n"
        "    var vh = Math.max(1, Math.round(window.innerHeight));\n"
        "    var z = (zoom && zoom > 0) ? zoom : 1;\n"
        "    var W = vw / z;\n"
        "    var H = vh / z;\n"
        "    var pad = Math.round(Math.max(18, Math.min(W * 0.06, 56)));\n"
        "    var colW = Math.max(60, W - 2 * pad);\n"
        "    var gap = 2 * pad;\n"
        "    var colors = {\n"
        "      light: ['#ffffff', '#1c1c1c'],\n"
        "      sepia: ['#f4ecd8', '#3a2f24'],\n"
        "      dark: ['#121212', '#d6d1c8']\n"
        "    };\n"
        "    var pair = colors[theme] || colors.light;\n"
        "    var link = (theme === 'dark') ? '#8db4dc' : '#1c3a5e';\n"
        "    var root = document.documentElement;\n"
        "    var body = document.body;\n"
        "    if (!body) return 0;\n"
        "    var style = document.getElementById('os-reader-style');\n"
        "    if (!style) {\n"
        "      style = document.createElement('style');\n"
        "      style.id = 'os-reader-style';\n"
        "      (document.head || root).appendChild(style);\n"
        "    }\n"
        "    style.textContent =\n"
        "      'html { margin: 0 !important; padding: 0 !important; background: ' + pair[0] + ' !important; }' +\n"
        "      'body { margin: 0 !important; padding: ' + pad + 'px !important; box-sizing: border-box !important;' +\n"
        "      ' width: ' + W + 'px !important; height: ' + H + 'px !important; zoom: ' + z + ' !important;' +\n"
        "      ' -webkit-column-width: ' + colW + 'px !important; column-width: ' + colW + 'px !important;' +\n"
        "      ' -webkit-column-gap: ' + gap + 'px !important; column-gap: ' + gap + 'px !important;' +\n"
        "      ' -webkit-column-fill: auto !important; column-fill: auto !important;' +\n"
        "      ' background: ' + pair[0] + ' !important; color: ' + pair[1] + ' !important; }' +\n"
        "      'img, svg, video, image { max-width: 100% !important; max-height: ' + (H - 2 * pad) + 'px !important; height: auto !important; }' +\n"
        "      'table, pre { max-width: 100% !important; }' +\n"
        "      'a { color: ' + link + ' !important; }';\n"
        "    root.style.width = 'auto';\n"
        "    root.style.height = 'auto';\n"
        "    var reflow = root.scrollWidth;\n"
        "    var pages = 1;\n"
        "    var last = null;\n"
        "    var kids = body.children;\n"
        "    for (var i = kids.length - 1; i >= 0; i--) {\n"
        "      var el = kids[i];\n"
        "      if (!el || el.id === 'os-reader-style') continue;\n"
        "      var text = (el.textContent || '').replace(/\\s+/g, '');\n"
        "      var media = el.querySelector ? el.querySelector('img, svg, image, hr, table, pre') : null;\n"
        "      var tag = el.tagName || '';\n"
        "      if (text.length > 0 || media || tag === 'IMG' || tag === 'HR' || tag === 'SVG') { last = el; break; }\n"
        "    }\n"
        "    if (last) {\n"
        "      var rect = last.getBoundingClientRect();\n"
        "      if (rect.width > 0 || rect.height > 0) {\n"
        "        var right = (rect.right + (window.pageXOffset || 0)) * z;\n"
        "        pages = Math.max(1, Math.ceil((right + pad * z - 1) / vw));\n"
        "      }\n"
        "    }\n"
        "    if (pages < 1) pages = 1;\n"
        "    root.style.width = (pages * vw) + 'px';\n"
        "    window.OSReaderPages = pages;\n"
        "    return pages;\n"
        "  };\n"
        "  return 1;\n"
        "})()";
}

#pragma mark - Reader

@interface ReaderViewController () <WKNavigationDelegate, UIWebViewDelegate, UIGestureRecognizerDelegate>

@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, copy) NSString *bookTitle;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIWebView *legacyWebView;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) UIBarButtonItem *prevItem;
@property (nonatomic, strong) UIBarButtonItem *nextItem;
@property (nonatomic, strong) UIBarButtonItem *contentsItem;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *loadingLabel;
@property (nonatomic, strong) EPUBBook *book;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, assign) CGFloat zoom;
@property (nonatomic, copy) NSString *theme;

@property (nonatomic, assign) NSInteger pageCount;
@property (nonatomic, assign) NSInteger currentPage;
@property (nonatomic, assign) BOOL chromeHidden;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, strong) UIView *leftShadowView;
@property (nonatomic, strong) UIView *rightShadowView;
@property (nonatomic, strong) CAGradientLayer *leftShadowLayer;
@property (nonatomic, strong) CAGradientLayer *rightShadowLayer;

@end

@implementation ReaderViewController

- (instancetype)initWithFilePath:(NSString *)filePath title:(NSString *)title {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _filePath = [filePath copy];
        _bookTitle = [title copy];
        self.hidesBottomBarWhenPushed = YES;
        _zoom = OSReaderZoomValue();
        _theme = [OSReaderThemeName() copy];
    }
    return self;
}

- (void)dealloc {
    @try {
        [[self pageScrollView] removeObserver:self forKeyPath:@"contentOffset"];
    } @catch (NSException *exception) {
    }
}

- (UIView *)pageContentView {
    return self.webView ? (UIView *)self.webView : (UIView *)self.legacyWebView;
}

- (UIScrollView *)pageScrollView {
    return self.webView ? self.webView.scrollView : self.legacyWebView.scrollView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = OSReaderPageColor(self.theme);
    self.title = self.bookTitle ?: @"Read";

    if (OSWebViewCanLoadLocalFiles()) {
        WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
        self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
        self.webView.navigationDelegate = self;
        self.webView.backgroundColor = OSReaderPageColor(self.theme);
        self.webView.opaque = YES;
        self.webView.hidden = YES;
        [self.view addSubview:self.webView];
    } else {
        self.legacyWebView = [[UIWebView alloc] initWithFrame:CGRectZero];
        self.legacyWebView.delegate = self;
        self.legacyWebView.backgroundColor = OSReaderPageColor(self.theme);
        self.legacyWebView.opaque = YES;
        self.legacyWebView.scalesPageToFit = NO;
        self.legacyWebView.hidden = YES;
        [self.view addSubview:self.legacyWebView];
    }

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

    [self setupPageScrolling];
    [self setupShadows];
    [self setupGestures];

    [self.spinner startAnimating];
    [self openBook];
}

- (void)setupPageScrolling {
    UIScrollView *scrollView = [self pageScrollView];
    scrollView.pagingEnabled = YES;
    scrollView.bounces = YES;
    scrollView.alwaysBounceHorizontal = YES;
    scrollView.alwaysBounceVertical = NO;
    scrollView.showsHorizontalScrollIndicator = NO;
    scrollView.showsVerticalScrollIndicator = NO;
    scrollView.decelerationRate = UIScrollViewDecelerationRateFast;
    scrollView.scrollsToTop = NO;
    [scrollView addObserver:self forKeyPath:@"contentOffset" options:NSKeyValueObservingOptionNew context:NULL];
}

- (void)setupShadows {
    self.leftShadowView = [[UIView alloc] initWithFrame:CGRectZero];
    self.leftShadowView.userInteractionEnabled = NO;
    self.leftShadowView.hidden = YES;
    self.leftShadowLayer = [CAGradientLayer layer];
    self.leftShadowLayer.colors = @[(id)[UIColor colorWithWhite:0.0 alpha:0.20].CGColor,
                                    (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor];
    self.leftShadowLayer.startPoint = CGPointMake(0.0, 0.5);
    self.leftShadowLayer.endPoint = CGPointMake(1.0, 0.5);
    [self.leftShadowView.layer addSublayer:self.leftShadowLayer];
    [self.view addSubview:self.leftShadowView];

    self.rightShadowView = [[UIView alloc] initWithFrame:CGRectZero];
    self.rightShadowView.userInteractionEnabled = NO;
    self.rightShadowView.hidden = YES;
    self.rightShadowLayer = [CAGradientLayer layer];
    self.rightShadowLayer.colors = @[(id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
                                     (id)[UIColor colorWithWhite:0.0 alpha:0.20].CGColor];
    self.rightShadowLayer.startPoint = CGPointMake(0.0, 0.5);
    self.rightShadowLayer.endPoint = CGPointMake(1.0, 0.5);
    [self.rightShadowView.layer addSublayer:self.rightShadowLayer];
    [self.view addSubview:self.rightShadowView];
}

- (void)setupGestures {
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    tap.numberOfTapsRequired = 1;
    tap.cancelsTouchesInView = NO;
    tap.delegate = self;
    [[self pageContentView] addGestureRecognizer:tap];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat barHeight = self.chromeHidden ? 0.0 : 44.0;
    CGRect webFrame = CGRectMake(0.0, 0.0, bounds.size.width, MAX(1.0, bounds.size.height - barHeight));
    UIView *pageView = [self pageContentView];
    BOOL sizeChanged = !CGSizeEqualToSize(webFrame.size, pageView.bounds.size);
    if (sizeChanged) self.busy = YES;

    pageView.frame = webFrame;
    self.toolbar.hidden = self.chromeHidden;
    self.toolbar.frame = CGRectMake(0.0, bounds.size.height - barHeight, bounds.size.width, barHeight);

    CGFloat shadowWidth = 16.0;
    self.leftShadowView.frame = CGRectMake(0.0, 0.0, shadowWidth, webFrame.size.height);
    self.leftShadowLayer.frame = self.leftShadowView.bounds;
    self.rightShadowView.frame = CGRectMake(webFrame.size.width - shadowWidth, 0.0, shadowWidth, webFrame.size.height);
    self.rightShadowLayer.frame = self.rightShadowView.bounds;

    CGFloat centerY = floor(bounds.size.height * 0.45);
    self.spinner.center = CGPointMake(bounds.size.width / 2.0, centerY - 16.0);
    self.loadingLabel.frame = CGRectMake(20.0, centerY + 4.0, bounds.size.width - 40.0, 24.0);

    if (sizeChanged) {
        if (self.book && self.pageCount > 0 && !pageView.hidden) {
            NSInteger keep = self.currentPage;
            __weak typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                ReaderViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (!strongSelf.book || strongSelf.pageCount <= 0) {
                    strongSelf.busy = NO;
                    return;
                }
                [strongSelf applyReaderLayoutToPage:keep completion:^{
                    strongSelf.busy = NO;
                }];
            });
        } else {
            self.busy = NO;
        }
    }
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
            [strongSelf pageContentView].hidden = NO;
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
    self.busy = YES;
    self.pageCount = 0;
    self.currentPage = 0;
    [[self pageScrollView] setContentOffset:CGPointZero animated:NO];
    [self updateShadows];
    EPUBChapter *chapter = self.book.chapters[(NSUInteger)self.currentIndex];
    NSURL *fileURL = [NSURL fileURLWithPath:chapter.filePath];
    if (self.webView) {
        NSURL *rootURL = [NSURL fileURLWithPath:self.book.directory];
        [self.webView loadFileURL:fileURL allowingReadAccessToURL:rootURL];
    } else {
        [self.legacyWebView loadRequest:[NSURLRequest requestWithURL:fileURL]];
    }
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

#pragma mark - Pagination

// Runs JavaScript in the page view. UIWebView only runs it on the main thread
// and returns a string, so the result is passed to the same block.
- (void)evaluateReaderScript:(NSString *)script completion:(void (^)(id result))completion {
    if (self.webView) {
        [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
            if (completion) completion(result);
        }];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        ReaderViewController *strongSelf = weakSelf;
        if (!strongSelf) {
            if (completion) completion(nil);
            return;
        }
        NSString *result = [strongSelf.legacyWebView stringByEvaluatingJavaScriptFromString:script];
        if (completion) completion(result);
    });
}

- (void)applyReaderLayoutToPage:(NSInteger)wantedPage completion:(void (^)(void))completion {
    NSString *theme = self.theme ?: @"light";
    __weak typeof(self) weakSelf = self;
    [self evaluateReaderScript:OSReaderLayoutScript() completion:^(id scriptResult) {
        ReaderViewController *strongSelf = weakSelf;
        if (!strongSelf) {
            if (completion) completion();
            return;
        }
        NSString *call = [NSString stringWithFormat:@"window.OSReaderLayout ? OSReaderLayout('%@', %.2f) : 0",
                          theme, strongSelf.zoom];
        [strongSelf evaluateReaderScript:call completion:^(id result) {
            ReaderViewController *again = weakSelf;
            if (!again) {
                if (completion) completion();
                return;
            }
            NSInteger pages = [result respondsToSelector:@selector(integerValue)] ? [result integerValue] : 1;
            if (pages < 1) pages = 1;
            again.pageCount = pages;
            NSInteger page = MAX(0, MIN(wantedPage, pages - 1));
            again.currentPage = page;
            UIScrollView *scrollView = [again pageScrollView];
            [scrollView setContentOffset:CGPointMake(page * scrollView.bounds.size.width, 0.0) animated:NO];
            [again updateShadows];
            // WebKit may update the content size a moment after the layout.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                ReaderViewController *late = weakSelf;
                if (!late || late.pageCount < 1) return;
                UIScrollView *lateScroll = [late pageScrollView];
                NSInteger safePage = MAX(0, MIN(page, late.pageCount - 1));
                [lateScroll setContentOffset:CGPointMake(safePage * lateScroll.bounds.size.width, 0.0) animated:NO];
                [late updateShadows];
            });
            if (completion) completion();
        }];
    }];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object != [self pageScrollView]) return;
    if (self.busy) return;
    if (!self.book || self.pageCount <= 0 || [self pageContentView].hidden) return;

    UIScrollView *scrollView = [self pageScrollView];
    CGFloat width = scrollView.bounds.size.width;
    if (width <= 0.0) return;
    CGFloat x = scrollView.contentOffset.x;
    CGFloat maxX = MAX(0.0, (self.pageCount - 1) * width);

    // Pull past the first or last page to go to the chapter before or after.
    if (x < -50.0) {
        [self turnToChapter:self.currentIndex - 1];
        return;
    }
    if (x > maxX + 50.0) {
        [self turnToChapter:self.currentIndex + 1];
        return;
    }

    NSInteger page = (NSInteger)lround(x / width);
    page = MAX(0, MIN(page, self.pageCount - 1));
    if (page != self.currentPage) self.currentPage = page;
    [self updateShadows];
}

- (void)updateShadows {
    UIScrollView *scrollView = [self pageScrollView];
    if (!scrollView || self.pageCount <= 1) {
        self.leftShadowView.hidden = YES;
        self.rightShadowView.hidden = YES;
        return;
    }
    CGFloat width = scrollView.bounds.size.width;
    CGFloat x = scrollView.contentOffset.x;
    CGFloat maxX = (self.pageCount - 1) * width;
    self.leftShadowView.hidden = (x <= 1.0);
    self.rightShadowView.hidden = (x >= maxX - 1.0);
    if (!self.leftShadowView.hidden) {
        self.leftShadowLayer.opacity = (float)MIN(1.0, (x / width) * 1.5);
    }
    if (!self.rightShadowView.hidden) {
        self.rightShadowLayer.opacity = (float)MIN(1.0, ((maxX - x) / width) * 1.5);
    }
}

#pragma mark - Actions

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    [self setChromeHidden:!self.chromeHidden];
}

- (BOOL)prefersStatusBarHidden {
    return self.chromeHidden;
}

- (void)setChromeHidden:(BOOL)hidden {
    if (self.chromeHidden == hidden) return;
    _chromeHidden = hidden;
    [self.navigationController setNavigationBarHidden:hidden animated:YES];
    [self setNeedsStatusBarAppearanceUpdate];
    self.toolbar.userInteractionEnabled = !hidden;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.2 animations:^{
        ReaderViewController *strongSelf = weakSelf;
        strongSelf.toolbar.alpha = hidden ? 0.0 : 1.0;
    }];
    [self.view setNeedsLayout];
}

- (void)turnToChapter:(NSInteger)index {
    if (!self.book || index < 0 || index >= (NSInteger)self.book.chapters.count) return;
    if (self.currentIndex == index) return;
    self.currentIndex = index;
    [self loadCurrentChapter];
}

- (void)previousChapter {
    [self turnToChapter:self.currentIndex - 1];
}

- (void)nextChapter {
    [self turnToChapter:self.currentIndex + 1];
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
    OSSetReaderZoomValue(zoom);
    self.zoom = OSReaderZoomValue();
    NSInteger keep = self.currentPage;
    if (!self.book || self.pageCount <= 0) return;
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    [self applyReaderLayoutToPage:keep completion:^{
        weakSelf.busy = NO;
    }];
}

#pragma mark - Page view delegates

// Follows a link inside the book or opens an outside link in Safari.
- (BOOL)shouldAllowNavigationToURL:(NSURL *)url linkActivated:(BOOL)linkActivated {
    if (!linkActivated || !url) return YES;
    if ([url isFileURL]) {
        NSInteger index = [self chapterIndexForPath:url.path];
        if (index != NSNotFound && index != self.currentIndex) {
            self.currentIndex = index;
            [self updateChrome];
            [self savePosition];
        }
        return YES;
    }
    NSString *scheme = [[url scheme] lowercaseString];
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        [[UIApplication sharedApplication] openURL:url];
        return NO;
    }
    return YES;
}

- (void)readerDidLoadPage {
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    [self applyReaderLayoutToPage:0 completion:^{
        weakSelf.busy = NO;
    }];
}

- (void)readerDidFailWithError:(NSError *)error {
    self.busy = NO;
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) return;
    if ([error.domain isEqualToString:@"WebKitErrorDomain"] && error.code == 102) return;
    self.navigationItem.title = @"Read Error";
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    BOOL allowed = [self shouldAllowNavigationToURL:navigationAction.request.URL
                                     linkActivated:(navigationAction.navigationType == WKNavigationTypeLinkActivated)];
    decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [self readerDidLoadPage];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self readerDidFailWithError:error];
}

- (BOOL)webView:(UIWebView *)webView shouldStartLoadWithRequest:(NSURLRequest *)request
    navigationType:(UIWebViewNavigationType)navigationType {
    return [self shouldAllowNavigationToURL:request.URL
                             linkActivated:(navigationType == UIWebViewNavigationTypeLinkClicked)];
}

- (void)webViewDidFinishLoad:(UIWebView *)webView {
    [self readerDidLoadPage];
}

- (void)webView:(UIWebView *)webView didFailLoadWithError:(NSError *)error {
    [self readerDidFailWithError:error];
}

@end
