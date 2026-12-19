#import "HAProximityWakeController.h"
#import "HADisplaySchedule.h"
#import "HAAuthManager.h"
#import "HAAlertCenter.h"
#import "HAIntercomCenter.h"
#include <math.h>

NSString *const HAWindowUserDidInteractNotification = @"HAWindowUserDidInteractNotification";
NSString *const HAProximityWakeSetBrightnessNotification = @"HAProximityWakeSetBrightnessNotification";
NSString *const HAProximityWakeSleepNotification = @"HAProximityWakeSleepNotification";
NSString *const HADisplayRemoteWakeNotification = @"HADisplayRemoteWakeNotification";

NSString *const HADisplayAlertHoldNotification = @"HADisplayAlertHoldNotification";

static NSString *const kMode = @"HADisplay.mode";
static NSString *const kActive = @"HADisplay.active";
static NSString *const kIdle = @"HADisplay.idle";
static NSString *const kDelay = @"HADisplay.delay";
static NSString *const kBlack = @"HADisplay.black";
static const NSTimeInterval kDimDuration = 4;

@implementation HADisplayPreferences

+ (NSUserDefaults *)defaults { return [NSUserDefaults standardUserDefaults]; }

+ (HADisplayMode)mode {
    NSInteger value = [[self defaults] integerForKey:kMode];
    return value >= HADisplayModeLegacy && value <= HADisplayModeHomeAssistant ? (HADisplayMode)value : HADisplayModeLegacy;
}

+ (void)setMode:(HADisplayMode)mode { [[self defaults] setInteger:mode forKey:kMode]; }

+ (BOOL)needsController {
    HAAuthManager *auth = [HAAuthManager sharedManager];
    return auth.isKioskMode && (auth.proximityWakeEnabled || [self mode] != HADisplayModeLegacy);
}

+ (NSNumber *)activeBrightness {
    id value = [[self defaults] objectForKey:kActive];
    return [value isKindOfClass:[NSNumber class]] ? @(fmin(1.0, fmax(0.1, [value doubleValue]))) : nil;
}
+ (void)setActiveBrightness:(NSNumber *)value {
    if (value) [[self defaults] setObject:value forKey:kActive];
    else [[self defaults] removeObjectForKey:kActive];
}
+ (CGFloat)idleBrightness { return fmin(0.2, fmax(0.0, [[self defaults] doubleForKey:kIdle])); }
+ (void)setIdleBrightness:(CGFloat)value { [[self defaults] setDouble:value forKey:kIdle]; }
+ (NSTimeInterval)idleDelay {
    NSInteger value = [[self defaults] integerForKey:kDelay];
    return value > 0 ? MIN(600, MAX(10, value)) : 60;
}
+ (void)setIdleDelay:(NSTimeInterval)value { [[self defaults] setInteger:(NSInteger)value forKey:kDelay]; }
+ (BOOL)blackOverlay { return ![[self defaults] objectForKey:kBlack] || [[self defaults] boolForKey:kBlack]; }
+ (void)setBlackOverlay:(BOOL)enabled { [[self defaults] setBool:enabled forKey:kBlack]; }

+ (NSString *)keyForWeekday:(NSInteger)weekday { return [NSString stringWithFormat:@"HADisplay.day.%ld", (long)weekday]; }
+ (NSArray<NSArray<NSNumber *> *> *)rangesForWeekday:(NSInteger)weekday {
    NSMutableArray *ranges = [NSMutableArray array];
    for (id range in [[self defaults] arrayForKey:[self keyForWeekday:weekday]]) {
        if (![range isKindOfClass:[NSArray class]] || [range count] != 2) continue;
        if (![range[0] isKindOfClass:[NSNumber class]] || ![range[1] isKindOfClass:[NSNumber class]]) continue;
        NSInteger start = [range[0] integerValue], end = [range[1] integerValue];
        if (start >= 0 && start < 1440 && end >= 0 && end <= 1440 && start != end) [ranges addObject:range];
    }
    return ranges;
}
+ (void)setRanges:(NSArray<NSArray<NSNumber *> *> *)ranges forWeekday:(NSInteger)weekday {
    [[self defaults] setObject:ranges forKey:[self keyForWeekday:weekday]];
}
@end

@interface HAProximityWakeController ()
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, strong) NSTimer *idleTimer;
@property (nonatomic, strong) NSTimer *scheduleTimer;
@property (nonatomic, strong) UIView *sleepOverlay;
@property (nonatomic, assign) CGFloat savedBrightness;
@property (nonatomic, strong) NSNumber *remoteBrightness;
@property (nonatomic, assign) BOOL sleeping;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL foreground;
@property (nonatomic, assign) BOOL scheduleKnown;
@property (nonatomic, assign) BOOL scheduleActive;
@property (nonatomic, assign) BOOL manuallySleeping;
@property (nonatomic, strong) NSDate *temporaryWakeUntil;
@property (nonatomic, assign) BOOL alertHeld;
@property (nonatomic, assign) BOOL alertWasSleeping;
@end

@implementation HAProximityWakeController

- (instancetype)initWithWindow:(UIWindow *)window {
    self = [super init];
    if (self) _window = window;
    return self;
}

- (void)start {
    if (self.started) return;
    self.started = YES;
    self.foreground = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(userDidInteract:) name:HAWindowUserDidInteractNotification object:nil];
    [nc addObserver:self selector:@selector(remoteWakeRequested:) name:HADisplayRemoteWakeNotification object:nil];
    [nc addObserver:self selector:@selector(remoteBrightnessRequested:) name:HAProximityWakeSetBrightnessNotification object:nil];
    [nc addObserver:self selector:@selector(remoteSleepRequested:) name:HAProximityWakeSleepNotification object:nil];
    [nc addObserver:self selector:@selector(appWillResignActive:) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(clockChanged:) name:UIApplicationSignificantTimeChangeNotification object:nil];
    [nc addObserver:self selector:@selector(clockChanged:) name:NSSystemTimeZoneDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(alertHoldChanged:) name:HADisplayAlertHoldNotification object:nil];
    self.alertHeld = NO;
    [self applyMode];
    if ([HAAlertCenter sharedCenter].wakeHeld || [HAIntercomCenter sharedCenter].wakeHeld) [self beginAlertHold];
}

- (void)stop {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.started = NO;
    self.foreground = NO;
    [self invalidateTimers];
    [self wakeImmediately];
    self.alertHeld = NO;
}

- (void)invalidateTimers {
    [self.idleTimer invalidate];
    self.idleTimer = nil;
    [self.scheduleTimer invalidate];
    self.scheduleTimer = nil;
}

- (void)applyMode {
    if (!self.foreground || self.alertHeld) return;
    NSNumber *brightness = self.remoteBrightness ?: [HADisplayPreferences activeBrightness];
    if (!self.sleeping && brightness) [UIScreen mainScreen].brightness = brightness.doubleValue;
    if ([HADisplayPreferences mode] == HADisplayModeSchedule) [self evaluateSchedule];
    else if (self.manuallySleeping) [self sleepAnimated:NO];
    else if ([HADisplayPreferences mode] == HADisplayModeLegacy) [self scheduleIdleTimer];
}

- (void)scheduleIdleTimer {
    [self.idleTimer invalidate];
    if (self.alertHeld) { self.idleTimer = nil; return; }
    self.idleTimer = [NSTimer timerWithTimeInterval:[HADisplayPreferences idleDelay]
                                           target:self selector:@selector(idleTimerFired:) userInfo:nil repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:self.idleTimer forMode:NSRunLoopCommonModes];
}

- (void)idleTimerFired:(NSTimer *)timer {
    self.idleTimer = nil;
    [self dim];
}

- (void)scheduleTimerFired:(NSTimer *)timer {
    self.scheduleTimer = nil;
    [self evaluateSchedule];
}

- (void)evaluateSchedule {
    if (!self.foreground || self.alertHeld) return;
    [self.scheduleTimer invalidate];
    NSDate *now = [NSDate date];
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone localTimeZone];
    NSDateComponents *wall = [calendar components:(NSCalendarUnitWeekday | NSCalendarUnitHour |
                                                      NSCalendarUnitMinute | NSCalendarUnitSecond) fromDate:now];
    BOOL active = NO;
    int today = (int)wall.weekday - 1, minute = (int)(wall.hour * 60 + wall.minute);
    for (int day = 0; day < 7 && !active; day++) {
        for (NSArray<NSNumber *> *range in [HADisplayPreferences rangesForWeekday:day]) {
            if (HADisplayRangeContains(day, range[0].intValue, range[1].intValue, today, minute)) {
                active = YES;
                break;
            }
        }
    }

    if (self.scheduleKnown && self.scheduleActive != active) {
        self.manuallySleeping = NO;
        // Entering an active interval makes an earlier temporary wake redundant.
        if (active) self.temporaryWakeUntil = nil;
    }
    self.scheduleKnown = YES;
    self.scheduleActive = active;
    NSTimeInterval remaining = self.temporaryWakeUntil ? [self.temporaryWakeUntil timeIntervalSinceDate:now] : 0;
    if (remaining <= 0) self.temporaryWakeUntil = nil;
    if (!self.manuallySleeping && (active || remaining > 0)) [self wake];
    else [self sleepAnimated:NO];

    // Re-evaluate the current wall clock rather than assuming every day has 24 hours.
    NSTimeInterval nextCheck = 60 - wall.second;
    if (remaining > 0) nextCheck = MIN(nextCheck, remaining);
    self.scheduleTimer = [NSTimer timerWithTimeInterval:MAX(0.1, nextCheck)
                                                target:self selector:@selector(scheduleTimerFired:) userInfo:nil repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:self.scheduleTimer forMode:NSRunLoopCommonModes];
}

- (void)userDidInteract:(NSNotification *)note {
    if (!self.foreground || self.alertHeld) return;
    HADisplayMode mode = [HADisplayPreferences mode];
    if (mode == HADisplayModeLegacy) {
        if (self.sleeping) [self wake];
        else [self scheduleIdleTimer];
    } else if ([HAAuthManager sharedManager].proximityWakeEnabled) {
        if (self.sleeping || self.temporaryWakeUntil) [self requestWake];
    }
}

- (void)holdToWake:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) [self requestWake];
}

- (void)remoteWakeRequested:(NSNotification *)note {
    [self requestWake];
}

- (void)requestWake {
    self.manuallySleeping = NO;
    if (self.alertHeld) self.alertWasSleeping = NO;
    if ([HADisplayPreferences mode] == HADisplayModeSchedule) {
        if (!self.scheduleActive) self.temporaryWakeUntil = [NSDate dateWithTimeIntervalSinceNow:[HADisplayPreferences idleDelay]];
        [self evaluateSchedule];
    } else if (self.foreground) {
        [self wake];
    }
}

- (void)remoteBrightnessRequested:(NSNotification *)notification {
    NSNumber *brightness = notification.userInfo[@"brightness"];
    if (![brightness isKindOfClass:[NSNumber class]]) return;
    CGFloat value = fmin(fmax(brightness.doubleValue, 0), 1);
    self.remoteBrightness = @(value);
    if (self.alertHeld) return;
    if (self.sleeping) self.savedBrightness = value;
    else if (self.foreground) [UIScreen mainScreen].brightness = value;
}

- (void)remoteSleepRequested:(NSNotification *)note {
    self.temporaryWakeUntil = nil;
    if (self.alertHeld) self.alertWasSleeping = YES;
    self.manuallySleeping = [HADisplayPreferences mode] != HADisplayModeLegacy;
    if ([HADisplayPreferences mode] == HADisplayModeSchedule) [self evaluateSchedule];
    else if (self.foreground) [self sleepAnimated:NO];
}

- (void)beginAlertHold {
    if (self.alertHeld || !self.foreground) return;
    self.alertWasSleeping = self.sleeping;
    self.alertHeld = YES;
    [self invalidateTimers];
    [self wakeImmediately];
    NSNumber *active = [HADisplayPreferences activeBrightness];
    if (active) [UIScreen mainScreen].brightness = active.doubleValue;
}

- (void)alertHoldChanged:(NSNotification *)note {
    if ([note.userInfo[@"held"] boolValue] || [HAAlertCenter sharedCenter].wakeHeld || [HAIntercomCenter sharedCenter].wakeHeld) { [self beginAlertHold]; return; }
    if (!self.alertHeld) return;
    self.alertHeld = NO;
    if (!self.foreground) return;
    if ([HADisplayPreferences mode] == HADisplayModeLegacy && self.alertWasSleeping) [self sleepAnimated:NO];
    else [self applyMode];
}

- (void)dim { [self sleepAnimated:YES]; }

- (void)sleepAnimated:(BOOL)animated {
    if (self.alertHeld || self.sleeping || !self.window) return;
    [self.idleTimer invalidate];
    self.idleTimer = nil;
    self.sleeping = YES;
    self.savedBrightness = [UIScreen mainScreen].brightness;

    UIView *overlay = [[UIView alloc] initWithFrame:self.window.bounds];
    overlay.accessibilityIdentifier = @"panel.sleepOverlay";
    // The hit target must never animate its alpha: during dimming it must
    // absorb the first wake touch, even before the shade becomes visible.
    overlay.backgroundColor = [UIColor clearColor];
    overlay.alpha = 1;
    UIView *shade = [[UIView alloc] initWithFrame:overlay.bounds];
    shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    shade.backgroundColor = [HADisplayPreferences blackOverlay] ? [UIColor blackColor] : [UIColor clearColor];
    shade.alpha = animated ? 0 : 1;
    shade.userInteractionEnabled = NO;
    [overlay addSubview:shade];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    // The transparent variant still absorbs the first touch, preventing accidental actions.
    overlay.userInteractionEnabled = YES;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdToWake:)];
    hold.minimumPressDuration = 2;
    [overlay addGestureRecognizer:hold];
    self.sleepOverlay = overlay;
    [self.window addSubview:overlay];

    void (^changes)(void) = ^{
        shade.alpha = 1;
        [UIScreen mainScreen].brightness = [HADisplayPreferences idleBrightness];
    };
    if (animated) [UIView animateWithDuration:kDimDuration delay:0 options:(UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction) animations:changes completion:nil];
    else changes();
}

- (void)wake {
    if (!self.sleeping) {
        if ([HADisplayPreferences mode] == HADisplayModeLegacy) [self scheduleIdleTimer];
        return;
    }
    self.sleeping = NO;
    [UIScreen mainScreen].brightness = self.savedBrightness;
    UIView *overlay = self.sleepOverlay;
    self.sleepOverlay = nil;
    // The first touch was already delivered to the protective overlay.
    // Cancel the dim transition so it cannot overwrite restored brightness.
    [overlay.layer removeAllAnimations];
    for (UIView *shade in overlay.subviews) [shade.layer removeAllAnimations];
    [overlay removeFromSuperview];
    if ([HADisplayPreferences mode] == HADisplayModeLegacy) [self scheduleIdleTimer];
}

- (void)wakeImmediately {
    if (!self.sleeping) return;
    self.sleeping = NO;
    [UIScreen mainScreen].brightness = self.savedBrightness;
    [self.sleepOverlay.layer removeAllAnimations];
    for (UIView *shade in self.sleepOverlay.subviews) [shade.layer removeAllAnimations];
    [self.sleepOverlay removeFromSuperview];
    self.sleepOverlay = nil;
}

- (void)appWillResignActive:(NSNotification *)note {
    self.foreground = NO;
    [self invalidateTimers];
    [self wakeImmediately];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    self.foreground = YES;
    if ([HAAlertCenter sharedCenter].wakeHeld || [HAIntercomCenter sharedCenter].wakeHeld) [self beginAlertHold];
    else [self applyMode];
}

- (void)clockChanged:(NSNotification *)note {
    if ([HADisplayPreferences mode] == HADisplayModeSchedule) [self evaluateSchedule];
}
@end
