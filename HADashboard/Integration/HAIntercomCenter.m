#import "HAIntercomCenter.h"
#import "HAIntercomCall.h"
#import "HAConnectionManager.h"
#import "HADeviceRegistration.h"
#import "HAAuthManager.h"
#import "HAProximityWakeController.h"
#import "HACameraEntityCell.h"
#import "HADashboardConfig.h"
#import "HAEntity.h"
#import "HAStrings.h"
#import "HANotificationPresenter.h"
#import <UIKit/UIKit.h>

@interface HAIntercomCenter ()
@property (nonatomic, assign, readwrite) BOOL wakeHeld;
@property (nonatomic, assign) BOOL connected;
@property (nonatomic, assign) BOOL sending;
@property (nonatomic, assign) BOOL talking;
@property (nonatomic, strong) HAIntercomCall *call;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *seenIds;
@property (nonatomic, strong) UIWindow *callWindow;
@property (nonatomic, strong) HACameraEntityCell *cameraCell;
@property (nonatomic, strong) UILabel *subtitle;
@property (nonatomic, strong) UILabel *cameraPlaceholder;
@property (nonatomic, strong) UIButton *openButton;
@property (nonatomic, strong) UIButton *answerButton;
@property (nonatomic, strong) UIButton *endButton;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSDate *confirmUntil;
@property (nonatomic, strong) NSDate *nextRing;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, assign) NSUInteger authRevision;
@end

@implementation HAIntercomCenter
+ (instancetype)sharedCenter {
    static HAIntercomCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ center = [[self alloc] init]; });
    return center;
}
- (instancetype)init {
    if ((self = [super init])) {
        self.seenIds = [NSMutableOrderedSet orderedSet];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(disconnected:) name:HAConnectionManagerDidDisconnectNotification object:nil];
        [nc addObserver:self selector:@selector(authChanged:) name:HAAuthManagerDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(disconnected:) name:HADeviceRegistrationDidInvalidateNotification object:nil];
        [nc addObserver:self selector:@selector(resigned:) name:UIApplicationWillResignActiveNotification object:nil];
        [nc addObserver:self selector:@selector(cameraChanged:) name:HAConnectionManagerEntityDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(cameraChanged:) name:HAConnectionManagerDidReceiveAllStatesNotification object:nil];
    }
    return self;
}
- (void)channelReady {
    self.connected = YES;
    self.authRevision = [HAAuthManager sharedManager].authenticationRevision;
}
- (void)channelDisconnected {
    self.connected = NO;
    [self closeCall];
}
- (void)disconnected:(NSNotification *)note { [self channelDisconnected]; }
- (void)authChanged:(NSNotification *)note {
    if ([HAAuthManager sharedManager].authenticationRevision != self.authRevision) {
        [self channelDisconnected];
        [self.seenIds removeAllObjects];
    }
}
- (void)resigned:(NSNotification *)note { [self closeCall]; }

- (void)handleCommand:(NSString *)command data:(NSDictionary *)data {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self handleCommand:command data:data]; });
        return;
    }
    if (!self.connected || ![HAConnectionManager sharedManager].isConnected ||
        self.authRevision != [HAAuthManager sharedManager].authenticationRevision ||
        ![HAAuthManager sharedManager].isConfigured || [HAAuthManager sharedManager].isDemoMode) return;
    if ([command isEqualToString:@"command_intercom_end"]) {
        if ([self.call matchesEndData:data]) [self closeCall];
        return;
    }
    if (![command isEqualToString:@"command_intercom_show"] ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    HAIntercomCall *call = [HAIntercomCall callWithData:data now:[NSDate date]];
    // Ignore duplicate or overlapping calls; the first occurrence owns controls.
    if (!call || self.call || [self.seenIds containsObject:call.callId]) return;
    [self.seenIds addObject:call.callId];
    if (self.seenIds.count > 64) [self.seenIds removeObjectAtIndex:0];
    self.call = call;
    self.generation++;
    self.wakeHeld = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:HADisplayAlertHoldNotification object:self userInfo:@{@"held": @YES}];
    [self presentCall];
    [self ring];
    self.timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (BOOL)canSend {
    return self.call && [self.call isActiveAt:[NSDate date]] && self.connected &&
        [HAConnectionManager sharedManager].isConnected &&
        self.authRevision == [HAAuthManager sharedManager].authenticationRevision &&
        [[HADeviceRegistration sharedManager] resolvedWebhookUsesLocalNetwork] &&
        [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
}
- (BOOL)audioReady {
    return self.audioProvider && [self.audioProvider canHandleCall:self.call];
}
- (void)ring {
    if (!self.call || self.talking || self.sending) return;
    [[HANotificationPresenter sharedPresenter] playManagedNormalSoundWithMessage:HALocalizedString(@"intercom.incoming", @"Incoming call")];
    self.nextRing = [NSDate dateWithTimeIntervalSinceNow:6];
}
- (void)tick:(NSTimer *)timer {
    if (timer != self.timer) return;
    if (![self.call isActiveAt:[NSDate date]] || !self.connected) { [self closeCall]; return; }
    if (self.confirmUntil && [self.confirmUntil timeIntervalSinceNow] <= 0) self.confirmUntil = nil;
    if (!self.nextRing || [self.nextRing timeIntervalSinceNow] <= 0) [self ring];
    [self updateControls];
}
- (void)closeCall {
    self.generation++;
    [self.timer invalidate]; self.timer = nil;
    [self.audioProvider stop]; self.talking = NO;
    [self.cameraCell cancelLoading]; [self.cameraCell stopRefresh]; self.cameraCell = nil;
    self.callWindow.hidden = YES; self.callWindow.rootViewController = nil; self.callWindow = nil;
    self.subtitle = nil; self.cameraPlaceholder = nil;
    self.openButton = nil; self.answerButton = nil; self.endButton = nil;
    self.call = nil; self.sending = NO; self.confirmUntil = nil; self.nextRing = nil;
    if (self.wakeHeld) {
        self.wakeHeld = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:HADisplayAlertHoldNotification object:self userInfo:@{@"held": @NO}];
    }
}
- (UILabel *)label:(NSString *)value size:(CGFloat)size {
    UILabel *label = [[UILabel alloc] init];
    label.text = value; label.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
    label.textColor = [UIColor whiteColor]; label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 1; label.adjustsFontSizeToFitWidth = YES; label.minimumScaleFactor = .6;
    return label;
}
- (UIButton *)button:(NSString *)title color:(UIColor *)color target:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor lightGrayColor] forState:UIControlStateDisabled];
    b.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = .5;
    b.backgroundColor = color; b.layer.cornerRadius = 12;
    b.contentEdgeInsets = UIEdgeInsetsMake(10,8,10,8);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)presentCall {
    // Non-key app-local window above navigation/settings/modals. Never replaces
    // the dashboard's key window or appears over another iOS application.
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor colorWithRed:.055 green:.07 blue:.09 alpha:1];
    self.callWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.callWindow.windowLevel = UIWindowLevelAlert + 1;
    self.callWindow.rootViewController = vc;

    UILabel *title = [self label:self.call.title ?: HALocalizedString(@"intercom.incoming", @"Incoming call") size:30];
    self.subtitle = [self label:@"" size:17];
    self.subtitle.textColor = [UIColor colorWithRed:.65 green:.78 blue:.8 alpha:1];
    self.cameraCell = [[HACameraEntityCell alloc] initWithFrame:CGRectZero];
    self.cameraCell.intercomPreview = YES;
    self.cameraCell.userInteractionEnabled = NO;
    self.cameraCell.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *video = [[UIView alloc] init];
    video.backgroundColor = [UIColor blackColor];
    video.clipsToBounds = YES; video.layer.cornerRadius = 12;
    [video addSubview:self.cameraCell];
    self.cameraPlaceholder = [self label:HALocalizedString(@"intercom.camera_unavailable", @"Camera unavailable") size:20];
    self.cameraPlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
    [video addSubview:self.cameraPlaceholder];
    [NSLayoutConstraint activateConstraints:@[
        [self.cameraCell.leadingAnchor constraintEqualToAnchor:video.leadingAnchor],
        [self.cameraCell.trailingAnchor constraintEqualToAnchor:video.trailingAnchor],
        [self.cameraCell.topAnchor constraintEqualToAnchor:video.topAnchor],
        [self.cameraCell.bottomAnchor constraintEqualToAnchor:video.bottomAnchor],
        [self.cameraPlaceholder.centerXAnchor constraintEqualToAnchor:video.centerXAnchor],
        [self.cameraPlaceholder.centerYAnchor constraintEqualToAnchor:video.centerYAnchor],
        [self.cameraPlaceholder.widthAnchor constraintLessThanOrEqualToAnchor:video.widthAnchor multiplier:.9]
    ]];

    self.openButton = [self button:HALocalizedString(@"intercom.open", @"Open door") color:[UIColor colorWithRed:.10 green:.45 blue:.23 alpha:1] target:@selector(openTapped)];
    self.answerButton = [self button:HALocalizedString(@"intercom.answer", @"Start conversation") color:[UIColor colorWithRed:.13 green:.32 blue:.66 alpha:1] target:@selector(answerTapped)];
    self.endButton = [self button:HALocalizedString(@"intercom.end", @"End call") color:[UIColor colorWithRed:.65 green:.14 blue:.17 alpha:1] target:@selector(endTapped)];
    self.openButton.accessibilityIdentifier = @"intercom.open";
    self.answerButton.accessibilityIdentifier = @"intercom.answer";
    self.endButton.accessibilityIdentifier = @"intercom.end";
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.openButton, self.answerButton, self.endButton]];
    buttons.axis = UILayoutConstraintAxisHorizontal; buttons.spacing = 12;
    buttons.distribution = UIStackViewDistributionFillEqually;
    [buttons.heightAnchor constraintEqualToConstant:62].active = YES;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, self.subtitle, video, buttons]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [title.heightAnchor constraintEqualToConstant:38].active = YES;
    [self.subtitle.heightAnchor constraintEqualToConstant:26].active = YES;
    [vc.view addSubview:stack];
    UILayoutGuide *safe = nil;
    if (@available(iOS 11.0, *)) safe = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:(safe ? safe.topAnchor : vc.view.topAnchor) constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:(safe ? safe.bottomAnchor : vc.view.bottomAnchor) constant:-16]
    ]];
    self.callWindow.hidden = NO;
    [self refreshCamera];
    [self updateControls];
}
- (void)cameraChanged:(NSNotification *)note {
    HAEntity *updated = note.userInfo[@"entity"];
    if (!updated || [updated.entityId isEqualToString:self.call.cameraId]) [self refreshCamera];
}
- (void)refreshCamera {
    if (!self.call || !self.cameraCell) return;
    HAEntity *camera = [[HAConnectionManager sharedManager] entityForId:self.call.cameraId];
    BOOL available = camera && camera.isAvailable;
    self.cameraPlaceholder.hidden = available;
    self.cameraCell.hidden = !available;
    if (!available) { [self.cameraCell cancelLoading]; return; }
    HADashboardConfigItem *item = [[HADashboardConfigItem alloc] init];
    item.entityId = camera.entityId;
    [self.cameraCell configureWithEntity:camera configItem:item];
    [self.cameraCell beginLoading];
}
- (void)updateControls {
    if (!self.callWindow) return;
    BOOL ready = [self canSend] && !self.sending;
    self.openButton.enabled = ready;
    self.answerButton.enabled = ready && !self.talking && [self audioReady];
    self.answerButton.alpha = self.answerButton.enabled ? 1 : .55;
    self.openButton.alpha = ready ? 1 : .55;
    self.endButton.enabled = YES;
    [self.openButton setTitle:self.confirmUntil ? HALocalizedString(@"intercom.confirm_open", @"Confirm opening") : HALocalizedString(@"intercom.open", @"Open door") forState:UIControlStateNormal];
    [self.endButton setTitle:[self canSend] ? HALocalizedString(@"intercom.end", @"End call") : HALocalizedString(@"intercom.close", @"Close window") forState:UIControlStateNormal];
    if (self.sending) self.subtitle.text = HALocalizedString(@"intercom.sending", @"Sending action…");
    else if (![self canSend]) self.subtitle.text = HALocalizedString(@"intercom.offline", @"Actions require a local Home Assistant connection");
    else if (self.talking) self.subtitle.text = HALocalizedString(@"intercom.talking", @"Conversation active");
    else if (![self audioReady]) self.subtitle.text = HALocalizedString(@"intercom.audio_unavailable", @"Two-way audio is not configured");
    else self.subtitle.text = HALocalizedString(@"intercom.incoming", @"Incoming call");
}
- (void)openTapped {
    if (![self canSend] || self.sending) return;
    if (!self.confirmUntil || [self.confirmUntil timeIntervalSinceNow] <= 0) {
        self.confirmUntil = [NSDate dateWithTimeIntervalSinceNow:5];
        [self updateControls]; return;
    }
    self.confirmUntil = nil;
    [self sendAction:@"open"];
}
- (void)answerTapped {
    if (![self canSend] || self.sending || self.talking || ![self audioReady]) return;
    self.sending = YES; [self updateControls];
    NSUInteger generation = self.generation;
    id<HAIntercomAudioProvider> provider = self.audioProvider;
    [provider startForCall:self.call completion:^(BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.generation || ![self canSend]) { [provider stop]; return; }
            self.sending = NO;
            if (!success) { [provider stop]; [self updateControls]; return; }
            self.talking = YES;
            [self sendAction:@"answer"];
        });
    }];
}
- (void)endTapped {
    if (self.sending) { [self closeCall]; return; }
    [self.audioProvider stop]; self.talking = NO;
    if (![self canSend]) { [self closeCall]; return; }
    [self sendAction:@"end"];
}
- (void)sendAction:(NSString *)action {
    if (![self canSend] || self.sending) return;
    NSDictionary *data = [self.call eventDataForAction:action now:[NSDate date]];
    if (!data) return;
    NSMutableDictionary *event = [data mutableCopy];
    event[@"panel"] = [HADeviceRegistration sharedManager].deviceName ?: @"HA Dashboard";
    self.sending = YES;
    NSUInteger generation = self.generation;
    [self updateControls];
    // Deliberately no persistent queue, retries or direct relay commands.
    // The HA automation must still validate an active matching call ID.
    [[HADeviceRegistration sharedManager] sendWebhookWithType:@"fire_event" data:@{@"event_type": @"ha_dashboard_intercom_action", @"event_data": event} completion:^(id result, NSError *error) {
        if (generation != self.generation) return;
        self.sending = NO;
        if (!error && [action isEqualToString:@"end"]) { [self closeCall]; return; }
        if (error && [action isEqualToString:@"answer"]) { [self.audioProvider stop]; self.talking = NO; }
        [self updateControls];
        if (error) self.subtitle.text = HALocalizedString(@"intercom.action_failed", @"Action could not be confirmed");
        else if ([action isEqualToString:@"open"]) self.subtitle.text = HALocalizedString(@"intercom.action_sent", @"Open request sent");
    }];
}
@end
