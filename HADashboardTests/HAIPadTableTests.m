#import <XCTest/XCTest.h>
#import "HAIPadTableConfig.h"
#import "HAIPadTableCell.h"
#import "HAEntity.h"
#import "HALovelaceParser.h"
#import "HADashboardConfig.h"
#import "HAEntityCellFactory.h"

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
- (void)testMalformedTable {
    NSDictionary *c = [HAIPadTableConfig normalizeCard:@{@"type": @"custom:ipad-table", @"rows": @[[NSNull null]], @"headers": @[@4]}];
    XCTAssertEqual([HAIPadTableConfig entityIds:c].count, 0u);
}
@end
