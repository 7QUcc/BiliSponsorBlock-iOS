#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BSBActionPolicy) {
    BSBActionPolicyDisabled   = 0, // 禁用
    BSBActionPolicyShowOnly   = 1, // 仅进度条标色
    BSBActionPolicyManualSkip = 2, // 手动跳过提示
    BSBActionPolicySkipOnce   = 3, // 仅跳过一次
    BSBActionPolicyAutoSkip   = 4  // 总是自动跳过
};

typedef NS_ENUM(NSInteger, BPPDanmakuBadgeStyle) {
    BPPDanmakuBadgeStyleTimes   = 0, // 哈哈哈 ×12
    BPPDanmakuBadgeStyleBracket = 1, // 哈哈哈 [×12]
    BPPDanmakuBadgeStyleParen   = 2  // 哈哈哈 (12)
};

typedef NS_ENUM(NSInteger, BPPFloatingButtonStyle) {
    BPPFloatingButtonStyleGlassIcon = 0, // 毛玻璃圆钮（自适应浅色/深色）
    BPPFloatingButtonStyleEdgePill  = 1, // 极简侧边细条（几乎无感）
    BPPFloatingButtonStyleDarkGlass = 2  // 暗夜磨砂圆钮
};

FOUNDATION_EXPORT NSString *const BSBConfigDidChangeNotification;

@interface BSBServerNode : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy) NSString *region;
@property (nonatomic, copy) NSString *role;
@end

@interface BSBCategoryInfo : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *detailText;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, assign) BSBActionPolicy defaultPolicy;
@end

@interface BSBConfig : NSObject

+ (instancetype)sharedConfig;

// 1. SponsorBlock (空降助手)
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showSkipToast;
@property (nonatomic, assign) BOOL showProgressBarMarkers;
@property (nonatomic, assign) BOOL skipOnSeekIntoMiddle;
@property (nonatomic, assign) double minSegmentDuration;
@property (nonatomic, copy) NSString *serverURL;
@property (nonatomic, copy) NSArray<BSBServerNode *> *serverNodes;
@property (nonatomic, copy) NSString *userID;
@property (nonatomic, copy) NSArray<NSString *> *whitelistedBVIDs;

// 2. Purifier (净化神器)
@property (nonatomic, assign) BOOL purifierEnabled;
@property (nonatomic, assign) BOOL purifySplashAds;
@property (nonatomic, assign) BOOL purifyFeedAds;
@property (nonatomic, assign) BOOL purifyHideBigCards;
@property (nonatomic, assign) BOOL purifyHideVerticalCards;
@property (nonatomic, assign) BOOL purifyHidePublishTab;
@property (nonatomic, assign) BOOL purifyHideMallTab;
@property (nonatomic, assign) BOOL purifyCleanShareURL;
@property (nonatomic, copy) NSArray<NSString *> *blockedKeywords;

// 2b. Mine Page ("我的") Granular Purification
@property (nonatomic, assign) BOOL minePurifyEnabled;
@property (nonatomic, assign) BOOL mineHideVipBanner;
@property (nonatomic, assign) BOOL mineHideCreatorCenter;
@property (nonatomic, assign) BOOL mineHideActivityBanner;
@property (nonatomic, assign) BOOL mineHideRecommendServices;
@property (nonatomic, assign) BOOL mineHideMoreServices;

// 3. Danmaku Merger (弹幕防刷屏合并 · Pakku)
@property (nonatomic, assign) BOOL danmakuMergeEnabled;
@property (nonatomic, assign) double danmakuMergeWindow;       // seconds (default 15.0)
@property (nonatomic, assign) NSInteger danmakuMinMergeCount;  // min count to display badge (default 2)
@property (nonatomic, assign) BPPDanmakuBadgeStyle danmakuBadgeStyle;
@property (nonatomic, assign) BOOL danmakuFilterKeywords;

// 4. Video Downloader (视频下载)
@property (nonatomic, assign) BOOL showVideoDownloadButton;

// 5. Menu Entry, Floating Button & Debug
@property (nonatomic, assign) BOOL showFloatingButton;
@property (nonatomic, assign) BPPFloatingButtonStyle floatingButtonStyle;
@property (nonatomic, assign) BOOL floatingButtonAutoFade;
@property (nonatomic, assign) double floatingButtonYRatio;
@property (nonatomic, assign) BOOL enableGestureTrigger;
@property (nonatomic, assign) BOOL enableSettingsInjection;
@property (nonatomic, assign) BOOL enableDebugLog;

// 6. Statistics
@property (nonatomic, assign) NSInteger totalSkippedCount;
@property (nonatomic, assign) double totalSavedSeconds;
@property (nonatomic, assign) NSInteger totalPurifiedCount;
@property (nonatomic, assign) NSInteger totalMergedDanmakuCount;

// Category & Style helpers
+ (NSArray<BSBCategoryInfo *> *)allCategories;
+ (nullable BSBCategoryInfo *)categoryInfoForKey:(NSString *)key;
+ (NSString *)policyDisplayName:(BSBActionPolicy)policy;
+ (NSString *)badgeStyleDisplayName:(BPPDanmakuBadgeStyle)style;
+ (NSString *)floatingStyleDisplayName:(BPPFloatingButtonStyle)style;
- (NSString *)formatDanmaku:(NSString *)text withMergedCount:(NSInteger)count;
- (NSInteger)enabledMinePurifyOptionCount;

- (BSBActionPolicy)policyForCategory:(NSString *)categoryKey;
- (void)setPolicy:(BSBActionPolicy)policy forCategory:(NSString *)categoryKey;
- (NSArray<NSString *> *)activeCategoryKeys;

- (void)recordSkipWithSavedSeconds:(double)seconds;
- (void)recordPurifiedCount:(NSInteger)delta;
- (void)recordMergedDanmakuCount:(NSInteger)delta;
- (void)resetStatistics;
- (void)resetToDefaults;
- (void)updateServerNodesFromJSON:(NSData *)jsonData;

@end

NS_ASSUME_NONNULL_END
