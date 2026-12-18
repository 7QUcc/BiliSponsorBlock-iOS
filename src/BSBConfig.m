#import "BSBConfig.h"
#include <math.h>

NSString *const BSBConfigDidChangeNotification = @"BSBConfigDidChangeNotification";

static NSString *const kBSBPrefPrefix           = @"com.bsb.ios.dylib.";
static NSString *const kBSBPrefEnabled          = @"com.bsb.ios.dylib.enabled";
static NSString *const kBSBPrefShowToast        = @"com.bsb.ios.dylib.showToast";
static NSString *const kBSBPrefShowMarkers      = @"com.bsb.ios.dylib.showMarkers";
static NSString *const kBSBPrefSkipOnSeek       = @"com.bsb.ios.dylib.skipOnSeek";
static NSString *const kBSBPrefFloatingBtn      = @"com.bsb.ios.dylib.floatingButton";
static NSString *const kBSBPrefGestureTrigger   = @"com.bsb.ios.dylib.gestureTrigger";
static NSString *const kBSBPrefInjectSettings   = @"com.bsb.ios.dylib.injectSettings";
static NSString *const kBSBPrefDebugLog         = @"com.bsb.ios.dylib.debugLog";
static NSString *const kBSBPrefMinDuration      = @"com.bsb.ios.dylib.minDuration";
static NSString *const kBSBPrefServerURL        = @"com.bsb.ios.dylib.serverURL";
static NSString *const kBSBPrefUserID           = @"com.bsb.ios.dylib.userID";
static NSString *const kBSBPrefSkipCount        = @"com.bsb.ios.dylib.skipCount";
static NSString *const kBSBPrefSavedSeconds     = @"com.bsb.ios.dylib.savedSeconds";
static NSString *const kBSBPrefWhitelistBVIDs   = @"com.bsb.ios.dylib.whitelistBVIDs";
static NSString *const kBSBPrefCategoryPrefix   = @"com.bsb.ios.dylib.cat.";

// Purifier prefs
static NSString *const kBPPPrefPurifierEnabled  = @"com.bsb.ios.dylib.purifier.enabled";
static NSString *const kBPPPrefPurifySplash     = @"com.bsb.ios.dylib.purifier.splash";
static NSString *const kBPPPrefPurifyFeedAds    = @"com.bsb.ios.dylib.purifier.feedAds";
static NSString *const kBPPPrefHideBigCards     = @"com.bsb.ios.dylib.purifier.hideBigCards";
static NSString *const kBPPPrefHideVertical     = @"com.bsb.ios.dylib.purifier.hideVertical";
static NSString *const kBPPPrefHidePublishTab   = @"com.bsb.ios.dylib.purifier.hidePublishTab";
static NSString *const kBPPPrefHideMallTab      = @"com.bsb.ios.dylib.purifier.hideMallTab";
static NSString *const kBPPPrefCleanShareURL    = @"com.bsb.ios.dylib.purifier.cleanShareURL";
static NSString *const kBPPPrefBlockedKeywords  = @"com.bsb.ios.dylib.purifier.blockedKeywords";
static NSString *const kBPPPrefPurifiedCount    = @"com.bsb.ios.dylib.purifier.count";

// Mine page purifier prefs
static NSString *const kBPPPrefMineEnabled      = @"com.bsb.ios.dylib.purifier.mine.enabled";
static NSString *const kBPPPrefMineVipBanner    = @"com.bsb.ios.dylib.purifier.mine.vipBanner";
static NSString *const kBPPPrefMineCreator      = @"com.bsb.ios.dylib.purifier.mine.creator";
static NSString *const kBPPPrefMineActivity     = @"com.bsb.ios.dylib.purifier.mine.activity";
static NSString *const kBPPPrefMineRecommend    = @"com.bsb.ios.dylib.purifier.mine.recommend";
static NSString *const kBPPPrefMineMoreServices = @"com.bsb.ios.dylib.purifier.mine.moreServices";

// Danmaku merger prefs
static NSString *const kBPPPrefDMEnabled        = @"com.bsb.ios.dylib.danmaku.enabled";
static NSString *const kBPPPrefDMWindow         = @"com.bsb.ios.dylib.danmaku.window";
static NSString *const kBPPPrefDMMinCount       = @"com.bsb.ios.dylib.danmaku.minCount";
static NSString *const kBPPPrefDMBadgeStyle     = @"com.bsb.ios.dylib.danmaku.badgeStyle";
static NSString *const kBPPPrefDMFilterKeywords = @"com.bsb.ios.dylib.danmaku.filterKeywords";
static NSString *const kBPPPrefDMMergedCount    = @"com.bsb.ios.dylib.danmaku.mergedCount";

// Downloader prefs
static NSString *const kBPPPrefShowDownloadBtn  = @"com.bsb.ios.dylib.downloader.showVideoButton";

// Floating button style prefs
static NSString *const kBPPPrefFloatingStyle    = @"com.bsb.ios.dylib.floating.style";
static NSString *const kBPPPrefFloatingAutoFade = @"com.bsb.ios.dylib.floating.autoFade";
static NSString *const kBPPPrefFloatingYRatio   = @"com.bsb.ios.dylib.floating.yRatio";

@implementation BSBServerNode
@end

@implementation BSBCategoryInfo
@end

static UIColor *BSBColorFromHex(uint32_t hex) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:1.0];
}

@interface BSBConfig ()
@property (nonatomic, strong) NSUserDefaults *defaults;
@end

@implementation BSBConfig

+ (instancetype)sharedConfig {
    static BSBConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[BSBConfig alloc] init];
    });
    return instance;
}

+ (NSArray<BSBCategoryInfo *> *)allCategories {
    static NSArray<BSBCategoryInfo *> *categories = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BSBCategoryInfo *(^make)(NSString *, NSString *, NSString *, uint32_t, BSBActionPolicy) =
        ^BSBCategoryInfo *(NSString *key, NSString *name, NSString *detail, uint32_t hex, BSBActionPolicy defPolicy) {
            BSBCategoryInfo *info = [[BSBCategoryInfo alloc] init];
            info.key = key;
            info.displayName = name;
            info.detailText = detail;
            info.color = BSBColorFromHex(hex);
            info.defaultPolicy = defPolicy;
            return info;
        };

        categories = @[
            make(@"sponsor",          @"赞助广告 / 恰饭", @"付费推广、植入广告与商单片段",           0x00D400, BSBActionPolicyAutoSkip),
            make(@"selfpromo",        @"无偿 / 自我推广", @"UP主自有周边、课程、引流或非付费推广",   0xFFFF00, BSBActionPolicyManualSkip),
            make(@"interaction",      @"三连 / 互动提醒", @"求点赞、投币、收藏、关注等口播提醒",     0xCC00FF, BSBActionPolicyManualSkip),
            make(@"intro",            @"过场 / 开场动画", @"片头动画、开场白或无实质内容的过渡片段", 0x00FFFF, BSBActionPolicyManualSkip),
            make(@"outro",            @"鸣谢 / 结束画面", @"片尾曲、致谢名单或结尾引导画面",         0x0202ED, BSBActionPolicyManualSkip),
            make(@"preview",          @"回顾 / 预告概要", @"前情提要、下期预告或内容总览",           0x008FD6, BSBActionPolicyShowOnly),
            make(@"filler",           @"离题闲聊 / 填充", @"与正片无关的闲聊、整活或凑时长内容",     0x7300FF, BSBActionPolicyShowOnly),
            make(@"music_offtopic",   @"音乐：非音乐部分", @"MV 中的对话、片头片尾等非音乐片段",     0xFF9900, BSBActionPolicyShowOnly),
            make(@"poi_highlight",    @"精彩时刻 / 空降点", @"视频高能点或正片核心切入位置",         0xFF1684, BSBActionPolicyManualSkip),
            make(@"exclusive_access", @"整片推广标记",     @"整期视频均为恰饭或独占合作内容提示",   0x008A5C, BSBActionPolicyShowOnly),
        ];
    });
    return categories;
}

+ (nullable BSBCategoryInfo *)categoryInfoForKey:(NSString *)key {
    for (BSBCategoryInfo *info in [self allCategories]) {
        if ([info.key isEqualToString:key]) {
            return info;
        }
    }
    return nil;
}

+ (NSString *)policyDisplayName:(BSBActionPolicy)policy {
    switch (policy) {
        case BSBActionPolicyAutoSkip:   return @"总是跳过";
        case BSBActionPolicySkipOnce:   return @"仅跳过一次";
        case BSBActionPolicyManualSkip: return @"手动跳过提示";
        case BSBActionPolicyShowOnly:   return @"仅进度条标色";
        case BSBActionPolicyDisabled:
        default:                        return @"禁用";
    }
}

+ (NSString *)badgeStyleDisplayName:(BPPDanmakuBadgeStyle)style {
    switch (style) {
        case BPPDanmakuBadgeStyleBracket: return @"前方高能 [×12]";
        case BPPDanmakuBadgeStyleParen:   return @"前方高能 (12)";
        case BPPDanmakuBadgeStyleTimes:
        default:                          return @"前方高能 ×12";
    }
}

+ (NSString *)floatingStyleDisplayName:(BPPFloatingButtonStyle)style {
    switch (style) {
        case BPPFloatingButtonStyleEdgePill:  return @"极简侧边条";
        case BPPFloatingButtonStyleDarkGlass: return @"暗夜磨砂圆钮";
        case BPPFloatingButtonStyleGlassIcon:
        default:                              return @"毛玻璃圆钮";
    }
}

- (NSInteger)enabledMinePurifyOptionCount {
    NSInteger c = 0;
    if (self.mineHideVipBanner) c++;
    if (self.mineHideCreatorCenter) c++;
    if (self.mineHideActivityBanner) c++;
    if (self.mineHideRecommendServices) c++;
    if (self.mineHideMoreServices) c++;
    return c;
}

- (NSString *)formatDanmaku:(NSString *)text withMergedCount:(NSInteger)count {
    if (!text.length || count < self.danmakuMinMergeCount) {
        return text ?: @"";
    }
    switch (self.danmakuBadgeStyle) {
        case BPPDanmakuBadgeStyleBracket:
            return [NSString stringWithFormat:@"%@ [×%ld]", text, (long)count];
        case BPPDanmakuBadgeStyleParen:
            return [NSString stringWithFormat:@"%@ (%ld)", text, (long)count];
        case BPPDanmakuBadgeStyleTimes:
        default:
            return [NSString stringWithFormat:@"%@ ×%ld", text, (long)count];
    }
}

+ (NSArray<BSBServerNode *> *)builtInServerNodes {
    BSBServerNode *(^node)(NSString *, NSString *, NSString *, NSString *) =
    ^BSBServerNode *(NSString *name, NSString *url, NSString *region, NSString *role) {
        BSBServerNode *n = [[BSBServerNode alloc] init];
        n.name = name;
        n.url = url;
        n.region = region;
        n.role = role;
        return n;
    };

    return @[
        node(@"Re:BSB 官方主节点 (SG)",        @"https://bsb.prts.cc",                 @"SG",         @"primary"),
        node(@"Re:BSB 官方节点 (Cloudflare)",  @"https://bsb.mugendaimewtype.com",     @"Cloudflare", @"primary"),
        node(@"社区镜像 (EdgeOne)",             @"https://eo.bsb.9612306.xyz",          @"EdgeOne",    @"mirror"),
        node(@"社区镜像 (HK)",                  @"https://bsb.nekoha149.dpdns.org",     @"HK",         @"mirror"),
        node(@"社区镜像 (Cloudflare)",          @"https://bsb.958008.xyz",              @"Cloudflare", @"mirror"),
    ];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _defaults = [NSUserDefaults standardUserDefaults];
        _serverNodes = [BSBConfig builtInServerNodes];
        [self registerDefaultValues];
    }
    return self;
}

- (void)registerDefaultValues {
    NSMutableDictionary *reg = [NSMutableDictionary dictionary];
    // SponsorBlock
    reg[kBSBPrefEnabled]        = @YES;
    reg[kBSBPrefShowToast]      = @YES;
    reg[kBSBPrefShowMarkers]    = @YES;
    reg[kBSBPrefSkipOnSeek]     = @NO;
    reg[kBSBPrefMinDuration]    = @(1.0);
    reg[kBSBPrefServerURL]      = @"https://bsb.prts.cc";
    reg[kBSBPrefWhitelistBVIDs] = @[];

    // Purifier
    reg[kBPPPrefPurifierEnabled] = @YES;
    reg[kBPPPrefPurifySplash]    = @YES;
    reg[kBPPPrefPurifyFeedAds]   = @YES;
    reg[kBPPPrefHideBigCards]    = @YES;
    reg[kBPPPrefHideVertical]    = @NO;
    reg[kBPPPrefHidePublishTab]  = @NO;
    reg[kBPPPrefHideMallTab]     = @NO;
    reg[kBPPPrefCleanShareURL]   = @YES;
    reg[kBPPPrefBlockedKeywords] = @[];

    // Mine Page Purifier
    reg[kBPPPrefMineEnabled]      = @YES;
    reg[kBPPPrefMineVipBanner]    = @YES;
    reg[kBPPPrefMineCreator]      = @YES;
    reg[kBPPPrefMineActivity]     = @YES;
    reg[kBPPPrefMineRecommend]    = @YES;
    reg[kBPPPrefMineMoreServices] = @NO;

    // Danmaku Merger
    reg[kBPPPrefDMEnabled]        = @YES;
    reg[kBPPPrefDMWindow]         = @(15.0);
    reg[kBPPPrefDMMinCount]       = @(2);
    reg[kBPPPrefDMBadgeStyle]     = @(BPPDanmakuBadgeStyleTimes);
    reg[kBPPPrefDMFilterKeywords] = @YES;

    // Downloader
    reg[kBPPPrefShowDownloadBtn]  = @YES;

    // Menu Entry, Floating Button & Debug
    reg[kBSBPrefFloatingBtn]      = @NO;
    reg[kBPPPrefFloatingStyle]    = @(BPPFloatingButtonStyleGlassIcon);
    reg[kBPPPrefFloatingAutoFade] = @YES;
    reg[kBPPPrefFloatingYRatio]   = @(0.45);
    reg[kBSBPrefGestureTrigger]   = @YES;
    reg[kBSBPrefInjectSettings]   = @YES;
    reg[kBSBPrefDebugLog]         = @NO;

    // Stats
    reg[kBSBPrefSkipCount]      = @(0);
    reg[kBSBPrefSavedSeconds]   = @(0.0);
    reg[kBPPPrefPurifiedCount]  = @(0);
    reg[kBPPPrefDMMergedCount]  = @(0);

    for (BSBCategoryInfo *cat in [BSBConfig allCategories]) {
        reg[[kBSBPrefCategoryPrefix stringByAppendingString:cat.key]] = @(cat.defaultPolicy);
    }

    [self.defaults registerDefaults:reg];

    if (![self.defaults stringForKey:kBSBPrefUserID].length) {
        NSString *uid = [[NSUUID UUID].UUIDString lowercaseString];
        [self.defaults setObject:uid forKey:kBSBPrefUserID];
    }
}

- (void)notifyChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:BSBConfigDidChangeNotification object:self];
    });
}

#pragma mark - SponsorBlock Properties

- (BOOL)enabled { return [self.defaults boolForKey:kBSBPrefEnabled]; }
- (void)setEnabled:(BOOL)enabled { [self.defaults setBool:enabled forKey:kBSBPrefEnabled]; [self notifyChange]; }

- (BOOL)showSkipToast { return [self.defaults boolForKey:kBSBPrefShowToast]; }
- (void)setShowSkipToast:(BOOL)showSkipToast { [self.defaults setBool:showSkipToast forKey:kBSBPrefShowToast]; [self notifyChange]; }

- (BOOL)showProgressBarMarkers { return [self.defaults boolForKey:kBSBPrefShowMarkers]; }
- (void)setShowProgressBarMarkers:(BOOL)showProgressBarMarkers { [self.defaults setBool:showProgressBarMarkers forKey:kBSBPrefShowMarkers]; [self notifyChange]; }

- (BOOL)skipOnSeekIntoMiddle { return [self.defaults boolForKey:kBSBPrefSkipOnSeek]; }
- (void)setSkipOnSeekIntoMiddle:(BOOL)skipOnSeekIntoMiddle { [self.defaults setBool:skipOnSeekIntoMiddle forKey:kBSBPrefSkipOnSeek]; [self notifyChange]; }

- (double)minSegmentDuration {
    double v = [self.defaults doubleForKey:kBSBPrefMinDuration];
    return v < 0.0 ? 0.0 : v;
}
- (void)setMinSegmentDuration:(double)minSegmentDuration {
    [self.defaults setDouble:MAX(0.0, minSegmentDuration) forKey:kBSBPrefMinDuration];
    [self notifyChange];
}

- (NSString *)serverURL {
    NSString *url = [self.defaults stringForKey:kBSBPrefServerURL];
    if (!url.length) return @"https://bsb.prts.cc";
    while ([url hasSuffix:@"/"]) url = [url substringToIndex:url.length - 1];
    return url;
}
- (void)setServerURL:(NSString *)serverURL {
    NSString *trimmed = [serverURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([trimmed hasSuffix:@"/"]) trimmed = [trimmed substringToIndex:trimmed.length - 1];
    if (trimmed.length > 0) {
        [self.defaults setObject:trimmed forKey:kBSBPrefServerURL];
        [self notifyChange];
    }
}

- (NSString *)userID {
    NSString *uid = [self.defaults stringForKey:kBSBPrefUserID];
    return uid.length ? uid : @"";
}
- (void)setUserID:(NSString *)userID {
    NSString *trimmed = [userID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length >= 30) {
        [self.defaults setObject:trimmed forKey:kBSBPrefUserID];
        [self notifyChange];
    }
}

- (NSArray<NSString *> *)whitelistedBVIDs {
    return [self.defaults stringArrayForKey:kBSBPrefWhitelistBVIDs] ?: @[];
}
- (void)setWhitelistedBVIDs:(NSArray<NSString *> *)whitelistedBVIDs {
    [self.defaults setObject:(whitelistedBVIDs ?: @[]) forKey:kBSBPrefWhitelistBVIDs];
    [self notifyChange];
}

#pragma mark - Purifier Properties

- (BOOL)purifierEnabled { return [self.defaults boolForKey:kBPPPrefPurifierEnabled]; }
- (void)setPurifierEnabled:(BOOL)purifierEnabled { [self.defaults setBool:purifierEnabled forKey:kBPPPrefPurifierEnabled]; [self notifyChange]; }

- (BOOL)purifySplashAds { return [self.defaults boolForKey:kBPPPrefPurifySplash]; }
- (void)setPurifySplashAds:(BOOL)purifySplashAds { [self.defaults setBool:purifySplashAds forKey:kBPPPrefPurifySplash]; [self notifyChange]; }

- (BOOL)purifyFeedAds { return [self.defaults boolForKey:kBPPPrefPurifyFeedAds]; }
- (void)setPurifyFeedAds:(BOOL)purifyFeedAds { [self.defaults setBool:purifyFeedAds forKey:kBPPPrefPurifyFeedAds]; [self notifyChange]; }

- (BOOL)purifyHideBigCards { return [self.defaults boolForKey:kBPPPrefHideBigCards]; }
- (void)setPurifyHideBigCards:(BOOL)purifyHideBigCards { [self.defaults setBool:purifyHideBigCards forKey:kBPPPrefHideBigCards]; [self notifyChange]; }

- (BOOL)purifyHideVerticalCards { return [self.defaults boolForKey:kBPPPrefHideVertical]; }
- (void)setPurifyHideVerticalCards:(BOOL)purifyHideVerticalCards { [self.defaults setBool:purifyHideVerticalCards forKey:kBPPPrefHideVertical]; [self notifyChange]; }

- (BOOL)purifyHidePublishTab { return [self.defaults boolForKey:kBPPPrefHidePublishTab]; }
- (void)setPurifyHidePublishTab:(BOOL)purifyHidePublishTab { [self.defaults setBool:purifyHidePublishTab forKey:kBPPPrefHidePublishTab]; [self notifyChange]; }

- (BOOL)purifyHideMallTab { return [self.defaults boolForKey:kBPPPrefHideMallTab]; }
- (void)setPurifyHideMallTab:(BOOL)purifyHideMallTab { [self.defaults setBool:purifyHideMallTab forKey:kBPPPrefHideMallTab]; [self notifyChange]; }

- (BOOL)purifyCleanShareURL { return [self.defaults boolForKey:kBPPPrefCleanShareURL]; }
- (void)setPurifyCleanShareURL:(BOOL)purifyCleanShareURL { [self.defaults setBool:purifyCleanShareURL forKey:kBPPPrefCleanShareURL]; [self notifyChange]; }

- (NSArray<NSString *> *)blockedKeywords {
    return [self.defaults stringArrayForKey:kBPPPrefBlockedKeywords] ?: @[];
}
- (void)setBlockedKeywords:(NSArray<NSString *> *)blockedKeywords {
    [self.defaults setObject:(blockedKeywords ?: @[]) forKey:kBPPPrefBlockedKeywords];
    [self notifyChange];
}

#pragma mark - Danmaku Merger Properties

- (BOOL)danmakuMergeEnabled { return [self.defaults boolForKey:kBPPPrefDMEnabled]; }
- (void)setDanmakuMergeEnabled:(BOOL)danmakuMergeEnabled { [self.defaults setBool:danmakuMergeEnabled forKey:kBPPPrefDMEnabled]; [self notifyChange]; }

- (double)danmakuMergeWindow {
    double v = [self.defaults doubleForKey:kBPPPrefDMWindow];
    return v >= 1.0 ? v : 15.0;
}
- (void)setDanmakuMergeWindow:(double)danmakuMergeWindow {
    [self.defaults setDouble:MAX(2.0, MIN(60.0, danmakuMergeWindow)) forKey:kBPPPrefDMWindow];
    [self notifyChange];
}

- (NSInteger)danmakuMinMergeCount {
    NSInteger v = [self.defaults integerForKey:kBPPPrefDMMinCount];
    return v >= 2 ? v : 2;
}
- (void)setDanmakuMinMergeCount:(NSInteger)danmakuMinMergeCount {
    [self.defaults setInteger:MAX(2, danmakuMinMergeCount) forKey:kBPPPrefDMMinCount];
    [self notifyChange];
}

- (BPPDanmakuBadgeStyle)danmakuBadgeStyle {
    return (BPPDanmakuBadgeStyle)[self.defaults integerForKey:kBPPPrefDMBadgeStyle];
}
- (void)setDanmakuBadgeStyle:(BPPDanmakuBadgeStyle)danmakuBadgeStyle {
    [self.defaults setInteger:danmakuBadgeStyle forKey:kBPPPrefDMBadgeStyle];
    [self notifyChange];
}

- (BOOL)danmakuFilterKeywords { return [self.defaults boolForKey:kBPPPrefDMFilterKeywords]; }
- (void)setDanmakuFilterKeywords:(BOOL)danmakuFilterKeywords { [self.defaults setBool:danmakuFilterKeywords forKey:kBPPPrefDMFilterKeywords]; [self notifyChange]; }

#pragma mark - Mine Page Purifier Properties

- (BOOL)minePurifyEnabled { return [self.defaults boolForKey:kBPPPrefMineEnabled]; }
- (void)setMinePurifyEnabled:(BOOL)minePurifyEnabled { [self.defaults setBool:minePurifyEnabled forKey:kBPPPrefMineEnabled]; [self notifyChange]; }

- (BOOL)mineHideVipBanner { return [self.defaults boolForKey:kBPPPrefMineVipBanner]; }
- (void)setMineHideVipBanner:(BOOL)mineHideVipBanner { [self.defaults setBool:mineHideVipBanner forKey:kBPPPrefMineVipBanner]; [self notifyChange]; }

- (BOOL)mineHideCreatorCenter { return [self.defaults boolForKey:kBPPPrefMineCreator]; }
- (void)setMineHideCreatorCenter:(BOOL)mineHideCreatorCenter { [self.defaults setBool:mineHideCreatorCenter forKey:kBPPPrefMineCreator]; [self notifyChange]; }

- (BOOL)mineHideActivityBanner { return [self.defaults boolForKey:kBPPPrefMineActivity]; }
- (void)setMineHideActivityBanner:(BOOL)mineHideActivityBanner { [self.defaults setBool:mineHideActivityBanner forKey:kBPPPrefMineActivity]; [self notifyChange]; }

- (BOOL)mineHideRecommendServices { return [self.defaults boolForKey:kBPPPrefMineRecommend]; }
- (void)setMineHideRecommendServices:(BOOL)mineHideRecommendServices { [self.defaults setBool:mineHideRecommendServices forKey:kBPPPrefMineRecommend]; [self notifyChange]; }

- (BOOL)mineHideMoreServices { return [self.defaults boolForKey:kBPPPrefMineMoreServices]; }
- (void)setMineHideMoreServices:(BOOL)mineHideMoreServices { [self.defaults setBool:mineHideMoreServices forKey:kBPPPrefMineMoreServices]; [self notifyChange]; }

#pragma mark - Video Downloader Properties

- (BOOL)showVideoDownloadButton { return [self.defaults boolForKey:kBPPPrefShowDownloadBtn]; }
- (void)setShowVideoDownloadButton:(BOOL)showVideoDownloadButton { [self.defaults setBool:showVideoDownloadButton forKey:kBPPPrefShowDownloadBtn]; [self notifyChange]; }

#pragma mark - Menu Entry, Floating Button & Debug Properties

- (BOOL)showFloatingButton { return [self.defaults boolForKey:kBSBPrefFloatingBtn]; }
- (void)setShowFloatingButton:(BOOL)showFloatingButton { [self.defaults setBool:showFloatingButton forKey:kBSBPrefFloatingBtn]; [self notifyChange]; }

- (BPPFloatingButtonStyle)floatingButtonStyle {
    return (BPPFloatingButtonStyle)[self.defaults integerForKey:kBPPPrefFloatingStyle];
}
- (void)setFloatingButtonStyle:(BPPFloatingButtonStyle)floatingButtonStyle {
    [self.defaults setInteger:floatingButtonStyle forKey:kBPPPrefFloatingStyle];
    [self notifyChange];
}

- (BOOL)floatingButtonAutoFade { return [self.defaults boolForKey:kBPPPrefFloatingAutoFade]; }
- (void)setFloatingButtonAutoFade:(BOOL)floatingButtonAutoFade { [self.defaults setBool:floatingButtonAutoFade forKey:kBPPPrefFloatingAutoFade]; [self notifyChange]; }

- (double)floatingButtonYRatio {
    double r = [self.defaults doubleForKey:kBPPPrefFloatingYRatio];
    return (r >= 0.08 && r <= 0.92) ? r : 0.45;
}
- (void)setFloatingButtonYRatio:(double)floatingButtonYRatio {
    double clamped = MAX(0.08, MIN(0.92, floatingButtonYRatio));
    [self.defaults setDouble:clamped forKey:kBPPPrefFloatingYRatio];
}

- (BOOL)enableGestureTrigger { return [self.defaults boolForKey:kBSBPrefGestureTrigger]; }
- (void)setEnableGestureTrigger:(BOOL)enableGestureTrigger { [self.defaults setBool:enableGestureTrigger forKey:kBSBPrefGestureTrigger]; [self notifyChange]; }

- (BOOL)enableSettingsInjection { return [self.defaults boolForKey:kBSBPrefInjectSettings]; }
- (void)setEnableSettingsInjection:(BOOL)enableSettingsInjection { [self.defaults setBool:enableSettingsInjection forKey:kBSBPrefInjectSettings]; [self notifyChange]; }

- (BOOL)enableDebugLog { return [self.defaults boolForKey:kBSBPrefDebugLog]; }
- (void)setEnableDebugLog:(BOOL)enableDebugLog { [self.defaults setBool:enableDebugLog forKey:kBSBPrefDebugLog]; [self notifyChange]; }

#pragma mark - Statistics

- (NSInteger)totalSkippedCount { return [self.defaults integerForKey:kBSBPrefSkipCount]; }
- (void)setTotalSkippedCount:(NSInteger)totalSkippedCount { [self.defaults setInteger:totalSkippedCount forKey:kBSBPrefSkipCount]; }

- (double)totalSavedSeconds { return [self.defaults doubleForKey:kBSBPrefSavedSeconds]; }
- (void)setTotalSavedSeconds:(double)totalSavedSeconds { [self.defaults setDouble:totalSavedSeconds forKey:kBSBPrefSavedSeconds]; }

- (NSInteger)totalPurifiedCount { return [self.defaults integerForKey:kBPPPrefPurifiedCount]; }
- (void)setTotalPurifiedCount:(NSInteger)totalPurifiedCount { [self.defaults setInteger:totalPurifiedCount forKey:kBPPPrefPurifiedCount]; }

- (NSInteger)totalMergedDanmakuCount { return [self.defaults integerForKey:kBPPPrefDMMergedCount]; }
- (void)setTotalMergedDanmakuCount:(NSInteger)totalMergedDanmakuCount { [self.defaults setInteger:totalMergedDanmakuCount forKey:kBPPPrefDMMergedCount]; }

- (void)recordSkipWithSavedSeconds:(double)seconds {
    if (seconds <= 0.0 || isnan(seconds) || isinf(seconds)) return;
    self.totalSkippedCount = self.totalSkippedCount + 1;
    self.totalSavedSeconds = self.totalSavedSeconds + seconds;
    [self notifyChange];
}

- (void)recordPurifiedCount:(NSInteger)delta {
    if (delta <= 0) return;
    self.totalPurifiedCount = self.totalPurifiedCount + delta;
}

- (void)recordMergedDanmakuCount:(NSInteger)delta {
    if (delta <= 0) return;
    self.totalMergedDanmakuCount = self.totalMergedDanmakuCount + delta;
}

- (void)resetStatistics {
    self.totalSkippedCount = 0;
    self.totalSavedSeconds = 0.0;
    self.totalPurifiedCount = 0;
    self.totalMergedDanmakuCount = 0;
    [self notifyChange];
}

#pragma mark - Category Policies & Reset

- (BSBActionPolicy)policyForCategory:(NSString *)categoryKey {
    if (!categoryKey.length) return BSBActionPolicyDisabled;
    NSString *prefKey = [kBSBPrefCategoryPrefix stringByAppendingString:categoryKey];
    NSInteger val = [self.defaults integerForKey:prefKey];
    if (val < BSBActionPolicyDisabled || val > BSBActionPolicyAutoSkip) {
        BSBCategoryInfo *info = [BSBConfig categoryInfoForKey:categoryKey];
        return info ? info.defaultPolicy : BSBActionPolicyDisabled;
    }
    return (BSBActionPolicy)val;
}

- (void)setPolicy:(BSBActionPolicy)policy forCategory:(NSString *)categoryKey {
    if (!categoryKey.length) return;
    NSString *prefKey = [kBSBPrefCategoryPrefix stringByAppendingString:categoryKey];
    [self.defaults setInteger:policy forKey:prefKey];
    [self notifyChange];
}

- (NSArray<NSString *> *)activeCategoryKeys {
    NSMutableArray<NSString *> *active = [NSMutableArray array];
    for (BSBCategoryInfo *cat in [BSBConfig allCategories]) {
        if ([self policyForCategory:cat.key] != BSBActionPolicyDisabled) {
            [active addObject:cat.key];
        }
    }
    return active;
}

- (void)resetToDefaults {
    NSDictionary *dict = [self.defaults dictionaryRepresentation];
    for (NSString *key in dict.allKeys) {
        if ([key hasPrefix:kBSBPrefPrefix] && ![key isEqualToString:kBSBPrefUserID]) {
            [self.defaults removeObjectForKey:key];
        }
    }
    [self registerDefaultValues];
    [self notifyChange];
}

- (void)updateServerNodesFromJSON:(NSData *)jsonData {
    if (!jsonData.length) return;
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&err];
    if (err || ![obj isKindOfClass:[NSDictionary class]]) return;

    NSArray *servers = obj[@"servers"];
    if (![servers isKindOfClass:[NSArray class]] || servers.count == 0) return;

    NSMutableArray<BSBServerNode *> *parsed = [NSMutableArray array];
    for (id item in servers) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSString *url = item[@"url"];
        if (![url isKindOfClass:[NSString class]] || ![url hasPrefix:@"https://"]) continue;
        while ([url hasSuffix:@"/"]) url = [url substringToIndex:url.length - 1];
        NSString *region = [item[@"region"] isKindOfClass:[NSString class]] ? item[@"region"] : @"Unknown";
        NSString *role   = [item[@"role"] isKindOfClass:[NSString class]] ? item[@"role"] : @"mirror";
        NSString *owner  = [item[@"owner"] isKindOfClass:[NSString class]] ? item[@"owner"] : @"Community";
        NSDictionary *provider = [item[@"provider"] isKindOfClass:[NSDictionary class]] ? item[@"provider"] : nil;
        NSString *providerName = [provider[@"name"] isKindOfClass:[NSString class]] ? provider[@"name"] : @"";

        BSBServerNode *node = [[BSBServerNode alloc] init];
        node.url = url;
        node.region = region;
        node.role = role;
        NSString *label = providerName.length ? providerName : owner;
        node.name = [NSString stringWithFormat:@"%@ (%@ · %@)",
                     [role isEqualToString:@"primary"] ? @"官方主节点" : label,
                     region,
                     [role isEqualToString:@"primary"] ? @"Primary" : @"Mirror"];
        [parsed addObject:node];
    }

    if (parsed.count > 0) {
        self.serverNodes = [parsed copy];
        [self notifyChange];
    }
}

@end
