#import "BPPLiquidGlass.h"
#import "BSBConfig.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>

static const NSInteger kBPPGlassTabTag = 0x42504754; // 'BPGT'
static const NSInteger kBPPGlassNavTag = 0x4250474E; // 'BPGN'

static NSString *const kBPPBiliEnabledKey  = @"dd.adaptive_layout.enabled";
static NSString *const kBPPBiliModelsKey   = @"adaptive_layout.ios_models";
static NSString *const kBPPBiliDefaultModel = @"iPhone19,4";
static const NSInteger kBPPBiliPinVersion  = 999999;

static IMP gOrig_NSBundle_objForInfoKey  = NULL;
static IMP gOrig_UITabBar_layoutSubviews = NULL;
static IMP gOrig_UINavBar_layoutSubviews = NULL;

#pragma mark - Helpers

static NSString * _Nullable BPPDeviceMachineModel(void) {
    size_t size = 0;
    if (sysctlbyname("hw.machine", NULL, &size, NULL, 0) != 0 || size == 0) {
        return nil;
    }
    char *buf = (char *)calloc(1, size + 1);
    if (!buf) return nil;
    NSString *result = nil;
    if (sysctlbyname("hw.machine", buf, &size, NULL, 0) == 0) {
        result = [NSString stringWithUTF8String:buf];
    }
    free(buf);
    return result;
}

static void BPPApplyGlassToTabBar(UITabBar *tabBar) {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    UIVisualEffectView *existing = (UIVisualEffectView *)[tabBar viewWithTag:kBPPGlassTabTag];

    if (!cfg.liquidGlassEnabled) {
        if (existing) {
            [existing removeFromSuperview];
        }
        return;
    }

    if (CGRectGetWidth(tabBar.bounds) < 100.0 || CGRectGetHeight(tabBar.bounds) < 30.0) {
        return;
    }

    // Clear opaque background layers so the floating glass capsule refracts real content behind it
    tabBar.backgroundColor = [UIColor clearColor];
    tabBar.backgroundImage = [[UIImage alloc] init];
    tabBar.shadowImage = [[UIImage alloc] init];
    tabBar.translucent = YES;

    for (UIView *sub in tabBar.subviews) {
        NSString *clsName = NSStringFromClass([sub class]) ?: @"";
        if ([clsName containsString:@"BarBackground"] || [clsName containsString:@"Background"]) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }

    if (!existing) {
        UIVisualEffect *effect = [BPPLiquidGlass makeGlassEffectInteractive:YES];
        existing = [[UIVisualEffectView alloc] initWithEffect:effect];
        existing.tag = kBPPGlassTabTag;
        existing.userInteractionEnabled = NO;
        existing.clipsToBounds = YES;
        [tabBar insertSubview:existing atIndex:0];
    }

    CGFloat bottomInset = tabBar.safeAreaInsets.bottom;
    CGFloat pillHeight = MAX(50.0, CGRectGetHeight(tabBar.bounds) - bottomInset + 6.0);
    CGFloat horizMargin = 14.0;
    CGFloat pillY = MAX(2.0, (CGRectGetHeight(tabBar.bounds) - bottomInset - pillHeight) * 0.5 + 2.0);
    CGRect targetFrame = CGRectMake(horizMargin,
                                    pillY,
                                    MAX(100.0, CGRectGetWidth(tabBar.bounds) - horizMargin * 2.0),
                                    MIN(pillHeight, CGRectGetHeight(tabBar.bounds) - 4.0));
    existing.frame = targetFrame;
    existing.layer.cornerRadius = CGRectGetHeight(targetFrame) * 0.5;

    // Subtle specular rim for extra depth (especially on iOS < 26 blur fallback)
    if (![BPPLiquidGlass isNativeLiquidGlassRuntimeAvailable]) {
        existing.layer.borderWidth = 0.75;
        existing.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    } else {
        existing.layer.borderWidth = 0.0;
    }
}

static void BPPApplyGlassToNavBar(UINavigationBar *navBar) {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    UIVisualEffectView *existing = (UIVisualEffectView *)[navBar viewWithTag:kBPPGlassNavTag];

    if (!cfg.liquidGlassEnabled) {
        if (existing) {
            [existing removeFromSuperview];
        }
        return;
    }

    if (CGRectGetWidth(navBar.bounds) < 100.0 || CGRectGetHeight(navBar.bounds) < 30.0) {
        return;
    }

    navBar.translucent = YES;
    if (!existing) {
        UIVisualEffect *effect = [BPPLiquidGlass makeGlassEffectInteractive:NO];
        existing = [[UIVisualEffectView alloc] initWithEffect:effect];
        existing.tag = kBPPGlassNavTag;
        existing.userInteractionEnabled = NO;
        [navBar insertSubview:existing atIndex:0];
    }

    CGFloat topExtend = navBar.frame.origin.y > 0 ? navBar.frame.origin.y : 0.0;
    existing.frame = CGRectMake(0, -topExtend, CGRectGetWidth(navBar.bounds), CGRectGetHeight(navBar.bounds) + topExtend);
}

#pragma mark - Hook Trampolines

static id BPP_NSBundle_objForInfoKey(id self, SEL _cmd, NSString *key) {
    if (self == [NSBundle mainBundle] &&
        [key isKindOfClass:[NSString class]] &&
        [key isEqualToString:@"UIDesignRequiresCompatibility"] &&
        [BSBConfig sharedConfig].liquidGlassEnabled) {
        return @NO;
    }
    id (*orig)(id, SEL, NSString *) = (id (*)(id, SEL, NSString *))gOrig_NSBundle_objForInfoKey;
    return orig(self, _cmd, key);
}

static void BPP_UITabBar_layoutSubviews(id self, SEL _cmd) {
    void (*orig)(id, SEL) = (void (*)(id, SEL))gOrig_UITabBar_layoutSubviews;
    orig(self, _cmd);
    if ([self isKindOfClass:[UITabBar class]]) {
        BPPApplyGlassToTabBar((UITabBar *)self);
    }
}

static void BPP_UINavBar_layoutSubviews(id self, SEL _cmd) {
    void (*orig)(id, SEL) = (void (*)(id, SEL))gOrig_UINavBar_layoutSubviews;
    orig(self, _cmd);
    if ([self isKindOfClass:[UINavigationBar class]]) {
        BPPApplyGlassToNavBar((UINavigationBar *)self);
    }
}

#pragma mark - BPPLiquidGlass Implementation

@interface BPPLiquidGlass ()
@property (nonatomic, strong) NSMutableArray<NSString *> *hookedTargetsMutable;
@property (nonatomic, copy, readwrite) NSString *lastNativePatchStatus;
@property (nonatomic, assign) BOOL installed;
@end

@implementation BPPLiquidGlass

+ (instancetype)sharedGlass {
    static BPPLiquidGlass *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BPPLiquidGlass alloc] init];
    });
    return inst;
}

+ (BOOL)isNativeLiquidGlassRuntimeAvailable {
    return NSClassFromString(@"UIGlassEffect") != nil;
}

+ (UIVisualEffect *)makeGlassEffectInteractive:(BOOL)interactive {
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls) {
        UIVisualEffect *effect = nil;
        NSInteger style = [BSBConfig sharedConfig].liquidGlassStyle; // 0 = regular, 1 = clear
        SEL styleSel = NSSelectorFromString(@"effectWithStyle:");
        if ([glassCls respondsToSelector:styleSel]) {
            id (*fn)(id, SEL, NSInteger) = (id (*)(id, SEL, NSInteger))objc_msgSend;
            effect = fn(glassCls, styleSel, style);
        } else {
            effect = [[glassCls alloc] init];
        }
        if (effect) {
            SEL interSel = NSSelectorFromString(@"setInteractive:");
            if ([effect respondsToSelector:interSel]) {
                void (*setInter)(id, SEL, BOOL) = (void (*)(id, SEL, BOOL))objc_msgSend;
                setInter(effect, interSel, interactive);
            }
            return effect;
        }
    }
    UIBlurEffectStyle blurStyle = ([BSBConfig sharedConfig].liquidGlassStyle == 1)
        ? UIBlurEffectStyleSystemUltraThinMaterial
        : UIBlurEffectStyleSystemThinMaterial;
    return [UIBlurEffect effectWithStyle:blurStyle];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hookedTargetsMutable = [NSMutableArray array];
        _lastNativePatchStatus = @"未启用";
    }
    return self;
}

- (NSArray<NSString *> *)hookedTargetSummary {
    return [self.hookedTargetsMutable copy];
}

- (void)installHooks {
    if (self.installed) return;
    self.installed = YES;

    // 1. Hook NSBundle to disable UIDesignRequiresCompatibility when Liquid Glass is enabled
    Method mBundle = class_getInstanceMethod([NSBundle class], @selector(objectForInfoDictionaryKey:));
    if (mBundle) {
        gOrig_NSBundle_objForInfoKey = method_setImplementation(mBundle, (IMP)BPP_NSBundle_objForInfoKey);
        [self.hookedTargetsMutable addObject:@"-[NSBundle objectForInfoDictionaryKey:]"];
    }

    // 2. Hook UITabBar & UINavigationBar layoutSubviews for Liquid Glass surface rendering
    Method mTab = class_getInstanceMethod([UITabBar class], @selector(layoutSubviews));
    if (mTab) {
        gOrig_UITabBar_layoutSubviews = method_setImplementation(mTab, (IMP)BPP_UITabBar_layoutSubviews);
        [self.hookedTargetsMutable addObject:@"-[UITabBar layoutSubviews]"];
    }
    Method mNav = class_getInstanceMethod([UINavigationBar class], @selector(layoutSubviews));
    if (mNav) {
        gOrig_UINavBar_layoutSubviews = method_setImplementation(mNav, (IMP)BPP_UINavBar_layoutSubviews);
        [self.hookedTargetsMutable addObject:@"-[UINavigationBar layoutSubviews]"];
    }

    // 3. Apply Bilibili native dd_core_data.plist patch early before UI initializes if enabled
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.liquidGlassEnabled && cfg.liquidGlassNativeExperiment) {
        [self applyNativeExperimentEnabled:YES];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleConfigChange)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
}

- (void)handleConfigChange {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BOOL wantNative = (cfg.liquidGlassEnabled && cfg.liquidGlassNativeExperiment);
    [self applyNativeExperimentEnabled:wantNative];

    // Refresh existing visible tab/nav bars
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in [(UIWindowScene *)scene windows]) {
                [self refreshBarsInView:w];
            }
        }
    });
}

- (void)refreshBarsInView:(UIView *)view {
    if ([view isKindOfClass:[UITabBar class]]) {
        // Recreate glass view so style changes (regular/clear) take effect immediately
        [[view viewWithTag:kBPPGlassTabTag] removeFromSuperview];
        [view setNeedsLayout];
        [view layoutIfNeeded];
    } else if ([view isKindOfClass:[UINavigationBar class]]) {
        [[view viewWithTag:kBPPGlassNavTag] removeFromSuperview];
        [view setNeedsLayout];
        [view layoutIfNeeded];
    }
    for (UIView *sub in view.subviews) {
        [self refreshBarsInView:sub];
    }
}

#pragma mark - Bilibili Native dd_core_data.plist Liquid Glass Experiment

- (NSString *)applyNativeExperimentEnabled:(BOOL)enabled {
    NSString *prefsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
    NSString *plistPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.plist"];
    NSString *backupPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.bpp_backup.plist"];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:plistPath]) {
        self.lastNativePatchStatus = @"未找到 dd_core_data.plist（仅启用 UIKit 玻璃层）";
        return self.lastNativePatchStatus;
    }

    if (!enabled) {
        if ([fm fileExistsAtPath:backupPath]) {
            NSData *backup = [NSData dataWithContentsOfFile:backupPath];
            if (backup.length > 0 && [backup writeToFile:plistPath atomically:YES]) {
                self.lastNativePatchStatus = @"已还原原始配置";
                return self.lastNativePatchStatus;
            }
        }
        self.lastNativePatchStatus = @"已关闭";
        return self.lastNativePatchStatus;
    }

    NSData *original = [NSData dataWithContentsOfFile:plistPath];
    if (!original.length) {
        self.lastNativePatchStatus = @"配置文件为空";
        return self.lastNativePatchStatus;
    }

    // Back up original once
    if (![fm fileExistsAtPath:backupPath]) {
        [original writeToFile:backupPath atomically:YES];
    }

    NSError *err = nil;
    NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
    id rootObj = [NSPropertyListSerialization propertyListWithData:original
                                                           options:NSPropertyListMutableContainersAndLeaves
                                                            format:&fmt
                                                             error:&err];
    if (err || ![rootObj isKindOfClass:[NSMutableDictionary class]]) {
        self.lastNativePatchStatus = @"plist 解析失败";
        return self.lastNativePatchStatus;
    }

    NSMutableDictionary *root = (NSMutableDictionary *)rootObj;
    NSString *prodStr = [root[@"prod_data"] isKindOfClass:[NSString class]] ? root[@"prod_data"] : nil;
    if (!prodStr.length) {
        self.lastNativePatchStatus = @"无 prod_data（仅启用 UIKit 玻璃层）";
        return self.lastNativePatchStatus;
    }

    NSData *prodData = [prodStr dataUsingEncoding:NSUTF8StringEncoding];
    id jsonObj = [NSJSONSerialization JSONObjectWithData:prodData options:NSJSONReadingMutableContainers error:&err];
    if (err || ![jsonObj isKindOfClass:[NSMutableDictionary class]]) {
        self.lastNativePatchStatus = @"prod_data JSON 解析失败";
        return self.lastNativePatchStatus;
    }

    NSMutableDictionary *json = (NSMutableDictionary *)jsonObj;
    NSMutableArray *list = [json[@"list"] isKindOfClass:[NSMutableArray class]] ? json[@"list"] : nil;
    if (!list) {
        self.lastNativePatchStatus = @"prod_data 缺少 list 字段";
        return self.lastNativePatchStatus;
    }

    NSString *model = BPPDeviceMachineModel() ?: kBPPBiliDefaultModel;
    NSInteger enabledIdx = -1;
    NSInteger modelsIdx = -1;
    for (NSUInteger i = 0; i < list.count; i++) {
        id item = list[i];
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = item[@"n"];
        if ([name isKindOfClass:[NSString class]]) {
            if ([name isEqualToString:kBPPBiliEnabledKey]) enabledIdx = (NSInteger)i;
            if ([name isEqualToString:kBPPBiliModelsKey])  modelsIdx  = (NSInteger)i;
        }
    }

    if (enabledIdx >= 0) {
        NSMutableDictionary *entry = [list[(NSUInteger)enabledIdx] mutableCopy];
        entry[@"v"] = @"true";
        list[(NSUInteger)enabledIdx] = entry;
    } else {
        [list addObject:@{@"n": kBPPBiliEnabledKey, @"v": @"true", @"pv": @(42469)}];
    }

    if (modelsIdx < 0) {
        NSString *arrStr = [NSString stringWithFormat:@"[\"%@\",\"%@\"]", kBPPBiliDefaultModel, model];
        [list addObject:@{@"n": kBPPBiliModelsKey, @"v": arrStr, @"pv": @(42469)}];
    } else {
        NSMutableDictionary *entry = [list[(NSUInteger)modelsIdx] mutableCopy];
        NSString *ms = [entry[@"v"] isKindOfClass:[NSString class]] ? entry[@"v"] : @"[]";
        id parsedModels = [NSJSONSerialization JSONObjectWithData:[ms dataUsingEncoding:NSUTF8StringEncoding]
                                                          options:NSJSONReadingMutableContainers
                                                            error:nil];
        NSMutableArray *models = [parsedModels isKindOfClass:[NSMutableArray class]] ? parsedModels : [NSMutableArray array];
        if (![models containsObject:model]) {
            [models addObject:model];
            NSData *md = [NSJSONSerialization dataWithJSONObject:models options:0 error:nil];
            if (md.length) {
                entry[@"v"] = [[NSString alloc] initWithData:md encoding:NSUTF8StringEncoding];
                list[(NSUInteger)modelsIdx] = entry;
            }
        }
    }

    json[@"v"] = @(kBPPBiliPinVersion);
    json[@"list"] = list;

    NSData *outJSON = [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
    if (!outJSON.length) {
        self.lastNativePatchStatus = @"序列化失败";
        return self.lastNativePatchStatus;
    }

    root[@"prod_data"] = [[NSString alloc] initWithData:outJSON encoding:NSUTF8StringEncoding];
    root[@"prod_version"] = [NSString stringWithFormat:@"%ld", (long)kBPPBiliPinVersion];

    NSData *outPlist = [NSPropertyListSerialization dataWithPropertyList:root
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0
                                                                   error:nil];
    if (outPlist.length > 0 && [outPlist writeToFile:plistPath atomically:YES]) {
        self.lastNativePatchStatus = [NSString stringWithFormat:@"已解锁原生实验配置 (%@)", model];
    } else {
        self.lastNativePatchStatus = @"写入配置失败";
    }
    return self.lastNativePatchStatus;
}

@end
