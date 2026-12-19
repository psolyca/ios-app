#import <XCTest/XCTest.h>
#import "HAIntercomCall.h"

@interface HAIntercomCallTests : XCTestCase
@end
@implementation HAIntercomCallTests
- (void)testValidCallAndExpiration {
    NSDate *now = [NSDate dateWithTimeIntervalSince1970:100];
    NSDictionary *data = @{@"id":@"call-1", @"camera":@"camera.door", @"title":@"Door", @"timeout":@30};
    HAIntercomCall *call = [HAIntercomCall callWithData:data now:now];
    XCTAssertNotNil(call);
    XCTAssertEqualObjects(call.callId, @"call-1");
    XCTAssertEqualObjects(call.cameraId, @"camera.door");
    XCTAssertTrue([call isActiveAt:[now dateByAddingTimeInterval:29]]);
    XCTAssertFalse([call isActiveAt:[now dateByAddingTimeInterval:30]]);
    XCTAssertNil([call eventDataForAction:@"open" now:[now dateByAddingTimeInterval:30]]);
}
- (void)testMalformedPayloadsRejected {
    NSDate *now = [NSDate date];
    NSArray *invalid = @[@{}, @{@"id":@"x", @"camera":@"http://secret"}, @{@"id":@"x", @"camera":@"switch.door"},
        @{@"id":@"a b", @"camera":@"camera.door"}, @{@"id":@"x", @"camera":@"camera."},
        @{@"id":@1, @"camera":@"camera.door"}, @{@"id":@"x", @"camera":@"camera.door", @"timeout":@"60"}];
    for (NSDictionary *data in invalid) XCTAssertNil([HAIntercomCall callWithData:data now:now]);
}
- (void)testTimeoutBounded {
    NSDate *now = [NSDate date];
    HAIntercomCall *shortCall = [HAIntercomCall callWithData:@{@"id":@"a", @"camera":@"camera.door", @"timeout":@1} now:now];
    HAIntercomCall *longCall = [HAIntercomCall callWithData:@{@"id":@"b", @"camera":@"camera.door", @"timeout":@999} now:now];
    XCTAssertEqualWithAccuracy([shortCall.expiresAt timeIntervalSinceDate:now], 10, .01);
    XCTAssertEqualWithAccuracy([longCall.expiresAt timeIntervalSinceDate:now], 180, .01);
}
- (void)testOnlyFixedActionPayloadAndMatchingEnd {
    NSDate *now = [NSDate date];
    NSDictionary *data = @{@"id":@"call-2", @"camera":@"camera.door", @"service":@"lock.unlock", @"token":@"secret"};
    HAIntercomCall *call = [HAIntercomCall callWithData:data now:now];
    NSDictionary *expected = @{@"call_id":@"call-2", @"camera":@"camera.door", @"action":@"open"};
    XCTAssertEqualObjects([call eventDataForAction:@"open" now:now], expected);
    XCTAssertNotNil([call eventDataForAction:@"answer" now:now]);
    XCTAssertNotNil([call eventDataForAction:@"end" now:now]);
    XCTAssertNil([call eventDataForAction:@"lock.unlock" now:now]);
    XCTAssertNil([call eventDataForAction:nil now:now]);
    XCTAssertTrue([call matchesEndData:@{@"id":@"call-2"}]);
    XCTAssertFalse([call matchesEndData:@{@"id":@"call-3"}]);
}
@end
