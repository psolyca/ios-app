#import <UIKit/UIKit.h>

/// Managed notifications received over the existing local push subscription.
@interface HAAlertCenter : NSObject
+ (instancetype)sharedCenter;
@property (nonatomic, readonly) BOOL wakeHeld;
@property (nonatomic, readonly) NSArray<NSDictionary *> *history;
- (void)start;
- (void)channelReady;
- (void)channelDisconnected;
- (void)reset;
- (void)handleCommand:(NSString *)command data:(NSDictionary *)data;
@end

/// Local sound preferences and file import. No sound downloads or remote paths.
@interface HAAlertSounds : NSObject
+ (NSString *)toneForSeverity:(NSString *)severity;
+ (void)setTone:(NSString *)tone severity:(NSString *)severity;
+ (float)volumeForSeverity:(NSString *)severity;
+ (void)setVolume:(float)volume severity:(NSString *)severity;
+ (BOOL)importFile:(NSURL *)url severity:(NSString *)severity;
+ (BOOL)hasCustomSound:(NSString *)severity;
+ (void)stopPreview;
+ (void)previewSeverity:(NSString *)severity;
@end

@interface HAAlertSettingsController : UITableViewController
@end
