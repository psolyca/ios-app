#import "HASafeDiagnostics.h"
#import "HASafeDiagnosticsPolicy.h"
#import "HAStrings.h"
#import "HATheme.h"
#import "HAKeychainHelper.h"
#import <TargetConditionals.h>

static NSString *const HALogFilename = @"safe-diagnostics.log";

/// Convert only schema-defined IDs and status families to a record.
static NSString *HADiagnosticLabel(HASafeDiagnosticEvent event, long input, long *code) {
    *code = 0;
    switch (event) {
        case HASafeDiagnosticEventLaunch: return @"app.launch";
        case HASafeDiagnosticEventActive: return @"app.active";
        case HASafeDiagnosticEventInactive: return @"app.inactive";
        case HASafeDiagnosticEventBackground: return @"app.background";
        case HASafeDiagnosticEventTerminate: return @"app.terminate";
        case HASafeDiagnosticEventProtectedDataAvailable: return @"app.protected_data_available";
        case HASafeDiagnosticEventProtectedDataUnavailable: return @"app.protected_data_unavailable";
        case HASafeDiagnosticEventKeychainRead: *code = HADiagnosticKeychainCode(input); return @"keychain.read";
        case HASafeDiagnosticEventKeychainWrite: *code = HADiagnosticKeychainCode(input); return @"keychain.write";
        case HASafeDiagnosticEventKeychainDelete: *code = HADiagnosticKeychainCode(input); return @"keychain.delete";
        case HASafeDiagnosticEventKeychainProbe: *code = HADiagnosticKeychainCode(input); return @"keychain.probe";
        case HASafeDiagnosticEventAuthRestore: *code = HADiagnosticAuthCode(input); return @"auth.restore";
        case HASafeDiagnosticEventAuthRefresh: *code = HADiagnosticAuthCode(input); return @"auth.refresh";
        case HASafeDiagnosticEventAuthSignIn: *code = HADiagnosticAuthCode(input); return @"auth.sign_in";
        case HASafeDiagnosticEventNetworkFailure: *code = HADiagnosticURLCode(input); return @"network.transport_failure";
        case HASafeDiagnosticEventNetworkHTTPFailure: *code = HADiagnosticHTTPCode(input); return @"network.http_failure";
        case HASafeDiagnosticEventWebSocketOpen: return @"network.websocket_open";
        case HASafeDiagnosticEventWebSocketClose: *code = HADiagnosticWebSocketCode(input); return @"network.websocket_close";
        case HASafeDiagnosticEventWebSocketFailure: *code = HADiagnosticURLCode(input); return @"network.websocket_failure";
        case HASafeDiagnosticEventWebSocketAuthorized: return @"auth.websocket_accepted";
        case HASafeDiagnosticEventWebSocketAuthRejected: return @"auth.websocket_rejected";
    }
    return nil; // reject unknown events
}

@interface HASafeDiagnostics ()
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic) NSUInteger maximumBytes;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSDateFormatter *formatter;
@property (nonatomic, copy) NSString *lastEvent;
@property (nonatomic) NSTimeInterval lastUptime;
- (instancetype)initWithDirectoryURL:(NSURL *)directory maximumBytes:(NSUInteger)maximumBytes;
- (void)recordEvent:(HASafeDiagnosticEvent)event code:(NSInteger)code;
- (NSString *)readContents;
- (void)clearContents;
@end

@implementation HASafeDiagnostics

+ (instancetype)sharedLog {
    static HASafeDiagnostics *log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
        log = [[HASafeDiagnostics alloc] initWithDirectoryURL:[support URLByAppendingPathComponent:@"SafeDiagnostics" isDirectory:YES]
                                                 maximumBytes:HA_DIAGNOSTICS_LIMIT_BYTES];
    });
    return log;
}

- (instancetype)initWithDirectoryURL:(NSURL *)directory maximumBytes:(NSUInteger)maximumBytes {
    self = [super init];
    if (self) {
        _directory = directory;
        _maximumBytes = MIN(maximumBytes, HA_DIAGNOSTICS_LIMIT_BYTES);
        _queue = dispatch_queue_create("org.hadashboard.safe-diagnostics", DISPATCH_QUEUE_SERIAL);
        _formatter = [[NSDateFormatter alloc] init];
        _formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        _formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    }
    return self;
}

+ (void)record:(HASafeDiagnosticEvent)event code:(NSInteger)code { [[self sharedLog] recordEvent:event code:code]; }
+ (NSString *)contents { return [[self sharedLog] readContents]; }
+ (void)clear { [[self sharedLog] clearContents]; }

- (NSURL *)logURL { return [self.directory URLByAppendingPathComponent:HALogFilename isDirectory:NO]; }

- (NSData *)boundedContents {
    NSURL *url = [self logURL];
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] ||
        !size || size.unsignedLongLongValue > self.maximumBytes) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:NULL];
    return data.length <= self.maximumBytes ? data : nil;
}

- (BOOL)prepareDirectory {
    if (!self.directory) return NO;
    NSDictionary *attributes = nil;
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && !TARGET_OS_SIMULATOR
    attributes = @{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication};
#endif
    NSFileManager *manager = [NSFileManager defaultManager];
    if (![manager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:attributes error:NULL]) return NO;
    // Keep diagnostic telemetry off iCloud/device backups. If exclusion cannot be
    // established, fail closed instead of silently writing a backup-eligible file.
    return [self.directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
}

- (void)recordEvent:(HASafeDiagnosticEvent)event code:(NSInteger)input {
    long code;
    NSString *label = HADiagnosticLabel(event, (long)input, &code);
    if (!label) return;
    NSString *bucket = code == HA_DIAGNOSTICS_OTHER_CODE ? @"other" : [NSString stringWithFormat:@"%ld", code];
    NSString *entry = [NSString stringWithFormat:@"%@ %@", label, bucket];
    // Synchronous commit from a dedicated serial queue means an auth failure
    // written immediately before force-quit should already be on disk.
    dispatch_sync(self.queue, ^{
        NSTimeInterval uptime = [NSProcessInfo processInfo].systemUptime;
        if ([entry isEqualToString:self.lastEvent] && uptime - self.lastUptime < 5) return;
        NSString *stamp = [self.formatter stringFromDate:[NSDate date]];
        NSData *line = [[NSString stringWithFormat:@"%@ %@\n", stamp, entry] dataUsingEncoding:NSUTF8StringEncoding];
        if (!line || line.length > self.maximumBytes || ![self prepareDirectory]) return;
        NSData *old = [self boundedContents];
        size_t start = HADiagnosticTrimPrefix(old.bytes, old.length, self.maximumBytes - line.length);
        NSMutableData *updated = [NSMutableData dataWithCapacity:old.length - start + line.length];
        if (start < old.length) {
            [updated appendData:[old subdataWithRange:NSMakeRange(start, old.length - start)]];
        }
        [updated appendData:line];
        NSDataWritingOptions options = NSDataWritingAtomic;
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && !TARGET_OS_SIMULATOR
        options |= NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
#endif
        if ([updated writeToURL:[self logURL] options:options error:NULL]) {
            self.lastEvent = entry;
            self.lastUptime = uptime;
        }
    });
}

- (NSString *)readContents {
    __block NSString *contents;
    dispatch_sync(self.queue, ^{
        NSData *data = [self boundedContents];
        contents = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    });
    return contents ?: @"";
}

- (void)clearContents {
    dispatch_sync(self.queue, ^{
        if (self.directory) [[NSFileManager defaultManager] removeItemAtURL:[self logURL] error:NULL];
        self.lastEvent = nil;
        self.lastUptime = 0;
    });
}

@end

@interface HADiagnosticsViewController ()
@property (nonatomic, strong) UITextView *logView;
@end

@implementation HADiagnosticsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = HALocalizedString(@"settings.diagnostics.title", @"Local diagnostics screen title.");
    self.view.backgroundColor = [HATheme backgroundColor];

    self.logView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.logView.editable = NO;
    self.logView.selectable = NO;
    self.logView.backgroundColor = [HATheme backgroundColor];
    self.logView.textColor = [HATheme primaryTextColor];
    self.logView.font = [UIFont fontWithName:@"Menlo-Regular" size:13] ?: [UIFont systemFontOfSize:13];
    self.logView.accessibilityLabel = self.title;
    self.logView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.logView];

    [NSLayoutConstraint activateConstraints:@[
        [self.logView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8],
        [self.logView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-8],
        [self.logView.topAnchor constraintEqualToAnchor:self.topLayoutGuide.bottomAnchor],
        [self.logView.bottomAnchor constraintEqualToAnchor:self.bottomLayoutGuide.topAnchor],
    ]];

    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:HALocalizedString(@"settings.diagnostics.keychain_test", @"Run a local Keychain probe.")
                                      style:UIBarButtonItemStylePlain target:self action:@selector(runKeychainProbe)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash target:self action:@selector(confirmClear)],
    ];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
}

- (void)refresh {
    NSString *log = [HASafeDiagnostics contents];
    self.logView.text = log.length ? log : HALocalizedString(@"settings.diagnostics.empty", @"No local diagnostic records.");
    if (log.length) [self.logView scrollRangeToVisible:NSMakeRange(log.length - 1, 1)];
}

- (void)runKeychainProbe {
    OSStatus status = [HAKeychainHelper runAccessProbe];
    [HASafeDiagnostics record:HASafeDiagnosticEventKeychainProbe code:status];
    [self refresh];
}

- (void)confirmClear {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:HALocalizedString(@"settings.diagnostics.clear", @"Clear the local diagnostic log.")
                                                                    message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:HALocalizedString(@"settings.display.cancel", @"Cancel.")
                                             style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:HALocalizedString(@"settings.display.delete", @"Delete.")
                                             style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [HASafeDiagnostics clear];
        [self refresh];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
