#import <XCTest/XCTest.h>
#import "HASafeDiagnostics.h"

@interface HASafeDiagnostics (TestAccess)
- (instancetype)initWithDirectoryURL:(NSURL *)directory maximumBytes:(NSUInteger)maximumBytes;
- (void)recordEvent:(HASafeDiagnosticEvent)event code:(NSInteger)code;
- (NSString *)readContents;
- (void)clearContents;
@end

@interface HASafeDiagnosticsTests : XCTestCase
@property (nonatomic, strong) NSURL *temporaryDirectory;
@end

@implementation HASafeDiagnosticsTests

- (void)setUp {
    [super setUp];
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    self.temporaryDirectory = [NSURL fileURLWithPath:directory isDirectory:YES];
}

- (void)tearDown {
    [[NSFileManager defaultManager] removeItemAtURL:self.temporaryDirectory error:NULL];
    [super tearDown];
}

- (void)testStatusAllowlistAndPersistentReload {
    @autoreleasepool {
        HASafeDiagnostics *first = [[HASafeDiagnostics alloc] initWithDirectoryURL:self.temporaryDirectory maximumBytes:1024];
        [first recordEvent:HASafeDiagnosticEventKeychainWrite code:-34018];
        [first recordEvent:HASafeDiagnosticEventNetworkHTTPFailure code:401];
        [first recordEvent:HASafeDiagnosticEventAuthRefresh code:HASafeDiagnosticAuthOutcomeTransient];
        [first recordEvent:HASafeDiagnosticEventAuthRestore code:739156840];
        [first recordEvent:HASafeDiagnosticEventWebSocketClose code:4399];
        [first recordEvent:HASafeDiagnosticEventLaunch code:739156840];
        [first recordEvent:(HASafeDiagnosticEvent)739156840 code:739156840];
    }
    HASafeDiagnostics *reloaded = [[HASafeDiagnostics alloc] initWithDirectoryURL:self.temporaryDirectory maximumBytes:1024];
    NSString *contents = [reloaded readContents];
    XCTAssertTrue([contents containsString:@"keychain.write -34018"]);
    XCTAssertTrue([contents containsString:@"network.http_failure 401"]);
    XCTAssertTrue([contents containsString:@"auth.refresh 3"]);
    XCTAssertTrue([contents containsString:@"auth.restore other"]);
    XCTAssertTrue([contents containsString:@"network.websocket_close other"]);
    XCTAssertTrue([contents containsString:@"app.launch 0"]);
    XCTAssertFalse([contents containsString:@"739156840"]);
    XCTAssertFalse([contents containsString:@"4399"]);
}

- (void)testRollingFileUsesCompleteLinesAndClearSurvivesReload {
    NSUInteger maximumBytes = 160;
    HASafeDiagnostics *log = [[HASafeDiagnostics alloc] initWithDirectoryURL:self.temporaryDirectory maximumBytes:maximumBytes];
    [log recordEvent:HASafeDiagnosticEventLaunch code:0];
    for (NSInteger i = 0; i < 80; i++) {
        [log recordEvent:HASafeDiagnosticEventNetworkFailure code:(i % 2) ? -1004 : -1009];
    }
    [log recordEvent:HASafeDiagnosticEventTerminate code:0];
    NSString *contents = [log readContents];
    NSUInteger byteLength = [contents lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    XCTAssertGreaterThan(byteLength, 0U);
    XCTAssertLessThanOrEqual(byteLength, maximumBytes);
    XCTAssertTrue([contents hasSuffix:@"app.terminate 0\n"]);
    XCTAssertFalse([contents containsString:@"app.launch"]);
    NSArray<NSString *> *lines = [contents componentsSeparatedByString:@"\n"];
    XCTAssertGreaterThan(lines.count, 1U);
    XCTAssertTrue([lines.firstObject containsString:@"T"]);
    XCTAssertTrue([lines.firstObject containsString:@"Z network.transport_failure "]);
    [log clearContents];

    HASafeDiagnostics *reloaded = [[HASafeDiagnostics alloc] initWithDirectoryURL:self.temporaryDirectory maximumBytes:maximumBytes];
    XCTAssertEqualObjects([reloaded readContents], @"");
}

- (void)testRepeatedIdenticalFailuresAreCoalesced {
    HASafeDiagnostics *log = [[HASafeDiagnostics alloc] initWithDirectoryURL:self.temporaryDirectory maximumBytes:512];
    [log recordEvent:HASafeDiagnosticEventNetworkFailure code:-1009];
    NSString *first = [log readContents];
    XCTAssertTrue([first containsString:@"network.transport_failure -1009"]);
    [log recordEvent:HASafeDiagnosticEventNetworkFailure code:-1009];
    XCTAssertEqualObjects([log readContents], first);
}

@end
