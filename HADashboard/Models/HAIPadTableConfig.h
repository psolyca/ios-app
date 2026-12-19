#import <Foundation/Foundation.h>
@class HAEntity;

@interface HAIPadTableConfig : NSObject
+ (BOOL)supportsType:(NSString *)type;
+ (NSDictionary *)normalizeCard:(NSDictionary *)card;
+ (NSArray<NSString *> *)entityIds:(NSDictionary *)config;
+ (NSNumber *)numberForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *, HAEntity *> *)entities;
+ (NSString *)textForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *, HAEntity *> *)entities decimals:(NSInteger)decimals;
+ (NSString *)unitForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *, HAEntity *> *)entities;
@end
