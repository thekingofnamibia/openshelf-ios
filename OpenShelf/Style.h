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
