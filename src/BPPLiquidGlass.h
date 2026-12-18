#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPPLiquidGlass : NSObject

+ (instancetype)sharedGlass;

/**
 * Installs zero-dependency Liquid Glass hooks:
 *  - Overrides UIDesignRequiresCompatibility -> NO on mainBundle when enabled
 *  - Applies real iOS 26+ UIGlassEffect (with material blur fallback on iOS 15-18)
 *    to UITabBar (floating glass capsule) & UINavigationBar
 *  - Syncs Bilibili's native dd_core_data.plist adaptive_layout Liquid Glass config
 */
- (void)installHooks;

/**
 * Creates a real iOS 26+ UIGlassEffect via runtime lookup (compiles cleanly on
 * older SDKs too), falling back to UIBlurEffect on iOS < 26.
 */
+ (UIVisualEffect *)makeGlassEffectInteractive:(BOOL)interactive;

/**
 * Returns YES if the running iOS runtime provides Apple's native UIGlassEffect (iOS 26+).
 */
+ (BOOL)isNativeLiquidGlassRuntimeAvailable;

/**
 * Applies or reverts Bilibili's native dd_core_data.plist Liquid Glass experiment flag
 * (with automatic backup & clean restoration).
 */
- (NSString *)applyNativeExperimentEnabled:(BOOL)enabled;

@property (nonatomic, copy, readonly) NSArray<NSString *> *hookedTargetSummary;
@property (nonatomic, copy, readonly) NSString *lastNativePatchStatus;

@end

NS_ASSUME_NONNULL_END
