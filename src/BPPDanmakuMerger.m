#import "BPPDanmakuMerger.h"
#import "BSBConfig.h"
#import "BSBCoreC.h"

#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>

#pragma mark - Safe KVC/Selector Helpers for Unknown Danmaku Models

static NSString * _Nullable BPPExtractDanmakuText(id item) {
    if (!item) return nil;
    if ([item isKindOfClass:[NSString class]]) return (NSString *)item;

    static NSArray<NSString *> *textKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        textKeys = @[@"text", @"content", @"danmakuText", @"message", @"msg", @"title"];
    });

    for (NSString *key in textKeys) {
        SEL sel = NSSelectorFromString(key);
        if ([item respondsToSelector:sel]) {
            @try {
                id (*fn)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
                id val = fn(item, sel);
                if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] > 0) {
                    return (NSString *)val;
                }
            } @catch (NSException *ex) {
                continue;
            }
        }
    }
    return nil;
}

static void BPPApplyDanmakuText(id item, NSString *newText) {
    if (!item || !newText.length) return;
    static NSArray<NSString *> *setters = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        setters = @[@"setText:", @"setContent:", @"setDanmakuText:", @"setMessage:", @"setMsg:"];
    });

    for (NSString *setterName in setters) {
        SEL sel = NSSelectorFromString(setterName);
        if ([item respondsToSelector:sel]) {
            @try {
                void (*fn)(id, SEL, NSString *) = (void (*)(id, SEL, NSString *))objc_msgSend;
                fn(item, sel, newText);
                return;
            } @catch (NSException *ex) {
                continue;
            }
        }
    }
}

static double BPPExtractDanmakuTime(id item, double fallback) {
    if (!item) return fallback;
    static NSArray<NSString *> *timeKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        timeKeys = @[@"time", @"stime", @"progress", @"timestamp", @"playTime"];
    });

    for (NSString *key in timeKeys) {
        SEL sel = NSSelectorFromString(key);
        if ([item respondsToSelector:sel]) {
            Method m = class_getInstanceMethod(object_getClass(item), sel);
            if (!m) continue;
            const char *retType = method_copyReturnType(m);
            double val = fallback;
            if (retType) {
                char t = retType[0];
                free((void *)retType);
                if (t == 'd') {
                    double (*fn)(id, SEL) = (double (*)(id, SEL))objc_msgSend;
                    val = fn(item, sel);
                } else if (t == 'f') {
                    float (*fn)(id, SEL) = (float (*)(id, SEL))objc_msgSend;
                    val = (double)fn(item, sel);
                } else if (t == 'q' || t == 'i' || t == 'Q' || t == 'I') {
                    long long (*fn)(id, SEL) = (long long (*)(id, SEL))objc_msgSend;
                    long long raw = fn(item, sel);
                    // Bilibili protobuf `progress` is in milliseconds
                    val = (raw > 100000) ? ((double)raw / 1000.0) : (double)raw;
                }
                if (val >= 0.0) return val;
            }
        }
    }
    return fallback;
}

static BOOL BPPDanmakuMatchesKeyword(NSString *text, NSArray<NSString *> *keywords) {
    if (!text.length || keywords.count == 0) return NO;
    NSString *lower = text.lowercaseString;
    for (NSString *kw in keywords) {
        if (kw.length > 0 && [lower containsString:kw.lowercaseString]) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - Stream Window Entry

@interface BPPStreamBucket : NSObject
@property (nonatomic, assign) double lastSeenTime;
@property (nonatomic, assign) NSInteger count;
@property (nonatomic, weak, nullable) id leaderItem;
@property (nonatomic, copy) NSString *originalText;
@end

@implementation BPPStreamBucket
@end

#pragma mark - Hook Registry

static NSMutableDictionary<NSString *, NSValue *> *gDMOrigObjIMPMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static NSString *BPPDMKey(Class cls, SEL sel) {
    return [NSString stringWithFormat:@"%s|%s", class_getName(cls), sel_getName(sel)];
}

static IMP BPPLookupOrigDMIMP(id self, SEL _cmd) {
    Class cls = object_getClass(self);
    while (cls) {
        NSValue *val = gDMOrigObjIMPMap()[BPPDMKey(cls, _cmd)];
        if (val) return (IMP)[val pointerValue];
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

@interface BPPDanmakuMerger ()
@property (nonatomic, strong) NSMutableArray<NSString *> *hookedTargetsMutable;
@property (nonatomic, strong) NSMutableDictionary<NSString *, BPPStreamBucket *> *streamBuckets;
@property (nonatomic, assign, readwrite) NSInteger sessionMergedCount;
@property (nonatomic, assign) BOOL installed;

- (BOOL)shouldKeepSingleDanmaku:(id)danmaku;
@end

// Trampoline for single-danmaku delivery methods: -(void)addDanmaku:(id)dm
static void BPP_DM_SingleHook(id self, SEL _cmd, id arg) {
    if (arg && ![[BPPDanmakuMerger sharedMerger] shouldKeepSingleDanmaku:arg]) {
        return; // Suppressed as duplicate or blocked spoiler
    }
    IMP orig = BPPLookupOrigDMIMP(self, _cmd);
    if (orig) {
        void (*fn)(id, SEL, id) = (void (*)(id, SEL, id))orig;
        fn(self, _cmd, arg);
    }
}

// Trampoline for batch-danmaku delivery methods: -(void)addDanmakus:(NSArray *)list
static void BPP_DM_BatchHook(id self, SEL _cmd, id arg) {
    id finalArg = arg;
    if ([arg isKindOfClass:[NSArray class]]) {
        finalArg = [[BPPDanmakuMerger sharedMerger] mergeDanmakuObjectArray:(NSArray *)arg];
    }
    IMP orig = BPPLookupOrigDMIMP(self, _cmd);
    if (orig) {
        void (*fn)(id, SEL, id) = (void (*)(id, SEL, id))orig;
        fn(self, _cmd, finalArg);
    }
}

#pragma mark - BPPDanmakuMerger Implementation

@implementation BPPDanmakuMerger

+ (instancetype)sharedMerger {
    static BPPDanmakuMerger *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BPPDanmakuMerger alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hookedTargetsMutable = [NSMutableArray array];
        _streamBuckets = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSArray<NSString *> *)hookedTargetSummary {
    return [self.hookedTargetsMutable copy];
}

- (void)resetStreamWindow {
    @synchronized (self.streamBuckets) {
        [self.streamBuckets removeAllObjects];
    }
}

- (BOOL)shouldKeepSingleDanmaku:(id)danmaku {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (!cfg.danmakuMergeEnabled && !cfg.danmakuFilterKeywords) {
        return YES;
    }

    NSString *rawText = BPPExtractDanmakuText(danmaku);
    if (!rawText.length) return YES;

    // Anti-spoiler keyword filter
    if (cfg.danmakuFilterKeywords && BPPDanmakuMatchesKeyword(rawText, cfg.blockedKeywords)) {
        self.sessionMergedCount++;
        [cfg recordMergedDanmakuCount:1];
        return NO;
    }

    if (!cfg.danmakuMergeEnabled) return YES;

    char normBuf[512] = {0};
    size_t normLen = bpp_normalize_danmaku_utf8(rawText.UTF8String, normBuf, sizeof(normBuf));
    if (normLen == 0) return YES;

    NSString *normKey = [NSString stringWithUTF8String:normBuf];
    double now = BPPExtractDanmakuTime(danmaku, CFAbsoluteTimeGetCurrent());
    double window = cfg.danmakuMergeWindow;

    @synchronized (self.streamBuckets) {
        if (self.streamBuckets.count > 256) {
            [self.streamBuckets removeAllObjects];
        }
        BPPStreamBucket *bucket = self.streamBuckets[normKey];
        if (bucket && fabs(now - bucket.lastSeenTime) <= window) {
            bucket.count += 1;
            bucket.lastSeenTime = now;
            self.sessionMergedCount++;
            [cfg recordMergedDanmakuCount:1];

            // Live-update the active representative item's text badge if still alive
            id leader = bucket.leaderItem;
            if (leader) {
                NSString *badged = [cfg formatDanmaku:bucket.originalText withMergedCount:bucket.count];
                BPPApplyDanmakuText(leader, badged);
            }
            return NO;
        }

        BPPStreamBucket *fresh = [[BPPStreamBucket alloc] init];
        fresh.lastSeenTime = now;
        fresh.count = 1;
        fresh.leaderItem = danmaku;
        fresh.originalText = rawText;
        self.streamBuckets[normKey] = fresh;
        return YES;
    }
}

- (NSArray *)mergeDanmakuObjectArray:(NSArray *)items {
    if (!items.count) return items;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (!cfg.danmakuMergeEnabled && !cfg.danmakuFilterKeywords) {
        return items;
    }

    // 1. Keyword pre-filter
    NSMutableArray *candidates = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:items.count];
    NSInteger keywordBlocked = 0;

    for (id obj in items) {
        NSString *t = BPPExtractDanmakuText(obj);
        if (cfg.danmakuFilterKeywords && t.length > 0 && BPPDanmakuMatchesKeyword(t, cfg.blockedKeywords)) {
            keywordBlocked++;
            continue;
        }
        [candidates addObject:obj];
        [texts addObject:(t ?: @"")];
    }

    if (keywordBlocked > 0) {
        self.sessionMergedCount += keywordBlocked;
        [cfg recordMergedDanmakuCount:keywordBlocked];
    }

    if (!cfg.danmakuMergeEnabled || candidates.count <= 1) {
        return candidates;
    }

    // 2. Run pure C Pakku batch merger
    size_t n = candidates.count;
    BPPDanmakuInput *inputs = (BPPDanmakuInput *)calloc(n, sizeof(BPPDanmakuInput));
    BPPDanmakuMergeResult *results = (BPPDanmakuMergeResult *)calloc(n, sizeof(BPPDanmakuMergeResult));
    if (!inputs || !results) {
        free(inputs);
        free(results);
        return candidates;
    }

    for (size_t i = 0; i < n; i++) {
        inputs[i].time_sec = BPPExtractDanmakuTime(candidates[i], (double)i * 0.1);
        inputs[i].text     = texts[i].UTF8String;
    }

    size_t suppressed = bpp_merge_danmaku_batch(inputs, n, cfg.danmakuMergeWindow, results);

    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:n - suppressed];
    for (size_t i = 0; i < n; i++) {
        if (!results[i].keep) continue;
        id obj = candidates[i];
        if (results[i].merged_count >= cfg.danmakuMinMergeCount && texts[i].length > 0) {
            NSString *badged = [cfg formatDanmaku:texts[i] withMergedCount:results[i].merged_count];
            BPPApplyDanmakuText(obj, badged);
        }
        [merged addObject:obj];
    }

    free(inputs);
    free(results);

    if (suppressed > 0) {
        self.sessionMergedCount += (NSInteger)suppressed;
        [cfg recordMergedDanmakuCount:(NSInteger)suppressed];
    }
    return merged;
}

- (void)hookClass:(Class)cls selector:(SEL)sel isBatch:(BOOL)isBatch {
    // Only hook methods directly implemented on this class (not inherited)
    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    if (!methods) return;

    Method target = NULL;
    for (unsigned int i = 0; i < mCount; i++) {
        if (method_getName(methods[i]) == sel) {
            target = methods[i];
            break;
        }
    }
    free(methods);
    if (!target) return;

    NSString *key = BPPDMKey(cls, sel);
    if (gDMOrigObjIMPMap()[key] != nil) return;

    IMP replacement = isBatch ? (IMP)BPP_DM_BatchHook : (IMP)BPP_DM_SingleHook;
    IMP orig = method_setImplementation(target, replacement);
    if (orig) {
        gDMOrigObjIMPMap()[key] = [NSValue valueWithPointer:(const void *)orig];
        [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%s %@]", class_getName(cls), NSStringFromSelector(sel)]];
    }
}

- (void)installHooks {
    if (self.installed) return;
    self.installed = YES;

    NSArray<NSString *> *singleSels = @[
        @"addDanmaku:",
        @"receiveDanmaku:",
        @"pushDanmaku:",
        @"sendDanmaku:",
        @"receiveBarrage:"
    ];
    NSArray<NSString *> *batchSels = @[
        @"addDanmakus:",
        @"receiveDanmakus:",
        @"setDanmakuList:",
        @"appendDanmakus:",
        @"addDanmakuList:"
    ];

    int numClasses = objc_getClassList(NULL, 0);
    if (numClasses <= 0) return;

    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)numClasses);
    if (!classes) return;
    numClasses = objc_getClassList(classes, numClasses);

    for (int i = 0; i < numClasses; i++) {
        const char *name = class_getName(classes[i]);
        if (!name) continue;
        // Skip our own plugin classes & Apple UIKit/Foundation classes
        if (strncmp(name, "BSB", 3) == 0 || strncmp(name, "BPP", 3) == 0 ||
            strncmp(name, "UI", 2) == 0 || strncmp(name, "NS", 2) == 0 || strncmp(name, "_", 1) == 0) {
            continue;
        }
        if (strstr(name, "Danmaku") != NULL || strstr(name, "Barrage") != NULL) {
            for (NSString *s in singleSels) {
                [self hookClass:classes[i] selector:NSSelectorFromString(s) isBatch:NO];
            }
            for (NSString *b in batchSels) {
                [self hookClass:classes[i] selector:NSSelectorFromString(b) isBatch:YES];
            }
        }
    }
    free(classes);
}

@end
