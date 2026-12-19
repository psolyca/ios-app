#import <Foundation/Foundation.h>
@class HAIntercomCall;

/// Optional native full-duplex audio provider. Implementations must manage
/// microphone permission, local-only authenticated transport, AVAudioSession
/// and release capture immediately on stop. No provider is installed by default.
@protocol HAIntercomAudioProvider <NSObject>
- (BOOL)canHandleCall:(HAIntercomCall *)call;
- (void)startForCall:(HAIntercomCall *)call completion:(void (^)(BOOL success))completion;
- (void)stop;
@end

@interface HAIntercomCenter : NSObject
+ (instancetype)sharedCenter;
@property (nonatomic, readonly) BOOL wakeHeld;
@property (nonatomic, strong) id<HAIntercomAudioProvider> audioProvider;
- (void)channelReady;
- (void)channelDisconnected;
- (void)handleCommand:(NSString *)command data:(NSDictionary *)data;
@end
