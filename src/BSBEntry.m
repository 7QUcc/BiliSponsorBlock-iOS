#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "BPPDanmakuMerger.h"
#import "BPPLiquidGlass.h"
#import "BPPPurifier.h"
#import "BSBConfig.h"
#import "BSBMenuEntry.h"
#import "BSBPlayerBridge.h"

/**
 * BiliPurePlus.dylib constructor entry point.
 * 4-in-1 zero-dependency iOS tweak for Bilibili:
 *   1. SponsorBlock (空降助手)
 *   2. Purifier (界面与广告净化)
 *   3. Danmaku Merger (弹幕合并)
 *   4. Liquid Glass (iOS 26+ 液态玻璃外观)
 */
__attribute__((constructor))
static void BPPPluginInitialize(void) {
    @autoreleasepool {
        [BSBConfig sharedConfig];

        // Install Liquid Glass earliest so Info.plist & dd_core_data patches apply before UI setup
        [[BPPLiquidGlass sharedGlass] installHooks];
        [[BPPPurifier sharedPurifier] installHooks];
        [[BSBPlayerBridge sharedBridge] installHooks];

        // Install menu triggers & dynamic danmaku hooks once classes are loaded
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification * _Nonnull note) {
            [[BPPDanmakuMerger sharedMerger] installHooks];
            [[BSBMenuEntry sharedEntry] installMenuTriggers];
        }];

        // Fallback if dynamically loaded after launch
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[BPPDanmakuMerger sharedMerger] installHooks];
            [[BSBMenuEntry sharedEntry] installMenuTriggers];
        });
    }
}
