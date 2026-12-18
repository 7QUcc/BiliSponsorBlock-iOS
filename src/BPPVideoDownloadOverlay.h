#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPPVideoDownloadOverlay : NSObject

+ (instancetype)sharedOverlay;

/**
 * Subscribes to config and player state notifications so the in-page download
 * button tracks the active video automatically.
 */
- (void)installObservers;

/**
 * Attempts to attach a clean, draggable "下载" button directly onto a video
 * detail view controller's view.
 */
- (void)attachToVideoViewControllerIfEligible:(UIViewController *)vc;

/**
 * Attempts to locate the owning page view controller from an active player
 * object (e.g. IJKFFMoviePlayerController) and attach the in-page download button.
 */
- (void)attachUsingActivePlayer:(nullable id)player;

@end

NS_ASSUME_NONNULL_END
