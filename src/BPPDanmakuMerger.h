#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPPDanmakuMerger : NSObject

+ (instancetype)sharedMerger;

/**
 * Dynamically discovers Bilibili iOS danmaku engine classes at runtime and installs
 * zero-dependency Pakku-style spam merging + anti-spoiler keyword filtering hooks.
 */
- (void)installHooks;

/**
 * Resets the sliding time-window stream cache (called when switching videos).
 */
- (void)resetStreamWindow;

/**
 * Processes an array of danmaku model objects in-place (batch Pakku merge).
 * Returns the deduplicated array with merged count badges applied.
 */
- (NSArray *)mergeDanmakuObjectArray:(NSArray *)items;

@property (nonatomic, copy, readonly) NSArray<NSString *> *hookedTargetSummary;
@property (nonatomic, assign, readonly) NSInteger sessionMergedCount;

@end

NS_ASSUME_NONNULL_END
