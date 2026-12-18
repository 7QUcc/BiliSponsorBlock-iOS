#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "BSBConfig.h"
#import "BSBMenuEntry.h"
#import "BSBPlayerBridge.h"

/**
 * Dynamic library constructor entry point.
 * Automatically invoked by dyld when BiliSponsorBlock.dylib is loaded into Bilibili.app.
 * Requires zero external frameworks (no CydiaSubstrate / ElleKit dependency).
 */
__attribute__((constructor))
static void BSBPluginInitialize(void) {
    @autoreleasepool {
        // Initialize configuration early
        [BSBConfig sharedConfig];

        // Install ObjC runtime hooks for player & network ID capture immediately
        [[BSBPlayerBridge sharedBridge] installHooks];

        // Install menu triggers once UIApplication finishes launching
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification * _Nonnull note) {
            [[BSBMenuEntry sharedEntry] installMenuTriggers];
        }];

        // Fallback in case the dylib is dlopen'd after application launch
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[BSBMenuEntry sharedEntry] installMenuTriggers];
        });
    }
}
