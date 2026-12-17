#import "HAAlertCenter.h"
#import "HAAlertStore.h"
#import "HAAuthManager.h"
#import "HADeviceRegistration.h"
#import "HAConnectionManager.h"
#import "HAProximityWakeController.h"
#import "HANotificationPresenter.h"
#import "HAStrings.h"
#import "HATheme.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <math.h>

static NSString *const kManagedState = @"HAPanelAlerts.state";
static NSString *const kManagedScope = @"HAPanelAlerts.scope";
static AVAudioPlayer *HAAlertPlayer;
static BOOL HAAlertPlayingPreview;
static BOOL HAAlertIsCritical(NSString *severity) { return [severity isEqual:@"critical"]; }

static NSURL *HAAlertCustomURL(NSString *severity) {
    NSURL *library = [[[NSFileManager defaultManager] URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask] firstObject];
    return [library URLByAppendingPathComponent:HAAlertIsCritical(severity) ? @"PanelCriticalSound.audio" : @"PanelWarningSound.audio"];
}
// Original, short, gently ramped PCM signals; no bundled copyrighted recordings.
static NSData *HAAlertToneData(BOOL alarm) {
    const uint32_t rate = 22050, count = rate * (alarm ? 2 : 1), bytes = count * 2;
    NSMutableData *wave = [NSMutableData data];
    uint32_t total = bytes + 36, headerSize = 16, byteRate = rate * 2;
    uint16_t pcm = 1, channels = 1, align = 2, bits = 16;
    [wave appendBytes:"RIFF" length:4]; [wave appendBytes:&total length:4]; [wave appendBytes:"WAVEfmt " length:8];
    [wave appendBytes:&headerSize length:4]; [wave appendBytes:&pcm length:2]; [wave appendBytes:&channels length:2];
    [wave appendBytes:&rate length:4]; [wave appendBytes:&byteRate length:4]; [wave appendBytes:&align length:2];
    [wave appendBytes:&bits length:2]; [wave appendBytes:"data" length:4]; [wave appendBytes:&bytes length:4];
    for (uint32_t i = 0; i < count; i++) {
        double t = (double)i / rate, phase = fmod(t, 0.5), env = MAX(0, MIN(1, MIN(phase / 0.025, (0.32 - phase) / 0.04)));
        double freq = alarm ? (fmod(t, 1) < 0.5 ? 700 : 950) : (t < 0.5 ? 520 : 660);
        int16_t sample = (int16_t)(7000 * env * sin(2 * M_PI * freq * t)); [wave appendBytes:&sample length:2];
    }
    return wave;
}
@implementation HAAlertSounds
+ (NSString *)key:(NSString *)kind severity:(NSString *)severity { return [NSString stringWithFormat:@"HAPanelAlerts.%@.%@", kind, HAAlertIsCritical(severity) ? @"critical" : @"important"]; }
+ (NSString *)toneForSeverity:(NSString *)severity {
    NSString *value = [[NSUserDefaults standardUserDefaults] stringForKey:[self key:@"tone" severity:severity]];
    return [@[@"chime", @"alarm", @"custom"] containsObject:value ?: @""] ? value : (HAAlertIsCritical(severity) ? @"alarm" : @"chime");
}
+ (void)setTone:(NSString *)tone severity:(NSString *)severity {
    if ([@[@"chime", @"alarm", @"custom"] containsObject:tone ?: @""]) [[NSUserDefaults standardUserDefaults] setObject:tone forKey:[self key:@"tone" severity:severity]];
}
+ (float)volumeForSeverity:(NSString *)severity {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:[self key:@"volume" severity:severity]];
    return value ? MAX(0, MIN(1, [value floatValue])) : 0.8;
}
+ (void)setVolume:(float)volume severity:(NSString *)severity {
    [[NSUserDefaults standardUserDefaults] setFloat:MAX(0, MIN(1, volume)) forKey:[self key:@"volume" severity:severity]];
}
+ (BOOL)hasCustomSound:(NSString *)severity { return [[NSFileManager defaultManager] fileExistsAtPath:HAAlertCustomURL(severity).path]; }
+ (BOOL)importFile:(NSURL *)url severity:(NSString *)severity {
    if (!url.isFileURL || ![@[@"mp3", @"wav", @"m4a"] containsObject:url.pathExtension.lowercaseString]) return NO;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSNumber *size = nil; [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSData *data = size.unsignedLongLongValue > 0 && size.unsignedLongLongValue <= 10 * 1024 * 1024 ? [NSData dataWithContentsOfURL:url] : nil;
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!data || data.length > 10 * 1024 * 1024) return NO;
    AVAudioPlayer *probe = [[AVAudioPlayer alloc] initWithData:data error:nil];
    if (!probe || !isfinite(probe.duration) || probe.duration <= 0 || probe.duration > 60) return NO;
    BOOL saved = [data writeToURL:HAAlertCustomURL(severity) options:NSDataWritingAtomic error:nil];
    if (saved) [self setTone:@"custom" severity:severity]; return saved;
}
+ (void)playSeverity:(NSString *)severity tone:(NSString *)tone preview:(BOOL)preview {
    [HAAlertPlayer stop]; HAAlertPlayer = nil;
    HAAlertPlayingPreview = preview;
    if ([tone isEqual:@"preferred"]) tone = [self toneForSeverity:severity];
    NSString *customSeverity = severity;
    if ([tone isEqual:@"custom_warning"]) { customSeverity = @"important"; tone = @"custom"; }
    if ([tone isEqual:@"custom_critical"]) { customSeverity = @"critical"; tone = @"custom"; }
    NSData *data = [tone isEqual:@"custom"] ? [NSData dataWithContentsOfURL:HAAlertCustomURL(customSeverity)] : nil;
    if (data.length) HAAlertPlayer = [[AVAudioPlayer alloc] initWithData:data error:nil];
    if (!HAAlertPlayer) HAAlertPlayer = [[AVAudioPlayer alloc] initWithData:HAAlertToneData([tone isEqual:@"alarm"] || ([tone isEqual:@"custom"] && HAAlertIsCritical(severity))) error:nil];
    // Respect the app audio session and system volume.
    // Do not change the app-wide audio session (camera playback may be active).
    HAAlertPlayer.volume = [self volumeForSeverity:severity]; [HAAlertPlayer play];
}
+ (void)stopPreview { if (HAAlertPlayingPreview) { [HAAlertPlayer stop]; HAAlertPlayingPreview = NO; } }
+ (void)previewSeverity:(NSString *)severity { [self playSeverity:severity tone:@"preferred" preview:YES]; }
@end

@interface HAAlertCenter ()
@property (nonatomic, strong) HAAlertStore *store;
@property (nonatomic, copy) NSString *scope;
@property (nonatomic, assign) NSUInteger authRevision;
@property (nonatomic, assign) BOOL connected;
@property (nonatomic, assign) BOOL sending;
@property (nonatomic, assign) BOOL syncNeeded;
@property (nonatomic, assign) BOOL wakeHeld;
@property (nonatomic, strong) UIView *overlay;
@property (nonatomic, copy) NSDictionary *rendered;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSDate *nextSound;
@property (nonatomic, strong) NSDate *retryAfter;
@property (nonatomic, assign) NSUInteger renderedCount;
@end

@implementation HAAlertCenter
+ (instancetype)sharedCenter {
    static HAAlertCenter *center; static dispatch_once_t once;
    dispatch_once(&once, ^{ center = [[self alloc] init]; });
    return center;
}
- (instancetype)init {
    if ((self = [super init])) {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(authChanged:) name:HAAuthManagerDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(authChanged:) name:HADeviceRegistrationDidInvalidateNotification object:nil];
        [nc addObserver:self selector:@selector(becameActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:self selector:@selector(becameInactive:) name:UIApplicationWillResignActiveNotification object:nil];
        [nc addObserver:self selector:@selector(clockChanged:) name:UIApplicationSignificantTimeChangeNotification object:nil];
    }
    return self;
}
- (NSString *)currentScope {
    HAAuthManager *auth = [HAAuthManager sharedManager];
    NSString *webhook = [HADeviceRegistration sharedManager].webhookId;
    if (!auth.isConfigured || auth.isDemoMode || !webhook.length || !auth.serverURL.length) return nil;
    NSData *bytes = [[NSString stringWithFormat:@"%@\n%@",auth.serverURL,webhook] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [result appendFormat:@"%02x", hash[i]];
    return result;
}
- (void)start {
    NSString *scope = [self currentScope]; if (!scope) return;
    if ([self.scope isEqual:scope]) { [self refresh]; return; }
    if (self.scope) [self reset];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *state = [[defaults stringForKey:kManagedScope] isEqual:scope] ? [defaults dictionaryForKey:kManagedState] : nil;
    self.scope = scope; self.authRevision = [HAAuthManager sharedManager].authenticationRevision;
    self.store = [[HAAlertStore alloc] initWithState:state now:[NSDate date]];
    [self persist]; [self refresh];
}
- (void)persist {
    if (!self.scope || !self.store) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.scope forKey:kManagedScope]; [defaults setObject:self.store.state forKey:kManagedState];
}
- (NSArray *)history { return self.store.history ?: @[]; }
- (void)reset {
    self.connected = NO; self.syncNeeded = NO; self.sending = NO; self.scope = nil; self.store = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kManagedState];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kManagedScope];
    [self refresh];
}
- (void)authChanged:(NSNotification *)note {
    if (self.scope && (![self.scope isEqual:[self currentScope]] || self.authRevision != [HAAuthManager sharedManager].authenticationRevision)) [self reset];
}
- (void)channelReady {
    [self start]; if (!self.store) return;
    self.connected = YES; self.syncNeeded = YES; self.retryAfter = nil; [self refresh];
}
- (void)channelDisconnected { self.connected = NO; self.syncNeeded = NO; self.retryAfter = nil; [self refresh]; }
- (void)handleCommand:(NSString *)command data:(NSDictionary *)data {
    if (!self.connected || !self.store || ![self.scope isEqual:[self currentScope]]) return;
    if ([self.store applyCommand:command data:data now:[NSDate date]]) { [self persist]; [self refresh]; }
}
- (void)becameActive:(NSNotification *)note { [self refresh]; }
- (void)becameInactive:(NSNotification *)note {
    [self.timer invalidate]; self.timer = nil; [self.overlay removeFromSuperview]; self.overlay = nil; self.rendered = nil;
    [HAAlertPlayer stop]; self.nextSound = nil; [self setHeld:NO];
}
- (void)clockChanged:(NSNotification *)note { [self refresh]; }
- (void)setHeld:(BOOL)held {
    if (self.wakeHeld == held) return;
    self.wakeHeld = held;
    [[NSNotificationCenter defaultCenter] postNotificationName:HADisplayAlertHoldNotification object:self userInfo:@{@"held":@(held)}];
}
- (void)sendPending {
    if (!self.connected || self.sending || ![self.scope isEqual:[self currentScope]] ||
        ![HAConnectionManager sharedManager].isConnected || ![[HADeviceRegistration sharedManager] resolvedWebhookUsesLocalNetwork] ||
        (self.retryAfter && [self.retryAfter timeIntervalSinceNow] > 0)) return;
    NSDictionary *ack = self.store.pendingAcknowledgements.firstObject;
    if (!ack && !self.syncNeeded) return;
    self.sending = YES;
    NSString *scope = self.scope;
    NSString *type = ack ? @"ha_dashboard_notification_ack" : @"ha_dashboard_notification_sync_requested";
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:ack ?: @{}];
    event[@"panel"] = [HADeviceRegistration sharedManager].deviceName ?: @"HA Dashboard";
    [[HADeviceRegistration sharedManager] sendWebhookWithType:@"fire_event" data:@{@"event_type":type, @"event_data":event}
        completion:^(id result, NSError *error) {
            if (![self.scope isEqual:scope]) return;
            self.sending = NO;
            if (error) self.retryAfter = [NSDate dateWithTimeIntervalSinceNow:30];
            else {
                self.retryAfter = nil;
                if (ack) { [self.store removeAcknowledgement:ack[@"event_id"]]; [self persist]; }
                else self.syncNeeded = NO;
            }
            [self refresh];
        }];
}
- (void)timerFired:(NSTimer *)timer { self.timer = nil; [self refresh]; }
- (void)scheduleAt:(NSDate *)date {
    if (!date) return;
    NSTimeInterval delay = MAX(0.1, [date timeIntervalSinceNow]);
    if (self.timer && [self.timer.fireDate timeIntervalSinceNow] <= delay) return;
    [self.timer invalidate];
    self.timer = [NSTimer timerWithTimeInterval:delay target:self selector:@selector(timerFired:) userInfo:nil repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (void)play:(NSDictionary *)item {
    if ([item[@"severity"] isEqual:@"normal"]) [[HANotificationPresenter sharedPresenter] playManagedNormalSoundWithMessage:item[@"message"]];
    else [HAAlertSounds playSeverity:item[@"severity"] tone:item[@"tone"] preview:NO];
}
- (void)refresh {
    [self.timer invalidate]; self.timer = nil;
    NSDate *now = [NSDate date]; if ([self.store expireAt:now]) [self persist];
    [self sendPending];
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    NSDictionary *item = [self.store visibleAlert];
    BOOL changed = (item && self.renderedCount != self.store.active.count) || (!self.overlay && item) || (![item isEqual:self.rendered] && (item || self.rendered));
    BOOL newOccurrence = item && ![item[@"id"] isEqual:self.rendered[@"id"]];
    BOOL audible = item && ![item[@"sound"] isEqual:@"silent"] && ![item[@"muted"] boolValue];
    if (changed) {
        if (newOccurrence || !audible) { if (!HAAlertPlayingPreview) [HAAlertPlayer stop]; self.nextSound = nil; }
        [self.overlay removeFromSuperview]; self.overlay = nil;
        self.rendered = item; self.renderedCount = self.store.active.count;
        [self setHeld:[item[@"wake"] boolValue]];
        if (item) { [self render:item]; if (!self.overlay) [self scheduleAt:[now dateByAddingTimeInterval:1]]; }
        if (newOccurrence && audible && (![item[@"played"] boolValue] || [item[@"sound"] isEqual:@"repeat"])) {
            [self play:item]; [self.store markPlayed:item[@"id"]]; [self persist]; self.rendered = [self.store visibleAlert];
            self.nextSound = [now dateByAddingTimeInterval:[item[@"repeat_seconds"] doubleValue]];
        }
    }
    if (audible && [item[@"sound"] isEqual:@"repeat"]) {
        if (!self.nextSound) self.nextSound = [now dateByAddingTimeInterval:[item[@"repeat_seconds"] doubleValue]];
        if ([self.nextSound compare:now] != NSOrderedDescending) {
            if (!HAAlertPlayer.isPlaying) [self play:item];
            self.nextSound = [now dateByAddingTimeInterval:[item[@"repeat_seconds"] doubleValue]];
        }
        [self scheduleAt:self.nextSound];
    }
    for (NSDictionary *active in self.store.active) [self scheduleAt:active[@"expires"]];
    if (self.connected && self.retryAfter && [[HADeviceRegistration sharedManager] resolvedWebhookUsesLocalNetwork] && (self.syncNeeded || self.store.pendingAcknowledgements.count)) [self scheduleAt:self.retryAfter];
}
- (void)ackTapped {
    if ([self.store acknowledge:self.rendered[@"id"] now:[NSDate date]]) { [self persist]; [self refresh]; }
}
- (void)muteTapped {
    if ([self.store mute:self.rendered[@"id"]]) { [HAAlertPlayer stop]; [self persist]; [self refresh]; }
}
- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(CGFloat)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init]; label.text = text; label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color; label.numberOfLines = 0; label.textAlignment = NSTextAlignmentCenter; return label;
}
- (UIButton *)button:(NSString *)title accent:(UIColor *)accent action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem]; [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor blackColor] forState:UIControlStateNormal]; button.backgroundColor = accent;
    button.layer.cornerRadius = 12; button.titleLabel.font = [UIFont boldSystemFontOfSize:20];
    button.titleLabel.adjustsFontSizeToFitWidth = YES; button.titleLabel.minimumScaleFactor = 0.6;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:54].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside]; return button;
}
- (void)render:(NSDictionary *)item {
    UIWindow *window = [UIApplication sharedApplication].keyWindow; if (!window) return;
    BOOL full = [item[@"style"] isEqual:@"fullscreen"];
    UIColor *background = [UIColor colorWithRed:16.0/255 green:18.0/255 blue:22.0/255 alpha:1];
    UIColor *accent = [item[@"severity"] isEqual:@"critical"] ? [UIColor colorWithRed:1 green:76.0/255 blue:83.0/255 alpha:1] :
        [item[@"severity"] isEqual:@"important"] ? [UIColor colorWithRed:239.0/255 green:189.0/255 blue:67.0/255 alpha:1] : [UIColor colorWithRed:0.48 green:0.78 blue:1 alpha:1];
    UIView *panel = [[UIView alloc] init]; panel.translatesAutoresizingMaskIntoConstraints = NO; panel.backgroundColor = background;
    panel.layer.cornerRadius = full ? 0 : 14; panel.layer.borderColor = accent.CGColor; panel.layer.borderWidth = full ? 0 : 2;
    panel.accessibilityIdentifier = @"panel.notification"; panel.clipsToBounds = YES;
    UIView *sleep = nil; for (UIView *view in window.subviews) if ([view.accessibilityIdentifier isEqual:@"panel.sleepOverlay"]) sleep = view;
    if (sleep && !self.wakeHeld) [window insertSubview:panel belowSubview:sleep]; else [window addSubview:panel];
    self.overlay = panel;
    UILayoutGuide *safe = nil;
    if (@available(iOS 11.0, *)) safe = window.safeAreaLayoutGuide;
    NSLayoutYAxisAnchor *top = safe ? safe.topAnchor : window.topAnchor;
    NSLayoutYAxisAnchor *bottom = safe ? safe.bottomAnchor : window.bottomAnchor;
    if (full) {
        [NSLayoutConstraint activateConstraints:@[[panel.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
            [panel.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
            [panel.topAnchor constraintEqualToAnchor:window.topAnchor], [panel.bottomAnchor constraintEqualToAnchor:window.bottomAnchor]]];
    } else {
        [NSLayoutConstraint activateConstraints:@[[panel.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
            [panel.widthAnchor constraintEqualToAnchor:window.widthAnchor multiplier:0.92],
            [panel.topAnchor constraintEqualToAnchor:top constant:8], [panel.heightAnchor constraintLessThanOrEqualToAnchor:window.heightAnchor multiplier:0.52],
            [panel.bottomAnchor constraintLessThanOrEqualToAnchor:bottom constant:-8]]];
    }
    UIStackView *stack = [[UIStackView alloc] init]; stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = full ? 14 : 6; stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *stripe = [[UIView alloc] init]; stripe.backgroundColor = accent; [stripe.heightAnchor constraintEqualToConstant:5].active = YES;
    [stack addArrangedSubview:stripe];
    NSString *severity = [item[@"severity"] isEqual:@"critical"] ? HALocalizedString(@"panel.alert.critical", @"Critical alert") :
        [item[@"severity"] isEqual:@"important"] ? HALocalizedString(@"panel.alert.important", @"Important alert") : HALocalizedString(@"panel.alert.normal", @"Ordinary alert");
    [stack addArrangedSubview:[self label:severity size:full?24:14 weight:UIFontWeightSemibold color:accent]];
    if ([item[@"title"] length]) [stack addArrangedSubview:[self label:item[@"title"] size:full?42:22 weight:UIFontWeightBold color:[UIColor whiteColor]]];
    [stack addArrangedSubview:[self label:item[@"message"] size:full?28:18 weight:UIFontWeightRegular color:[UIColor whiteColor]]];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init]; formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:[HAStrings activeLanguageCode]];
    formatter.timeZone = [NSTimeZone localTimeZone]; formatter.dateFormat = @"dd.MM.yyyy HH:mm";
    NSString *time = [formatter stringFromDate:item[@"created"]];
    if (self.store.active.count > 1) time = [time stringByAppendingFormat:@"   •   1 / %lu", (unsigned long)self.store.active.count];
    [stack addArrangedSubview:[self label:time size:14 weight:UIFontWeightRegular color:[UIColor lightGrayColor]]];
    if ([@[@"manual", @"either"] containsObject:item[@"dismiss"]]) [stack addArrangedSubview:[self button:HALocalizedString(@"panel.alert.ack", @"Acknowledge") accent:accent action:@selector(ackTapped)]];
    if ([item[@"sound"] isEqual:@"repeat"] && ![item[@"muted"] boolValue]) [stack addArrangedSubview:[self button:HALocalizedString(@"panel.alert.mute", @"Mute alert") accent:[UIColor lightGrayColor] action:@selector(muteTapped)]];
    UIScrollView *scroll = [[UIScrollView alloc] init]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:scroll]; [scroll addSubview:stack];
    CGFloat inset = full ? 28 : 12;
    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[[scroll.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:inset], [scroll.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-inset],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor], [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor]]];
    if (full) {
        [constraints addObjectsFromArray:@[[scroll.centerYAnchor constraintEqualToAnchor:panel.centerYAnchor],
            [scroll.topAnchor constraintGreaterThanOrEqualToAnchor:top constant:inset], [scroll.bottomAnchor constraintLessThanOrEqualToAnchor:bottom constant:-inset]]];
    } else {
        [constraints addObjectsFromArray:@[[scroll.topAnchor constraintEqualToAnchor:panel.topAnchor constant:inset], [scroll.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-inset]]];
    }
    NSLayoutConstraint *height = [scroll.heightAnchor constraintEqualToAnchor:stack.heightAnchor]; height.priority = UILayoutPriorityDefaultHigh;
    [constraints addObject:height]; [NSLayoutConstraint activateConstraints:constraints];
}
@end
