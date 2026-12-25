#import "BookCell.h"
#import "GBBook.h"

static NSCache *gCoverCache = nil;

@implementation BookCell {
    UIImageView *_coverView;
    UILabel *_titleLabel;
    UILabel *_authorLabel;
    UILabel *_metaLabel;
    NSString *_coverURLString;
}

+ (void)initialize {
    if (self == [BookCell class]) {
        gCoverCache = [[NSCache alloc] init];
        gCoverCache.countLimit = 150;
    }
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _coverView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _coverView.contentMode = UIViewContentModeScaleAspectFill;
        _coverView.clipsToBounds = YES;
        _coverView.layer.cornerRadius = 3.0;
        _coverView.layer.borderWidth = 0.5;
        _coverView.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.12].CGColor;
        _coverView.backgroundColor = [UIColor colorWithWhite:0.93 alpha:1.0];
        [self.contentView addSubview:_coverView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
        _titleLabel.numberOfLines = 2;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.textColor = [UIColor colorWithWhite:0.1 alpha:1.0];
        [self.contentView addSubview:_titleLabel];

        _authorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _authorLabel.font = [UIFont systemFontOfSize:13.0];
        _authorLabel.numberOfLines = 1;
        _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _authorLabel.textColor = [UIColor colorWithWhite:0.35 alpha:1.0];
        [self.contentView addSubview:_authorLabel];

        _metaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _metaLabel.font = [UIFont systemFontOfSize:11.5];
        _metaLabel.numberOfLines = 1;
        _metaLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1.0];
        [self.contentView addSubview:_metaLabel];

        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    CGFloat coverHeight = height - 20.0;
    CGFloat coverWidth = round(coverHeight * 0.68);
    _coverView.frame = CGRectMake(15.0, 10.0, coverWidth, coverHeight);

    CGFloat textX = 15.0 + coverWidth + 12.0;
    CGFloat textWidth = width - textX - 8.0;
    _titleLabel.frame = CGRectMake(textX, 11.0, textWidth, 38.0);
    _authorLabel.frame = CGRectMake(textX, height - 45.0, textWidth, 18.0);
    _metaLabel.frame = CGRectMake(textX, height - 26.0, textWidth, 16.0);
}

- (void)configureWithBook:(GBBook *)book {
    _titleLabel.text = book.title;
    _authorLabel.text = book.authors;

    NSMutableArray *meta = [NSMutableArray array];
    [meta addObject:(book.source == GBBookSourceStandardEbooks ? @"Standard Ebooks" : @"Gutenberg")];
    if (book.languages.length) [meta addObject:book.languages];
    BOOL hasEPUB = book.epubURLString.length > 0 || book.bookPageURLString.length > 0;
    [meta addObject:hasEPUB ? @"EPUB" : @"No EPUB"];
    if (book.downloadCount > 0) {
        if (book.downloadCount >= 1000) {
            [meta addObject:[NSString stringWithFormat:@"%.1fk downloads", book.downloadCount / 1000.0]];
        } else {
            [meta addObject:[NSString stringWithFormat:@"%ld downloads", (long)book.downloadCount]];
        }
    }
    _metaLabel.text = [meta componentsJoinedByString:@" · "];
    _coverView.image = nil;
    [self loadCoverFromURLString:book.coverURLString];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _coverURLString = nil;
    _coverView.image = nil;
}

- (void)loadCoverFromURLString:(NSString *)urlString {
    _coverURLString = [urlString copy];
    if (!urlString.length) return;

    UIImage *cached = [gCoverCache objectForKey:urlString];
    if (cached) {
        _coverView.image = cached;
        return;
    }

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;
    __weak BookCell *weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (error || !data.length) return;
            UIImage *image = [UIImage imageWithData:data];
            if (!image) return;
            [gCoverCache setObject:image forKey:urlString];
            dispatch_async(dispatch_get_main_queue(), ^{
                BookCell *cell = weakSelf;
                if (cell && [cell->_coverURLString isEqualToString:urlString]) {
                    cell->_coverView.image = image;
                }
            });
        }];
    [task resume];
}

@end
