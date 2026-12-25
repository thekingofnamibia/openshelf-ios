#import <UIKit/UIKit.h>

// Shared colours: navy (ink), warm terracotta (accent), paper.
static inline UIColor *OSInkColor(void) {
    return [UIColor colorWithRed:0.11 green:0.22 blue:0.33 alpha:1.0];
}

static inline UIColor *OSAccentColor(void) {
    return [UIColor colorWithRed:0.78 green:0.35 blue:0.20 alpha:1.0];
}

static inline UIColor *OSSecondaryTextColor(void) {
    return [UIColor colorWithWhite:0.45 alpha:1.0];
}

// Reader preferences shared by the reader and the settings screen.
static inline CGFloat OSReaderZoomValue(void) {
    CGFloat zoom = [[NSUserDefaults standardUserDefaults] doubleForKey:@"ReaderTextZoom"];
    if (zoom < 0.7 || zoom > 2.0) zoom = 1.0;
    return zoom;
}

static inline void OSSetReaderZoomValue(CGFloat zoom) {
    CGFloat clamped = MIN(2.0, MAX(0.7, zoom));
    clamped = (CGFloat)round(clamped * 10.0) / 10.0;
    [[NSUserDefaults standardUserDefaults] setDouble:clamped forKey:@"ReaderTextZoom"];
}

static inline NSString *OSReaderThemeName(void) {
    NSString *theme = [[NSUserDefaults standardUserDefaults] stringForKey:@"ReaderTheme"];
    if ([theme isEqualToString:@"sepia"] || [theme isEqualToString:@"dark"]) return theme;
    return @"light";
}

static inline void OSSetReaderThemeName(NSString *theme) {
    [[NSUserDefaults standardUserDefaults] setObject:(theme ?: @"light") forKey:@"ReaderTheme"];
}

static inline UIColor *OSReaderPageColor(NSString *theme) {
    if ([theme isEqualToString:@"sepia"]) return [UIColor colorWithRed:0.957 green:0.925 blue:0.847 alpha:1.0];
    if ([theme isEqualToString:@"dark"]) return [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    return [UIColor whiteColor];
}
