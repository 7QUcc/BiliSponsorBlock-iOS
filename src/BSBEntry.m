#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "BPPDanmakuMerger.h"
#import "BPPPurifier.h"
#import "BSBConfig.h"
#import "BSBMenuEntry.h"
#import "BSBPlayerBridge.h"

/**
 * BiliPurePlus.dylib constructor entry point.
 * 3-in-1 zero-dependency iOS tweak for Bilibili:
 *   1. SponsorBlock (空降助手)
 *   2. Purifier (净化神器：去广告 / 净底栏 / 去追踪分享 / 防剧透屏蔽词)
 *   3. Danmaku Merger (弹幕防刷屏合并 · 轻量版 Pakku)
 */
__attribute__((constructor))
static void BPPPluginInitialize(void) {
    @autoreleasepool {
        [BSBConfig sharedConfig];

        // Install zero-dependency runtime hooks immediately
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
