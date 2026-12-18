#import "BSBPlayerBridge.h"
#import "BPPDanmakuMerger.h"
#import "BPPVideoDownloadOverlay.h"
#import "BSBAPIClient.h"
#import "BSBBvidConverter.h"
#import "BSBConfig.h"
#import "BSBCoreC.h"
#import "BSBToastHUD.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>

NSString *const BSBPlayerStateDidUpdateNotification = @"BSBPlayerStateDidUpdateNotification";

#pragma mark - Safe ObjC Runtime Helpers

static BOOL BSBInstanceResponds(id obj, SEL sel) {
    return (obj != nil && [obj respondsToSelector:sel]);
}

static double BSBCallDoubleGetter(id obj, SEL sel, double fallback) {
    if (!BSBInstanceResponds(obj, sel)) return fallback;
    double (*fn)(id, SEL) = (double (*)(id, SEL))objc_msgSend;
    double v = fn(obj, sel);
    return (isnan(v) || isinf(v)) ? fallback : v;
}

static BOOL BSBCallBoolGetter(id obj, SEL sel, BOOL fallback) {
    if (!BSBInstanceResponds(obj, sel)) return fallback;
    BOOL (*fn)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
    return fn(obj, sel);
}

static void BSBCallDoubleSetter(id obj, SEL sel, double val) {
    if (!BSBInstanceResponds(obj, sel)) return;
    void (*fn)(id, SEL, double) = (void (*)(id, SEL, double))objc_msgSend;
    fn(obj, sel, val);
}

static id _Nullable BSBSafePropertyValue(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    SEL sel = NSSelectorFromString(key);
    if (![obj respondsToSelector:sel]) return nil;
    @try {
        id (*fn)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        return fn(obj, sel);
    } @catch (NSException *ex) {
        return nil;
    }
}

static void BSBDebugLog(NSString *fmt, ...) {
    if (![BSBConfig sharedConfig].enableDebugLog) return;
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSLog(@"[BiliSponsorBlock] %@", msg);
}

#pragma mark - BSBPlayerBridge Private Interface

@interface BSBPlayerBridge ()
@property (nonatomic, weak, nullable) id activePlayer;
@property (nonatomic, weak, nullable) UIView *cachedProgressView;
@property (nonatomic, strong, nullable) NSTimer *pollTimer;

@property (nonatomic, copy, readwrite, nullable) NSString *currentBVID;
@property (nonatomic, copy, readwrite, nullable) NSString *currentCID;
@property (nonatomic, copy, readwrite, nullable) NSString *activePlayerClassName;
@property (nonatomic, copy, readwrite) NSArray<BSBSegment *> *currentSegments;
@property (nonatomic, strong) NSMutableArray<NSString *> *hookedTargetsMutable;
@property (nonatomic, copy, readwrite, nullable) NSString *lastStatusMessage;
@property (nonatomic, assign, readwrite) double lastKnownPlaybackTime;
@property (nonatomic, assign, readwrite) double lastKnownDuration;

@property (nonatomic, assign) double previousPlaybackTime;
@property (nonatomic, assign) CFAbsoluteTime lastSkipTimestamp;
@property (nonatomic, assign) BOOL hooksInstalled;
@property (nonatomic, assign) BOOL poiPromptShownForCurrentVideo;

- (void)onPlayerAttached:(id)player;
- (void)onNetworkURLSeen:(nullable NSURL *)url;
@end

#pragma mark - IMP Storage & Hook Trampolines

static IMP gOrig_NSURLSession_dataTaskWithRequest = NULL;
static IMP gOrig_NSURLSession_dataTaskWithRequestCompletion = NULL;

static NSURLSessionDataTask *BSB_NSURLSession_dataTaskWithRequest(id self, SEL _cmd, NSURLRequest *request) {
    if (request.URL && ![BSBAPIClient isInternalRequest:request]) {
        [[BSBPlayerBridge sharedBridge] onNetworkURLSeen:request.URL];
    }
    NSURLSessionDataTask *(*orig)(id, SEL, NSURLRequest *) = (NSURLSessionDataTask *(*)(id, SEL, NSURLRequest *))gOrig_NSURLSession_dataTaskWithRequest;
    return orig(self, _cmd, request);
}

static NSURLSessionDataTask *BSB_NSURLSession_dataTaskWithRequestCompletion(
    id self,
    SEL _cmd,
    NSURLRequest *request,
    void (^completionHandler)(NSData *, NSURLResponse *, NSError *)
) {
    if (request.URL && ![BSBAPIClient isInternalRequest:request]) {
        [[BSBPlayerBridge sharedBridge] onNetworkURLSeen:request.URL];
    }
    NSURLSessionDataTask *(*orig)(id, SEL, NSURLRequest *, void (^)(NSData *, NSURLResponse *, NSError *)) =
        (NSURLSessionDataTask *(*)(id, SEL, NSURLRequest *, void (^)(NSData *, NSURLResponse *, NSError *)))gOrig_NSURLSession_dataTaskWithRequestCompletion;
    return orig(self, _cmd, request, completionHandler);
}

// Generic void(id, SEL) player hook registry (supports multiple player classes cleanly)
static NSMutableDictionary<NSString *, NSValue *> *gOrigVoidIMPMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static NSString *BSBIMPKey(Class cls, SEL sel) {
    return [NSString stringWithFormat:@"%s|%s", class_getName(cls), sel_getName(sel)];
}

static void BSB_Player_voidHook(id self, SEL _cmd) {
    [[BSBPlayerBridge sharedBridge] onPlayerAttached:self];

    Class cls = object_getClass(self);
    IMP origIMP = NULL;
    while (cls && !origIMP) {
        NSValue *val = gOrigVoidIMPMap()[BSBIMPKey(cls, _cmd)];
        if (val) {
            origIMP = (IMP)[val pointerValue];
            break;
        }
        cls = class_getSuperclass(cls);
    }
    if (origIMP) {
        void (*fn)(id, SEL) = (void (*)(id, SEL))origIMP;
        fn(self, _cmd);
    }
}

static IMP gOrig_AVPlayer_replaceItem = NULL;
static void BSB_AVPlayer_replaceItem(id self, SEL _cmd, AVPlayerItem *item) {
    void (*orig)(id, SEL, AVPlayerItem *) = (void (*)(id, SEL, AVPlayerItem *))gOrig_AVPlayer_replaceItem;
    orig(self, _cmd, item);
    if (item) {
        [[BSBPlayerBridge sharedBridge] onPlayerAttached:self];
    }
}

#pragma mark - BSBPlayerBridge Implementation

@implementation BSBPlayerBridge

+ (instancetype)sharedBridge {
    static BSBPlayerBridge *bridge = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bridge = [[BSBPlayerBridge alloc] init];
    });
    return bridge;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _currentSegments = @[];
        _hookedTargetsMutable = [NSMutableArray array];
        _previousPlaybackTime = -1.0;
        _lastStatusMessage = @"等待视频播放…";
    }
    return self;
}

- (NSArray<NSString *> *)hookedTargetSummary {
    return [self.hookedTargetsMutable copy];
}

- (BOOL)hookVoidMethodOnClassName:(NSString *)className selector:(SEL)sel {
    Class cls = objc_getClass(className.UTF8String);
    if (!cls) return NO;

    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;

    // Only hook if this class itself (or direct superclass not yet hooked) implements it
    NSString *key = BSBIMPKey(cls, sel);
    if (gOrigVoidIMPMap()[key] != nil) return YES;

    IMP orig = method_setImplementation(m, (IMP)BSB_Player_voidHook);
    if (!orig) return NO;

    gOrigVoidIMPMap()[key] = [NSValue valueWithPointer:(const void *)orig];
    [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ %@]", className, NSStringFromSelector(sel)]];
    return YES;
}

- (void)installHooks {
    if (self.hooksInstalled) return;
    self.hooksInstalled = YES;

    // 1. Hook concrete NSURLSession class cluster (e.g. __NSURLSessionLocal on iOS 15+)
    //    so Bilibili's video detail & playurl requests are reliably observed.
    Class sessionCls = [[NSURLSession sharedSession] class] ?: [NSURLSession class];
    NSString *sessionClsName = NSStringFromClass(sessionCls) ?: @"NSURLSession";
    Method m1 = class_getInstanceMethod(sessionCls, @selector(dataTaskWithRequest:));
    if (m1) {
        gOrig_NSURLSession_dataTaskWithRequest = method_setImplementation(m1, (IMP)BSB_NSURLSession_dataTaskWithRequest);
        [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ dataTaskWithRequest:]", sessionClsName]];
    }
    Method m2 = class_getInstanceMethod(sessionCls, @selector(dataTaskWithRequest:completionHandler:));
    if (m2) {
        gOrig_NSURLSession_dataTaskWithRequestCompletion = method_setImplementation(m2, (IMP)BSB_NSURLSession_dataTaskWithRequestCompletion);
        [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ dataTaskWithRequest:completionHandler:]", sessionClsName]];
    }

    // 2. Hook Bilibili iOS native IJK player classes (verified across Bilibili iOS 8.x & 9.x)
    NSArray<NSString *> *candidatePlayerClasses = @[
        @"IJKFFMoviePlayerController",
        @"IJKFFMoviePlayerControllerFFPlay",
        @"IJKAVMoviePlayerController",
        @"BFCPlayer",
        @"BBMediaPlayer",
        @"BiliPlayerController"
    ];
    NSArray<NSString *> *candidateSelectors = @[
        @"prepareToPlay",
        @"play"
    ];
    for (NSString *clsName in candidatePlayerClasses) {
        for (NSString *selName in candidateSelectors) {
            [self hookVoidMethodOnClassName:clsName selector:NSSelectorFromString(selName)];
        }
    }

    // 3. Hook AVPlayer as universal fallback (e.g. PiP / HLS / Story / fallback streams)
    Class avCls = [AVPlayer class];
    Method avReplace = class_getInstanceMethod(avCls, @selector(replaceCurrentItemWithPlayerItem:));
    if (avReplace) {
        gOrig_AVPlayer_replaceItem = method_setImplementation(avReplace, (IMP)BSB_AVPlayer_replaceItem);
        [self.hookedTargetsMutable addObject:@"-[AVPlayer replaceCurrentItemWithPlayerItem:]"];
    }
    [self hookVoidMethodOnClassName:@"AVPlayer" selector:@selector(play)];

    BSBDebugLog(@"Hooks installed (%lu targets)", (unsigned long)self.hookedTargetsMutable.count);
}

#pragma mark - Video Identity (BVID / CID) Detection

- (void)onNetworkURLSeen:(nullable NSURL *)url {
    if (!url) return;
    NSString *host = url.host.lowercaseString ?: @"";
    if (![host containsString:@"bilibili.com"] &&
        ![host containsString:@"biliapi.net"] &&
        ![host containsString:@"biliapi.com"]) {
        return;
    }

    NSString *absStr = url.absoluteString ?: @"";
    NSString *path = url.path.lowercaseString ?: @"";

    // Filter to video detail / playurl / player info endpoints to avoid feed thumbnail noise
    BOOL isVideoEndpoint =
        [path containsString:@"/view"] ||
        [path containsString:@"playurl"] ||
        [path containsString:@"playview"] ||
        [path containsString:@"/player/"] ||
        [path containsString:@"/video/"];

    if (!isVideoEndpoint) return;

    NSString *foundBVID = [BSBBvidConverter extractBVIDFromString:absStr];
    uint64_t foundAID   = [BSBBvidConverter extractNumericParam:@"aid" fromURLString:absStr];
    if (foundAID == 0) {
        foundAID = [BSBBvidConverter extractNumericParam:@"avid" fromURLString:absStr];
    }
    uint64_t foundCID = [BSBBvidConverter extractNumericParam:@"cid" fromURLString:absStr];

    if (!foundBVID && foundAID > 0) {
        foundBVID = [BSBBvidConverter bvidFromAID:foundAID];
    }

    if (foundBVID.length == 12) {
        NSString *cidStr = foundCID > 0 ? [NSString stringWithFormat:@"%llu", foundCID] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateDetectedBVID:foundBVID cid:cidStr source:@"Network"];
        });
    }
}

- (void)inspectPlayerForVideoID:(id)player {
    // Try extracting BVID/CID from IJKMediaPlayerItem or AVURLAsset if available
    id item = BSBSafePropertyValue(player, @"currentItem");
    if (item) {
        if ([item isKindOfClass:[AVPlayerItem class]]) {
            AVAsset *asset = [(AVPlayerItem *)item asset];
            if ([asset isKindOfClass:[AVURLAsset class]]) {
                NSURL *u = [(AVURLAsset *)asset URL];
                NSString *bv = [BSBBvidConverter extractBVIDFromString:u.absoluteString];
                if (bv) {
                    [self updateDetectedBVID:bv cid:nil source:@"AVURLAsset"];
                    return;
                }
            }
        } else {
            id bv = BSBSafePropertyValue(item, @"bvid");
            id cid = BSBSafePropertyValue(item, @"cid");
            if ([bv isKindOfClass:[NSString class]] && [BSBBvidConverter isValidBVID:bv]) {
                NSString *cidStr = cid ? [NSString stringWithFormat:@"%@", cid] : nil;
                [self updateDetectedBVID:bv cid:cidStr source:@"PlayerItem"];
                return;
            }
        }
    }
}

- (void)updateDetectedBVID:(NSString *)bvid cid:(nullable NSString *)cid source:(NSString *)source {
    if (![BSBBvidConverter isValidBVID:bvid]) return;

    BOOL bvidChanged = ![self.currentBVID isEqualToString:bvid];
    BOOL cidChanged  = (cid.length > 0 && ![self.currentCID isEqualToString:cid]);

    if (!bvidChanged && !cidChanged) {
        return;
    }

    self.currentBVID = bvid;
    if (bvidChanged) {
        self.currentCID = cid;
        self.currentSegments = @[];
        self.previousPlaybackTime = -1.0;
        self.poiPromptShownForCurrentVideo = NO;
        [[BPPDanmakuMerger sharedMerger] resetStreamWindow];
    } else if (cidChanged) {
        self.currentCID = cid;
        self.previousPlaybackTime = -1.0;
        self.poiPromptShownForCurrentVideo = NO;
        [[BPPDanmakuMerger sharedMerger] resetStreamWindow];
    }

    BSBDebugLog(@"Detected video (%@): bvid=%@ cid=%@", source, self.currentBVID, self.currentCID ?: @"<any>");
    [self reloadCurrentVideoSegments];
}

- (void)reloadCurrentVideoSegments {
    NSString *bvid = self.currentBVID;
    NSString *cid  = self.currentCID;
    if (!bvid.length) return;

    if (![BSBConfig sharedConfig].enabled) {
        self.lastStatusMessage = @"空降助手已暂停";
        [[NSNotificationCenter defaultCenter] postNotificationName:BSBPlayerStateDidUpdateNotification object:self];
        return;
    }

    if ([[BSBConfig sharedConfig].whitelistedBVIDs containsObject:bvid]) {
        self.currentSegments = @[];
        self.lastStatusMessage = [NSString stringWithFormat:@"%@ 已在白名单中", bvid];
        [[NSNotificationCenter defaultCenter] postNotificationName:BSBPlayerStateDidUpdateNotification object:self];
        return;
    }

    self.lastStatusMessage = [NSString stringWithFormat:@"正在查询 %@ 空降数据…", bvid];
    [[NSNotificationCenter defaultCenter] postNotificationName:BSBPlayerStateDidUpdateNotification object:self];

    __weak typeof(self) weakSelf = self;
    [[BSBAPIClient sharedClient] fetchSegmentsForBVID:bvid cid:cid completion:^(NSArray<BSBSegment *> * _Nullable segments, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (![strongSelf.currentBVID isEqualToString:bvid]) return;

        if (error) {
            strongSelf.currentSegments = @[];
            strongSelf.lastStatusMessage = [NSString stringWithFormat:@"查询失败: %@", error.localizedDescription];
        } else {
            strongSelf.currentSegments = segments ?: @[];
            strongSelf.lastStatusMessage = [NSString stringWithFormat:@"已加载 %lu 个片段 (%@)",
                                            (unsigned long)strongSelf.currentSegments.count, bvid];
        }

        [strongSelf refreshProgressBarMarkers];
        [[NSNotificationCenter defaultCenter] postNotificationName:BSBPlayerStateDidUpdateNotification object:strongSelf];
    }];
}

#pragma mark - Player Lifecycle & Polling Loop

- (void)onPlayerAttached:(id)player {
    if (!player) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Prefer IJKFFMoviePlayerController over auxiliary AVPlayer instances when both exist
        NSString *clsName = NSStringFromClass([player class]) ?: @"Unknown";
        BOOL isIncomingIJK = [clsName containsString:@"IJK"] || [clsName containsString:@"BFC"] || [clsName containsString:@"Bili"];
        BOOL isCurrentIJK  = [self.activePlayerClassName containsString:@"IJK"] || [self.activePlayerClassName containsString:@"BFC"];

        if (self.activePlayer != nil && self.activePlayer != player && isCurrentIJK && !isIncomingIJK) {
            if ([self isPlayerPlaying:self.activePlayer]) {
                return;
            }
        }

        self.activePlayer = player;
        self.activePlayerClassName = clsName;
        self.cachedProgressView = nil;
        [self inspectPlayerForVideoID:player];
        [self startPollingIfNeeded];
        [[BPPVideoDownloadOverlay sharedOverlay] attachUsingActivePlayer:player];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[BPPVideoDownloadOverlay sharedOverlay] attachUsingActivePlayer:self.activePlayer];
        });
    });
}

- (void)startPollingIfNeeded {
    if (self.pollTimer && self.pollTimer.isValid) return;
    self.pollTimer = [NSTimer timerWithTimeInterval:0.25
                                             target:self
                                           selector:@selector(pollPlaybackTick)
                                           userInfo:nil
                                            repeats:YES];
    self.pollTimer.tolerance = 0.05;
    [[NSRunLoop mainRunLoop] addTimer:self.pollTimer forMode:NSRunLoopCommonModes];
}

- (BOOL)isPlayerPlaying:(id)player {
    if (!player) return NO;
    if ([player isKindOfClass:[AVPlayer class]]) {
        return [(AVPlayer *)player rate] > 0.01f;
    }
    return BSBCallBoolGetter(player, @selector(isPlaying), YES);
}

- (double)currentTimeOfPlayer:(id)player {
    if (!player) return -1.0;
    if ([player isKindOfClass:[AVPlayer class]]) {
        CMTime t = [(AVPlayer *)player currentTime];
        return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : -1.0;
    }
    if (BSBInstanceResponds(player, @selector(realCurrentPlaybackTime))) {
        double rt = BSBCallDoubleGetter(player, @selector(realCurrentPlaybackTime), -1.0);
        if (rt >= 0.0) return rt;
    }
    return BSBCallDoubleGetter(player, @selector(currentPlaybackTime), -1.0);
}

- (double)durationOfPlayer:(id)player {
    if (!player) return 0.0;
    if ([player isKindOfClass:[AVPlayer class]]) {
        AVPlayerItem *item = [(AVPlayer *)player currentItem];
        if (!item) return 0.0;
        CMTime d = item.duration;
        return CMTIME_IS_NUMERIC(d) ? CMTimeGetSeconds(d) : 0.0;
    }
    return BSBCallDoubleGetter(player, @selector(duration), 0.0);
}

- (BOOL)seekActivePlayerToTime:(double)seconds {
    id player = self.activePlayer;
    if (!player || isnan(seconds) || seconds < 0.0) return NO;

    if ([player isKindOfClass:[AVPlayer class]]) {
        CMTime target = CMTimeMakeWithSeconds(seconds, 600);
        [(AVPlayer *)player seekToTime:target toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
        return YES;
    }

    if (BSBInstanceResponds(player, @selector(setCurrentPlaybackTime:))) {
        BSBCallDoubleSetter(player, @selector(setCurrentPlaybackTime:), seconds);
        return YES;
    }
    if (BSBInstanceResponds(player, @selector(seekToTime:))) {
        BSBCallDoubleSetter(player, @selector(seekToTime:), seconds);
        return YES;
    }
    return NO;
}

#pragma mark - Progress Bar Discovery

- (nullable UIView *)findProgressSliderInView:(UIView *)root depth:(NSInteger)depth {
    if (!root || root.hidden || root.alpha < 0.05 || depth > 8) return nil;

    if ([root isKindOfClass:[UISlider class]] && CGRectGetWidth(root.bounds) > 100.0) {
        return root;
    }
    NSString *clsName = NSStringFromClass([root class]);
    if (([clsName containsString:@"Progress"] || [clsName containsString:@"Slider"] || [clsName containsString:@"SeekBar"]) &&
        CGRectGetWidth(root.bounds) > 120.0 &&
        CGRectGetHeight(root.bounds) <= 48.0) {
        return root;
    }
    for (UIView *sub in root.subviews) {
        UIView *found = [self findProgressSliderInView:sub depth:depth + 1];
        if (found) return found;
    }
    return nil;
}

- (void)refreshProgressBarMarkers {
    if (!BSBConfig.sharedConfig.showProgressBarMarkers || self.lastKnownDuration <= 1.0) {
        [[BSBToastHUD sharedHUD] clearProgressMarkersOnView:self.cachedProgressView];
        return;
    }
    UIView *progress = self.cachedProgressView;
    if (!progress || !progress.window) {
        UIWindow *win = [BSBToastHUD activeKeyWindow];
        progress = [self findProgressSliderInView:win depth:0];
        self.cachedProgressView = progress;
    }
    if (progress) {
        [[BSBToastHUD sharedHUD] updateProgressMarkersOnView:progress
                                                    segments:self.currentSegments
                                               videoDuration:self.lastKnownDuration];
    }
}

#pragma mark - Skip Evaluation Tick

- (void)pollPlaybackTick {
    id player = self.activePlayer;
    if (!player) {
        [self.pollTimer invalidate];
        self.pollTimer = nil;
        return;
    }

    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (!cfg.enabled) return;
    if (![self isPlayerPlaying:player]) return;

    double currentTime = [self currentTimeOfPlayer:player];
    double duration    = [self durationOfPlayer:player];
    if (currentTime < 0.0) return;

    self.lastKnownPlaybackTime = currentTime;
    if (duration > 0.5) {
        self.lastKnownDuration = duration;
    }

    NSArray<BSBSegment *> *segments = self.currentSegments;
    if (segments.count == 0) {
        self.previousPlaybackTime = currentTime;
        return;
    }

    // Periodically keep progress bar markers synced (e.g. after portrait <-> landscape rotation)
    static NSInteger tickCounter = 0;
    if ((++tickCounter % 8) == 0) {
        [self refreshProgressBarMarkers];
    }

    // Detect if user manually scrubbed backward into a previously skipped segment
    if (self.previousPlaybackTime > 0 && currentTime < self.previousPlaybackTime - 1.5) {
        for (BSBSegment *seg in segments) {
            if (currentTime >= seg.startTime && currentTime < seg.endTime - 0.5) {
                seg.userUndid = YES;
            }
        }
    }

    // Cooldown of 1.0s right after an automated seek to prevent double-skipping while buffer settles
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - self.lastSkipTimestamp < 1.0) {
        self.previousPlaybackTime = currentTime;
        return;
    }

    // 1. Evaluate auto-skip via pure C decision engine
    size_t count = segments.count;
    BSBSegmentWindow *windows = (BSBSegmentWindow *)calloc(count, sizeof(BSBSegmentWindow));
    if (!windows) return;

    for (size_t i = 0; i < count; i++) {
        BSBSegment *seg = segments[i];
        windows[i].start_time      = seg.startTime;
        windows[i].end_time        = seg.endTime;
        windows[i].action_policy   = (int)[cfg policyForCategory:seg.category];
        windows[i].is_poi          = [seg.actionType isEqualToString:@"poi"];
        windows[i].is_mute         = [seg.actionType isEqualToString:@"mute"];
        windows[i].already_skipped = seg.skippedOnce;
        windows[i].user_undid      = seg.userUndid;
    }

    BSBSkipDecision decision = bsb_evaluate_skip(
        windows,
        count,
        currentTime,
        self.previousPlaybackTime,
        self.lastKnownDuration,
        cfg.minSegmentDuration,
        cfg.skipOnSeekIntoMiddle
    );
    free(windows);

    if (decision.should_skip && decision.matched_index >= 0 && (NSUInteger)decision.matched_index < segments.count) {
        BSBSegment *matchedSeg = segments[(NSUInteger)decision.matched_index];
        double preSkipTime = currentTime;

        if ([self seekActivePlayerToTime:decision.target_time]) {
            self.lastSkipTimestamp = now;
            matchedSeg.skippedOnce = YES;
            [cfg recordSkipWithSavedSeconds:decision.skipped_duration];

            BSBCategoryInfo *catInfo = [BSBConfig categoryInfoForKey:matchedSeg.category];
            NSString *catName = catInfo ? catInfo.displayName : matchedSeg.category;
            UIColor *accent   = catInfo ? catInfo.color : [UIColor greenColor];

            BSBDebugLog(@"Auto-skipped %@: %.2fs -> %.2fs (saved %.1fs)",
                        matchedSeg.category, preSkipTime, decision.target_time, decision.skipped_duration);

            if (cfg.showSkipToast) {
                NSString *msg = [NSString stringWithFormat:@"已跳过「%@」(省 %.0f 秒)", catName, decision.skipped_duration];
                __weak typeof(self) weakSelf = self;
                [[BSBToastHUD sharedHUD] showMessage:msg
                                         accentColor:accent
                                         actionTitle:@"撤销"
                                            duration:5.0
                                       actionHandler:^{
                    matchedSeg.userUndid = YES;
                    [weakSelf seekActivePlayerToTime:preSkipTime];
                }];
            }
        }
        self.previousPlaybackTime = decision.target_time;
        return;
    }

    // 2. Check manual-skip prompt for segments configured as ManualSkip
    for (BSBSegment *seg in segments) {
        if (seg.manualPromptShown || seg.userUndid) continue;
        BSBActionPolicy policy = [cfg policyForCategory:seg.category];
        if (policy != BSBActionPolicyManualSkip) continue;

        BSBCategoryInfo *catInfo = [BSBConfig categoryInfoForKey:seg.category];
        NSString *catName = catInfo ? catInfo.displayName : seg.category;
        UIColor *accent   = catInfo ? catInfo.color : [UIColor systemPinkColor];

        if ([seg.actionType isEqualToString:@"poi"]) {
            if (!self.poiPromptShownForCurrentVideo && currentTime < seg.startTime - 2.0 && currentTime >= 0.5) {
                self.poiPromptShownForCurrentVideo = YES;
                seg.manualPromptShown = YES;
                NSString *msg = [NSString stringWithFormat:@"发现%@ (%@)", catName, [seg formattedTimeRange]];
                __weak typeof(self) weakSelf = self;
                [[BSBToastHUD sharedHUD] showMessage:msg
                                         accentColor:accent
                                         actionTitle:@"一键空降"
                                            duration:6.0
                                       actionHandler:^{
                    [weakSelf seekActivePlayerToTime:seg.startTime];
                }];
                break;
            }
        } else if (currentTime >= seg.startTime && currentTime < seg.endTime - 0.5) {
            seg.manualPromptShown = YES;
            NSString *msg = [NSString stringWithFormat:@"当前处于「%@」片段", catName];
            __weak typeof(self) weakSelf = self;
            [[BSBToastHUD sharedHUD] showMessage:msg
                                     accentColor:accent
                                     actionTitle:@"跳过"
                                        duration:MIN(8.0, MAX(3.5, seg.endTime - currentTime))
                                   actionHandler:^{
                seg.skippedOnce = YES;
                [weakSelf seekActivePlayerToTime:seg.endTime];
                [cfg recordSkipWithSavedSeconds:MAX(0.0, seg.endTime - currentTime)];
            }];
            break;
        }
    }

    self.previousPlaybackTime = currentTime;
}

@end
