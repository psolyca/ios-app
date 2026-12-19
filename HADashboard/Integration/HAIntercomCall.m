#import "HAIntercomCall.h"
#import <math.h>

static NSString *HAIntercomString(id value, NSUInteger maximum) {
    if (![value isKindOfClass:[NSString class]] || ![value length] || [value length] > maximum) return nil;
    return value;
}
static BOOL HAIntercomValidToken(NSString *value, NSString *allowed) {
    if (!value.length) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:allowed] invertedSet];
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}
@interface HAIntercomCall ()
@property (nonatomic, copy, readwrite) NSString *callId;
@property (nonatomic, copy, readwrite) NSString *cameraId;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, strong, readwrite) NSDate *expiresAt;
@end
@implementation HAIntercomCall
+ (instancetype)callWithData:(NSDictionary *)data now:(NSDate *)now {
    if (![data isKindOfClass:[NSDictionary class]] || !now) return nil;
    NSString *cid = HAIntercomString(data[@"id"], 100);
    NSString *camera = HAIntercomString(data[@"camera"], 150);
    if (!HAIntercomValidToken(cid, @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-:.") ||
        ![camera hasPrefix:@"camera."] || camera.length <= 7 ||
        !HAIntercomValidToken([camera substringFromIndex:7], @"abcdefghijklmnopqrstuvwxyz0123456789_")) return nil;
    NSTimeInterval timeout = 60;
    if (data[@"timeout"] != nil) {
        if (![data[@"timeout"] isKindOfClass:[NSNumber class]] || !isfinite([data[@"timeout"] doubleValue])) return nil;
        timeout = MAX(10, MIN(180, [data[@"timeout"] doubleValue]));
    }
    HAIntercomCall *call = [[self alloc] init];
    call.callId = cid;
    call.cameraId = camera;
    call.title = HAIntercomString(data[@"title"], 120);
    call.expiresAt = [now dateByAddingTimeInterval:timeout];
    return call;
}
- (BOOL)isActiveAt:(NSDate *)now {
    return now && [self.expiresAt compare:now] == NSOrderedDescending;
}
- (BOOL)matchesEndData:(NSDictionary *)data {
    return [data isKindOfClass:[NSDictionary class]] && [self.callId isEqualToString:HAIntercomString(data[@"id"], 100)];
}
- (NSDictionary *)eventDataForAction:(NSString *)action now:(NSDate *)now {
    if (![action isKindOfClass:[NSString class]] || !action.length || ![self isActiveAt:now] || ![@[@"open", @"answer", @"end"] containsObject:action]) return nil;
    return @{@"call_id": self.callId, @"camera": self.cameraId, @"action": action};
}
@end
