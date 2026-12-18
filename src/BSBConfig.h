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

// 3. Danmaku Merger (弹幕防刷屏合并 · Pakku)
@property (nonatomic, assign) BOOL danmakuMergeEnabled;
@property (nonatomic, assign) double danmakuMergeWindow;       // seconds (default 15.0)
@property (nonatomic, assign) NSInteger danmakuMinMergeCount;  // min count to display badge (default 2)
@property (nonatomic, assign) BPPDanmakuBadgeStyle danmakuBadgeStyle;
@property (nonatomic, assign) BOOL danmakuFilterKeywords;

// 4. Liquid Glass (液态玻璃外观)
@property (nonatomic, assign) BOOL liquidGlassEnabled;
@property (nonatomic, assign) BOOL liquidGlassNativeExperiment;
@property (nonatomic, assign) NSInteger liquidGlassStyle; // 0 = regular, 1 = clear

// 5. Menu Entry & Debug
@property (nonatomic, assign) BOOL showFloatingButton;
@property (nonatomic, assign) BOOL enableGestureTrigger;
@property (nonatomic, assign) BOOL enableSettingsInjection;
@property (nonatomic, assign) BOOL enableDebugLog;

// 5. Statistics
@property (nonatomic, assign) NSInteger totalSkippedCount;
@property (nonatomic, assign) double totalSavedSeconds;
@property (nonatomic, assign) NSInteger totalPurifiedCount;
@property (nonatomic, assign) NSInteger totalMergedDanmakuCount;

// Category & Style helpers
+ (NSArray<BSBCategoryInfo *> *)allCategories;
+ (nullable BSBCategoryInfo *)categoryInfoForKey:(NSString *)key;
+ (NSString *)policyDisplayName:(BSBActionPolicy)policy;
+ (NSString *)badgeStyleDisplayName:(BPPDanmakuBadgeStyle)style;
- (NSString *)formatDanmaku:(NSString *)text withMergedCount:(NSInteger)count;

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
