#import <UIKit/UIKit.h>
#import "BSBSegment.h"

NS_ASSUME_NONNULL_BEGIN

@interface BSBToastHUD : NSObject

+ (instancetype)sharedHUD;

/**
 * Shows a compact dark-translucent floating pill with category color dot, title,
 * and an optional action button (e.g. "撤销" or "跳过" or "空降").
 */
- (void)showMessage:(NSString *)message
        accentColor:(UIColor *)accentColor
        actionTitle:(nullable NSString *)actionTitle
           duration:(NSTimeInterval)duration
      actionHandler:(nullable dispatch_block_t)actionHandler;

/**
 * Dismisses any currently visible toast pill immediately.
 */
- (void)dismiss;

/**
 * Draws or updates colored segment markers onto a detected progress slider/bar view.
 * Safe to call repeatedly; overlays have userInteractionEnabled = NO.
 */
- (void)updateProgressMarkersOnView:(nullable UIView *)progressView
                           segments:(NSArray<BSBSegment *> *)segments
                      videoDuration:(double)duration;

/**
 * Removes any progress marker overlay from a view.
 */
- (void)clearProgressMarkersOnView:(nullable UIView *)progressView;

/**
 * Helper to find the current active key UIWindow (iOS 15+ scene-safe).
 */
+ (nullable UIWindow *)activeKeyWindow;

@end

NS_ASSUME_NONNULL_END
