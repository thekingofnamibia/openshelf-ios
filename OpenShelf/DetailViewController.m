#import "DetailViewController.h"
#import "GBBook.h"
#import "GBClient.h"
#import "DownloadStore.h"
#import "ReaderViewController.h"
#import "Style.h"

// Adds the connection hint only when the error is a network error.
static NSString *OSFailureMessage(NSError *error, NSString *fallback) {
    NSString *message = error.localizedDescription ?: fallback;
    if (error && [error.domain isEqualToString:NSURLErrorDomain]) {
        message = [message stringByAppendingString:@"\nCheck your internet connection and try again."];
    }
    return message;
}

@interface DetailViewController () <UIDocumentInteractionControllerDelegate>

@property (nonatomic, strong) GBBook *book;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UILabel *subjectsLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *mainButton;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic, strong) UIButton *removeButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIDocumentInteractionController *docController;
@property (nonatomic, assign) BOOL downloading;

@end

@implementation DetailViewController

- (instancetype)initWithBook:(GBBook *)book {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _book = book;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Book";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);

    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];

    self.coverView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.coverView.contentMode = UIViewContentModeScaleAspectFit;
    self.coverView.clipsToBounds = YES;
    self.coverView.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1.0];
    self.coverView.layer.borderWidth = 0.5;
    self.coverView.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.12].CGColor;
    [self.scrollView addSubview:self.coverView];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:(isPad ? 26.0 : 20.0)];
    self.titleLabel.numberOfLines = 0;
    self.titleLabel.textColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.titleLabel.text = self.book.title;
    [self.scrollView addSubview:self.titleLabel];

    self.authorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.authorLabel.font = [UIFont systemFontOfSize:(isPad ? 17.0 : 15.0)];
    self.authorLabel.numberOfLines = 0;
    self.authorLabel.textColor = [UIColor colorWithWhite:0.3 alpha:1.0];
    self.authorLabel.text = self.book.authors;
    [self.scrollView addSubview:self.authorLabel];

    self.metaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.metaLabel.font = [UIFont systemFontOfSize:(isPad ? 13.0 : 12.0)];
    self.metaLabel.numberOfLines = 1;
    self.metaLabel.textColor = OSSecondaryTextColor();
    NSMutableArray *meta = [NSMutableArray array];
    [meta addObject:[self.book sourceName]];
    if (self.book.languages.length) [meta addObject:self.book.languages];
    if (self.book.downloadCount > 0) {
        [meta addObject:[NSString stringWithFormat:@"%ld downloads", (long)self.book.downloadCount]];
    }
    [meta addObject:@"Public domain"];
    self.metaLabel.text = [meta componentsJoinedByString:@" · "];
    [self.scrollView addSubview:self.metaLabel];

    self.subjectsLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.subjectsLabel.font = [UIFont systemFontOfSize:(isPad ? 15.0 : 13.0)];
    self.subjectsLabel.numberOfLines = 0;
    self.subjectsLabel.textColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    self.subjectsLabel.text = self.book.subjects.length ?
        [NSString stringWithFormat:@"Subjects: %@", self.book.subjects] : @"";
    [self.scrollView addSubview:self.subjectsLabel];

    self.mainButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.mainButton.titleLabel.font = [UIFont boldSystemFontOfSize:(isPad ? 18.0 : 17.0)];
    [self.mainButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.mainButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.8] forState:UIControlStateDisabled];
    self.mainButton.backgroundColor = OSAccentColor();
    self.mainButton.layer.cornerRadius = (isPad ? 10.0 : 9.0);
    [self.mainButton addTarget:self action:@selector(mainButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.mainButton];

    self.shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.shareButton.titleLabel.font = [UIFont systemFontOfSize:(isPad ? 16.0 : 15.0)];
    [self.shareButton setTitle:@"Open in Another App" forState:UIControlStateNormal];
    [self.shareButton setTitleColor:OSInkColor() forState:UIControlStateNormal];
    self.shareButton.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1.0];
    self.shareButton.layer.cornerRadius = (isPad ? 10.0 : 9.0);
    [self.shareButton addTarget:self action:@selector(shareButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.shareButton];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    [self.spinner sizeToFit];
    [self.scrollView addSubview:self.spinner];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.font = [UIFont systemFontOfSize:(isPad ? 15.0 : 13.0)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textColor = OSSecondaryTextColor();
    [self.scrollView addSubview:self.statusLabel];

    self.removeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.removeButton.titleLabel.font = [UIFont systemFontOfSize:(isPad ? 16.0 : 15.0)];
    [self.removeButton setTitle:@"Remove Download" forState:UIControlStateNormal];
    [self.removeButton setTitleColor:[UIColor colorWithRed:0.75 green:0.18 blue:0.15 alpha:1.0] forState:UIControlStateNormal];
    [self.removeButton addTarget:self action:@selector(removeButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.removeButton];

    [self loadCover];
    [self refreshState];
}

- (void)loadCover {
    NSString *urlString = self.book.coverURLString;
    if (!urlString.length) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithURL:url
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (error || !data.length) return;
            UIImage *image = [UIImage imageWithData:data];
            if (!image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.coverView.image = image;
            });
        }] resume];
}

- (CGFloat)heightForText:(NSString *)text font:(UIFont *)font width:(CGFloat)width {
    if (!text.length || width <= 0.0) return 0.0;
    NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine;
    CGRect rect = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                     options:options
                                  attributes:@{NSFontAttributeName: font}
                                     context:nil];
    return ceil(rect.size.height);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    self.scrollView.frame = bounds;
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat viewWidth = bounds.size.width;

    // Keep the detail text in a centred, readable column on iPad (portrait
    // and landscape) instead of stretching lines across the whole screen.
    CGFloat columnWidth = MIN(viewWidth, 700.0);
    CGFloat columnX = floor((viewWidth - columnWidth) / 2.0);
    CGFloat contentX = columnX + 20.0;
    CGFloat contentWidth = columnWidth - 40.0;

    CGFloat coverWidth = isPad ? 170.0 : 110.0;
    CGFloat coverHeight = isPad ? 255.0 : 165.0;
    self.coverView.frame = CGRectMake(contentX, 20.0, coverWidth, coverHeight);

    CGFloat textX = contentX + coverWidth + (isPad ? 22.0 : 16.0);
    CGFloat textWidth = contentX + contentWidth - textX;
    CGFloat y = 20.0;

    CGFloat titleHeight = [self heightForText:self.titleLabel.text font:self.titleLabel.font width:textWidth];
    self.titleLabel.frame = CGRectMake(textX, y, textWidth, titleHeight);
    y += titleHeight + (isPad ? 10.0 : 6.0);

    CGFloat authorHeight = [self heightForText:self.authorLabel.text font:self.authorLabel.font width:textWidth];
    self.authorLabel.frame = CGRectMake(textX, y, textWidth, authorHeight);
    y += authorHeight + (isPad ? 10.0 : 6.0);

    self.metaLabel.frame = CGRectMake(textX, y, textWidth, isPad ? 20.0 : 18.0);
    y += isPad ? 20.0 : 18.0;

    CGFloat bottom = MAX(CGRectGetMaxY(self.coverView.frame), y) + (isPad ? 26.0 : 18.0);

    NSString *subjects = self.subjectsLabel.text;
    CGFloat subjectsHeight = [self heightForText:subjects font:self.subjectsLabel.font width:contentWidth];
    self.subjectsLabel.frame = CGRectMake(contentX, bottom, contentWidth, subjectsHeight);
    bottom += subjectsHeight + (subjectsHeight > 0.0 ? (isPad ? 26.0 : 18.0) : 0.0);

    CGFloat buttonWidth = isPad ? MIN(contentWidth, 420.0) : contentWidth;
    CGFloat buttonHeight = isPad ? 52.0 : 48.0;
    CGFloat buttonX = contentX + floor((contentWidth - buttonWidth) / 2.0);
    self.mainButton.frame = CGRectMake(buttonX, bottom, buttonWidth, buttonHeight);
    bottom = CGRectGetMaxY(self.mainButton.frame) + 10.0;

    if (!self.shareButton.hidden) {
        CGFloat shareHeight = isPad ? 46.0 : 42.0;
        self.shareButton.frame = CGRectMake(buttonX, bottom, buttonWidth, shareHeight);
        bottom = CGRectGetMaxY(self.shareButton.frame) + 10.0;
    } else {
        self.shareButton.frame = CGRectZero;
    }

    CGFloat spinnerReserve = 28.0;
    CGFloat statusWidth = MIN(contentWidth - spinnerReserve, isPad ? 420.0 : contentWidth - spinnerReserve);
    CGFloat statusGroupWidth = statusWidth + spinnerReserve;
    CGFloat statusX = contentX + floor((contentWidth - statusGroupWidth) / 2.0);
    CGFloat statusHeight = [self heightForText:self.statusLabel.text font:self.statusLabel.font width:statusWidth];
    statusHeight = MAX(statusHeight, 20.0);
    self.statusLabel.frame = CGRectMake(statusX, bottom, statusWidth, statusHeight);
    self.spinner.center = CGPointMake(statusX + statusWidth + 14.0, bottom + statusHeight / 2.0);
    bottom += statusHeight + 10.0;

    if (!self.removeButton.hidden) {
        CGFloat removeHeight = isPad ? 40.0 : 36.0;
        self.removeButton.frame = CGRectMake(buttonX, bottom, buttonWidth, removeHeight);
        bottom += removeHeight + 4.0;
    } else {
        self.removeButton.frame = CGRectZero;
    }

    self.scrollView.contentSize = CGSizeMake(viewWidth, bottom + (isPad ? 40.0 : 24.0));
}

- (void)refreshState {
    BOOL downloaded = [DownloadStore isDownloaded:self.book];
    self.removeButton.hidden = !downloaded;
    self.shareButton.hidden = !downloaded;

    if (self.downloading) {
        self.mainButton.enabled = NO;
        self.mainButton.alpha = 0.55;
        [self.mainButton setTitle:@"Downloading…" forState:UIControlStateNormal];
        if (self.book.source == GBBookSourceStandardEbooks && !self.book.epubURLString.length) {
            self.statusLabel.text = @"Finding the download link…";
        } else {
            self.statusLabel.text = @"Saving to your Library…";
        }
        [self.spinner startAnimating];
    } else if (downloaded) {
        self.mainButton.enabled = YES;
        self.mainButton.alpha = 1.0;
        [self.mainButton setTitle:@"Read" forState:UIControlStateNormal];
        self.statusLabel.text = @"Saved in Library. Read it here or open it in another app.";
        [self.spinner stopAnimating];
    } else if (![self hasEPUB]) {
        self.mainButton.enabled = NO;
        self.mainButton.alpha = 0.55;
        [self.mainButton setTitle:@"No EPUB available" forState:UIControlStateNormal];
        self.statusLabel.text = @"This title has no EPUB file on its source.";
        [self.spinner stopAnimating];
    } else {
        self.mainButton.enabled = YES;
        self.mainButton.alpha = 1.0;
        [self.mainButton setTitle:@"Download EPUB" forState:UIControlStateNormal];
        self.statusLabel.text = [NSString stringWithFormat:@"Free public-domain book from %@.", [self.book sourceName]];
        [self.spinner stopAnimating];
    }

    [self.view setNeedsLayout];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Actions

- (BOOL)hasEPUB {
    return self.book.epubURLString.length > 0 || self.book.bookPageURLString.length > 0;
}

- (void)mainButtonTapped {
    if (self.downloading) return;
    if ([DownloadStore isDownloaded:self.book]) {
        [self readBook];
        return;
    }
    if (![self hasEPUB]) return;
    [self beginDownload];
}

- (void)beginDownload {
    if (self.book.source == GBBookSourceStandardEbooks) {
        // Standard Ebooks: always get a fresh download link first. The link has a
        // short-lived token, so it is not reused after a failed try.
        self.book.epubURLString = nil;
        self.downloading = YES;
        [self refreshState];
        __weak typeof(self) weakSelf = self;
        [[GBClient sharedClient] resolveEPUBForStandardEbooksBook:self.book
            handler:^(NSString *epubURLString, NSError *error) {
                DetailViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (error || !epubURLString.length) {
                    strongSelf.downloading = NO;
                    [strongSelf refreshState];
                    [strongSelf showAlertTitle:@"Download Failed"
                                       message:OSFailureMessage(error, @"No EPUB download link was found.")];
                    return;
                }
                strongSelf.book.epubURLString = epubURLString;
                [strongSelf startEPUBDownload];
            }];
        return;
    }
    [self startEPUBDownload];
}

- (void)startEPUBDownload {
    self.downloading = YES;
    [self refreshState];

    NSURL *url = [NSURL URLWithString:self.book.epubURLString];
    if (!url) {
        self.downloading = NO;
        [self refreshState];
        [self showAlertTitle:@"Download Failed" message:@"The download address is not valid."];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:60.0];
    [request setValue:@"OpenShelf/1.10 (public-domain ebook downloader for iOS)" forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDownloadTask *task = [[NSURLSession sharedSession] downloadTaskWithRequest:request
        completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
            // The temp file is removed when this block returns, so move it now.
            NSError *failure = error;
            BOOL saved = NO;
            if (!failure && [response isKindOfClass:[NSHTTPURLResponse class]]) {
                NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                if (status != 200) {
                    failure = [NSError errorWithDomain:@"OpenShelf" code:20
                        userInfo:@{NSLocalizedDescriptionKey:
                            [NSString stringWithFormat:@"The server answered with error %ld.", (long)status]}];
                }
            }
            if (!failure && location) {
                NSError *moveError = nil;
                saved = [DownloadStore storeDownloadedFileAtURL:location forBook:self.book error:&moveError];
                if (!saved) failure = moveError;
            }
            if (!failure && !saved) {
                failure = [NSError errorWithDomain:@"OpenShelf" code:21
                    userInfo:@{NSLocalizedDescriptionKey: @"The file could not be saved."}];
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                DetailViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf.downloading = NO;
                [strongSelf refreshState];
                if (failure) {
                    [strongSelf showAlertTitle:@"Download Failed"
                                       message:OSFailureMessage(failure, @"The download failed.")];
                } else {
                    [strongSelf showDownloadedAlert];
                }
            });
        }];
    [task resume];
}

- (void)showDownloadedAlert {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Saved to Library"
                         message:@"The EPUB is now in your Library tab."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Read Now" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            [weakSelf readBook];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)readBook {
    if (![DownloadStore isDownloaded:self.book]) return;
    ReaderViewController *reader = [[ReaderViewController alloc]
        initWithFilePath:[DownloadStore pathForBook:self.book]
                   title:self.book.title];
    [self.navigationController pushViewController:reader animated:YES];
}

- (void)shareButtonTapped {
    [self openCurrentFile];
}

- (void)openCurrentFile {
    NSURL *fileURL = [NSURL fileURLWithPath:[DownloadStore pathForBook:self.book]];
    self.docController = [UIDocumentInteractionController interactionControllerWithURL:fileURL];
    self.docController.UTI = @"org.idpf.epub-container";
    self.docController.name = [DownloadStore fileNameForBook:self.book];
    self.docController.delegate = self;

    BOOL shown = [self.docController presentOptionsMenuFromRect:self.shareButton.bounds
                                                         inView:self.shareButton
                                                       animated:YES];
    if (!shown) {
        shown = [self.docController presentOpenInMenuFromRect:self.shareButton.bounds
                                                       inView:self.shareButton
                                                     animated:YES];
    }
    if (!shown) {
        [self showAlertTitle:@"No Other App"
                     message:@"No other app on this device can open an EPUB file right now."];
    }
}

- (void)removeButtonTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Remove Download"
                                                                   message:@"Delete this EPUB from your Library?"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            DetailViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSError *error = nil;
            if (![DownloadStore deleteFileNamed:[DownloadStore fileNameForBook:strongSelf.book] error:&error]) {
                [strongSelf showAlertTitle:@"Could Not Remove" message:error.localizedDescription ?: @"Unknown error."];
            }
            [strongSelf refreshState];
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
