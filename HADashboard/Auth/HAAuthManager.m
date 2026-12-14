#import "HAAuthManager.h"
#import "HAKeychainHelper.h"
#import "HASafeDiagnostics.h"
#import <math.h>
#import "HAOAuthClient.h"
#import "HALog.h"
#import "HAStreamingManager.h"
#import "HADeviceIntegrationManager.h"
#import "HADeviceRegistration.h"
#import "HACameraRegistrationManager.h"

NSString *const HAAuthManagerDidUpdateNotification = @"HAAuthManagerDidUpdateNotification";

static NSString *const kCredentialRecordKey = @"ha_credentials_v2";
static NSString *const kConnectionProfileKey = @"ha_connection_profile_v2";
static NSString *const kSuppressRestoreKey = @"ha_auth_skip_restore";
static NSString *const kMigratedLegacyKey = @"ha_auth_ignore_legacy";
static NSString *const kServerURLKey     = @"ha_server_url";
static NSString *const kAccessTokenKey   = @"ha_access_token";
static NSString *const kAuthModeKey      = @"ha_auth_mode";
static NSString *const kRefreshTokenKey  = @"ha_refresh_token";
static NSString *const kTokenExpiryKey   = @"ha_token_expiry";
static NSString *const kSelectedDashboardKey = @"ha_selected_dashboard";
static NSString *const kLastSelectedViewsKey = @"ha_last_selected_views";
static NSString *const kDefaultDashboardViewKey = @"__default__";
static NSString *const kKioskModeKey         = @"ha_kiosk_mode";
static NSString *const kProximityWakeKey     = @"ha_proximity_wake";
static NSString *const kDemoModeKey      = @"ha_demo_mode";
static NSString *const kAutoReloadDashboardKey = @"ha_auto_reload_dashboard";
static NSString *const kCameraGlobalMuteKey = @"HACameraGlobalMute";

@interface HAAuthManager ()
@property (nonatomic, copy, readwrite) NSString *serverURL;
@property (nonatomic, copy, readwrite) NSString *accessToken;
@property (nonatomic, assign, readwrite) HAAuthMode authMode;
@property (nonatomic, copy, readwrite) NSString *refreshToken;
@property (nonatomic, copy, readwrite) NSDate *tokenExpiresAt;
@property (nonatomic, copy, readwrite) NSString *selectedDashboardPath;
@property (nonatomic, assign, readwrite, getter=isKioskMode) BOOL kioskMode;
@property (nonatomic, assign, readwrite, getter=isDemoMode) BOOL demoMode;
@property (nonatomic, assign, readwrite) BOOL autoReloadDashboard;
@property (nonatomic, assign, readwrite) BOOL cameraGlobalMute;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, strong) NSMutableArray<void (^)(BOOL, NSError *)> *pendingRefreshCompletions;
@property (nonatomic, assign) NSUInteger credentialGeneration;
@property (nonatomic, assign, readwrite) NSInteger credentialStorageStatus;
@property (nonatomic, assign) NSUInteger transientRefreshFailures;
@property (nonatomic, assign, getter=isSessionOnly) BOOL sessionOnly;
- (OSStatus)persistURL:(NSString *)url access:(NSString *)access refresh:(NSString *)refresh mode:(HAAuthMode)mode expiry:(NSDate *)expiry;
- (BOOL)saveURL:(NSString *)url access:(NSString *)access refresh:(NSString *)refresh mode:(HAAuthMode)mode expiry:(NSDate *)expiry;
- (void)updateAccessToken:(NSString *)accessToken refreshToken:(NSString *)refreshToken expiresIn:(NSTimeInterval)expiresIn;
@end

@implementation HAAuthManager

+ (instancetype)sharedManager {
    static HAAuthManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[HAAuthManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self restoreStoredCredentials];
        _selectedDashboardPath = [[NSUserDefaults standardUserDefaults] stringForKey:kSelectedDashboardKey];
        _kioskMode = [[NSUserDefaults standardUserDefaults] boolForKey:kKioskModeKey];
        _proximityWakeEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kProximityWakeKey];
        _demoMode = [[NSUserDefaults standardUserDefaults] boolForKey:kDemoModeKey];
        // Default to YES when key hasn't been explicitly set
        if ([[NSUserDefaults standardUserDefaults] objectForKey:kAutoReloadDashboardKey] != nil) {
            _autoReloadDashboard = [[NSUserDefaults standardUserDefaults] boolForKey:kAutoReloadDashboardKey];
        } else {
            _autoReloadDashboard = YES;
        }
        // Camera mute: default YES (muted) when never configured
        if ([[NSUserDefaults standardUserDefaults] objectForKey:kCameraGlobalMuteKey] != nil) {
            _cameraGlobalMute = [[NSUserDefaults standardUserDefaults] boolForKey:kCameraGlobalMuteKey];
        } else {
            _cameraGlobalMute = YES;
        }

        // Schedule refresh if needed
        if (_authMode == HAAuthModeOAuth && _refreshToken.length > 0) {
            [self scheduleTokenRefresh];
        }
    }
    return self;
}

// Only a URL without embedded authentication or query parameters may leave
// Keychain. In particular, never put userinfo or a query token in preferences.
+ (NSString *)safeProfileURL:(NSString *)url {
    if (!url.length) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:url];
    NSString *scheme = parts.scheme.lowercaseString;
    if (!parts.host.length || !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) ||
        parts.user != nil || parts.password != nil || parts.query != nil || parts.fragment != nil) return nil;

    // Avoid persisting a credential-bearing path segment as plain preferences.
    // The full connection URL is still restored from the protected record.
    parts.path = @"";
    return parts.string;
}

- (void)saveConnectionProfileForURL:(NSString *)url mode:(HAAuthMode)mode {
    NSString *safeURL = [HAAuthManager safeProfileURL:url];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (safeURL) {
        [defaults setObject:@{@"url":safeURL, @"mode":@(mode)} forKey:kConnectionProfileKey];
    } else {
        [defaults removeObjectForKey:kConnectionProfileKey];
    }
}

/// Separate methods make it possible to test the state machine with a
/// deterministic Keychain backend even when CI is not signed for device use.
- (NSString *)readSecretForKey:(NSString *)key status:(OSStatus *)status {
    return [HAKeychainHelper stringForKey:key status:status];
}

- (OSStatus)writeSecret:(NSString *)value forKey:(NSString *)key {
    return [HAKeychainHelper writeString:value forKey:key];
}

- (void)restoreStoredCredentials {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *profile = [defaults dictionaryForKey:kConnectionProfileKey];
    NSString *profileURL = [profile[@"url"] isKindOfClass:[NSString class]] ? profile[@"url"] : nil;
    NSNumber *profileMode = [profile[@"mode"] isKindOfClass:[NSNumber class]] ? profile[@"mode"] : nil;
    self.serverURL = [HAAuthManager safeProfileURL:profileURL];
    self.authMode = profileMode.integerValue == HAAuthModeOAuth ? HAAuthModeOAuth : HAAuthModeToken;
    if ([defaults boolForKey:kSuppressRestoreKey]) {
        self.credentialStorageStatus = errSecItemNotFound;
        [HASafeDiagnostics record:HASafeDiagnosticEventAuthRestore code:1];
        return;
    }
    OSStatus status = errSecSuccess;
    NSString *record = [self readSecretForKey:kCredentialRecordKey status:&status];
    NSDictionary *values = nil;
    BOOL migrate = NO;

    if (status == errSecSuccess && record.length) {
        id parsed = [NSJSONSerialization JSONObjectWithData:[record dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        if ([parsed isKindOfClass:[NSDictionary class]]) values = parsed;
        else status = errSecDecode;
    } else if (status == errSecItemNotFound && ![defaults boolForKey:kMigratedLegacyKey]) {
        // Older builds stored the fields in individual records. Use them only
        // if the new format is genuinely absent, never on a Keychain error.
        OSStatus tokenStatus = errSecSuccess;
        NSString *oldToken = [self readSecretForKey:kAccessTokenKey status:&tokenStatus];
        OSStatus urlStatus = errSecSuccess;
        NSString *oldURL = [self readSecretForKey:kServerURLKey status:&urlStatus];
        OSStatus modeStatus = errSecSuccess;
        NSString *oldMode = [self readSecretForKey:kAuthModeKey status:&modeStatus];
        if (oldURL.length) self.serverURL = [HAAuthManager safeProfileURL:oldURL];
        if (oldMode.length) self.authMode = oldMode.integerValue == HAAuthModeOAuth ? HAAuthModeOAuth : HAAuthModeToken;
        if (oldURL.length) [self saveConnectionProfileForURL:oldURL mode:self.authMode];
        if (oldToken.length && oldURL.length &&
            (modeStatus == errSecSuccess || modeStatus == errSecItemNotFound)) {
            OSStatus refreshStatus = errSecSuccess;
            NSString *oldRefresh = self.authMode == HAAuthModeOAuth ?
                [self readSecretForKey:kRefreshTokenKey status:&refreshStatus] : nil;
            if (self.authMode == HAAuthModeToken || oldRefresh.length) {
                NSString *oldExpiry = [self readSecretForKey:kTokenExpiryKey status:NULL];
                values = @{@"url":oldURL, @"access":oldToken, @"mode":@(self.authMode),
                           @"refresh":oldRefresh ?: @"", @"expiry":@([oldExpiry doubleValue])};
                status = errSecSuccess;
                migrate = YES;
            } else {
                status = refreshStatus;
            }
        } else if (tokenStatus != errSecItemNotFound && tokenStatus != errSecSuccess) {
            status = tokenStatus;
        } else if (urlStatus != errSecItemNotFound && urlStatus != errSecSuccess) {
            status = urlStatus;
        } else if (modeStatus != errSecItemNotFound && modeStatus != errSecSuccess) {
            status = modeStatus;
        }
    }

    NSString *url = [values[@"url"] isKindOfClass:[NSString class]] ? values[@"url"] : nil;
    NSString *access = [values[@"access"] isKindOfClass:[NSString class]] ? values[@"access"] : nil;
    NSString *refresh = [values[@"refresh"] isKindOfClass:[NSString class]] ? values[@"refresh"] : nil;
    NSNumber *mode = [values[@"mode"] isKindOfClass:[NSNumber class]] ? values[@"mode"] : nil;
    NSNumber *expiry = [values[@"expiry"] isKindOfClass:[NSNumber class]] ? values[@"expiry"] : nil;
    BOOL oauth = mode.integerValue == HAAuthModeOAuth;
    if (status == errSecSuccess && url.length && access.length &&
        mode && (mode.integerValue == HAAuthModeToken || oauth) && (!oauth || refresh.length)) {
        self.serverURL = url;
        self.accessToken = access;
        self.authMode = mode.integerValue;
        self.refreshToken = oauth ? refresh : nil;
        NSTimeInterval expiresAt = expiry.doubleValue;
        self.tokenExpiresAt = oauth && isfinite(expiresAt) && expiresAt > 0 ?
            [NSDate dateWithTimeIntervalSince1970:expiresAt] : (oauth ? [NSDate date] : nil);
        [self saveConnectionProfileForURL:url mode:self.authMode];
        if (migrate) {
            // Keep the readable legacy items for rollback. Never erase them
            // merely because migration could not write the new atomic record.
            status = [self persistURL:url access:access refresh:self.refreshToken
                                  mode:self.authMode expiry:self.tokenExpiresAt];
            if (status == errSecSuccess) [defaults setBool:YES forKey:kMigratedLegacyKey];
        }
    } else if (status == errSecSuccess) {
        status = errSecDecode;
    }
    self.credentialStorageStatus = status;
    [HASafeDiagnostics record:HASafeDiagnosticEventAuthRestore
                          code:self.accessToken.length ? 0 : (status == errSecDecode ? 4 : 1)];
}

- (BOOL)retryStoredCredentialRestore {
    if (self.accessToken.length || (self.credentialStorageStatus != errSecInteractionNotAllowed &&
                                   self.credentialStorageStatus != errSecNotAvailable)) return NO;
    [self restoreStoredCredentials];
    if (!self.accessToken.length) return NO;
    [self scheduleTokenRefresh];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
    return YES;
}

- (BOOL)isConfigured {
    if (self.demoMode) return YES;
    return self.serverURL.length > 0 && self.accessToken.length > 0;
}

- (NSUInteger)authenticationRevision {
    @synchronized(self) {
        return self.credentialGeneration;
    }
}

#pragma mark - Save Credentials

+ (NSString *)normalizedURL:(NSString *)url {
    NSString *normalized = url;
    while ([normalized hasSuffix:@"/"]) {
        normalized = [normalized substringToIndex:normalized.length - 1];
    }
    return normalized;
}

- (OSStatus)persistURL:(NSString *)url access:(NSString *)access refresh:(NSString *)refresh
                 mode:(HAAuthMode)mode expiry:(NSDate *)expiry {
    if (!url.length || !access.length || (mode == HAAuthModeOAuth && !refresh.length)) return errSecParam;
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:
        @{@"url":url, @"access":access, @"refresh":refresh ?: @"",
          @"mode":@(mode), @"expiry":@([expiry timeIntervalSince1970])}
                                   options:0 error:NULL];
    if (!encoded) return errSecParam;
    NSString *record = [[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding];
    return [self writeSecret:record forKey:kCredentialRecordKey];
}

- (BOOL)saveServerURL:(NSString *)url token:(NSString *)token {
    return [self saveURL:url access:token refresh:nil mode:HAAuthModeToken expiry:nil];
}

- (BOOL)saveOAuthCredentials:(NSString *)serverURL
                 accessToken:(NSString *)accessToken
                refreshToken:(NSString *)refreshToken
                   expiresIn:(NSTimeInterval)expiresIn {
    NSTimeInterval lifetime = isfinite(expiresIn) && expiresIn > 0 ? expiresIn : 1800;
    return [self saveURL:serverURL access:accessToken refresh:refreshToken mode:HAAuthModeOAuth
                 expiry:[NSDate dateWithTimeIntervalSinceNow:lifetime]];
}

- (BOOL)saveURL:(NSString *)url access:(NSString *)access refresh:(NSString *)refresh
           mode:(HAAuthMode)mode expiry:(NSDate *)expiry {
    NSString *normalizedURL = [HAAuthManager normalizedURL:url];
    OSStatus status = [self persistURL:normalizedURL access:access refresh:refresh mode:mode expiry:expiry];
    self.credentialStorageStatus = status;
    [HASafeDiagnostics record:HASafeDiagnosticEventAuthSignIn
                          code:status == errSecSuccess ? 0 : (status == errSecParam ? 4 : 1)];
    if (status != errSecSuccess) {
        // On a fresh sign-in keep the non-secret fields for recovery but do
        // not present an unauthenticated or non-persistent save as success.
        if (!self.accessToken.length) {
            [self saveConnectionProfileForURL:normalizedURL mode:mode];
            self.serverURL = [HAAuthManager safeProfileURL:normalizedURL];
            self.authMode = mode;
        }
        return NO;
    }

    [self invalidatePendingTokenRefreshes];
    self.sessionOnly = NO;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:kMigratedLegacyKey];
    [defaults removeObjectForKey:kSuppressRestoreKey];
    [self saveConnectionProfileForURL:normalizedURL mode:mode];
    self.serverURL = normalizedURL;
    self.accessToken = access;
    self.authMode = mode;
    self.refreshToken = refresh;
    self.tokenExpiresAt = expiry;
    self.transientRefreshFailures = 0;
    [self scheduleTokenRefresh];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
    return YES;
}

- (void)useSessionServerURL:(NSString *)url
                accessToken:(NSString *)accessToken
               refreshToken:(NSString *)refreshToken
                       mode:(HAAuthMode)mode
                  expiresIn:(NSTimeInterval)expiresIn {
    NSString *normalizedURL = [HAAuthManager normalizedURL:url];
    if (!normalizedURL.length || !accessToken.length || (mode == HAAuthModeOAuth && !refreshToken.length)) return;
    [self invalidatePendingTokenRefreshes];
    self.sessionOnly = YES;
    // The user explicitly chose not to persist this session. Keep the
    // non-secret connection choice, but never silently reload a prior account.
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kSuppressRestoreKey];
    [self saveConnectionProfileForURL:normalizedURL mode:mode];
    self.serverURL = normalizedURL;
    self.accessToken = accessToken;
    self.authMode = mode;
    self.refreshToken = mode == HAAuthModeOAuth ? refreshToken : nil;
    NSTimeInterval lifetime = isfinite(expiresIn) && expiresIn > 0 ? expiresIn : 1800;
    self.tokenExpiresAt = mode == HAAuthModeOAuth ? [NSDate dateWithTimeIntervalSinceNow:lifetime] : nil;
    self.transientRefreshFailures = 0;
    [self scheduleTokenRefresh];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

- (void)updateAccessToken:(NSString *)accessToken expiresIn:(NSTimeInterval)expiresIn {
    [self updateAccessToken:accessToken refreshToken:self.refreshToken expiresIn:expiresIn];
}

- (void)updateAccessToken:(NSString *)accessToken refreshToken:(NSString *)refreshToken expiresIn:(NSTimeInterval)expiresIn {
    if (!accessToken.length) return;
    NSTimeInterval lifetime = isfinite(expiresIn) && expiresIn > 0 ? expiresIn : 1800;
    NSDate *expiry = [NSDate dateWithTimeIntervalSinceNow:lifetime];
    if (!self.isSessionOnly) {
        self.credentialStorageStatus = [self persistURL:self.serverURL access:accessToken refresh:refreshToken
                                                  mode:self.authMode expiry:expiry];
    }
    // A verified update can still serve the current session during a transient
    // Keychain outage. A failed write never destroys the previous saved record.
    self.accessToken = accessToken;
    self.refreshToken = refreshToken;
    self.tokenExpiresAt = expiry;
    self.transientRefreshFailures = 0;
    [self scheduleTokenRefresh];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

#pragma mark - Token Refresh

- (BOOL)needsTokenRefresh {
    if (self.authMode != HAAuthModeOAuth) return NO;
    if (!self.tokenExpiresAt) return NO;
    // Refresh if within 5 minutes of expiry
    return [self.tokenExpiresAt timeIntervalSinceNow] < 300.0;
}

- (void)scheduleTokenRefresh {
    [self.refreshTimer invalidate];

    if (self.authMode != HAAuthModeOAuth || !self.tokenExpiresAt) return;

    NSTimeInterval delay = [self.tokenExpiresAt timeIntervalSinceNow] - 300.0;
    if (delay < 10.0) delay = 10.0; // At least 10 seconds from now

    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                         target:self
                                                       selector:@selector(proactiveRefresh)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)scheduleTransientRefreshRetry {
    if (self.authMode != HAAuthModeOAuth || !self.refreshToken.length) return;
    [self.refreshTimer invalidate];
    self.transientRefreshFailures = MIN(self.transientRefreshFailures + 1, (NSUInteger)6);
    NSTimeInterval delay = MIN(300.0, 5.0 * (1UL << self.transientRefreshFailures));
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                         target:self
                                                       selector:@selector(proactiveRefresh)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)proactiveRefresh {
    HALogD(@"auth", @"Proactive token refresh triggered");
    [self refreshAccessTokenWithCompletion:^(BOOL success, NSError *error) {
        if (success) {
            HALogI(@"auth", @"Proactive refresh succeeded");
        } else {
            HALogE(@"auth", @"Proactive refresh failed (code %ld)", (long)error.code);
        }
    }];
}

- (void)handleAuthFailureWithCompletion:(void (^)(NSString *newToken, NSError *error))completion {
    if (self.authMode != HAAuthModeOAuth || self.refreshToken.length == 0) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"HAAuthManager" code:401
                                           userInfo:@{NSLocalizedDescriptionKey: @"Authentication failed"}];
            completion(nil, err);
        }
        return;
    }

    [self refreshAccessTokenWithCompletion:^(BOOL success, NSError *error) {
        if (completion) {
            completion(success ? self.accessToken : nil, error);
        }
    }];
}

- (void)refreshAccessTokenWithCompletion:(void (^)(BOOL success, NSError *error))completion {
    if (self.authMode != HAAuthModeOAuth || self.refreshToken.length == 0 || self.serverURL.length == 0) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"HAAuthManager" code:0
                                           userInfo:@{NSLocalizedDescriptionKey: @"Not in OAuth mode or no refresh token"}];
            completion(NO, err);
        }
        return;
    }

    __block NSUInteger refreshGeneration = 0;
    @synchronized(self) {
        if (self.pendingRefreshCompletions) {
            // Already refreshing — queue this caller so it gets the result
            if (completion) [self.pendingRefreshCompletions addObject:[completion copy]];
            return;
        }
        self.pendingRefreshCompletions = [NSMutableArray array];
        if (completion) [self.pendingRefreshCompletions addObject:[completion copy]];
        refreshGeneration = self.credentialGeneration;
    }

    HAOAuthClient *oauth = [[HAOAuthClient alloc] initWithServerURL:self.serverURL];
    [oauth refreshWithToken:self.refreshToken completion:^(NSDictionary *tokenResponse, NSError *error) {
        @synchronized(self) {
            if (refreshGeneration != self.credentialGeneration) return;
        }
        BOOL success = NO;
        NSString *newToken = [tokenResponse[@"access_token"] isKindOfClass:[NSString class]] ? tokenResponse[@"access_token"] : nil;
        NSError *resultError = error;
        if (error || !newToken.length) {
            BOOL rejected = [error.domain isEqualToString:@"HAOAuthClient"] &&
                [error.userInfo[@"HAOAuthCredentialRejected"] boolValue];
            [HASafeDiagnostics record:HASafeDiagnosticEventAuthRefresh code:rejected ? 2 : (error ? 3 : 4)];
            if (!rejected && !([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled)) {
                [self scheduleTransientRefreshRetry];
            }
            if (!resultError) {
                resultError = [NSError errorWithDomain:@"HAAuthManager" code:0
                                              userInfo:@{NSLocalizedDescriptionKey:@"Invalid token refresh response"}];
            }
            HALogE(@"auth", @"Token refresh failed (code %ld)", (long)resultError.code);
        } else {
            NSString *refresh = [tokenResponse[@"refresh_token"] isKindOfClass:[NSString class]] ? tokenResponse[@"refresh_token"] : nil;
            id rawExpiry = tokenResponse[@"expires_in"];
            NSTimeInterval expiresIn = [rawExpiry respondsToSelector:@selector(doubleValue)] ? [rawExpiry doubleValue] : 0;
            [self updateAccessToken:newToken refreshToken:refresh.length ? refresh : self.refreshToken expiresIn:expiresIn];
            [HASafeDiagnostics record:HASafeDiagnosticEventAuthRefresh
                                  code:self.isSessionOnly || self.credentialStorageStatus == errSecSuccess ? 0 : 1];
            success = YES;
        }

        NSArray<void (^)(BOOL, NSError *)> *completions;
        @synchronized(self) {
            completions = [self.pendingRefreshCompletions copy];
            self.pendingRefreshCompletions = nil;
        }
        for (void (^cb)(BOOL, NSError *) in completions) {
            cb(success, resultError);
        }
    }];
}

- (void)invalidatePendingTokenRefreshes {
    NSArray<void (^)(BOOL, NSError *)> *completions = nil;
    @synchronized(self) {
        self.credentialGeneration++;
        completions = [self.pendingRefreshCompletions copy];
        self.pendingRefreshCompletions = nil;
    }
    if (completions.count == 0) return;
    NSError *cancelled = [NSError errorWithDomain:NSURLErrorDomain
                                              code:NSURLErrorCancelled
                                          userInfo:@{NSLocalizedDescriptionKey:
                                              @"The authentication refresh was cancelled because credentials changed."}];
    for (void (^callback)(BOOL, NSError *) in completions) {
        callback(NO, cancelled);
    }
}

#pragma mark - Other Settings

- (void)saveSelectedDashboardPath:(NSString *)urlPath {
    self.selectedDashboardPath = urlPath;
    if (urlPath) {
        [[NSUserDefaults standardUserDefaults] setObject:urlPath forKey:kSelectedDashboardKey];
    } else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kSelectedDashboardKey];
    }
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

- (NSString *)normalizedDashboardViewKeyForPath:(NSString *)dashboardPath {
    return (dashboardPath.length > 0) ? dashboardPath : kDefaultDashboardViewKey;
}

- (void)saveLastSelectedView:(NSDictionary<NSString *, id> *)viewInfo forDashboardPath:(NSString *)dashboardPath {
    NSString *key = [self normalizedDashboardViewKeyForPath:dashboardPath];
    NSDictionary *existing = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kLastSelectedViewsKey];
    NSMutableDictionary *all = existing ? [existing mutableCopy] : [NSMutableDictionary dictionary];
    if (viewInfo) {
        all[key] = viewInfo;
    } else {
        [all removeObjectForKey:key];
    }
    [[NSUserDefaults standardUserDefaults] setObject:all forKey:kLastSelectedViewsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (NSDictionary<NSString *, id> *)lastSelectedViewForDashboardPath:(NSString *)dashboardPath {
    NSString *key = [self normalizedDashboardViewKeyForPath:dashboardPath];
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kLastSelectedViewsKey];
    return all[key];
}

- (void)setKioskMode:(BOOL)enabled {
    _kioskMode = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kKioskModeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

- (void)setProximityWakeEnabled:(BOOL)enabled {
    _proximityWakeEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kProximityWakeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

- (void)setDemoMode:(BOOL)enabled {
    _demoMode = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kDemoModeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

- (void)setAutoReloadDashboard:(BOOL)enabled {
    _autoReloadDashboard = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kAutoReloadDashboardKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setCameraGlobalMute:(BOOL)muted {
    _cameraGlobalMute = muted;
    [[NSUserDefaults standardUserDefaults] setBool:muted forKey:kCameraGlobalMuteKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)clearCredentials {
    // Stop all opt-in services before removing their persisted state.
    [HADeviceIntegrationManager sharedManager].enabled = NO;
    [[HADeviceRegistration sharedManager] resetLocalRegistration];
    [[HAStreamingManager sharedManager] clearLocalStreamConfiguration];
    [[HACameraRegistrationManager sharedManager] resetLocalRegistrationState];
    [self invalidatePendingTokenRefreshes];

    [HAKeychainHelper removeItemForKey:kCredentialRecordKey];
    [HAKeychainHelper removeItemForKey:kServerURLKey];
    [HAKeychainHelper removeItemForKey:kAccessTokenKey];
    [HAKeychainHelper removeItemForKey:kAuthModeKey];
    [HAKeychainHelper removeItemForKey:kRefreshTokenKey];
    [HAKeychainHelper removeItemForKey:kTokenExpiryKey];

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *bundleIdentifier = [NSBundle mainBundle].bundleIdentifier;
    if (bundleIdentifier.length) {
        [defaults removePersistentDomainForName:bundleIdentifier];
    }
    // The non-secret tombstone must survive the preference-domain reset. A
    // Keychain deletion can fail while locked; old secrets must not reappear.
    [defaults removeObjectForKey:kConnectionProfileKey];
    [defaults setBool:YES forKey:kSuppressRestoreKey];
    [defaults setBool:YES forKey:kMigratedLegacyKey];
    [defaults synchronize];
    self.credentialStorageStatus = errSecItemNotFound;
    self.sessionOnly = NO;
    self.transientRefreshFailures = 0;
    self.serverURL = nil;
    self.accessToken = nil;
    self.authMode = HAAuthModeToken;
    self.refreshToken = nil;
    self.tokenExpiresAt = nil;
    self.selectedDashboardPath = nil;
    self.kioskMode = NO;
    self.proximityWakeEnabled = NO;
    self.demoMode = NO;
    self.autoReloadDashboard = YES;
    self.cameraGlobalMute = YES;

    [self.refreshTimer invalidate];
    self.refreshTimer = nil;

    [[NSNotificationCenter defaultCenter] postNotificationName:HAAuthManagerDidUpdateNotification object:self];
}

#pragma mark - URL Helpers

- (NSURL *)restBaseURL {
    if (!self.serverURL) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@/api", self.serverURL]];
}

- (NSURL *)webSocketURL {
    if (!self.serverURL) return nil;

    NSString *wsURL = self.serverURL;
    if ([wsURL hasPrefix:@"https://"]) {
        wsURL = [wsURL stringByReplacingCharactersInRange:NSMakeRange(0, 5) withString:@"wss"];
    } else if ([wsURL hasPrefix:@"http://"]) {
        wsURL = [wsURL stringByReplacingCharactersInRange:NSMakeRange(0, 4) withString:@"ws"];
    }

    return [NSURL URLWithString:[NSString stringWithFormat:@"%@/api/websocket", wsURL]];
}

@end
