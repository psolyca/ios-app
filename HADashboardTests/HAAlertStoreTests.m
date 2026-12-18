#import <XCTest/XCTest.h>
#import "HAAlertStore.h"

@interface HAAlertStoreTests : XCTestCase
@end
@implementation HAAlertStoreTests
- (NSDate *)now { return [NSDate dateWithTimeIntervalSince1970:10000]; }
- (HAAlertStore *)store { return [[HAAlertStore alloc] initWithState:nil now:self.now]; }
- (NSDictionary *)alert:(NSString *)identifier severity:(NSString *)severity dismiss:(NSString *)dismiss {
    return @{@"id":identifier, @"message":@"Test message", @"severity":severity, @"dismiss":dismiss, @"ack_event":@YES};
}
- (void)testPriorityAndManualAcknowledgement {
    HAAlertStore *store = self.store;
    XCTAssertTrue([store applyCommand:@"command_panel_show" data:[self alert:@"one" severity:@"normal" dismiss:@"ha"] now:self.now]);
    XCTAssertTrue([store applyCommand:@"command_panel_show" data:[self alert:@"two" severity:@"important" dismiss:@"manual"] now:self.now]);
    XCTAssertTrue([store applyCommand:@"command_panel_show" data:[self alert:@"three" severity:@"critical" dismiss:@"manual"] now:self.now]);
    XCTAssertEqualObjects(store.visibleAlert[@"id"], @"three");
    XCTAssertTrue([store mute:@"three"]); XCTAssertEqualObjects(store.visibleAlert[@"muted"], @YES);
    XCTAssertTrue([store acknowledge:@"three" now:self.now]); XCTAssertEqualObjects(store.visibleAlert[@"id"], @"two");
    XCTAssertEqualObjects(store.pendingAcknowledgements.firstObject[@"id"], @"three");
    XCTAssertTrue([store acknowledge:@"two" now:self.now]); XCTAssertEqualObjects(store.visibleAlert[@"id"], @"one");
    XCTAssertFalse([store acknowledge:@"one" now:self.now]);
    XCTAssertTrue(([store applyCommand:@"command_panel_dismiss" data:@{@"id":@"one"} now:self.now])); XCTAssertNil(store.visibleAlert);
}
- (void)testUpdateAndRestorePreserveMuteAndOnce {
    HAAlertStore *store = self.store;
    NSDictionary *data = [self alert:@"same" severity:@"critical" dismiss:@"manual"];
    XCTAssertTrue([store applyCommand:@"command_panel_show" data:data now:self.now]);
    [store mute:@"same"]; [store markPlayed:@"same"];
    XCTAssertFalse([store applyCommand:@"command_panel_show" data:data now:[self.now dateByAddingTimeInterval:50]]);
    NSMutableDictionary *updated = [data mutableCopy]; updated[@"message"] = @"Changed";
    XCTAssertTrue([store applyCommand:@"command_panel_update" data:updated now:self.now]);
    HAAlertStore *restored = [[HAAlertStore alloc] initWithState:store.state now:self.now];
    XCTAssertEqual(restored.active.count, 1u); XCTAssertEqualObjects(restored.visibleAlert[@"message"], @"Changed");
    XCTAssertEqualObjects(restored.visibleAlert[@"muted"], @YES); XCTAssertEqualObjects(restored.visibleAlert[@"played"], @YES);
}
- (void)testTimeoutAndHistory {
    HAAlertStore *store = self.store;
    NSDictionary *data = @{@"id":@"short", @"message":@"Test", @"dismiss":@"timeout", @"seconds":@5};
    XCTAssertTrue([store applyCommand:@"command_panel_show" data:data now:self.now]);
    XCTAssertFalse([store applyCommand:@"command_panel_show" data:data now:[self.now dateByAddingTimeInterval:3]]);
    XCTAssertTrue([store expireAt:[self.now dateByAddingTimeInterval:5]]);
    XCTAssertNil(store.visibleAlert); XCTAssertEqualObjects(store.history.firstObject[@"result"], @"timeout");
    XCTAssertTrue(([store applyCommand:@"command_panel_show" data:@{@"id":@"history", @"message":@"Test", @"style":@"history"} now:self.now]));
    XCTAssertNil(store.visibleAlert); XCTAssertEqual(store.history.count, 2u);
}
- (void)testSnapshotValidationAndAckReplay {
    HAAlertStore *store = self.store;
    NSDictionary *first = [self alert:@"first" severity:@"important" dismiss:@"manual"];
    NSDictionary *second = [self alert:@"second" severity:@"normal" dismiss:@"ha"];
    XCTAssertTrue(([store applyCommand:@"command_panel_sync" data:@{@"items":@[first,second]} now:self.now]));
    XCTAssertFalse(([store applyCommand:@"command_panel_sync" data:@{@"items":@[first, @{}]} now:self.now]));
    XCTAssertEqual(store.active.count, 2u);
    XCTAssertTrue([store acknowledge:@"first" now:self.now]);
    HAAlertStore *restored = [[HAAlertStore alloc] initWithState:store.state now:self.now];
    XCTAssertTrue(([restored applyCommand:@"command_panel_sync" data:@{@"items":@[first,second]} now:self.now]));
    XCTAssertEqual(restored.active.count, 1u);
    XCTAssertEqual(restored.pendingAcknowledgements.count, 1u);
    [restored removeAcknowledgement:restored.pendingAcknowledgements.firstObject[@"event_id"]];
    XCTAssertEqual(restored.pendingAcknowledgements.count, 0u);
    XCTAssertTrue(([restored applyCommand:@"command_panel_sync" data:@{@"items":@[]} now:self.now])); XCTAssertNil(restored.visibleAlert);
}
- (void)testInputValidationAndBounds {
    HAAlertStore *store = self.store;
    XCTAssertFalse(([store applyCommand:@"command_panel_show" data:@{@"id":@1,@"message":@"Test"} now:self.now]));
    XCTAssertFalse(([store applyCommand:@"command_panel_show" data:@{@"id":@"x",@"message":@[]} now:self.now]));
    for (NSInteger i = 0; i < 32; i++) [store applyCommand:@"command_panel_show" data:[self alert:[NSString stringWithFormat:@"%ld",(long)i] severity:@"critical" dismiss:@"manual"] now:self.now];
    XCTAssertEqual(store.active.count, 32u);
    XCTAssertFalse([store applyCommand:@"command_panel_show" data:[self alert:@"low" severity:@"normal" dismiss:@"ha"] now:self.now]);
}
- (void)testPerAlertOptionsIndependentOfSeverity {
    HAAlertStore *store = self.store;
    [store applyCommand:@"command_panel_show" data:@{@"id":@"warning", @"message":@"Test", @"severity":@"important", @"style":@"banner", @"dismiss":@"ha", @"wake":@NO, @"sound":@"silent"} now:self.now];
    XCTAssertEqualObjects(store.visibleAlert[@"style"], @"banner");
    XCTAssertEqualObjects(store.visibleAlert[@"wake"], @NO);
    XCTAssertEqualObjects(store.visibleAlert[@"sound"], @"silent");
    XCTAssertFalse([store acknowledge:@"warning" now:self.now]);
}
@end
