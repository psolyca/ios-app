#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, HASafeDiagnosticEvent) {
    HASafeDiagnosticEventLaunch,
    HASafeDiagnosticEventActive,
    HASafeDiagnosticEventInactive,
    HASafeDiagnosticEventBackground,
    HASafeDiagnosticEventTerminate,
    HASafeDiagnosticEventProtectedDataAvailable,
    HASafeDiagnosticEventProtectedDataUnavailable,
    HASafeDiagnosticEventKeychainRead,
    HASafeDiagnosticEventKeychainWrite,
    HASafeDiagnosticEventKeychainDelete,
    HASafeDiagnosticEventAuthRestore,
    HASafeDiagnosticEventAuthRefresh,
    HASafeDiagnosticEventAuthSignIn,
    HASafeDiagnosticEventNetworkFailure,
    HASafeDiagnosticEventNetworkHTTPFailure,
    HASafeDiagnosticEventWebSocketOpen,
    HASafeDiagnosticEventWebSocketClose,
    HASafeDiagnosticEventWebSocketFailure,
    HASafeDiagnosticEventWebSocketAuthorized,
    HASafeDiagnosticEventWebSocketAuthRejected,
    HASafeDiagnosticEventKeychainProbe,
};

typedef NS_ENUM(NSInteger, HASafeDiagnosticAuthOutcome) {
    HASafeDiagnosticAuthOutcomeSuccess = 0,
    HASafeDiagnosticAuthOutcomeUnavailable = 1,
    HASafeDiagnosticAuthOutcomeRejected = 2,
    HASafeDiagnosticAuthOutcomeTransient = 3,
    HASafeDiagnosticAuthOutcomeMalformed = 4,
};

NS_ASSUME_NONNULL_BEGIN

/// A local, bounded diagnostic record. This API deliberately has no string/value payloads.
@interface HASafeDiagnostics : NSObject
+ (void)record:(HASafeDiagnosticEvent)event code:(NSInteger)code;
+ (NSString *)contents;
+ (void)clear;
@end

/// Local viewer only. No share sheet, upload, or copy to clipboard.
@interface HADiagnosticsViewController : UIViewController
@end

NS_ASSUME_NONNULL_END
