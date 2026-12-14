#import "HAKeychainHelper.h"
#import "HASafeDiagnostics.h"

static NSString *const kHAKeychainService = @"com.hadashboard.app.keychain";

@implementation HAKeychainHelper

+ (NSDictionary *)queryForKey:(NSString *)key {
    return @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kHAKeychainService,
        (__bridge id)kSecAttrAccount: key,
    };
}

+ (BOOL)setString:(NSString *)value forKey:(NSString *)key {
    return [self writeString:value forKey:key] == errSecSuccess;
}

+ (OSStatus)writeString:(NSString *)value forKey:(NSString *)key {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || !key.length) return errSecParam;
    NSDictionary *query = [self queryForKey:key];
    NSDictionary *changes = @{ (__bridge id)kSecValueData: data };

    // An update never removes a known-good item before its replacement is
    // durably written. Failed writes leave the previous secret intact.
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)changes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:changes];
        item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
        // Another writer may have created the item after the first update.
        if (status == errSecDuplicateItem) {
            status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)changes);
        }
    }
    [HASafeDiagnostics record:HASafeDiagnosticEventKeychainWrite code:status];
    return status;
}

+ (NSString *)stringForKey:(NSString *)key {
    return [self stringForKey:key status:NULL];
}

+ (NSString *)stringForKey:(NSString *)key status:(OSStatus *)statusOut {
    if (!key.length) {
        if (statusOut) *statusOut = errSecParam;
        return nil;
    }
    NSMutableDictionary *query = [[self queryForKey:key] mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;

    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id object = CFBridgingRelease(result);
    NSString *value = nil;
    if (status == errSecSuccess) {
        if ([object isKindOfClass:[NSData class]]) {
            value = [[NSString alloc] initWithData:object encoding:NSUTF8StringEncoding];
        }
        if (!value) status = errSecDecode;
    }
    if (statusOut) *statusOut = status;
    [HASafeDiagnostics record:HASafeDiagnosticEventKeychainRead code:status];
    return value;
}

+ (BOOL)removeItemForKey:(NSString *)key {
    if (!key.length) return NO;
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)[self queryForKey:key]);
    [HASafeDiagnostics record:HASafeDiagnosticEventKeychainDelete code:status];
    return status == errSecSuccess || status == errSecItemNotFound;
}

@end
