#import <UIKit/UIKit.h>

/// Posted by HAThemeAwareWindow on every UITouchPhaseBegan event.
/// HAProximityWakeController observes this to reset the idle timer.
extern NSString *const HAWindowUserDidInteractNotification;

/// Posted by remote-control commands to change the brightness without waking a
/// sleeping kiosk. userInfo: @{ @"brightness": NSNumber (0.0–1.0) }.
extern NSString *const HAProximityWakeSetBrightnessNotification;

/// Explicit HA wake (distinct from a physical touch in scheduled/HA modes).
extern NSString *const HADisplayRemoteWakeNotification;
/// Internal notification: hold/release active brightness for a managed alert.
extern NSString *const HADisplayAlertHoldNotification;

/// Posted by the remote screen-off command to put a wake-on-touch kiosk to
/// sleep immediately. The controller adds the touch-absorbing overlay so the
/// next physical touch wakes the screen without activating dashboard content.
extern NSString *const HAProximityWakeSleepNotification;

/// Dims the display without suspending the app or its Home Assistant connection.
/// Supports standard inactivity, always on, weekly schedule and HA commands.
@interface HAProximityWakeController : NSObject

- (instancetype)initWithWindow:(UIWindow *)window NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Starts screen management. Call when HADisplayPreferences needsController is YES.
- (void)start;

/// Stops the idle timer and immediately restores the screen if sleeping.
- (void)stop;

@end

typedef NS_ENUM(NSInteger, HADisplayMode) {
    HADisplayModeLegacy = 0, // Existing Wake on Touch setting decides whether to dim.
    HADisplayModeAlways,
    HADisplayModeSchedule,
    HADisplayModeHomeAssistant
};

/// All values are local to the panel. Kiosk Mode must be on.
@interface HADisplayPreferences : NSObject
+ (HADisplayMode)mode;
+ (void)setMode:(HADisplayMode)mode;
+ (BOOL)needsController;
+ (NSNumber *)activeBrightness; // nil = retain current system brightness
+ (void)setActiveBrightness:(NSNumber *)value;
+ (CGFloat)idleBrightness;
+ (void)setIdleBrightness:(CGFloat)value;
+ (NSTimeInterval)idleDelay;
+ (void)setIdleDelay:(NSTimeInterval)value;
+ (BOOL)blackOverlay;
+ (void)setBlackOverlay:(BOOL)enabled;
+ (NSArray<NSArray<NSNumber *> *> *)rangesForWeekday:(NSInteger)weekday;
+ (void)setRanges:(NSArray<NSArray<NSNumber *> *> *)ranges forWeekday:(NSInteger)weekday;
@end
