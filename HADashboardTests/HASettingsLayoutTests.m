#import <XCTest/XCTest.h>
#import "HASettingsViewController.h"
#import "HAProximityWakeController.h"
#import "HAAuthManager.h"
#import "HAStrings.h"
#import "HADashboardViewController.h"

@interface HASettingsLayoutTests : XCTestCase
@end

@implementation HASettingsLayoutTests

- (UIView *)findIn:(UIView *)view identifier:(NSString *)identifier {
    if ([view.accessibilityIdentifier isEqualToString:identifier]) return view;
    for (UIView *child in view.subviews) {
        UIView *match = [self findIn:child identifier:identifier];
        if (match) return match;
    }
    return nil;
}

- (void)assertSettingsWidthForSize:(CGSize)size {
    HASettingsViewController *settings = [[HASettingsViewController alloc] init];
    settings.view.frame = (CGRect){CGPointZero, size};
    [settings.view setNeedsLayout];
    [settings.view layoutIfNeeded];

    UIButton *display = (UIButton *)[self findIn:settings.view identifier:@"settings.displayBehavior"];
    XCTAssertNotNil(display);
    XCTAssertFalse(display.translatesAutoresizingMaskIntoConstraints);
    XCTAssertEqualWithAccuracy(CGRectGetWidth(display.bounds), MIN(size.width - 40, 500), 1.0);
    XCTAssertEqualWithAccuracy(CGRectGetHeight(display.bounds), 44, 1.0);
    XCTAssertGreaterThan([display titleForState:UIControlStateNormal].length, 0u);

    // Check an existing row too, so a failed insert cannot silently collapse
    // adjacent controls while retaining the new button's own width.
    UIView *kiosk = [settings valueForKey:@"kioskSection"];
    UISwitch *toggle = [settings valueForKey:@"kioskSwitch"];
    UILabel *title = nil;
    for (UIView *child in kiosk.subviews) {
        if ([child isKindOfClass:[UILabel class]]) {
            title = (UILabel *)child;
            break;
        }
    }
    XCTAssertNotNil(title);
    XCTAssertGreaterThan(CGRectGetWidth(title.frame), 40);
    XCTAssertLessThanOrEqual(CGRectGetMaxX(title.frame), CGRectGetMinX(toggle.frame) - 11.5);
    XCTAssertEqualWithAccuracy(CGRectGetWidth(kiosk.bounds), CGRectGetWidth(display.bounds), 1.0);

    UISlider *quality = [settings valueForKey:@"liveStreamingQualitySlider"];
    XCTAssertNotNil(quality);
    XCTAssertGreaterThan(CGRectGetWidth(quality.bounds), 160);
}

- (void)testSettingsColumnFitsTabletPortraitLandscapeAndNarrowWidth {
    [self assertSettingsWidthForSize:CGSizeMake(768, 1024)];
    [self assertSettingsWidthForSize:CGSizeMake(1024, 768)];
    [self assertSettingsWidthForSize:CGSizeMake(320, 568)];
}

- (void)testDisplayEditorHasLabelsForScheduleAndLevels {
    HAAuthManager *auth = [HAAuthManager sharedManager];
    BOOL oldKiosk = auth.isKioskMode;
    HADisplayMode oldMode = [HADisplayPreferences mode];
    @try {
        [auth setKioskMode:YES];
        [HADisplayPreferences setMode:HADisplayModeSchedule];
        HASettingsViewController *settings = [[HASettingsViewController alloc] init];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
        [settings loadViewIfNeeded];
        UIButton *display = (UIButton *)[self findIn:settings.view identifier:@"settings.displayBehavior"];
        XCTAssertTrue(display.enabled);
        [display sendActionsForControlEvents:UIControlEventTouchUpInside];
        XCTAssertTrue([nav.topViewController isKindOfClass:[UITableViewController class]]);
        if (![nav.topViewController isKindOfClass:[UITableViewController class]]) return;

        UITableView *table = ((UITableViewController *)nav.topViewController).tableView;
        id<UITableViewDataSource> source = table.dataSource;
        XCTAssertEqual([source numberOfSectionsInTableView:table], 9);
        for (NSInteger row = 0; row < 4; row++) {
            NSIndexPath *indexPath = [NSIndexPath indexPathForRow:row inSection:1];
            UITableViewCell *cell = [source tableView:table cellForRowAtIndexPath:indexPath];
            XCTAssertGreaterThan(cell.textLabel.text.length, 0u);
            if (row < 3) XCTAssertGreaterThan(cell.detailTextLabel.text.length, 0u);
            else XCTAssertTrue([cell.accessoryView isKindOfClass:[UISwitch class]]);
        }
        for (NSInteger section = 2; section < 9; section++) {
            NSString *weekday = [source tableView:table titleForHeaderInSection:section];
            XCTAssertGreaterThan(weekday.length, 0u);
        }
    } @finally {
        [HADisplayPreferences setMode:oldMode];
        [auth setKioskMode:oldKiosk];
    }
}
- (void)testRussianSettingsOnTablet {
    NSString *old = [HAStrings overrideLanguageCode];
    @try {
        NSArray *codes = [HAStrings availableLanguageCodes];
        for (NSString *code in @[@"en", @"fr", @"ru"]) {
            XCTAssertTrue([codes containsObject:code]);
        }
        [HAStrings setOverrideLanguageCode:@"ru"];
        XCTAssertEqualObjects([HAStrings overrideLanguageCode], @"ru");
        XCTAssertEqualObjects([HAStrings activeLanguageCode], @"ru");
        XCTAssertEqualObjects([HAStrings localizedStringForKey:@"settings.nav_title"], @"Настройки");
        [self assertSettingsWidthForSize:CGSizeMake(768, 1024)];
        [self assertSettingsWidthForSize:CGSizeMake(1024, 768)];
        [HAStrings setOverrideLanguageCode:nil];
        XCTAssertNil([HAStrings overrideLanguageCode]);
    } @finally {
        [HAStrings setOverrideLanguageCode:old];
    }
}
- (void)testKioskNeverShowsPagePicker {
    for (NSUInteger count = 0; count <= 4; count++) {
        for (NSUInteger loading = 0; loading <= 1; loading++) {
            for (NSUInteger loaded = 0; loaded <= 1; loaded++) {
                XCTAssertFalse([HADashboardViewController shouldShowViewPickerForKioskMode:YES loading:loading viewsLoaded:loaded viewCount:count]);
                XCTAssertEqual([HADashboardViewController shouldShowViewPickerForKioskMode:NO loading:loading viewsLoaded:loaded viewCount:count], (!loading && loaded && count > 1));
            }
        }
    }
}

@end
