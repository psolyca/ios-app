#import <Foundation/Foundation.h>
#import <Security/Security.h>

@interface HAKeychainHelper : NSObject

+ (BOOL)setString:(NSString *)value forKey:(NSString *)key;
+ (NSString *)stringForKey:(NSString *)key;
+ (NSString *)stringForKey:(NSString *)key status:(OSStatus *)statusOut;
+ (OSStatus)writeString:(NSString *)value forKey:(NSString *)key;
+ (BOOL)removeItemForKey:(NSString *)key;
/// Write, verify and delete an isolated, non-secret test item. Returns OSStatus only.
+ (OSStatus)runAccessProbe;

@end
