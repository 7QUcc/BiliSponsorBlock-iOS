#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BSBMenuEntry : NSObject

+ (instancetype)sharedEntry;

/**
 * Installs all menu entry triggers:
 *  1. Safe injection into Bilibili's native Settings UIViewController
 *  2. Two-finger long press gesture on the active UIWindow
 *  3. Optional edge-snapping draggable floating button
 */
- (void)installMenuTriggers;

/**
 * Synchronizes gesture & floating button visibility with current BSBConfig settings.
 */
- (void)syncTriggersWithConfig;

@end

NS_ASSUME_NONNULL_END
