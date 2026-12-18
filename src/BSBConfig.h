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

// Master switches
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showSkipToast;
@property (nonatomic, assign) BOOL showProgressBarMarkers;
@property (nonatomic, assign) BOOL skipOnSeekIntoMiddle;
@property (nonatomic, assign) BOOL showFloatingButton;
@property (nonatomic, assign) BOOL enableGestureTrigger;
@property (nonatomic, assign) BOOL enableSettingsInjection;
@property (nonatomic, assign) BOOL enableDebugLog;
@property (nonatomic, assign) double minSegmentDuration;

// Server configuration
@property (nonatomic, copy) NSString *serverURL;
@property (nonatomic, copy) NSArray<BSBServerNode *> *serverNodes;

// Anonymous user ID (for future vote/submit compatibility, kept local by default)
@property (nonatomic, copy) NSString *userID;

// Statistics
@property (nonatomic, assign) NSInteger totalSkippedCount;
@property (nonatomic, assign) double totalSavedSeconds;

// Whitelisted UP/BV IDs (comma/newline separated or array)
@property (nonatomic, copy) NSArray<NSString *> *whitelistedBVIDs;

// Category definitions & policies
+ (NSArray<BSBCategoryInfo *> *)allCategories;
+ (nullable BSBCategoryInfo *)categoryInfoForKey:(NSString *)key;
+ (NSString *)policyDisplayName:(BSBActionPolicy)policy;

- (BSBActionPolicy)policyForCategory:(NSString *)categoryKey;
- (void)setPolicy:(BSBActionPolicy)policy forCategory:(NSString *)categoryKey;
- (NSArray<NSString *> *)activeCategoryKeys;

- (void)recordSkipWithSavedSeconds:(double)seconds;
- (void)resetStatistics;
- (void)resetToDefaults;
- (void)updateServerNodesFromJSON:(NSData *)jsonData;

@end

NS_ASSUME_NONNULL_END
