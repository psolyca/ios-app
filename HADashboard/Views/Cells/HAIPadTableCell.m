#import "HAIPadTableCell.h"
#import "HAIPadTableConfig.h"
#import "HADashboardConfig.h"
#import "HAIconMapper.h"
#import "HATheme.h"
#import "HAEntity.h"

static CGFloat HAIPadTableClampedSize(NSDictionary *a, NSString *key, CGFloat low, CGFloat high) {
    return MAX(low, MIN(high, [a[key] doubleValue]));
}
static BOOL HasSecondary(NSDictionary *row) {
    for (NSDictionary *cell in row[@"cells"]) if ([cell[@"secondary"] count]) return YES;
    return NO;
}
static CGFloat RowHeight(NSDictionary *row, NSDictionary *a) {
    CGFloat value = HAIPadTableClampedSize(a, @"value_font_size", 12, 48);
    return MAX(HAIPadTableClampedSize(a, @"icon_size", 16, 48) + 10, value + (HasSecondary(row) ? MAX(20, value * .75) : 0) + 14);
}
static UIColor *Color(NSString *value, UIColor *fallback) {
    return value.length ? ([HATheme colorFromStringOrNil:value] ?: fallback) : fallback;
}

@interface HAIPadTableCell ()
@property (nonatomic, copy) NSDictionary *table;
@property (nonatomic, copy) NSDictionary *entities;
@property (nonatomic, assign) BOOL needsRebuild;
@property (nonatomic, assign) CGSize previousSize;
@end
@implementation HAIPadTableCell
+ (CGFloat)preferredHeightForSection:(HADashboardConfigSection *)section width:(CGFloat)width {
    NSDictionary *t = section.customProperties[@"ipadTable"];
    CGFloat h = 44 + ([t[@"title"] length] ? 28 : 0);
    for (NSDictionary *row in t[@"rows"]) h += RowHeight(row, t[@"appearance"]);
    return MAX(72, h);
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.contentView.backgroundColor = [HATheme cellBackgroundColor];
        self.contentView.layer.cornerRadius = 12;
        self.contentView.clipsToBounds = YES;
    }
    return self;
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.table = nil;
    self.entities = nil;
    self.needsRebuild = YES;
    for (UIView *v in self.contentView.subviews) [v removeFromSuperview];
}
- (void)configureWithSection:(HADashboardConfigSection *)section entities:(NSDictionary<NSString *,HAEntity *> *)entities {
    self.table = section.customProperties[@"ipadTable"];
    self.entities = entities;
    self.needsRebuild = YES;
    [self setNeedsLayout];
}
- (UILabel *)label:(NSString *)text frame:(CGRect)frame size:(CGFloat)size color:(UIColor *)color align:(NSTextAlignment)align {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.text = text;
    label.textColor = color;
    label.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
    label.textAlignment = align;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = .45;
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByClipping;
    [self.contentView addSubview:label];
    return label;
}
- (void)line:(CGRect)frame {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    v.backgroundColor = [[HATheme primaryTextColor] colorWithAlphaComponent:.15];
    [self.contentView addSubview:v];
}
- (void)value:(NSDictionary *)spec frame:(CGRect)frame size:(CGFloat)size unitSize:(CGFloat)unitSize appearance:(NSDictionary *)a {
    NSString *number = [HAIPadTableConfig textForSpec:spec entities:self.entities decimals:[a[@"decimals"] integerValue]];
    NSString *unit = [number isEqualToString:@"—"] ? @"" : [HAIPadTableConfig unitForSpec:spec entities:self.entities];
    UIColor *color = Color(spec[@"color"] ?: a[@"value_color"], [HATheme primaryTextColor]);
    UILabel *label = [self label:@"" frame:frame size:size color:color align:NSTextAlignmentCenter];
    NSMutableAttributedString *value = [[NSMutableAttributedString alloc] initWithString:number attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold], NSForegroundColorAttributeName: color}];
    if (unit.length) [value appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:unit] attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:unitSize weight:UIFontWeightMedium], NSForegroundColorAttributeName: color}]];
    label.attributedText = value;
    label.accessibilityLabel = value.string;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.contentView.bounds.size;
    if (!self.needsRebuild && CGSizeEqualToSize(size, self.previousSize)) return;
    self.previousSize = size;
    self.needsRebuild = NO;
    for (UIView *v in self.contentView.subviews) [v removeFromSuperview];
    NSDictionary *t = self.table, *a = t[@"appearance"];
    NSArray *rows = t[@"rows"], *headers = t[@"headers"];
    if (!headers.count || !rows.count) return;
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat pad = 10, y = 8;
    if (width <= 30) return;
    UIColor *muted = [HATheme secondaryTextColor];
    if ([t[@"title"] length]) {
        [self label:t[@"title"] frame:CGRectMake(pad,y,width-2*pad,24) size:17 color:[HATheme primaryTextColor] align:NSTextAlignmentLeft];
        y += 28;
    }
    CGFloat iconSize = HAIPadTableClampedSize(a, @"icon_size", 16, 48);
    BOOL names = [a[@"show_resource_names"] boolValue];
    CGFloat leading = MIN(width * .29, names ? 120 : MAX(52, iconSize + 12));
    CGFloat column = (width - 2*pad - leading) / headers.count;
    if (column < 12) return;
    for (NSUInteger i=0; i<headers.count; i++) [self label:headers[i] frame:CGRectMake(pad+leading+i*column+3,y,column-6,28) size:17 color:muted align:NSTextAlignmentCenter];
    y += 30;
    CGFloat dividerStart = y - 28;
    CGFloat valueSize = HAIPadTableClampedSize(a, @"value_font_size", 12, 48);
    CGFloat unitSize = HAIPadTableClampedSize(a, @"unit_font_size", 7, valueSize);
    for (NSDictionary *row in rows) {
        CGFloat h = RowHeight(row, a);
        if ([a[@"horizontal_dividers"] boolValue]) [self line:CGRectMake(pad,y,width-2*pad,1)];
        BOOL showName = names || [row[@"always_name"] boolValue];
        NSString *glyph = [row[@"icon"] length] ? [HAIconMapper glyphForIconName:row[@"icon"]] : nil;
        if (glyph.length && [row[@"icon"] length]) {
            CGFloat ih = showName ? MIN(iconSize, h-25) : MIN(iconSize,h-8);
            UILabel *icon = [self label:glyph frame:CGRectMake(pad,y+(showName ? 4 : (h-ih)/2),leading,ih) size:ih color:Color(row[@"icon_color"], muted) align:NSTextAlignmentCenter];
            icon.font = [HAIconMapper mdiFontOfSize:ih];
        }
        if (showName) [self label:row[@"name"] frame:CGRectMake(pad,y+(glyph.length && [row[@"icon"] length] ? h-22 : (h-22)/2),leading,22) size:15 color:muted align:NSTextAlignmentCenter];
        NSArray *cells = row[@"cells"];
        for (NSUInteger i=0;i<headers.count && i<cells.count;i++) {
            NSDictionary *c = cells[i]; BOOL secondary = [c[@"secondary"] count] > 0;
            CGFloat x = pad+leading+i*column+4;
            if (secondary) {
                CGFloat top = y+5, mainH = h*.54;
                [self value:c[@"value"] frame:CGRectMake(x,top,column-8,mainH) size:valueSize unitSize:unitSize appearance:a];
                [self value:c[@"secondary"] frame:CGRectMake(x,top+mainH,column-8,h-mainH-9) size:valueSize*.75 unitSize:unitSize*.75 appearance:a];
            } else {
                [self value:c[@"value"] frame:CGRectMake(x,y+3,column-8,h-6) size:valueSize unitSize:unitSize appearance:a];
            }
        }
        y+=h;
    }
    if ([a[@"vertical_dividers"] boolValue]) for (NSUInteger i=0;i<headers.count;i++) [self line:CGRectMake(pad+leading+i*column,dividerStart,1,y-dividerStart)];
}
@end
