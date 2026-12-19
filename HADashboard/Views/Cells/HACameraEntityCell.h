#import "HABaseEntityCell.h"

@interface HACameraEntityCell : HABaseEntityCell

/// Intercom preview is muted and has no independent camera actions.
@property (nonatomic, assign) BOOL intercomPreview;

/// Stop the periodic snapshot refresh (call when cell goes off-screen)
- (void)stopRefresh;

/// Deferred loading: call when cell becomes visible to start snapshot fetching
- (void)beginLoading;

/// Cancel pending fetches when cell scrolls off screen
- (void)cancelLoading;

/// Open the existing camera fullscreen viewer (double tap or button).
- (void)openFullscreen;

@end
