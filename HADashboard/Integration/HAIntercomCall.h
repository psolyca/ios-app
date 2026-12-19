#import <Foundation/Foundation.h>

/// Ephemeral incoming call. No credentials, URLs, service names or relay IDs
/// are accepted from the notification. HA authorizes and executes actions.
@interface HAIntercomCall : NSObject
@property (nonatomic, copy, readonly) NSString *callId;
@property (nonatomic, copy, readonly) NSString *cameraId;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, strong, readonly) NSDate *expiresAt;
+ (instancetype)callWithData:(NSDictionary *)data now:(NSDate *)now;
- (BOOL)isActiveAt:(NSDate *)now;
- (BOOL)matchesEndData:(NSDictionary *)data;
- (NSDictionary *)eventDataForAction:(NSString *)action now:(NSDate *)now;
@end
