#import <Foundation/Foundation.h>
#import "BSBSegment.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const BSBPlayerStateDidUpdateNotification;

@interface BSBPlayerBridge : NSObject

+ (instancetype)sharedBridge;

/**
 * Installs zero-dependency Objective-C runtime hooks on Bilibili's player classes
 * and NSURLSession to detect BVID/CID and monitor playback.
 */
- (void)installHooks;

/**
 * Manually triggers a seek on the currently active video player.
 */
- (BOOL)seekActivePlayerToTime:(double)seconds;

/**
 * Reloads segments for the currently detected BVID/CID from the configured server.
 */
- (void)reloadCurrentVideoSegments;

// Read-only runtime diagnostics for the plugin menu
@property (nonatomic, copy, readonly, nullable) NSString *currentBVID;
@property (nonatomic, copy, readonly, nullable) NSString *currentCID;
@property (nonatomic, copy, readonly, nullable) NSString *activePlayerClassName;
@property (nonatomic, copy, readonly) NSArray<BSBSegment *> *currentSegments;
@property (nonatomic, copy, readonly) NSArray<NSString *> *hookedTargetSummary;
@property (nonatomic, copy, readonly, nullable) NSString *lastStatusMessage;
@property (nonatomic, assign, readonly) double lastKnownPlaybackTime;
@property (nonatomic, assign, readonly) double lastKnownDuration;

@end

NS_ASSUME_NONNULL_END
