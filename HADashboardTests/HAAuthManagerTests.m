#import <XCTest/XCTest.h>
#import <Security/Security.h>
#import "HAAuthManager.h"

@interface HAAuthManager (HAAuthTestInternals)
- (NSTimer *)refreshTimer;
@end

static NSMutableDictionary<NSString *, NSString *> *fakeKeychain;
static OSStatus fakeReadStatus;
static OSStatus fakeWriteStatus;
static NSUInteger fakeWriteCount;

@interface HATestAuthManager : HAAuthManager
@end

@implementation HATestAuthManager
- (NSString *)readSecretForKey:(NSString *)key status:(OSStatus *)status {
    NSString *value = fakeReadStatus == errSecSuccess ? fakeKeychain[key] : nil;
    if (status) *status = fakeReadStatus != errSecSuccess ? fakeReadStatus :
        (value ? errSecSuccess : errSecItemNotFound);
    return value;
}

- (OSStatus)writeSecret:(NSString *)value forKey:(NSString *)key {
    fakeWriteCount++;
    if (fakeWriteStatus == errSecSuccess) fakeKeychain[key] = value;
    return fakeWriteStatus;
}
@end

@interface HAAuthManagerTests : XCTestCase
@property (nonatomic, strong) NSMutableArray<HAAuthManager *> *managers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *priorDefaults;
@end

@implementation HAAuthManagerTests

- (NSArray<NSString *> *)testDefaultKeys {
    return @[@"ha_connection_profile_v2", @"ha_auth_skip_restore", @"ha_auth_ignore_legacy", @"ha_demo_mode"];
}

- (void)setUp {
    [super setUp];
    fakeKeychain = [NSMutableDictionary dictionary];
    fakeReadStatus = errSecSuccess;
    fakeWriteStatus = errSecSuccess;
    fakeWriteCount = 0;
    self.managers = [NSMutableArray array];
    self.priorDefaults = [NSMutableDictionary dictionary];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    for (NSString *key in [self testDefaultKeys]) {
        self.priorDefaults[key] = [defaults objectForKey:key];
        [defaults removeObjectForKey:key];
    }
}

- (void)tearDown {
    for (HAAuthManager *manager in self.managers) [[manager refreshTimer] invalidate];
    self.managers = nil;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    for (NSString *key in [self testDefaultKeys]) {
        id value = self.priorDefaults[key];
        if (value) [defaults setObject:value forKey:key];
        else [defaults removeObjectForKey:key];
    }
    [super tearDown];
}

- (HATestAuthManager *)newManager {
    HATestAuthManager *manager = [[HATestAuthManager alloc] init];
    [self.managers addObject:manager];
    return manager;
}

- (BOOL)seedOAuth:(HAAuthManager *)manager {
    return [manager saveOAuthCredentials:@"http://127.0.0.1:1/panel/"
                             accessToken:@"test-access" refreshToken:@"test-refresh" expiresIn:3600];
}

- (void)testRestoresTheWholeRecordAfterRelaunch {
    XCTAssertTrue([self seedOAuth:[self newManager]]);
    XCTAssertEqual(fakeKeychain.count, 1U);
    HATestAuthManager *restored = [self newManager];
    XCTAssertTrue(restored.isConfigured);
    XCTAssertEqual(restored.authMode, HAAuthModeOAuth);
    XCTAssertEqualObjects(restored.serverURL, @"http://127.0.0.1:1/panel");
    XCTAssertEqualObjects(restored.accessToken, @"test-access");
    XCTAssertEqualObjects(restored.refreshToken, @"test-refresh");
    NSDictionary *profile = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ha_connection_profile_v2"];
    XCTAssertEqualObjects(profile, (@{@"url":@"http://127.0.0.1:1", @"mode":@1}));
}

- (void)testRejectedWriteDoesNotReplacePersistedRecord {
    HATestAuthManager *initial = [self newManager];
    XCTAssertTrue([self seedOAuth:initial]);
    NSDictionary *before = [fakeKeychain copy];
    fakeWriteStatus = errSecInteractionNotAllowed;
    XCTAssertFalse([initial saveServerURL:@"https://replacement.invalid" token:@"replacement"]);
    XCTAssertEqual(initial.credentialStorageStatus, errSecInteractionNotAllowed);
    XCTAssertEqualObjects(fakeKeychain, before);
    XCTAssertEqualObjects([self newManager].refreshToken, @"test-refresh");
}

- (void)testTemporaryKeychainReadFailureRetainsProfileAndCanRetry {
    XCTAssertTrue([self seedOAuth:[self newManager]]);
    fakeReadStatus = errSecInteractionNotAllowed;
    HATestAuthManager *restored = [self newManager];
    XCTAssertFalse(restored.isConfigured);
    XCTAssertEqualObjects(restored.serverURL, @"http://127.0.0.1:1");
    XCTAssertEqual(restored.authMode, HAAuthModeOAuth);
    XCTAssertEqual(restored.credentialStorageStatus, errSecInteractionNotAllowed);
    fakeReadStatus = errSecSuccess;
    XCTAssertTrue([restored retryStoredCredentialRestore]);
    XCTAssertEqualObjects(restored.refreshToken, @"test-refresh");
}

- (void)testFreshWriteRejectionOnlyKeepsNonSecretConnectionProfile {
    fakeWriteStatus = errSecMissingEntitlement;
    HATestAuthManager *initial = [self newManager];
    XCTAssertFalse([self seedOAuth:initial]);
    XCTAssertFalse(initial.isConfigured);
    XCTAssertEqual(initial.credentialStorageStatus, errSecMissingEntitlement);
    XCTAssertEqual(fakeKeychain.count, 0U);
    HATestAuthManager *restored = [self newManager];
    XCTAssertEqualObjects(restored.serverURL, @"http://127.0.0.1:1");
    XCTAssertEqual(restored.authMode, HAAuthModeOAuth);
    XCTAssertNil(restored.refreshToken);
}

- (void)testSessionOnlyDoesNotPersistEvenOnLaterRefreshOrRestoreOldAccount {
    HATestAuthManager *manager = [self newManager];
    XCTAssertTrue([self seedOAuth:manager]);
    NSUInteger priorWrites = fakeWriteCount;
    NSDictionary *priorRecords = [fakeKeychain copy];
    [manager useSessionServerURL:@"https://session.invalid" accessToken:@"one"
                   refreshToken:@"session-secret" mode:HAAuthModeOAuth expiresIn:3600];
    XCTAssertTrue(manager.isConfigured);
    [manager updateAccessToken:@"two" expiresIn:3600];
    XCTAssertEqualObjects(manager.accessToken, @"two");
    XCTAssertEqual(fakeWriteCount, priorWrites);
    XCTAssertEqualObjects(fakeKeychain, priorRecords);
    HATestAuthManager *relaunched = [self newManager];
    XCTAssertFalse(relaunched.isConfigured);
    XCTAssertEqualObjects(relaunched.serverURL, @"https://session.invalid");
    XCTAssertTrue([self seedOAuth:relaunched]);
    XCTAssertTrue([self newManager].isConfigured);
}

- (void)testMigratesLegacyKeychainWithoutDeletingFallback {
    [fakeKeychain addEntriesFromDictionary:@{
        @"ha_server_url":@"https://legacy.invalid", @"ha_access_token":@"legacy-key",
        @"ha_auth_mode":@"1", @"ha_refresh_token":@"legacy-refresh",
        @"ha_token_expiry":@"2000000000"
    }];
    HATestAuthManager *manager = [self newManager];
    XCTAssertEqualObjects(manager.serverURL, @"https://legacy.invalid");
    XCTAssertEqualObjects(manager.refreshToken, @"legacy-refresh");
    XCTAssertNotNil(fakeKeychain[@"ha_credentials_v2"]);
    XCTAssertNotNil(fakeKeychain[@"ha_refresh_token"]);
}

- (void)testConcurrentRefreshCallersAllReceiveErrorAndSavedCredentialsRemain {
    HATestAuthManager *manager = [self newManager];
    XCTAssertTrue([self seedOAuth:manager]);
    NSDictionary *saved = [fakeKeychain copy];
    XCTestExpectation *first = [self expectationWithDescription:@"first refresh completes"];
    XCTestExpectation *second = [self expectationWithDescription:@"queued refresh completes"];
    __block NSError *firstError = nil;
    __block NSError *secondError = nil;
    [manager refreshAccessTokenWithCompletion:^(BOOL success, NSError *error) {
        XCTAssertFalse(success);
        firstError = error;
        [first fulfill];
    }];
    [manager refreshAccessTokenWithCompletion:^(BOOL success, NSError *error) {
        XCTAssertFalse(success);
        secondError = error;
        [second fulfill];
    }];
    [self waitForExpectationsWithTimeout:30.0 handler:nil];
    XCTAssertNotNil(firstError);
    XCTAssertNotNil(secondError);
    XCTAssertEqualObjects(firstError.domain, secondError.domain);
    XCTAssertEqualObjects(fakeKeychain, saved);
    XCTAssertEqualObjects([self newManager].refreshToken, @"test-refresh");
}
@end
