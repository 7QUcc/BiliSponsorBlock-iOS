#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Embeds a native-styled "下载" button directly inside Bilibili's video detail
 * action row (alongside 点赞 / 不喜欢 / 投币 / 收藏 / 分享), with automatic fallback
 * to a compact frosted pill on pages without a horizontal action row.
 */
@interface BPPVideoDownloadOverlay : NSObject

+ (instancetype)sharedOverlay;

- (void)installObservers;
- (void)attachToVideoViewControllerIfEligible:(UIViewController *)vc;
- (void)attachUsingActivePlayer:(nullable id)player;
- (void)layoutInlineButtonInActionRow:(UIView *)row;

// Diagnostic status for Settings -> Diagnostics
@property (nonatomic, copy, readonly) NSString *lastAttachStatus;

@end

NS_ASSUME_NONNULL_END
