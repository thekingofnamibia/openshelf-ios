#import <UIKit/UIKit.h>

@class GBBook;

@interface BookCell : UITableViewCell

- (void)configureWithBook:(GBBook *)book;

@end
