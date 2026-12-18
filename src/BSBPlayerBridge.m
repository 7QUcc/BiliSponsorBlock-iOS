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
@property (nonatomic, copy, readwrite, nullable) NSString *lastDetectionSource;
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
- (void)onNetworkRequestSeen:(nullable NSURLRequest *)request;
- (void)onNetworkURLSeen:(nullable NSURL *)url;
@end

#pragma mark - IMP Storage & Hook Trampolines

static IMP gOrig_NSURLSession_dataTaskWithRequest = NULL;
static IMP gOrig_NSURLSession_dataTaskWithRequestCompletion = NULL;
static IMP gOrig_NSURLSession_uploadTaskWithRequestFromData = NULL;
static IMP gOrig_NSURLSession_dataTaskWithURL = NULL;

static NSURLSessionDataTask *BSB_NSURLSession_dataTaskWithRequest(id self, SEL _cmd, NSURLRequest *request) {
    if (request.URL && ![BSBAPIClient isInternalRequest:request]) {
        [[BSBPlayerBridge sharedBridge] onNetworkRequestSeen:request];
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
        [[BSBPlayerBridge sharedBridge] onNetworkRequestSeen:request];
    }
    NSURLSessionDataTask *(*orig)(id, SEL, NSURLRequest *, void (^)(NSData *, NSURLResponse *, NSError *)) =
        (NSURLSessionDataTask *(*)(id, SEL, NSURLRequest *, void (^)(NSData *, NSURLResponse *, NSError *)))gOrig_NSURLSession_dataTaskWithRequestCompletion;
    return orig(self, _cmd, request, completionHandler);
}

static NSURLSessionUploadTask *BSB_NSURLSession_uploadTaskWithRequestFromData(id self, SEL _cmd, NSURLRequest *request, NSData *bodyData) {
    if (request.URL && ![BSBAPIClient isInternalRequest:request]) {
        [[BSBPlayerBridge sharedBridge] onNetworkRequestSeen:request];
        if (bodyData.length > 0 && bodyData.length <= 8192) {
            NSString *bodyStr = [[NSString alloc] initWithData:bodyData encoding:NSUTF8StringEncoding];
            if (bodyStr.length > 0) {
                NSString *synthetic = [NSString stringWithFormat:@"%@?%@", request.URL.absoluteString ?: @"", bodyStr];
                [[BSBPlayerBridge sharedBridge] onNetworkURLSeen:[NSURL URLWithString:synthetic]];
            }
        }
    }
    NSURLSessionUploadTask *(*orig)(id, SEL, NSURLRequest *, NSData *) =
        (NSURLSessionUploadTask *(*)(id, SEL, NSURLRequest *, NSData *))gOrig_NSURLSession_uploadTaskWithRequestFromData;
    return orig(self, _cmd, request, bodyData);
}

static NSURLSessionDataTask *BSB_NSURLSession_dataTaskWithURL(id self, SEL _cmd, NSURL *url) {
    if (url) {
        [[BSBPlayerBridge sharedBridge] onNetworkURLSeen:url];
    }
    NSURLSessionDataTask *(*orig)(id, SEL, NSURL *) = (NSURLSessionDataTask *(*)(id, SEL, NSURL *))gOrig_NSURLSession_dataTaskWithURL;
    return orig(self, _cmd, url);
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
    Method m3 = class_getInstanceMethod(sessionCls, @selector(uploadTaskWithRequest:fromData:));
    if (m3) {
        gOrig_NSURLSession_uploadTaskWithRequestFromData = method_setImplementation(m3, (IMP)BSB_NSURLSession_uploadTaskWithRequestFromData);
        [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ uploadTaskWithRequest:fromData:]", sessionClsName]];
    }
    Method m4 = class_getInstanceMethod(sessionCls, @selector(dataTaskWithURL:));
    if (m4) {
        gOrig_NSURLSession_dataTaskWithURL = method_setImplementation(m4, (IMP)BSB_NSURLSession_dataTaskWithURL);
        [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ dataTaskWithURL:]", sessionClsName]];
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

    // 3. Hook AVPlayer as universal fallback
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

- (void)onNetworkRequestSeen:(nullable NSURLRequest *)request {
    if (!request.URL) return;
    [self onNetworkURLSeen:request.URL];

    NSData *body = request.HTTPBody;
    if (body.length > 0 && body.length <= 8192) {
        NSString *host = request.URL.host.lowercaseString ?: @"";
        if ([host containsString:@"bilibili.com"] || [host containsString:@"biliapi.net"] || [host containsString:@"biliapi.com"]) {
            NSString *bodyStr = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
            if (bodyStr.length > 0) {
                NSString *combined = [NSString stringWithFormat:@"%@?%@", request.URL.absoluteString ?: @"", bodyStr];
                [self inspectVideoQueryString:combined path:(request.URL.path.lowercaseString ?: @"") source:@"NetworkBody"];
            }
        }
    }
}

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
    [self inspectVideoQueryString:absStr path:path source:@"Network"];
}

- (void)inspectVideoQueryString:(NSString *)absStr path:(NSString *)path source:(NSString *)source {
    // Filter to video detail / playurl / heartbeat / dm / reply / stat endpoints (avoid feed thumbnail noise)
    BOOL isVideoEndpoint =
        [path containsString:@"/view"] ||
        [path containsString:@"playurl"] ||
        [path containsString:@"playview"] ||
        [path containsString:@"/player"] ||
        [path containsString:@"/video/"] ||
        [path containsString:@"heartbeat"] ||
        [path containsString:@"history/report"] ||
        [path containsString:@"/dm/"] ||
        [path containsString:@"/online"] ||
        [path containsString:@"/reply/main"] ||
        [path containsString:@"/stat"] ||
        [path containsString:@"/share"];

    if (!isVideoEndpoint) return;

    NSString *foundBVID = [BSBBvidConverter extractBVIDFromString:absStr];
    uint64_t foundAID   = [BSBBvidConverter extractNumericParam:@"aid" fromURLString:absStr];
    if (foundAID == 0) {
        foundAID = [BSBBvidConverter extractNumericParam:@"avid" fromURLString:absStr];
    }
    if (foundAID == 0 && [path containsString:@"/reply/main"]) {
        uint64_t rtype = [BSBBvidConverter extractNumericParam:@"type" fromURLString:absStr];
        if (rtype == 1) {
            foundAID = [BSBBvidConverter extractNumericParam:@"oid" fromURLString:absStr];
        }
    }
    uint64_t foundCID = [BSBBvidConverter extractNumericParam:@"cid" fromURLString:absStr];

    if (!foundBVID && foundAID > 0) {
        foundBVID = [BSBBvidConverter bvidFromAID:foundAID];
    }

    if (foundBVID.length == 12) {
        NSString *cidStr = foundCID > 0 ? [NSString stringWithFormat:@"%llu", foundCID] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateDetectedBVID:foundBVID cid:cidStr source:source];
        });
    }
}

#pragma mark - ARC-Safe Runtime Property Graph Scanner (gRPC-Proof)

static BOOL BSBIsSystemClassPrefix(NSString *clsName) {
    if (!clsName.length) return YES;
    return [clsName hasPrefix:@"UI"] ||
           [clsName hasPrefix:@"_UI"] ||
           [clsName hasPrefix:@"NS"] ||
           [clsName hasPrefix:@"__NS"] ||
           [clsName hasPrefix:@"CA"] ||
           [clsName hasPrefix:@"CF"] ||
           [clsName hasPrefix:@"OS_"] ||
           [clsName hasPrefix:@"BSB"] ||
           [clsName hasPrefix:@"BPP"];
}

static BOOL BSBIsForbiddenPropertyName(NSString *lower) {
    if (!lower.length) return YES;
    if ([lower isEqualToString:@"view"] ||
        [lower isEqualToString:@"window"] ||
        [lower isEqualToString:@"superview"] ||
        [lower isEqualToString:@"delegate"] ||
        [lower isEqualToString:@"datasource"] ||
        [lower isEqualToString:@"navigationcontroller"] ||
        [lower isEqualToString:@"tabbarcontroller"] ||
        [lower isEqualToString:@"parentviewcontroller"] ||
        [lower isEqualToString:@"presentingviewcontroller"] ||
        [lower isEqualToString:@"presentedviewcontroller"] ||
        [lower isEqualToString:@"splitviewcontroller"] ||
        [lower isEqualToString:@"rootviewcontroller"] ||
        [lower isEqualToString:@"viewifloaded"] ||
        [lower isEqualToString:@"tableview"] ||
        [lower isEqualToString:@"collectionview"] ||
        [lower isEqualToString:@"scrollview"] ||
        [lower isEqualToString:@"description"] ||
        [lower isEqualToString:@"debugdescription"] ||
        [lower hasPrefix:@"_"]) {
        return YES;
    }
    return NO;
}

static BOOL BSBIsIDPropertyName(NSString *lower) {
    return [lower isEqualToString:@"bvid"] ||
           [lower isEqualToString:@"bv_id"] ||
           [lower hasSuffix:@"bvid"] ||
           [lower isEqualToString:@"aid"] ||
           [lower isEqualToString:@"avid"] ||
           [lower hasSuffix:@"_aid"] ||
           [lower hasSuffix:@"aid"] ||
           [lower hasSuffix:@"avid"] ||
           [lower isEqualToString:@"cid"] ||
           [lower hasSuffix:@"_cid"] ||
           [lower hasSuffix:@"cid"] ||
           [lower isEqualToString:@"url"] ||
           [lower isEqualToString:@"uri"] ||
           [lower isEqualToString:@"pageurl"] ||
           [lower isEqualToString:@"routerurl"] ||
           [lower isEqualToString:@"shareurl"] ||
           [lower isEqualToString:@"contenturl"];
}

static BOOL BSBIsContainerPropertyName(NSString *lower) {
    return [lower containsString:@"model"] ||
           [lower containsString:@"detail"] ||
           [lower containsString:@"video"] ||
           [lower containsString:@"context"] ||
           [lower containsString:@"data"] ||
           [lower containsString:@"info"] ||
           [lower containsString:@"param"] ||
           [lower containsString:@"item"] ||
           [lower containsString:@"arc"] ||
           [lower containsString:@"page"] ||
           [lower containsString:@"play"] ||
           [lower containsString:@"ugc"] ||
           [lower containsString:@"media"] ||
           [lower containsString:@"state"] ||
           [lower containsString:@"store"] ||
           [lower containsString:@"meta"] ||
           [lower containsString:@"entity"] ||
           [lower containsString:@"router"] ||
           [lower containsString:@"story"] ||
           [lower containsString:@"archive"];
}

static void BSBExtractFromStringOrURL(NSString *str, NSString *propLower, NSString * __autoreleasing *bvidOut, uint64_t *aidOut, uint64_t *cidOut) {
    if (!str.length) return;
    if (!*bvidOut) {
        NSString *bv = [BSBBvidConverter extractBVIDFromString:str];
        if (bv) *bvidOut = bv;
    }
    if (*aidOut == 0) {
        uint64_t a = [BSBBvidConverter extractNumericParam:@"aid" fromURLString:str];
        if (a == 0) a = [BSBBvidConverter extractNumericParam:@"avid" fromURLString:str];
        if (a == 0 && ([propLower isEqualToString:@"aid"] || [propLower isEqualToString:@"avid"] || [propLower hasSuffix:@"aid"] || [propLower hasSuffix:@"avid"])) {
            unsigned long long parsed = strtoull(str.UTF8String, NULL, 10);
            if (parsed >= 100 && parsed < 100000000000000ULL) a = (uint64_t)parsed;
        }
        if (a == 0) {
            // Check bilibili://video/1234567890
            NSRange vr = [str rangeOfString:@"/video/" options:NSCaseInsensitiveSearch];
            if (vr.location != NSNotFound) {
                NSString *tail = [str substringFromIndex:NSMaxRange(vr)];
                unsigned long long parsed = strtoull(tail.UTF8String, NULL, 10);
                if (parsed >= 100 && parsed < 100000000000000ULL) a = (uint64_t)parsed;
            }
        }
        if (a > 0) *aidOut = a;
    }
    if (*cidOut == 0) {
        uint64_t c = [BSBBvidConverter extractNumericParam:@"cid" fromURLString:str];
        if (c == 0 && ([propLower isEqualToString:@"cid"] || [propLower hasSuffix:@"cid"])) {
            unsigned long long parsed = strtoull(str.UTF8String, NULL, 10);
            if (parsed >= 1000 && parsed < 100000000000000ULL) c = (uint64_t)parsed;
        }
        if (c > 0) *cidOut = c;
    }
}

static void BSBScanObjectGraph(
    id obj,
    NSInteger depth,
    NSHashTable *visited,
    NSInteger *nodesVisited,
    NSString * __autoreleasing *bvidOut,
    uint64_t *aidOut,
    uint64_t *cidOut
) {
    if (!obj || depth > 3 || *nodesVisited > 140) return;
    if (*bvidOut && *cidOut > 0) return;
    if ([visited containsObject:obj]) return;
    [visited addObject:obj];
    (*nodesVisited)++;

    if ([obj isKindOfClass:[NSString class]]) {
        BSBExtractFromStringOrURL((NSString *)obj, @"", bvidOut, aidOut, cidOut);
        return;
    }
    if ([obj isKindOfClass:[NSURL class]]) {
        BSBExtractFromStringOrURL([(NSURL *)obj absoluteString], @"url", bvidOut, aidOut, cidOut);
        return;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        NSArray<NSString *> *idKeys = @[@"bvid", @"bv_id", @"bvId", @"aid", @"avid", @"cid", @"url", @"uri"];
        for (NSString *k in idKeys) {
            id v = d[k];
            if ([v isKindOfClass:[NSString class]]) {
                BSBExtractFromStringOrURL((NSString *)v, k.lowercaseString, bvidOut, aidOut, cidOut);
            } else if ([v isKindOfClass:[NSNumber class]]) {
                uint64_t num = [(NSNumber *)v unsignedLongLongValue];
                NSString *kl = k.lowercaseString;
                if (*aidOut == 0 && ([kl isEqualToString:@"aid"] || [kl isEqualToString:@"avid"]) && num >= 100 && num < 100000000000000ULL) {
                    *aidOut = num;
                } else if (*cidOut == 0 && [kl isEqualToString:@"cid"] && num >= 1000 && num < 100000000000000ULL) {
                    *cidOut = num;
                }
            }
        }
        return;
    }

    // Collect candidate getter names from declared properties of non-system class hierarchy
    NSMutableSet<NSString *> *candidateProps = [NSMutableSet setWithObjects:
        @"bvid", @"bvId", @"bv_id", @"aid", @"avid", @"avId", @"cid",
        @"currentItem", @"mediaItem", @"videoDetail", @"detailModel", @"viewModel",
        @"dataModel", @"model", @"arc", @"archive", @"videoInfo", @"context",
        @"playerContext", @"pageContext", @"routerParams", @"params", @"url", @"URL",
        @"pageURL", @"contentURL", @"playInfo", @"player", @"playerController", nil];

    Class cls = object_getClass(obj);
    int classHops = 0;
    while (cls && classHops < 4) {
        NSString *clsName = NSStringFromClass(cls) ?: @"";
        if (BSBIsSystemClassPrefix(clsName)) break;

        unsigned int propCount = 0;
        objc_property_t *props = class_copyPropertyList(cls, &propCount);
        if (props) {
            for (unsigned int i = 0; i < propCount; i++) {
                const char *cname = property_getName(props[i]);
                if (!cname) continue;
                NSString *pname = [NSString stringWithUTF8String:cname];
                NSString *lower = pname.lowercaseString;
                if (BSBIsForbiddenPropertyName(lower)) continue;
                if (BSBIsIDPropertyName(lower) || BSBIsContainerPropertyName(lower)) {
                    [candidateProps addObject:pname];
                }
            }
            free(props);
        }
        cls = class_getSuperclass(cls);
        classHops++;
    }

    // Read safe 0-arg getters via verified NSMethodSignature
    for (NSString *prop in candidateProps) {
        if (*bvidOut && *cidOut > 0) break;
        if (*nodesVisited > 140) break;

        NSString *lower = prop.lowercaseString;
        if (BSBIsForbiddenPropertyName(lower)) continue;

        SEL sel = NSSelectorFromString(prop);
        if (![obj respondsToSelector:sel]) continue;

        NSMethodSignature *sig = nil;
        @try {
            sig = [obj methodSignatureForSelector:sel];
        } @catch (NSException *ex) {
            continue;
        }
        if (!sig || sig.numberOfArguments != 2) continue;

        const char *retType = sig.methodReturnType;
        if (!retType || retType[0] == '\0') continue;

        @try {
            if (retType[0] == '@') {
                id (*fn)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
                id val = fn(obj, sel);
                if (!val) continue;

                if ([val isKindOfClass:[NSString class]]) {
                    BSBExtractFromStringOrURL((NSString *)val, lower, bvidOut, aidOut, cidOut);
                } else if ([val isKindOfClass:[NSURL class]]) {
                    BSBExtractFromStringOrURL([(NSURL *)val absoluteString], lower, bvidOut, aidOut, cidOut);
                } else if ([val isKindOfClass:[NSNumber class]]) {
                    uint64_t num = [(NSNumber *)val unsignedLongLongValue];
                    if (*aidOut == 0 && ([lower isEqualToString:@"aid"] || [lower isEqualToString:@"avid"] || [lower hasSuffix:@"aid"] || [lower hasSuffix:@"avid"]) &&
                        num >= 100 && num < 100000000000000ULL) {
                        *aidOut = num;
                    } else if (*cidOut == 0 && ([lower isEqualToString:@"cid"] || [lower hasSuffix:@"cid"]) &&
                               num >= 1000 && num < 100000000000000ULL) {
                        *cidOut = num;
                    }
                } else if ([val isKindOfClass:[NSDictionary class]]) {
                    BSBScanObjectGraph(val, depth + 1, visited, nodesVisited, bvidOut, aidOut, cidOut);
                } else if (depth < 3 && !BSBIsSystemClassPrefix(NSStringFromClass([val class]) ?: @"")) {
                    BSBScanObjectGraph(val, depth + 1, visited, nodesVisited, bvidOut, aidOut, cidOut);
                }
            } else if ((retType[0] == 'q' || retType[0] == 'Q' || retType[0] == 'l' || retType[0] == 'L') && BSBIsIDPropertyName(lower)) {
                uint64_t (*fn)(id, SEL) = (uint64_t (*)(id, SEL))objc_msgSend;
                uint64_t num = fn(obj, sel);
                if (*aidOut == 0 && ([lower isEqualToString:@"aid"] || [lower isEqualToString:@"avid"] || [lower hasSuffix:@"aid"] || [lower hasSuffix:@"avid"]) &&
                    num >= 100 && num < 100000000000000ULL) {
                    *aidOut = num;
                } else if (*cidOut == 0 && ([lower isEqualToString:@"cid"] || [lower hasSuffix:@"cid"]) &&
                           num >= 1000 && num < 100000000000000ULL) {
                    *cidOut = num;
                }
            } else if ((retType[0] == 'i' || retType[0] == 'I') && BSBIsIDPropertyName(lower)) {
                uint32_t (*fn)(id, SEL) = (uint32_t (*)(id, SEL))objc_msgSend;
                uint64_t num = (uint64_t)fn(obj, sel);
                if (*aidOut == 0 && ([lower isEqualToString:@"aid"] || [lower isEqualToString:@"avid"] || [lower hasSuffix:@"aid"] || [lower hasSuffix:@"avid"]) &&
                    num >= 100) {
                    *aidOut = num;
                } else if (*cidOut == 0 && ([lower isEqualToString:@"cid"] || [lower hasSuffix:@"cid"]) && num >= 1000) {
                    *cidOut = num;
                }
            }
        } @catch (NSException *ex) {
            continue;
        }
    }

    // Also scan child view controllers if this is a container VC
    if (depth < 2 && [obj isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)obj;
        for (UIViewController *child in vc.childViewControllers) {
            if (*bvidOut && *cidOut > 0) break;
            BSBScanObjectGraph(child, depth + 1, visited, nodesVisited, bvidOut, aidOut, cidOut);
        }
    }
}

- (nullable NSString *)discoverVideoIdentityFromObject:(nullable id)rootObject {
    if (!rootObject && !self.activePlayer) return self.currentBVID;

    NSHashTable *visited = [[NSHashTable alloc] initWithOptions:(NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality)
                                                        capacity:64];
    NSInteger nodesVisited = 0;
    NSString *foundBVID = nil;
    uint64_t foundAID = 0;
    uint64_t foundCID = 0;

    if (rootObject) {
        BSBScanObjectGraph(rootObject, 0, visited, &nodesVisited, &foundBVID, &foundAID, &foundCID);
    }
    if ((!foundBVID || foundCID == 0) && self.activePlayer) {
        BSBScanObjectGraph(self.activePlayer, 0, visited, &nodesVisited, &foundBVID, &foundAID, &foundCID);
    }

    if (!foundBVID && foundAID > 0) {
        foundBVID = [BSBBvidConverter bvidFromAID:foundAID];
    }

    if (foundBVID.length == 12) {
        NSString *cidStr = foundCID > 0 ? [NSString stringWithFormat:@"%llu", foundCID] : nil;
        NSString *src = rootObject ? @"VC-PropertyScan" : @"Player-PropertyScan";
        [self updateDetectedBVID:foundBVID cid:cidStr source:src];
        return foundBVID;
    }

    return self.currentBVID;
}

- (void)inspectPlayerForVideoID:(id)player {
    id item = BSBSafePropertyValue(player, @"currentItem");
    if (item && [item isKindOfClass:[AVPlayerItem class]]) {
        AVAsset *asset = [(AVPlayerItem *)item asset];
        if ([asset isKindOfClass:[AVURLAsset class]]) {
            NSURL *u = [(AVURLAsset *)asset URL];
            NSString *bv = [BSBBvidConverter extractBVIDFromString:u.absoluteString];
            if (bv) {
                [self updateDetectedBVID:bv cid:nil source:@"AVURLAsset"];
                return;
            }
        }
    }
    [self discoverVideoIdentityFromObject:player];
}

- (void)updateDetectedBVID:(NSString *)bvid cid:(nullable NSString *)cid source:(NSString *)source {
    if (![BSBBvidConverter isValidBVID:bvid]) return;

    BOOL bvidChanged = ![self.currentBVID isEqualToString:bvid];
    BOOL cidChanged  = (cid.length > 0 && ![self.currentCID isEqualToString:cid]);

    if (!bvidChanged && !cidChanged) {
        return;
    }

    self.currentBVID = bvid;
    self.lastDetectionSource = source;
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
