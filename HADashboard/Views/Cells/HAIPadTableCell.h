#import <UIKit/UIKit.h>
@class HADashboardConfigSection, HAEntity;
@interface HAIPadTableCell : UICollectionViewCell
+ (CGFloat)preferredHeightForSection:(HADashboardConfigSection *)section width:(CGFloat)width;
- (void)configureWithSection:(HADashboardConfigSection *)section entities:(NSDictionary<NSString *, HAEntity *> *)entities;
@end
