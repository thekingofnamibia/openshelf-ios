#import "AppDelegate.h"
#import "SearchViewController.h"
#import "LibraryViewController.h"
#import "SettingsViewController.h"
#import "Style.h"

static UIImage *OSHomeIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24.0, 24.0), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor blackColor] setStroke];
    CGContextSetLineWidth(ctx, 1.8);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    // Roof.
    CGContextMoveToPoint(ctx, 3.0, 11.0);
    CGContextAddLineToPoint(ctx, 12.0, 3.5);
    CGContextAddLineToPoint(ctx, 21.0, 11.0);
    CGContextStrokePath(ctx);
    // Walls.
    CGContextMoveToPoint(ctx, 5.5, 10.5);
    CGContextAddLineToPoint(ctx, 5.5, 20.0);
    CGContextAddLineToPoint(ctx, 18.5, 20.0);
    CGContextAddLineToPoint(ctx, 18.5, 10.5);
    CGContextStrokePath(ctx);
    // Door.
    CGContextMoveToPoint(ctx, 10.0, 20.0);
    CGContextAddLineToPoint(ctx, 10.0, 14.5);
    CGContextAddLineToPoint(ctx, 14.0, 14.5);
    CGContextAddLineToPoint(ctx, 14.0, 20.0);
    CGContextStrokePath(ctx);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *OSLibraryIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24.0, 24.0), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor blackColor] setStroke];
    CGContextSetLineWidth(ctx, 1.8);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextStrokeRect(ctx, CGRectMake(3.0, 5.0, 5.0, 14.0));
    CGContextStrokeRect(ctx, CGRectMake(9.5, 3.0, 5.0, 16.0));
    CGContextMoveToPoint(ctx, 15.0, 5.0);
    CGContextAddLineToPoint(ctx, 20.0, 4.2);
    CGContextAddLineToPoint(ctx, 21.3, 18.4);
    CGContextAddLineToPoint(ctx, 16.3, 19.2);
    CGContextClosePath(ctx);
    CGContextStrokePath(ctx);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *OSSettingsIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24.0, 24.0), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor blackColor] setStroke];
    [[UIColor blackColor] setFill];
    CGContextSetLineWidth(ctx, 1.8);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    // Three slider lines with knobs.
    CGFloat lines[3] = {6.0, 12.0, 18.0};
    CGFloat knobs[3] = {16.0, 8.0, 14.0};
    for (int i = 0; i < 3; i++) {
        CGContextMoveToPoint(ctx, 3.0, lines[i]);
        CGContextAddLineToPoint(ctx, 21.0, lines[i]);
        CGContextStrokePath(ctx);
        CGContextFillEllipseInRect(ctx, CGRectMake(knobs[i] - 2.2, lines[i] - 2.2, 4.4, 4.4));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    UIColor *ink = OSInkColor();
    [[UITabBar appearance] setTintColor:ink];
    [[UINavigationBar appearance] setTintColor:ink];
    [[UINavigationBar appearance] setTitleTextAttributes:@{NSForegroundColorAttributeName: ink}];
    [[UIBarButtonItem appearance] setTintColor:ink];

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor whiteColor];

    SearchViewController *search = [[SearchViewController alloc] init];
    UINavigationController *searchNav = [[UINavigationController alloc] initWithRootViewController:search];
    searchNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Home" image:OSHomeIcon() tag:0];

    LibraryViewController *library = [[LibraryViewController alloc] init];
    UINavigationController *libraryNav = [[UINavigationController alloc] initWithRootViewController:library];
    libraryNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Library" image:OSLibraryIcon() tag:1];

    SettingsViewController *settings = [[SettingsViewController alloc] init];
    UINavigationController *settingsNav = [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Settings" image:OSSettingsIcon() tag:2];

    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = @[searchNav, libraryNav, settingsNav];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
