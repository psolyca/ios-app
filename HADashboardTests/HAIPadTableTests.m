#import <XCTest/XCTest.h>
#import "HAIPadTableConfig.h"
#import "HAIPadTableCell.h"
#import "HAEntity.h"
#import "HALovelaceParser.h"
#import "HADashboardConfig.h"
#import "HAEntityCellFactory.h"
#import "HAEntityDisplayHelper.h"
#import "HASensorEntityCell.h"
#import "HAGraphCardCell.h"
#import "HAGraphView.h"
#import "HAWeatherEntityCell.h"
#import "HAStrings.h"

@interface HAWeatherEntityCell (Weather361Testing)
- (void)renderForecast:(NSArray *)forecast entity:(HAEntity *)entity;
@end

@interface HAGraphCardCell (PowerPrecisionTesting)
- (void)updateStatsFromPoints:(NSArray *)points;
- (void)renderSingleHistoryWithLivePoint;
@end

@interface HAIPadTableTests : XCTestCase
@end
@implementation HAIPadTableTests
- (HAEntity *)entity:(NSString *)eid state:(NSString *)state unit:(NSString *)unit {
    return [[HAEntity alloc] initWithDictionary:@{@"entity_id": eid, @"state": state, @"attributes": @{@"unit_of_measurement": unit}}];
}
- (NSDictionary *)expenseCard {
    return @{@"type": @"custom:ipad-expenses", @"title": @"Расходы", @"electricity_tariff": @9.32, @"gas_tariff": @9.39,
             @"today": @{@"electricity": @"sensor.ed", @"gas": @"sensor.gd"},
             @"month": @{@"electricity": @"sensor.em", @"gas": @"sensor.gm"}};
}
- (void)testWhConversionAndUnroundedTotal {
    NSDictionary *config = [HAIPadTableConfig normalizeCard:[self expenseCard]];
    NSDictionary *entities = @{@"sensor.ed": [self entity:@"sensor.ed" state:@"8811.25" unit:@"Wh"], @"sensor.gd": [self entity:@"sensor.gd" state:@"10.39" unit:@"m³"]};
    NSArray *rows = config[@"rows"];
    NSDictionary *electric = rows[0][@"cells"][0];
    NSNumber *energy = [HAIPadTableConfig numberForSpec:electric[@"value"] entities:entities];
    XCTAssertEqualWithAccuracy(energy.doubleValue, 8.81125, .00001);
    NSNumber *total = [HAIPadTableConfig numberForSpec:rows[2][@"cells"][0][@"value"] entities:entities];
    XCTAssertEqualWithAccuracy(total.doubleValue, 8.81125*9.32+10.39*9.39, .0001);
    XCTAssertNil([HAIPadTableConfig numberForSpec:rows[2][@"cells"][1][@"value"] entities:entities]);
    XCTAssertEqual([HAIPadTableConfig entityIds:config].count, 4u);
}
- (void)testMissingAndUnsupportedEnergyUnitsDoNotBecomeZero {
    NSDictionary *spec = @{@"entity": @"sensor.x", @"unit": @"kWh"};
    NSDictionary *entities = @{@"sensor.x": [self entity:@"sensor.x" state:@"1234" unit:@"W"]};
    XCTAssertNil([HAIPadTableConfig numberForSpec:spec entities:entities]);
    XCTAssertEqualObjects([HAIPadTableConfig textForSpec:spec entities:entities decimals:0], @"—");
}
- (void)testGenericSecondaryDependenciesAndParserRouting {
    NSDictionary *card = @{@"type": @"custom:ipad-table", @"title": @"Сводка", @"headers": @[@"Now", @"Daily"],
                           @"rows": @[@{@"icon": @"mdi:flash", @"cells": @[@{@"entity": @"sensor.power", @"secondary_entity": @"sensor.cost"}, @"sensor.daily"]}]};
    NSDictionary *t = [HAIPadTableConfig normalizeCard:card];
    XCTAssertEqual([HAIPadTableConfig entityIds:t].count, 3u);
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[card];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    XCTAssertEqual(cfg.items.count, 1u);
    XCTAssertEqualObjects(cfg.items.firstObject.cardType, @"ipad-table");
    XCTAssertNotNil(cfg.sections.firstObject.customProperties[@"ipadTable"]);
    XCTAssertEqualObjects([HAEntityCellFactory reuseIdentifierForEntity:nil cardType:@"ipad-table"], @"HAIPadTableCell");
    XCTAssertGreaterThan([HAIPadTableCell preferredHeightForSection:cfg.sections.firstObject width:600], 70);
}
- (void)testGraphAndCameraTypes {
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"custom:ipad-graph", @"title": @"Power", @"hours_to_show": @1000,
                     @"entities": @[@{@"entity": @"sensor.power", @"color": @"#86EFAC"}]},
                   @{@"type": @"custom:ipad-camera", @"entity": @"camera.front"}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    XCTAssertEqual(cfg.items.count, 2u);
    XCTAssertEqualObjects(cfg.items[0].cardType, @"graph");
    XCTAssertEqualObjects(cfg.sections[0].customProperties[@"hours_to_show"], @168);
    XCTAssertEqualObjects(cfg.items[1].entityId, @"camera.front");
    XCTAssertEqualObjects([HAEntityCellFactory reuseIdentifierForEntity:nil cardType:@"custom:ipad-camera"], @"HACameraEntityCell");
}
- (void)testPowerDisplayPrecision {
    HAEntity *power = [self entity:@"sensor.power" state:@"539.599975585938" unit:@"W"];
    NSInteger decimals = [HAEntityDisplayHelper displayDecimalsForUnit:power.unitOfMeasurement configuredDecimals:nil defaultDecimals:2];
    XCTAssertEqual(decimals, 0);
    XCTAssertEqualObjects([HAEntityDisplayHelper formattedStateForEntity:power decimals:decimals], @"540");
    XCTAssertEqualObjects(power.state, @"539.599975585938");
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"Вт" configuredDecimals:nil defaultDecimals:2], 0);
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"°C" configuredDecimals:nil defaultDecimals:2], 2);
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"kWh" configuredDecimals:nil defaultDecimals:2], 2);
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"W" configuredDecimals:@1 defaultDecimals:2], 1);
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"W" configuredDecimals:@-5 defaultDecimals:2], 0);
    XCTAssertEqual([HAEntityDisplayHelper displayDecimalsForUnit:@"W" configuredDecimals:@99 defaultDecimals:2], 6);
}

- (void)testGraphAndSensorDisplayWholeWatts {
    HAEntity *power = [self entity:@"sensor.power" state:@"539.599975585938" unit:@"W"];
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"custom:ipad-graph", @"title": @"Power", @"entities": @[@"sensor.power"],
                    @"show": @{@"extrema": @YES, @"average": @YES}},
                   @{@"type": @"sensor", @"entity": @"sensor.power"}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    HAGraphCardCell *graph = [[HAGraphCardCell alloc] initWithFrame:CGRectMake(0, 0, 300, 180)];
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    XCTAssertEqualObjects([(UILabel *)[graph valueForKey:@"valueLabel"] text], @"540");
    HAGraphView *graphView = [graph valueForKey:@"graphView"];
    XCTAssertEqualObjects(graphView.displayUnit, @"W");
    NSArray *points = @[@{@"value": @327.4, @"timestamp": @1}, @{@"value": @540.2, @"timestamp": @2}];
    [graph updateStatsFromPoints:points];
    NSString *stats = [(UILabel *)[graph valueForKey:@"statsLabel"] text];
    XCTAssertTrue([stats containsString:@"Min: 327"]);
    XCTAssertTrue([stats containsString:@"Avg: 434"]);
    XCTAssertTrue([stats containsString:@"Max: 540"]);
    XCTAssertEqualObjects(points[0][@"value"], @327.4);
    HASensorEntityCell *sensor = [[HASensorEntityCell alloc] initWithFrame:CGRectMake(0, 0, 300, 100)];
    [sensor configureWithEntity:power configItem:cfg.items.lastObject];
    XCTAssertEqualObjects([(UILabel *)[sensor valueForKey:@"valueLabel"] text], @"540");
    HAEntity *missing = [self entity:@"sensor.power" state:@"unavailable" unit:@"W"];
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": missing}];
    XCTAssertEqualObjects([(UILabel *)[graph valueForKey:@"valueLabel"] text], @"unavailable");
}

- (void)testCardDecimalsOverridePassesThroughParser {
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"custom:ipad-graph", @"entities": @[@"sensor.power"], @"decimals": @0},
                   @{@"type": @"sensor", @"entity": @"sensor.other", @"decimals": @0}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    XCTAssertEqualObjects(cfg.sections.firstObject.customProperties[@"decimals"], @0);
    XCTAssertEqualObjects(cfg.items.lastObject.customProperties[@"decimals"], @0);
}

- (void)testSingleGraphLivePointPreservesHistoryAndRejectsStaleState {
    HAEntity *power = [self entity:@"sensor.power" state:@"539.599975585938" unit:@"W"];
    power.lastChanged = @"2026-12-19T11:30:00+00:00";
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"custom:ipad-graph", @"title": @"Power", @"entities": @[@"sensor.power"],
                    @"time_zone": @"Europe/Moscow", @"show": @{@"extrema": @YES, @"average": @YES}}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    HAGraphCardCell *graph = [[HAGraphCardCell alloc] initWithFrame:CGRectMake(0, 0, 300, 180)];
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    HAGraphView *view = [graph valueForKey:@"graphView"];
    XCTAssertEqualObjects(view.displayTimeZone.name, @"Europe/Moscow");
    XCTAssertGreaterThan(view.plotRightInset, 0);
    NSDictionary *live = [graph valueForKey:@"latestSinglePoint"];
    XCTAssertNotNil(live);
    double liveTime = [live[@"timestamp"] doubleValue];
    NSArray *history = @[@{@"value": @300, @"timestamp": @(liveTime - 300)},
                         @{@"value": @2400, @"timestamp": @(liveTime - 60)}];
    [graph setValue:history forKey:@"singleHistoryPoints"];
    [graph renderSingleHistoryWithLivePoint];
    XCTAssertEqual(view.dataPoints.count, 3u);
    XCTAssertEqualWithAccuracy([view.dataPoints.lastObject[@"value"] doubleValue], 539.599975585938, .000001);
    XCTAssertEqual(history.count, 2u);
    power.state = @"600.2";
    power.lastChanged = @"2026-12-19T11:30:25+00:00";
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    XCTAssertEqual(view.dataPoints.count, 3u);
    XCTAssertEqualWithAccuracy([view.dataPoints.lastObject[@"value"] doubleValue], 600.2, .000001);
    power.state = @"800";
    power.lastChanged = @"2026-12-19T11:29:00+00:00";
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    XCTAssertEqualWithAccuracy([view.dataPoints.lastObject[@"value"] doubleValue], 600.2, .000001);
    power.state = @"unavailable";
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    XCTAssertEqualObjects(view.dataPoints, history);
}

- (void)testGraphHeaderStyleAndTimeAxis {
    HAEntity *power = [self entity:@"sensor.power" state:@"539.6" unit:@"W"];
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"custom:ipad-graph", @"entities": @[@"sensor.power"],
                    @"show_title": @NO, @"value_alignment": @"right", @"value_font_size": @36,
                    @"unit_font_size": @18, @"hours_to_show": @24}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    HAGraphCardCell *graph = [[HAGraphCardCell alloc] initWithFrame:CGRectMake(0, 0, 300, 180)];
    [graph configureWithSection:cfg.sections.firstObject entities:@{@"sensor.power": power}];
    XCTAssertTrue([(UILabel *)[graph valueForKey:@"nameLabel"] isHidden]);
    XCTAssertEqualWithAccuracy([(UILabel *)[graph valueForKey:@"valueLabel"] font].pointSize, 36, 0.1);
    XCTAssertEqualWithAccuracy([(UILabel *)[graph valueForKey:@"unitLabel"] font].pointSize, 18, 0.1);
    XCTAssertTrue([(NSLayoutConstraint *)[graph valueForKey:@"valueRight"] isActive]);
    XCTAssertEqualObjects([(HAGraphView *)[graph valueForKey:@"graphView"] axisTimeFormat], @"HH:mm");
    [graph prepareForReuse];
    XCTAssertFalse([(UILabel *)[graph valueForKey:@"nameLabel"] isHidden]);
    XCTAssertFalse([(NSLayoutConstraint *)[graph valueForKey:@"valueRight"] isActive]);
}

- (void)testHourlyWeatherLayoutAndNegativeZero {
    HAEntity *weather = [[HAEntity alloc] initWithDictionary:@{@"entity_id": @"weather.test", @"state": @"cloudy", @"attributes": @{@"temperature": @(-0.3), @"temperature_unit": @"°C"}}];
    HALovelaceView *v = [[HALovelaceView alloc] init];
    v.rawCards = @[@{@"type": @"weather-forecast", @"entity": @"weather.test", @"show_forecast": @NO,
                    @"forecast_type": @"hourly", @"forecast_layout": @"horizontal",
                    @"forecast_slots": @3, @"time_zone": @"Europe/Moscow"}];
    HADashboardConfig *cfg = [HALovelaceParser dashboardConfigFromView:v columns:3];
    HAWeatherEntityCell *cell = [[HAWeatherEntityCell alloc] initWithFrame:CGRectMake(0, 0, 300, 200)];
    [cell configureWithEntity:weather configItem:cfg.items.firstObject];
    XCTAssertEqualObjects([(UILabel *)[cell valueForKey:@"tempLabel"] text], @"0°C");
    [cell renderForecast:@[@{@"datetime": @"2026-12-19T15:00:00+03:00", @"temperature": @(-0.3), @"condition": @"cloudy"}] entity:weather];
    UIView *container = [cell valueForKey:@"forecastContainer"];
    UIStackView *strip = (UIStackView *)container.subviews.firstObject;
    XCTAssertEqual(strip.axis, UILayoutConstraintAxisHorizontal);
    UIStackView *slot = (UIStackView *)strip.arrangedSubviews.firstObject;
    XCTAssertEqualObjects([(UILabel *)slot.arrangedSubviews.firstObject text], @"15:00");
    XCTAssertEqualObjects([(UILabel *)slot.arrangedSubviews.lastObject text], @"0°C");
}

- (void)testMalformedTable {
    NSDictionary *c = [HAIPadTableConfig normalizeCard:@{@"type": @"custom:ipad-table", @"rows": @[[NSNull null]], @"headers": @[@4]}];
    XCTAssertEqual([HAIPadTableConfig entityIds:c].count, 0u);
}
@end
