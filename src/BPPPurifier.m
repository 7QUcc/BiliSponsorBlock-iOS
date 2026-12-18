#import "BPPPurifier.h"
#import "BSBBvidConverter.h"
#import "BSBConfig.h"
#import "BSBCoreC.h"
#import "BSBPlayerBridge.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static IMP gOrig_NSJSONSerialization_parse = NULL;
static IMP gOrig_UIPasteboard_setString    = NULL;
static IMP gOrig_UIPasteboard_setURL       = NULL;
static IMP gOrig_UIActivityVC_init         = NULL;
static IMP gOrig_UITabBarVC_setVCs         = NULL;

static NSMutableDictionary<NSString *, NSValue *> *gSplashOrigMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

#pragma mark - Ad & Keyword Predicates

static BOOL BPPContainsBlockedKeyword(NSString * _Nullable text, NSArray<NSString *> *keywords) {
    if (![text isKindOfClass:[NSString class]] || !text.length || keywords.count == 0) return NO;
    NSString *lower = text.lowercaseString;
    for (NSString *kw in keywords) {
        if (kw.length > 0 && [lower containsString:kw.lowercaseString]) {
            return YES;
        }
    }
    return NO;
}

static BOOL BPPIsFullWidthCard(NSDictionary *item) {
    if (![item isKindOfClass:[NSDictionary class]]) return NO;
    NSString *cardType = [item[@"card_type"] isKindOfClass:[NSString class]] ? item[@"card_type"] : @"";
    NSString *cardGoto = [item[@"card_goto"] isKindOfClass:[NSString class]] ? item[@"card_goto"] : @"";
    if ([cardType hasPrefix:@"large_cover"] ||
        [cardType hasPrefix:@"one_pic"] ||
        [cardType hasPrefix:@"banner"] ||
        [cardType hasPrefix:@"three_item"] ||
        [cardType hasPrefix:@"cm_"] ||
        [cardGoto isEqualToString:@"banner"]) {
        return YES;
    }
    return NO;
}

static BOOL BPPIsFeedAdItem(NSDictionary *item, BSBConfig *cfg) {
    if (![item isKindOfClass:[NSDictionary class]]) return NO;

    NSString *cardGoto = [item[@"card_goto"] isKindOfClass:[NSString class]] ? item[@"card_goto"] : @"";
    NSString *gotoVal  = [item[@"goto"] isKindOfClass:[NSString class]] ? item[@"goto"] : @"";
    NSString *cardType = [item[@"card_type"] isKindOfClass:[NSString class]] ? item[@"card_type"] : @"";

    if (cfg.purifyFeedAds) {
        id isAd = item[@"is_ad"];
        if ([isAd isKindOfClass:[NSNumber class]] && [isAd boolValue]) return YES;

        id isAdLoc = item[@"is_ad_loc"];
        if ([isAdLoc isKindOfClass:[NSNumber class]] && [isAdLoc boolValue]) return YES;

        id adInfo = item[@"ad_info"];
        if ([adInfo isKindOfClass:[NSDictionary class]] && [(NSDictionary *)adInfo count] > 0) return YES;

        if ([gotoVal hasPrefix:@"ad_"] || [cardGoto hasPrefix:@"ad_"] ||
            [cardType containsString:@"cm_v2"] || [cardType isEqualToString:@"cm_v1"] ||
            [cardGoto isEqualToString:@"banner"]) {
            return YES;
        }
    }

    if (cfg.purifyHideBigCards) {
        // Remove full-width auto-playing rectangular cards in 2-column home feed
        if ([cardType hasPrefix:@"large_cover"] || [cardType hasPrefix:@"one_pic"] ||
            [cardType hasPrefix:@"banner"]) {
            return YES;
        }
    }

    if (cfg.purifyHideVerticalCards) {
        if ([gotoVal isEqualToString:@"vertical_av"] || [cardGoto isEqualToString:@"vertical_av"] ||
            [gotoVal isEqualToString:@"live"] || [cardGoto isEqualToString:@"live"]) {
            return YES;
        }
    }

    NSArray<NSString *> *keywords = cfg.blockedKeywords;
    if (keywords.count > 0) {
        NSString *title = [item[@"title"] isKindOfClass:[NSString class]] ? item[@"title"] : nil;
        NSString *desc  = [item[@"desc"] isKindOfClass:[NSString class]] ? item[@"desc"] : nil;
        if (BPPContainsBlockedKeyword(title, keywords) || BPPContainsBlockedKeyword(desc, keywords)) {
            return YES;
        }
    }

    return NO;
}

static NSArray *BPPBalanceTwoColumnItems(NSArray *items) {
    if (items.count < 2) return items;

    // Only apply 2-column grid balancing when this array looks like a home feed
    // (contains small_cover_* 2-column cards).
    BOOL hasSmallCover = NO;
    for (id elem in items) {
        if ([elem isKindOfClass:[NSDictionary class]]) {
            NSString *ct = elem[@"card_type"];
            if ([ct isKindOfClass:[NSString class]] && [ct hasPrefix:@"small_cover"]) {
                hasSmallCover = YES;
                break;
            }
        }
    }
    if (!hasSmallCover) return items;

    size_t n = items.count;
    bool *isFull = (bool *)calloc(n, sizeof(bool));
    bool *keep   = (bool *)calloc(n, sizeof(bool));
    if (!isFull || !keep) {
        free(isFull);
        free(keep);
        return items;
    }

    for (size_t i = 0; i < n; i++) {
        id elem = items[i];
        isFull[i] = [elem isKindOfClass:[NSDictionary class]] ? BPPIsFullWidthCard((NSDictionary *)elem) : true;
    }

    size_t trimmed = bpp_balance_two_column_grid(isFull, n, keep);
    NSArray *result = items;
    if (trimmed > 0) {
        NSMutableArray *balanced = [NSMutableArray arrayWithCapacity:n - trimmed];
        for (size_t i = 0; i < n; i++) {
            if (keep[i]) [balanced addObject:items[i]];
        }
        result = balanced;
    }

    free(isFull);
    free(keep);
    return result;
}

static BOOL BPPIsBlockedTabDict(NSDictionary *tab, BSBConfig *cfg) {
    if (![tab isKindOfClass:[NSDictionary class]]) return NO;
    NSString *tabId = [tab[@"tab_id"] isKindOfClass:[NSString class]] ? [tab[@"tab_id"] lowercaseString] : @"";
    NSString *uri   = [tab[@"uri"] isKindOfClass:[NSString class]] ? [tab[@"uri"] lowercaseString] : @"";
    NSString *name  = [tab[@"name"] isKindOfClass:[NSString class]] ? tab[@"name"] : @"";

    if (cfg.purifyHidePublishTab) {
        if ([tabId containsString:@"publish"] ||
            [tabId containsString:@"post"] ||
            [tabId containsString:@"uper"] ||
            [tabId containsString:@"upload"] ||
            [uri containsString:@"uper"] ||
            [uri containsString:@"upper"] ||
            [uri containsString:@"publish"] ||
            [uri containsString:@"add_archive"] ||
            [name isEqualToString:@"发布"] ||
            [name isEqualToString:@"投稿"]) {
            return YES;
        }
    }
    if (cfg.purifyHideMallTab) {
        if ([tabId containsString:@"mall"] ||
            [tabId containsString:@"shop"] ||
            [uri containsString:@"mall"] ||
            [name containsString:@"会员购"] ||
            [name isEqualToString:@"商城"]) {
            return YES;
        }
    }
    return NO;
}

static BOOL BPPMineSectionHasProtectedItem(NSDictionary *section) {
    NSArray *items = [section[@"items"] isKindOfClass:[NSArray class]] ? section[@"items"] : nil;
    for (id item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSString *title = [item[@"title"] isKindOfClass:[NSString class]] ? item[@"title"] : @"";
        NSString *uri   = [item[@"uri"] isKindOfClass:[NSString class]] ? item[@"uri"] : @"";
        if (bpp_is_mine_protected_item(title.UTF8String, uri.UTF8String)) {
            return YES;
        }
    }
    return NO;
}

static NSMutableDictionary *BPPPurifyMinePayload(NSDictionary *dict, NSMutableDictionary *mutDict, BSBConfig *cfg, NSInteger *removedOut) {
    if (!cfg.minePurifyEnabled) return mutDict;

    BOOL looksLikeMine =
        [dict[@"sections_v2"] isKindOfClass:[NSArray class]] ||
        (dict[@"mid"] != nil &&
         (dict[@"vip_section_v2"] != nil ||
          dict[@"vip_section"] != nil ||
          dict[@"modular_vip_section"] != nil ||
          dict[@"live_tip"] != nil));
    if (!looksLikeMine) return mutDict;

    NSInteger removed = 0;

    // 1. Hide VIP promotion banner card ("我的大会员 / 大会员中心")
    if (cfg.mineHideVipBanner) {
        NSArray<NSString *> *vipKeys = @[@"vip_section", @"vip_section_v2", @"modular_vip_section", @"vip_section_right", @"vip_type_banner"];
        for (NSString *k in vipKeys) {
            if (dict[k] != nil && dict[k] != [NSNull null]) {
                mutDict = mutDict ?: [dict mutableCopy];
                [mutDict removeObjectForKey:k];
                removed++;
            }
        }
    }

    // 2. Hide top-level activity / annual report / promo tip banners
    if (cfg.mineHideActivityBanner) {
        NSArray<NSString *> *bannerKeys = @[@"live_tip", @"answer", @"rework_v1", @"mall_home", @"tips", @"banner", @"banners", @"activity_banner"];
        for (NSString *k in bannerKeys) {
            if (dict[k] != nil && dict[k] != [NSNull null]) {
                mutDict = mutDict ?: [dict mutableCopy];
                [mutDict removeObjectForKey:k];
                removed++;
            }
        }
    }

    // 3. Hide creator prompts at top level if requested
    if (cfg.mineHideCreatorCenter) {
        if (dict[@"be_up_title"] != nil) {
            mutDict = mutDict ?: [dict mutableCopy];
            [mutDict removeObjectForKey:@"be_up_title"];
            removed++;
        }
    }

    // 4. Granularly filter `sections_v2` (创作中心, 活动条, 我的服务, 更多服务)
    NSArray *sections = [dict[@"sections_v2"] isKindOfClass:[NSArray class]] ? dict[@"sections_v2"] : nil;
    if (sections.count > 0) {
        NSMutableArray *newSections = [NSMutableArray arrayWithCapacity:sections.count];
        BOOL sectionsChanged = NO;

        for (id secObj in sections) {
            if (![secObj isKindOfClass:[NSDictionary class]]) {
                [newSections addObject:secObj];
                continue;
            }
            NSDictionary *sec = (NSDictionary *)secObj;
            NSString *secTitle = [sec[@"title"] isKindOfClass:[NSString class]] ? sec[@"title"] : @"";
            NSDictionary *btnDict = [sec[@"button"] isKindOfClass:[NSDictionary class]] ? sec[@"button"] : nil;
            NSString *btnText = [btnDict[@"text"] isKindOfClass:[NSString class]] ? btnDict[@"text"] : @"";
            NSInteger secStyle = [sec[@"style"] isKindOfClass:[NSNumber class]] ? [sec[@"style"] integerValue] : 0;

            BOOL isCreatorSec =
                bpp_is_mine_creator_section(secTitle.UTF8String) ||
                [btnText containsString:@"发布"] ||
                [btnText containsString:@"投稿"] ||
                [sec[@"up_title"] isKindOfClass:[NSString class]];

            if (cfg.mineHideCreatorCenter && isCreatorSec && !BPPMineSectionHasProtectedItem(sec)) {
                sectionsChanged = YES;
                removed++;
                continue;
            }

            // Activity / annual-report single-row promo banner sections
            if (cfg.mineHideActivityBanner && !BPPMineSectionHasProtectedItem(sec)) {
                NSString *secText = [NSString stringWithFormat:@"%@ %@", secTitle, btnText];
                if ([secText containsString:@"年度报告"] ||
                    [secText containsString:@"年报"] ||
                    [secText containsString:@"点击前往"] ||
                    (secStyle == 2 && secTitle.length == 0 && !isCreatorSec)) {
                    sectionsChanged = YES;
                    removed++;
                    continue;
                }
            }

            NSArray *items = [sec[@"items"] isKindOfClass:[NSArray class]] ? sec[@"items"] : nil;
            if (!items || items.count == 0) {
                [newSections addObject:sec];
                continue;
            }

            NSMutableArray *keptItems = [NSMutableArray arrayWithCapacity:items.count];
            BOOL itemsChanged = NO;

            for (id itemObj in items) {
                if (![itemObj isKindOfClass:[NSDictionary class]]) {
                    [keptItems addObject:itemObj];
                    continue;
                }
                NSDictionary *item = (NSDictionary *)itemObj;
                NSString *title = [item[@"title"] isKindOfClass:[NSString class]] ? item[@"title"] : @"";
                NSString *uri   = [item[@"uri"] isKindOfClass:[NSString class]] ? item[@"uri"] : @"";

                BPPMineItemCategory cat = bpp_classify_mine_item(title.UTF8String, uri.UTF8String, secTitle.UTF8String);
                BOOL drop = NO;
                switch (cat) {
                    case BPP_MINE_ITEM_KEEP:
                        drop = NO;
                        break;
                    case BPP_MINE_ITEM_CREATOR:
                        drop = cfg.mineHideCreatorCenter;
                        break;
                    case BPP_MINE_ITEM_ACTIVITY:
                        drop = cfg.mineHideActivityBanner;
                        break;
                    case BPP_MINE_ITEM_RECOMMEND:
                        drop = cfg.mineHideRecommendServices;
                        break;
                    case BPP_MINE_ITEM_MORE_EXTRA:
                        drop = cfg.mineHideMoreServices;
                        break;
                }

                if (drop) {
                    itemsChanged = YES;
                    removed++;
                } else {
                    [keptItems addObject:item];
                }
            }

            if (itemsChanged) {
                sectionsChanged = YES;
                if (keptItems.count > 0) {
                    NSMutableDictionary *mutSec = [sec mutableCopy];
                    mutSec[@"items"] = keptItems;
                    if (cfg.mineHideCreatorCenter && btnDict) {
                        [mutSec removeObjectForKey:@"button"];
                    }
                    [newSections addObject:mutSec];
                }
                // Drop completely empty sections so no orphan section headers remain
            } else {
                [newSections addObject:sec];
            }
        }

        if (sectionsChanged) {
            mutDict = mutDict ?: [dict mutableCopy];
            mutDict[@"sections_v2"] = newSections;
        }
    }

    if (removed > 0 && removedOut) {
        *removedOut += removed;
    }
    return mutDict;
}

static id BPPPurifyJSONObject(id obj, BSBConfig *cfg, NSInteger *removedCountOut, NSInteger depth) {
    if (!obj || depth > 4) return obj;
    if (![obj isKindOfClass:[NSDictionary class]]) return obj;

    NSDictionary *dict = (NSDictionary *)obj;
    // Fast-path: only touch dictionaries that look like Bilibili API envelopes
    id codeObj = dict[@"code"];
    id dataObj = dict[@"data"];
    if (depth == 0 && !(codeObj != nil && [dataObj isKindOfClass:[NSDictionary class]])) {
        return obj;
    }

    if (depth == 0 && [dataObj isKindOfClass:[NSDictionary class]]) {
        NSInteger subRemoved = 0;
        id newData = BPPPurifyJSONObject(dataObj, cfg, &subRemoved, depth + 1);
        if ((subRemoved > 0 || newData != dataObj) && newData != nil) {
            NSMutableDictionary *mut = [dict mutableCopy];
            mut[@"data"] = newData;
            if (removedCountOut) *removedCountOut += subRemoved;
            return mut;
        }
        return obj;
    }

    // Inside `data` dictionary: check splash, feed items, relates, bottom tabs, mine page
    NSMutableDictionary *mutDict = nil;
    NSInteger removed = 0;

    // 1. Splash screen payload
    if (cfg.purifySplashAds && (dict[@"max_time"] != nil || dict[@"min_interval"] != nil || dict[@"pull_interval"] != nil)) {
        if ([dict[@"list"] isKindOfClass:[NSArray class]] && [(NSArray *)dict[@"list"] count] > 0) {
            mutDict = mutDict ?: [dict mutableCopy];
            removed += (NSInteger)[(NSArray *)dict[@"list"] count];
            mutDict[@"list"] = @[];
        }
        if ([dict[@"show"] isKindOfClass:[NSArray class]] && [(NSArray *)dict[@"show"] count] > 0) {
            mutDict = mutDict ?: [dict mutableCopy];
            removed += (NSInteger)[(NSArray *)dict[@"show"] count];
            mutDict[@"show"] = @[];
        }
    }

    // 2. Feed / Recommend / Detail Relates arrays
    NSArray<NSString *> *listKeys = @[@"items", @"relates", @"result"];
    for (NSString *key in listKeys) {
        id val = dict[key];
        if (![val isKindOfClass:[NSArray class]]) continue;
        NSArray *arr = (NSArray *)val;
        if (arr.count == 0) continue;

        NSMutableArray *filtered = nil;
        for (NSUInteger i = 0; i < arr.count; i++) {
            id elem = arr[i];
            if ([elem isKindOfClass:[NSDictionary class]] && BPPIsFeedAdItem((NSDictionary *)elem, cfg)) {
                if (!filtered) {
                    filtered = [[arr subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                }
                removed++;
            } else if (filtered) {
                [filtered addObject:elem];
            }
        }

        NSArray *working = filtered ?: arr;
        // Rebalance 2-column home feed `items` so ad removal never leaves a half-empty row
        if ([key isEqualToString:@"items"]) {
            NSArray *balanced = BPPBalanceTwoColumnItems(working);
            if (balanced != working || filtered != nil) {
                mutDict = mutDict ?: [dict mutableCopy];
                mutDict[key] = balanced;
            }
        } else if (filtered) {
            mutDict = mutDict ?: [dict mutableCopy];
            mutDict[key] = filtered;
        }
    }

    // 3. Bottom TabBar config ("bottom" array in /x/resource/show/tab/v2)
    if ((cfg.purifyHidePublishTab || cfg.purifyHideMallTab) && [dict[@"bottom"] isKindOfClass:[NSArray class]]) {
        NSArray *tabs = (NSArray *)dict[@"bottom"];
        NSMutableArray *filteredTabs = nil;
        for (NSUInteger i = 0; i < tabs.count; i++) {
            id tab = tabs[i];
            if ([tab isKindOfClass:[NSDictionary class]] && BPPIsBlockedTabDict((NSDictionary *)tab, cfg)) {
                if (!filteredTabs) {
                    filteredTabs = [[tabs subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                }
                removed++;
            } else if (filteredTabs) {
                [filteredTabs addObject:tab];
            }
        }
        if (filteredTabs && filteredTabs.count >= 2) {
            mutDict = mutDict ?: [dict mutableCopy];
            mutDict[@"bottom"] = filteredTabs;
        }
    }

    // 4. Mine page ("/x/v2/account/mine") granular purification
    mutDict = BPPPurifyMinePayload(dict, mutDict, cfg, &removed);

    if (removed > 0 && mutDict) {
        if (removedCountOut) *removedCountOut += removed;
        return mutDict;
    }
    return obj;
}

#pragma mark - Hook Trampolines

static void BPPSniffVideoDetailJSON(NSDictionary *dict) {
    id dataObj = dict[@"data"];
    if (![dataObj isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *d = (NSDictionary *)dataObj;

    // Only match single-video detail payloads (has cid/pages/dimension, NOT a multi-item feed list)
    if (d[@"items"] != nil) return;

    NSString *bvid = [d[@"bvid"] isKindOfClass:[NSString class]] ? d[@"bvid"] : nil;
    if (![BSBBvidConverter isValidBVID:bvid]) {
        id aidObj = d[@"aid"];
        if ([aidObj isKindOfClass:[NSNumber class]] && (d[@"cid"] != nil || d[@"pages"] != nil)) {
            uint64_t aid = [(NSNumber *)aidObj unsignedLongLongValue];
            if (aid > 0) bvid = [BSBBvidConverter bvidFromAID:aid];
        }
    }
    if (![BSBBvidConverter isValidBVID:bvid]) return;

    NSString *cidStr = nil;
    if ([d[@"cid"] isKindOfClass:[NSNumber class]]) {
        cidStr = [(NSNumber *)d[@"cid"] stringValue];
    } else if ([d[@"pages"] isKindOfClass:[NSArray class]]) {
        NSDictionary *first = [(NSArray *)d[@"pages"] firstObject];
        if ([first isKindOfClass:[NSDictionary class]] && [first[@"cid"] isKindOfClass:[NSNumber class]]) {
            cidStr = [(NSNumber *)first[@"cid"] stringValue];
        }
    }
    if (cidStr.length > 0 || d[@"pages"] != nil || d[@"dimension"] != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[BSBPlayerBridge sharedBridge] updateDetectedBVID:bvid cid:cidStr source:@"JSON"];
        });
    }
}

static id BPP_NSJSONSerialization_parse(id self, SEL _cmd, NSData *data, NSJSONReadingOptions opt, NSError **error) {
    id (*orig)(id, SEL, NSData *, NSJSONReadingOptions, NSError **) =
        (id (*)(id, SEL, NSData *, NSJSONReadingOptions, NSError **))gOrig_NSJSONSerialization_parse;
    id result = orig(self, _cmd, data, opt, error);
    if (!result) return nil;

    // Avoid infinite recursion or overhead on non-dictionary payloads
    if (![result isKindOfClass:[NSDictionary class]]) return result;

    BPPSniffVideoDetailJSON((NSDictionary *)result);

    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (!cfg.purifierEnabled) return result;

    NSInteger removed = 0;
    id purified = BPPPurifyJSONObject(result, cfg, &removed, 0);
    if (removed > 0) {
        [cfg recordPurifiedCount:removed];
    }
    return purified;
}

static void BPP_UIPasteboard_setString(id self, SEL _cmd, NSString *string) {
    NSString *finalStr = string;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.purifierEnabled && cfg.purifyCleanShareURL && [string isKindOfClass:[NSString class]]) {
        NSString *cleaned = [BPPPurifier cleanShareString:string];
        if (![cleaned isEqualToString:string]) {
            finalStr = cleaned;
            [cfg recordPurifiedCount:1];
        }
    }
    void (*orig)(id, SEL, NSString *) = (void (*)(id, SEL, NSString *))gOrig_UIPasteboard_setString;
    orig(self, _cmd, finalStr);
}

static void BPP_UIPasteboard_setURL(id self, SEL _cmd, NSURL *url) {
    NSURL *finalURL = url;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.purifierEnabled && cfg.purifyCleanShareURL && [url isKindOfClass:[NSURL class]] && url.absoluteString.length > 0) {
        char cleaned[2048] = {0};
        if (bpp_clean_bilibili_url(url.absoluteString.UTF8String, cleaned, sizeof(cleaned))) {
            NSURL *u = [NSURL URLWithString:[NSString stringWithUTF8String:cleaned]];
            if (u) {
                finalURL = u;
                [cfg recordPurifiedCount:1];
            }
        }
    }
    void (*orig)(id, SEL, NSURL *) = (void (*)(id, SEL, NSURL *))gOrig_UIPasteboard_setURL;
    orig(self, _cmd, finalURL);
}

static id BPP_UIActivityVC_init(id self, SEL _cmd, NSArray *items, NSArray *activities) {
    NSArray *finalItems = items;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.purifierEnabled && cfg.purifyCleanShareURL && [items isKindOfClass:[NSArray class]]) {
        NSMutableArray *mut = [NSMutableArray arrayWithCapacity:items.count];
        BOOL changed = NO;
        for (id item in items) {
            if ([item isKindOfClass:[NSString class]]) {
                NSString *cleaned = [BPPPurifier cleanShareString:(NSString *)item];
                if (![cleaned isEqualToString:(NSString *)item]) changed = YES;
                [mut addObject:cleaned];
            } else if ([item isKindOfClass:[NSURL class]]) {
                char buf[2048] = {0};
                NSString *abs = [(NSURL *)item absoluteString];
                if (abs.length > 0 && bpp_clean_bilibili_url(abs.UTF8String, buf, sizeof(buf))) {
                    NSURL *u = [NSURL URLWithString:[NSString stringWithUTF8String:buf]];
                    [mut addObject:(u ?: item)];
                    changed = YES;
                } else {
                    [mut addObject:item];
                }
            } else {
                [mut addObject:item];
            }
        }
        if (changed) {
            finalItems = mut;
            [cfg recordPurifiedCount:1];
        }
    }
    id (*orig)(id, SEL, NSArray *, NSArray *) = (id (*)(id, SEL, NSArray *, NSArray *))gOrig_UIActivityVC_init;
    return orig(self, _cmd, finalItems, activities);
}

static void BPP_UITabBarVC_setVCs(id self, SEL _cmd, NSArray<UIViewController *> *vcs, BOOL animated) {
    NSArray<UIViewController *> *finalVCs = vcs;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.purifierEnabled && (cfg.purifyHideMallTab || cfg.purifyHidePublishTab) && vcs.count > 2) {
        NSMutableArray<UIViewController *> *kept = [NSMutableArray arrayWithCapacity:vcs.count];
        NSInteger removed = 0;
        for (UIViewController *vc in vcs) {
            NSString *title = vc.tabBarItem.title ?: vc.title ?: @"";
            NSString *clsName = NSStringFromClass([vc class]).lowercaseString ?: @"";
            BOOL hide = NO;
            if (cfg.purifyHideMallTab && ([title containsString:@"会员购"] || [title isEqualToString:@"商城"] || [clsName containsString:@"mall"])) {
                hide = YES;
            }
            if (cfg.purifyHidePublishTab &&
                ([title isEqualToString:@"发布"] ||
                 [title isEqualToString:@"投稿"] ||
                 [clsName containsString:@"publish"] ||
                 [clsName containsString:@"uper"] ||
                 [clsName containsString:@"upload"] ||
                 [clsName containsString:@"post"] ||
                 [clsName containsString:@"plus"])) {
                hide = YES;
            }
            if (hide) {
                removed++;
            } else {
                [kept addObject:vc];
            }
        }
        if (removed > 0 && kept.count >= 2) {
            finalVCs = kept;
            [cfg recordPurifiedCount:removed];
        }
    }
    void (*orig)(id, SEL, NSArray<UIViewController *> *, BOOL) =
        (void (*)(id, SEL, NSArray<UIViewController *> *, BOOL))gOrig_UITabBarVC_setVCs;
    orig(self, _cmd, finalVCs, animated);
}

static void BPP_SplashVC_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    NSString *key = NSStringFromClass([self class]) ?: @"";
    NSValue *val = gSplashOrigMap()[key];
    if (val) {
        void (*orig)(id, SEL, BOOL) = (void (*)(id, SEL, BOOL))[val pointerValue];
        orig(self, _cmd, animated);
    }
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (cfg.purifierEnabled && cfg.purifySplashAds && [self isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)self;
        [cfg recordPurifiedCount:1];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (vc.presentingViewController) {
                [vc dismissViewControllerAnimated:NO completion:nil];
            } else {
                vc.view.hidden = YES;
                [vc.view removeFromSuperview];
            }
        });
    }
}

#pragma mark - BPPPurifier Implementation

@interface BPPPurifier ()
@property (nonatomic, strong) NSMutableArray<NSString *> *hookedTargetsMutable;
@property (nonatomic, assign) BOOL installed;
@end

@implementation BPPPurifier

+ (instancetype)sharedPurifier {
    static BPPPurifier *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BPPPurifier alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hookedTargetsMutable = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSString *> *)hookedTargetSummary {
    return [self.hookedTargetsMutable copy];
}

+ (NSString *)cleanShareString:(NSString *)input {
    if (!input.length || ![input containsString:@"bilibili.com"]) {
        return input ?: @"";
    }
    static NSRegularExpression *urlRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        urlRegex = [NSRegularExpression regularExpressionWithPattern:@"https?://[^\\s\\u4e00-\\u9fff\"'<>]+"
                                                             options:0
                                                               error:nil];
    });

    NSArray<NSTextCheckingResult *> *matches = [urlRegex matchesInString:input options:0 range:NSMakeRange(0, input.length)];
    if (matches.count == 0) return input;

    NSMutableString *result = [input mutableCopy];
    for (NSTextCheckingResult *m in [matches reverseObjectEnumerator]) {
        NSString *urlStr = [input substringWithRange:m.range];
        char cleaned[2048] = {0};
        if (bpp_clean_bilibili_url(urlStr.UTF8String, cleaned, sizeof(cleaned))) {
            [result replaceCharactersInRange:m.range withString:[NSString stringWithUTF8String:cleaned]];
        }
    }
    return result;
}

- (void)installHooks {
    if (self.installed) return;
    self.installed = YES;

    // 1. JSON API payload purifier (splash, feed ads, relates, bottom tabs)
    Method mJSON = class_getClassMethod([NSJSONSerialization class], @selector(JSONObjectWithData:options:error:));
    if (mJSON) {
        gOrig_NSJSONSerialization_parse = method_setImplementation(mJSON, (IMP)BPP_NSJSONSerialization_parse);
        [self.hookedTargetsMutable addObject:@"+[NSJSONSerialization JSONObjectWithData:options:error:]"];
    }

    // 2. Clean share URLs on pasteboard & iOS share sheet
    Method mPBStr = class_getInstanceMethod([UIPasteboard class], @selector(setString:));
    if (mPBStr) {
        gOrig_UIPasteboard_setString = method_setImplementation(mPBStr, (IMP)BPP_UIPasteboard_setString);
        [self.hookedTargetsMutable addObject:@"-[UIPasteboard setString:]"];
    }
    Method mPBURL = class_getInstanceMethod([UIPasteboard class], @selector(setURL:));
    if (mPBURL) {
        gOrig_UIPasteboard_setURL = method_setImplementation(mPBURL, (IMP)BPP_UIPasteboard_setURL);
        [self.hookedTargetsMutable addObject:@"-[UIPasteboard setURL:]"];
    }
    Method mAct = class_getInstanceMethod([UIActivityViewController class], @selector(initWithActivityItems:applicationActivities:));
    if (mAct) {
        gOrig_UIActivityVC_init = method_setImplementation(mAct, (IMP)BPP_UIActivityVC_init);
        [self.hookedTargetsMutable addObject:@"-[UIActivityViewController initWithActivityItems:applicationActivities:]"];
    }

    // 3. Bottom TabBar filter
    Method mTab = class_getInstanceMethod([UITabBarController class], @selector(setViewControllers:animated:));
    if (mTab) {
        gOrig_UITabBarVC_setVCs = method_setImplementation(mTab, (IMP)BPP_UITabBarVC_setVCs);
        [self.hookedTargetsMutable addObject:@"-[UITabBarController setViewControllers:animated:]"];
    }

    // 4. Known Bilibili splash ad controllers
    NSArray<NSString *> *splashClasses = @[
        @"BFSplashViewController",
        @"BBSplashViewController",
        @"BiliSplashViewController",
        @"BLSplashViewController"
    ];
    for (NSString *clsName in splashClasses) {
        Class cls = objc_getClass(clsName.UTF8String);
        if (!cls) continue;
        Method m = class_getInstanceMethod(cls, @selector(viewDidAppear:));
        if (m) {
            IMP orig = method_setImplementation(m, (IMP)BPP_SplashVC_viewDidAppear);
            if (orig) {
                gSplashOrigMap()[clsName] = [NSValue valueWithPointer:(const void *)orig];
                [self.hookedTargetsMutable addObject:[NSString stringWithFormat:@"-[%@ viewDidAppear:]", clsName]];
            }
        }
    }
}

@end
