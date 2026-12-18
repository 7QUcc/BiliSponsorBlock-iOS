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

    // Re:BilibiliSponsorBlock community official primary & verified mirrors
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
    reg[kBSBPrefEnabled]        = @YES;
    reg[kBSBPrefShowToast]      = @YES;
    reg[kBSBPrefShowMarkers]    = @YES;
    reg[kBSBPrefSkipOnSeek]     = @NO;
    reg[kBSBPrefFloatingBtn]    = @NO;
    reg[kBSBPrefGestureTrigger] = @YES;
    reg[kBSBPrefInjectSettings] = @YES;
    reg[kBSBPrefDebugLog]       = @NO;
    reg[kBSBPrefMinDuration]    = @(1.0);
    reg[kBSBPrefServerURL]      = @"https://bsb.prts.cc";
    reg[kBSBPrefSkipCount]      = @(0);
    reg[kBSBPrefSavedSeconds]   = @(0.0);
    reg[kBSBPrefWhitelistBVIDs] = @[];

    for (BSBCategoryInfo *cat in [BSBConfig allCategories]) {
        reg[[kBSBPrefCategoryPrefix stringByAppendingString:cat.key]] = @(cat.defaultPolicy);
    }

    [self.defaults registerDefaults:reg];

    // Generate a random 36-char anonymous UserID on first launch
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

#pragma mark - Properties

- (BOOL)enabled {
    return [self.defaults boolForKey:kBSBPrefEnabled];
}
- (void)setEnabled:(BOOL)enabled {
    [self.defaults setBool:enabled forKey:kBSBPrefEnabled];
    [self notifyChange];
}

- (BOOL)showSkipToast {
    return [self.defaults boolForKey:kBSBPrefShowToast];
}
- (void)setShowSkipToast:(BOOL)showSkipToast {
    [self.defaults setBool:showSkipToast forKey:kBSBPrefShowToast];
    [self notifyChange];
}

- (BOOL)showProgressBarMarkers {
    return [self.defaults boolForKey:kBSBPrefShowMarkers];
}
- (void)setShowProgressBarMarkers:(BOOL)showProgressBarMarkers {
    [self.defaults setBool:showProgressBarMarkers forKey:kBSBPrefShowMarkers];
    [self notifyChange];
}

- (BOOL)skipOnSeekIntoMiddle {
    return [self.defaults boolForKey:kBSBPrefSkipOnSeek];
}
- (void)setSkipOnSeekIntoMiddle:(BOOL)skipOnSeekIntoMiddle {
    [self.defaults setBool:skipOnSeekIntoMiddle forKey:kBSBPrefSkipOnSeek];
    [self notifyChange];
}

- (BOOL)showFloatingButton {
    return [self.defaults boolForKey:kBSBPrefFloatingBtn];
}
- (void)setShowFloatingButton:(BOOL)showFloatingButton {
    [self.defaults setBool:showFloatingButton forKey:kBSBPrefFloatingBtn];
    [self notifyChange];
}

- (BOOL)enableGestureTrigger {
    return [self.defaults boolForKey:kBSBPrefGestureTrigger];
}
- (void)setEnableGestureTrigger:(BOOL)enableGestureTrigger {
    [self.defaults setBool:enableGestureTrigger forKey:kBSBPrefGestureTrigger];
    [self notifyChange];
}

- (BOOL)enableSettingsInjection {
    return [self.defaults boolForKey:kBSBPrefInjectSettings];
}
- (void)setEnableSettingsInjection:(BOOL)enableSettingsInjection {
    [self.defaults setBool:enableSettingsInjection forKey:kBSBPrefInjectSettings];
    [self notifyChange];
}

- (BOOL)enableDebugLog {
    return [self.defaults boolForKey:kBSBPrefDebugLog];
}
- (void)setEnableDebugLog:(BOOL)enableDebugLog {
    [self.defaults setBool:enableDebugLog forKey:kBSBPrefDebugLog];
    [self notifyChange];
}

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
    while ([url hasSuffix:@"/"]) {
        url = [url substringToIndex:url.length - 1];
    }
    return url;
}
- (void)setServerURL:(NSString *)serverURL {
    NSString *trimmed = [serverURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([trimmed hasSuffix:@"/"]) {
        trimmed = [trimmed substringToIndex:trimmed.length - 1];
    }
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

- (NSInteger)totalSkippedCount {
    return [self.defaults integerForKey:kBSBPrefSkipCount];
}
- (void)setTotalSkippedCount:(NSInteger)totalSkippedCount {
    [self.defaults setInteger:totalSkippedCount forKey:kBSBPrefSkipCount];
}

- (double)totalSavedSeconds {
    return [self.defaults doubleForKey:kBSBPrefSavedSeconds];
}
- (void)setTotalSavedSeconds:(double)totalSavedSeconds {
    [self.defaults setDouble:totalSavedSeconds forKey:kBSBPrefSavedSeconds];
}

- (NSArray<NSString *> *)whitelistedBVIDs {
    NSArray *arr = [self.defaults stringArrayForKey:kBSBPrefWhitelistBVIDs];
    return arr ?: @[];
}
- (void)setWhitelistedBVIDs:(NSArray<NSString *> *)whitelistedBVIDs {
    [self.defaults setObject:(whitelistedBVIDs ?: @[]) forKey:kBSBPrefWhitelistBVIDs];
    [self notifyChange];
}

#pragma mark - Category Policies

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

#pragma mark - Stats & Reset

- (void)recordSkipWithSavedSeconds:(double)seconds {
    if (seconds <= 0.0 || isnan(seconds) || isinf(seconds)) return;
    self.totalSkippedCount = self.totalSkippedCount + 1;
    self.totalSavedSeconds = self.totalSavedSeconds + seconds;
    [self notifyChange];
}

- (void)resetStatistics {
    self.totalSkippedCount = 0;
    self.totalSavedSeconds = 0.0;
    [self notifyChange];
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
        while ([url hasSuffix:@"/"]) {
            url = [url substringToIndex:url.length - 1];
        }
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
