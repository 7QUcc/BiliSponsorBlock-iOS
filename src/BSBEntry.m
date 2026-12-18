#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "BPPDanmakuMerger.h"
#import "BPPPurifier.h"
#import "BPPVideoDownloadOverlay.h"
#import "BSBConfig.h"
#import "BSBMenuEntry.h"
#import "BSBPlayerBridge.h"

/**
 * If a previous version backed up dd_core_data.plist, cleanly restore it once.
 */
static void BPPRestoreLegacyGlassBackupIfNeeded(void) {
    NSString *prefsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
    NSString *plistPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.plist"];
    NSString *backupPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.bpp_backup.plist"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:backupPath]) {
        NSData *backup = [NSData dataWithContentsOfFile:backupPath];
        if (backup.length > 0 && [backup writeToFile:plistPath atomically:YES]) {
            [fm removeItemAtPath:backupPath error:nil];
        }
    }
}

/**
 * BiliPurePlus.dylib constructor entry point.
 * 4-in-1 zero-dependency iOS tweak for Bilibili:
 *   1. SponsorBlock (空降助手)
 *   2. Purifier (界面与广告净化)
 *   3. Danmaku Merger (弹幕合并)
 *   4. Video Downloader (视频页直接下载 MP4)
 */
__attribute__((constructor))
static void BPPPluginInitialize(void) {
    @autoreleasepool {
        BPPRestoreLegacyGlassBackupIfNeeded();
        [BSBConfig sharedConfig];

        // Install zero-dependency runtime hooks immediately
        [[BPPPurifier sharedPurifier] installHooks];
        [[BSBPlayerBridge sharedBridge] installHooks];
        [[BPPVideoDownloadOverlay sharedOverlay] installObservers];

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
