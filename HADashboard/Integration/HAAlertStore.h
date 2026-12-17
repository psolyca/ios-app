#import <Foundation/Foundation.h>

/// Pure notification state; callers provide the clock and persist only normalized records.
/// IDs identify a single occurrence, not a device. All operations are main-thread confined.
@interface HAAlertStore : NSObject
@property (nonatomic, readonly) NSArray<NSDictionary *> *active;
@property (nonatomic, readonly) NSArray<NSDictionary *> *history;
@property (nonatomic, readonly) NSArray<NSDictionary *> *pendingAcknowledgements;
- (instancetype)initWithState:(NSDictionary *)state now:(NSDate *)now;
- (NSDictionary *)state;
- (BOOL)applyCommand:(NSString *)command data:(NSDictionary *)data now:(NSDate *)now;
- (NSDictionary *)visibleAlert;
- (BOOL)acknowledge:(NSString *)identifier now:(NSDate *)now;
- (void)markPlayed:(NSString *)identifier;
- (BOOL)mute:(NSString *)identifier;
- (BOOL)expireAt:(NSDate *)now;
- (void)removeAcknowledgement:(NSString *)eventID;
@end
