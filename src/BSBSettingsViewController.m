#import "BSBSettingsViewController.h"
#import "BPPDanmakuMerger.h"
#import "BPPLiquidGlass.h"
#import "BPPPurifier.h"
#import "BPPVideoDownloader.h"
#import "BSBAPIClient.h"
#import "BSBBvidConverter.h"
#import "BSBConfig.h"
#import "BSBPlayerBridge.h"
#import "BSBToastHUD.h"
#include <math.h>

static UIColor *BSBPinkColor(void) {
    return [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0]; // #FB7299
}

static NSString *BSBFormatSavedTime(double seconds) {
    NSInteger total = (NSInteger)llround(MAX(0.0, seconds));
    NSInteger hours = total / 3600;
    NSInteger mins  = (total % 3600) / 60;
    NSInteger secs  = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ldh%ldm", (long)hours, (long)mins];
    }
    if (mins > 0) {
        return [NSString stringWithFormat:@"%ld分%ld秒", (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%ld秒", (long)secs];
}

static UIImage *BSBColorDotImage(UIColor *color, CGFloat diameter) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        [color setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, diameter, diameter)] fill];
    }];
}

static void BPPConfigurePopover(UIAlertController *sheet, UIView *sourceView) {
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = sourceView;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(sourceView.bounds), CGRectGetMidY(sourceView.bounds), 1, 1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
    }
}

#pragma mark - Sub-Controller 1: Current Video Segments

@interface BSBVideoSegmentsViewController : UITableViewController
@end

@implementation BSBVideoSegmentsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"当前视频空降片段";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"刷新"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(reloadSegments)];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleUpdate)
                                                 name:BSBPlayerStateDidUpdateNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleUpdate {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
    });
}

- (void)reloadSegments {
    [[BSBAPIClient sharedClient] clearCache];
    [[BSBPlayerBridge sharedBridge] reloadCurrentVideoSegments];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    NSUInteger count = [BSBPlayerBridge sharedBridge].currentSegments.count;
    return count > 0 ? (NSInteger)count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"视频信息" : @"片段列表（点击可立即跳转）";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"当前 BV 号";
            cell.detailTextLabel.text = bridge.currentBVID ?: @"未检测到";
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"当前 CID";
            cell.detailTextLabel.text = bridge.currentCID ?: @"自动匹配";
        } else {
            NSString *bv = bridge.currentBVID;
            BOOL whitelisted = bv.length > 0 && [[BSBConfig sharedConfig].whitelistedBVIDs containsObject:bv];
            cell.textLabel.text = whitelisted ? @"将此视频移出白名单" : @"将此视频加入白名单";
            cell.textLabel.textColor = bv.length > 0 ? BSBPinkColor() : [UIColor secondaryLabelColor];
            cell.selectionStyle = bv.length > 0 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        }
        return cell;
    }

    NSArray<BSBSegment *> *segs = bridge.currentSegments;
    if (segs.count == 0) {
        cell.textLabel.text = bridge.lastStatusMessage ?: @"暂无空降片段";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    BSBSegment *seg = segs[(NSUInteger)indexPath.row];
    BSBCategoryInfo *info = [BSBConfig categoryInfoForKey:seg.category];
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.imageView.image = BSBColorDotImage(info ? info.color : [UIColor systemGreenColor], 12.0);
    cell.textLabel.text = info ? info.displayName : seg.category;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · 投票 %ld%@",
                                 [seg formattedTimeRange],
                                 (long)seg.votes,
                                 seg.locked ? @" · 已锁定" : @""];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0 && indexPath.row == 2) {
        NSString *bv = bridge.currentBVID;
        if (!bv.length) return;
        NSMutableArray<NSString *> *list = [[BSBConfig sharedConfig].whitelistedBVIDs mutableCopy];
        if ([list containsObject:bv]) {
            [list removeObject:bv];
        } else {
            [list addObject:bv];
        }
        [BSBConfig sharedConfig].whitelistedBVIDs = list;
        [bridge reloadCurrentVideoSegments];
        [tableView reloadData];
        return;
    }

    if (indexPath.section == 1 && (NSUInteger)indexPath.row < bridge.currentSegments.count) {
        BSBSegment *seg = bridge.currentSegments[(NSUInteger)indexPath.row];
        double jumpTarget = [seg.actionType isEqualToString:@"poi"] ? seg.startTime : seg.endTime;
        if ([bridge seekActivePlayerToTime:jumpTarget]) {
            [self dismissViewControllerAnimated:YES completion:nil];
        }
    }
}

@end

#pragma mark - Sub-Controller 2: SponsorBlock Category Policies

@interface BSBCategoriesViewController : UITableViewController
@end

@implementation BSBCategoriesViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"空降分类独立策略";
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reloadList)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadList {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
    });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[BSBConfig allCategories].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBCategoryInfo *cat = [BSBConfig allCategories][(NSUInteger)indexPath.row];
    BSBActionPolicy policy = [[BSBConfig sharedConfig] policyForCategory:cat.key];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.imageView.image = BSBColorDotImage(cat.color, 12.0);
    cell.textLabel.text = cat.displayName;
    cell.detailTextLabel.text = [BSBConfig policyDisplayName:policy];
    cell.detailTextLabel.textColor = (policy == BSBActionPolicyDisabled) ? [UIColor tertiaryLabelColor] : BSBPinkColor();
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BSBCategoryInfo *cat = [BSBConfig allCategories][(NSUInteger)indexPath.row];
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBActionPolicy current = [cfg policyForCategory:cat.key];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:cat.displayName
                                                                   message:cat.detailText
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *policies = @[
        @(BSBActionPolicyAutoSkip),
        @(BSBActionPolicySkipOnce),
        @(BSBActionPolicyManualSkip),
        @(BSBActionPolicyShowOnly),
        @(BSBActionPolicyDisabled)
    ];
    for (NSNumber *pNum in policies) {
        BSBActionPolicy p = (BSBActionPolicy)pNum.integerValue;
        NSString *title = [BSBConfig policyDisplayName:p];
        if (p == current) title = [@"✓ " stringByAppendingString:title];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [cfg setPolicy:p forCategory:cat.key];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

#pragma mark - Main BiliPurePlus Settings Controller

typedef NS_ENUM(NSInteger, BPPMenuSection) {
    BPPMenuSectionSponsorBlock = 0,
    BPPMenuSectionPurifier     = 1,
    BPPMenuSectionDanmaku      = 2,
    BPPMenuSectionLiquidGlass  = 3,
    BPPMenuSectionDownloader   = 4,
    BPPMenuSectionMenuEntry    = 5,
    BPPMenuSectionServer       = 6,
    BPPMenuSectionTools        = 7,
    BPPMenuSectionCount
};

@interface BSBSettingsViewController ()
@property (nonatomic, strong) UILabel *headerStatsLabel;
@end

@implementation BSBSettingsViewController

+ (UIViewController *)topMostViewControllerFrom:(UIViewController *)root {
    if ([root isKindOfClass:[UINavigationController class]]) {
        return [self topMostViewControllerFrom:[(UINavigationController *)root visibleViewController]];
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        UIViewController *sel = [(UITabBarController *)root selectedViewController];
        return sel ? [self topMostViewControllerFrom:sel] : root;
    }
    if (root.presentedViewController && !root.presentedViewController.isBeingDismissed) {
        return [self topMostViewControllerFrom:root.presentedViewController];
    }
    return root;
}

+ (void)presentMenu {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [BSBToastHUD activeKeyWindow];
        if (!win.rootViewController) return;

        UIViewController *top = [self topMostViewControllerFrom:win.rootViewController];
        if (!top) return;

        if ([top isKindOfClass:[BSBSettingsViewController class]]) return;
        if ([top isKindOfClass:[UINavigationController class]] &&
            [[(UINavigationController *)top viewControllers].firstObject isKindOfClass:[BSBSettingsViewController class]]) {
            return;
        }

        BSBSettingsViewController *menu = [[BSBSettingsViewController alloc] init];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:menu];
        nav.navigationBar.tintColor = BSBPinkColor();
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [top presentViewController:nav animated:YES completion:nil];
    });
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"哔哩纯净增强";
    self.view.tintColor = BSBPinkColor();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(closeMenu)];
    [self setupHeaderView];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshUI)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshUI)
                                                 name:BSBPlayerStateDidUpdateNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setupHeaderView {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 92)];
    header.backgroundColor = [UIColor clearColor];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = @"BiliPurePlus · 哔哩纯净增强 v2.1.0";
    titleLbl.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    titleLbl.textColor = BSBPinkColor();
    titleLbl.textAlignment = NSTextAlignmentCenter;
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *statsLbl = [[UILabel alloc] init];
    statsLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    statsLbl.textColor = [UIColor secondaryLabelColor];
    statsLbl.textAlignment = NSTextAlignmentCenter;
    statsLbl.numberOfLines = 2;
    statsLbl.translatesAutoresizingMaskIntoConstraints = NO;
    self.headerStatsLabel = statsLbl;

    [header addSubview:titleLbl];
    [header addSubview:statsLbl];

    [NSLayoutConstraint activateConstraints:@[
        [titleLbl.topAnchor constraintEqualToAnchor:header.topAnchor constant:14.0],
        [titleLbl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16.0],
        [titleLbl.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16.0],

        [statsLbl.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:6.0],
        [statsLbl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16.0],
        [statsLbl.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16.0]
    ]];

    self.tableView.tableHeaderView = header;
    [self updateHeaderStats];
}

- (void)updateHeaderStats {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    self.headerStatsLabel.text = [NSString stringWithFormat:
                                  @"空降跳过 %ld 次 (省 %@) · 净化 %ld 条 · 合并弹幕 %ld 条\n空降助手 · 广告净化 · 弹幕合并 · 液态玻璃 · 视频下载",
                                  (long)cfg.totalSkippedCount,
                                  BSBFormatSavedTime(cfg.totalSavedSeconds),
                                  (long)cfg.totalPurifiedCount,
                                  (long)cfg.totalMergedDanmakuCount];
}

- (void)refreshUI {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateHeaderStats];
        [self.tableView reloadData];
    });
}

- (void)closeMenu {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return BPPMenuSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ((BPPMenuSection)section) {
        case BPPMenuSectionSponsorBlock: return 7;
        case BPPMenuSectionPurifier:     return 9;
        case BPPMenuSectionDanmaku:      return 5;
        case BPPMenuSectionLiquidGlass:  return 3;
        case BPPMenuSectionDownloader:   return 2;
        case BPPMenuSectionMenuEntry:    return 3;
        case BPPMenuSectionServer:       return 4;
        case BPPMenuSectionTools:        return 4;
        default:                         return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ((BPPMenuSection)section) {
        case BPPMenuSectionSponsorBlock: return @"空降助手";
        case BPPMenuSectionPurifier:     return @"界面与广告净化";
        case BPPMenuSectionDanmaku:      return @"弹幕合并";
        case BPPMenuSectionLiquidGlass:  return @"液态玻璃外观";
        case BPPMenuSectionDownloader:   return @"视频下载";
        case BPPMenuSectionMenuEntry:    return @"菜单唤出方式";
        case BPPMenuSectionServer:       return @"空降服务器节点";
        case BPPMenuSectionTools:        return @"诊断与维护";
        default:                         return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == BPPMenuSectionPurifier) {
        return @"已内置双列瀑布流奇偶对齐修复，过滤广告后不会留下空缺。部分底栏与开屏选项重启 B 站后效果最完整。";
    }
    if (section == BPPMenuSectionDanmaku) {
        return @"自动把时间窗口内相同或高度相似的刷屏弹幕合并为一条并附加计数角标。";
    }
    if (section == BPPMenuSectionLiquidGlass) {
        BOOL hasNative = [BPPLiquidGlass isNativeLiquidGlassRuntimeAvailable];
        return hasNative
            ? @"当前系统已检测到 iOS 26+ 原生 UIGlassEffect。开启或切换原生实验配置后，彻底重启一次 B 站效果最完整。"
            : @"当前系统低于 iOS 26，开启后将使用毛玻璃悬浮胶囊材质近似渲染。";
    }
    if (section == BPPMenuSectionDownloader) {
        return @"直接解析常规投稿视频的高清 MP4 直链，下载后可保存到系统相册或「文件」App（版权加密番剧暂不支持）。";
    }
    if (section == BPPMenuSectionServer) {
        return @"仅发送 BV 号 SHA-256 前 4 位哈希前缀查询片段，不上传账号信息与观看历史。";
    }
    return nil;
}

- (UISwitch *)makeSwitchWithTag:(NSInteger)tag isOn:(BOOL)isOn {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.onTintColor = BSBPinkColor();
    sw.tag = tag;
    sw.on = isOn;
    [sw addTarget:self action:@selector(handleSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    return sw;
}

- (UITableViewCell *)switchCellTitle:(NSString *)title subtitle:(nullable NSString *)subtitle tag:(NSInteger)tag isOn:(BOOL)isOn {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:(subtitle ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault) reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = title;
    if (subtitle) {
        cell.detailTextLabel.text = subtitle;
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    cell.accessoryView = [self makeSwitchWithTag:tag isOn:isOn];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    // Section 0: SponsorBlock
    if (indexPath.section == BPPMenuSectionSponsorBlock) {
        switch (indexPath.row) {
            case 0: return [self switchCellTitle:@"启用空降助手" subtitle:nil tag:100 isOn:cfg.enabled];
            case 1: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
                cell.textLabel.text = @"当前视频空降片段";
                cell.detailTextLabel.text = bridge.currentBVID
                    ? [NSString stringWithFormat:@"%@ · %lu 个片段", bridge.currentBVID, (unsigned long)bridge.currentSegments.count]
                    : (bridge.lastStatusMessage ?: @"未检测到正在播放的视频");
                cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
            case 2: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"片段分类独立策略";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu / %lu 类启用",
                                             (unsigned long)cfg.activeCategoryKeys.count,
                                             (unsigned long)[BSBConfig allCategories].count];
                cell.detailTextLabel.textColor = BSBPinkColor();
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
            case 3: return [self switchCellTitle:@"跳过提示条（带 5 秒撤销）" subtitle:@"自动跳过后可一键撤销回退" tag:101 isOn:cfg.showSkipToast];
            case 4: return [self switchCellTitle:@"进度条彩色片段标记" subtitle:@"在播放器进度条上高亮标注空降区间" tag:102 isOn:cfg.showProgressBarMarkers];
            case 5: return [self switchCellTitle:@"拖进片段中间时仍跳过" subtitle:@"关闭时仅从开头进入才自动跳过" tag:103 isOn:cfg.skipOnSeekIntoMiddle];
            default: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"最短跳过片段时长";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f 秒", cfg.minSegmentDuration];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
        }
    }

    // Section 1: Purifier
    if (indexPath.section == BPPMenuSectionPurifier) {
        switch (indexPath.row) {
            case 0: return [self switchCellTitle:@"启用净化神器" subtitle:@"控制下方所有去广告与界面净化项" tag:200 isOn:cfg.purifierEnabled];
            case 1: return [self switchCellTitle:@"去除开屏广告" subtitle:@"拦截开屏接口并自动跳过开屏页" tag:201 isOn:cfg.purifySplashAds];
            case 2: return [self switchCellTitle:@"去除首页与详情页广告" subtitle:@"过滤推广卡片、商单流与 Banner 广告" tag:202 isOn:cfg.purifyFeedAds];
            case 3: return [self switchCellTitle:@"去除首页通栏大视频卡片" subtitle:@"消除整行自动播放大图，保持整齐双列" tag:207 isOn:cfg.purifyHideBigCards];
            case 4: return [self switchCellTitle:@"纯净分享链接" subtitle:@"复制/分享时自动移除 vd_source 等追踪参数" tag:203 isOn:cfg.purifyCleanShareURL];
            case 5: return [self switchCellTitle:@"隐藏首页竖屏/直播卡片" subtitle:@"让首页更专注于常规横屏投稿" tag:204 isOn:cfg.purifyHideVerticalCards];
            case 6: return [self switchCellTitle:@"隐藏底部「发布 (+)」按钮" subtitle:@"减少误触底部中间加号按钮" tag:205 isOn:cfg.purifyHidePublishTab];
            case 7: return [self switchCellTitle:@"隐藏底部「会员购」Tab" subtitle:@"精简底部导航栏标签" tag:206 isOn:cfg.purifyHideMallTab];
            default: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"防剧透 / 标题党屏蔽词";
                cell.detailTextLabel.text = cfg.blockedKeywords.count > 0
                    ? [NSString stringWithFormat:@"已设 %lu 个词", (unsigned long)cfg.blockedKeywords.count]
                    : @"未设置";
                cell.detailTextLabel.textColor = BSBPinkColor();
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
        }
    }

    // Section 2: Danmaku Merger
    if (indexPath.section == BPPMenuSectionDanmaku) {
        switch (indexPath.row) {
            case 0: return [self switchCellTitle:@"启用弹幕防刷屏合并" subtitle:@"自动合并重复/高频相似弹幕并显示 ×N" tag:300 isOn:cfg.danmakuMergeEnabled];
            case 1: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"合并时间窗口";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f 秒内", cfg.danmakuMergeWindow];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
            case 2: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"最小合并角标阈值";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"≥ %ld 条", (long)cfg.danmakuMinMergeCount];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
            case 3: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
                cell.textLabel.text = @"合并角标样式";
                cell.detailTextLabel.text = [BSBConfig badgeStyleDisplayName:cfg.danmakuBadgeStyle];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                return cell;
            }
            default: return [self switchCellTitle:@"弹幕同步过滤防剧透词" subtitle:@"屏蔽包含上方自定义屏蔽词的弹幕" tag:301 isOn:cfg.danmakuFilterKeywords];
        }
    }

    // Section 3: Liquid Glass
    if (indexPath.section == BPPMenuSectionLiquidGlass) {
        if (indexPath.row == 0) {
            return [self switchCellTitle:@"开启液态玻璃效果"
                                subtitle:@"为底栏、导航栏与悬浮提示条启用悬浮玻璃材质"
                                     tag:600
                                    isOn:cfg.liquidGlassEnabled];
        }
        if (indexPath.row == 1) {
            return [self switchCellTitle:@"解锁 B 站原生适配实验"
                                subtitle:@"自动备份并写入 dd_core_data 原生实验开关"
                                     tag:601
                                    isOn:cfg.liquidGlassNativeExperiment];
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = @"玻璃材质风格";
        cell.detailTextLabel.text = (cfg.liquidGlassStyle == 1) ? @"通透玻璃 (Clear)" : @"标准玻璃 (Regular)";
        cell.detailTextLabel.textColor = BSBPinkColor();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    // Section 4: Video Downloader
    if (indexPath.section == BPPMenuSectionDownloader) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.textLabel.text = @"下载当前播放的视频";
            cell.textLabel.textColor = bridge.currentBVID.length > 0 ? BSBPinkColor() : [UIColor labelColor];
            cell.detailTextLabel.text = bridge.currentBVID.length > 0
                ? [NSString stringWithFormat:@"当前识别：%@（点击下载高清 MP4）", bridge.currentBVID]
                : @"请先点开任意视频播放后再点击此处";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = @"输入 BV 号或链接下载";
        cell.detailTextLabel.text = @"支持粘贴 BV1xxxxxxxxx 或 B 站视频链接";
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    // Section 5: Menu Entry
    if (indexPath.section == BPPMenuSectionMenuEntry) {
        if (indexPath.row == 0) return [self switchCellTitle:@"自动注入 B 站设置页" subtitle:@"在「我的 → 设置」顶部和导航栏显示入口" tag:400 isOn:cfg.enableSettingsInjection];
        if (indexPath.row == 1) return [self switchCellTitle:@"双指长按唤出菜单" subtitle:@"任意界面双指长按 0.6 秒打开设置" tag:401 isOn:cfg.enableGestureTrigger];
        return [self switchCellTitle:@"显示屏幕边缘悬浮球" subtitle:@"可拖动并自动贴边的快捷入口" tag:402 isOn:cfg.showFloatingButton];
    }

    // Section 6: Server
    if (indexPath.section == BPPMenuSectionServer) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.textLabel.text = @"选择服务器节点 / 自定义地址";
            cell.detailTextLabel.text = cfg.serverURL;
            cell.detailTextLabel.textColor = BSBPinkColor();
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"测试当前节点连通性与延迟";
            cell.textLabel.textColor = BSBPinkColor();
            return cell;
        }
        if (indexPath.row == 2) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.textLabel.text = @"同步社区最新镜像列表";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"当前已载入 %lu 个可用节点", (unsigned long)cfg.serverNodes.count];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"清除本地片段缓存";
        return cell;
    }

    // Section 7: Tools & Diagnostics
    if (indexPath.row == 0) {
        NSUInteger totalHooks = bridge.hookedTargetSummary.count +
                                [BPPPurifier sharedPurifier].hookedTargetSummary.count +
                                [BPPDanmakuMerger sharedMerger].hookedTargetSummary.count +
                                [BPPLiquidGlass sharedGlass].hookedTargetSummary.count;
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = @"运行状态与全模块 Hook 诊断";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"已挂载 %lu 个 Hook · 播放器: %@",
                                     (unsigned long)totalHooks,
                                     bridge.activePlayerClassName ?: @"待激活"];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row == 1) return [self switchCellTitle:@"输出调试日志 (NSLog)" subtitle:nil tag:500 isOn:cfg.enableDebugLog];
    if (indexPath.row == 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"清空所有统计数据";
        cell.textLabel.textColor = [UIColor systemOrangeColor];
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"恢复默认设置";
    cell.textLabel.textColor = [UIColor systemRedColor];
    return cell;
}

#pragma mark - Switch & Selection Handlers

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        // SponsorBlock
        case 100: cfg.enabled = sw.isOn; break;
        case 101: cfg.showSkipToast = sw.isOn; break;
        case 102: cfg.showProgressBarMarkers = sw.isOn; break;
        case 103: cfg.skipOnSeekIntoMiddle = sw.isOn; break;
        // Purifier
        case 200: cfg.purifierEnabled = sw.isOn; break;
        case 201: cfg.purifySplashAds = sw.isOn; break;
        case 202: cfg.purifyFeedAds = sw.isOn; break;
        case 203: cfg.purifyCleanShareURL = sw.isOn; break;
        case 204: cfg.purifyHideVerticalCards = sw.isOn; break;
        case 205: cfg.purifyHidePublishTab = sw.isOn; break;
        case 206: cfg.purifyHideMallTab = sw.isOn; break;
        case 207: cfg.purifyHideBigCards = sw.isOn; break;
        // Danmaku Merger
        case 300: cfg.danmakuMergeEnabled = sw.isOn; break;
        case 301: cfg.danmakuFilterKeywords = sw.isOn; break;
        // Menu entry
        case 400: cfg.enableSettingsInjection = sw.isOn; break;
        case 401: cfg.enableGestureTrigger = sw.isOn; break;
        case 402: cfg.showFloatingButton = sw.isOn; break;
        // Debug
        case 500: cfg.enableDebugLog = sw.isOn; break;
        // Liquid Glass
        case 600: cfg.liquidGlassEnabled = sw.isOn; break;
        case 601: cfg.liquidGlassNativeExperiment = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == BPPMenuSectionSponsorBlock) {
        if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[BSBVideoSegmentsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 2) {
            [self.navigationController pushViewController:[[BSBCategoriesViewController alloc] init] animated:YES];
        } else if (indexPath.row == 6) {
            [self presentMinDurationPicker];
        }
        return;
    }

    if (indexPath.section == BPPMenuSectionPurifier && indexPath.row == 8) {
        [self presentBlockedKeywordsEditor];
        return;
    }

    if (indexPath.section == BPPMenuSectionDanmaku) {
        if (indexPath.row == 1) [self presentDanmakuWindowPicker];
        else if (indexPath.row == 2) [self presentDanmakuMinCountPicker];
        else if (indexPath.row == 3) [self presentDanmakuBadgeStylePicker];
        return;
    }

    if (indexPath.section == BPPMenuSectionLiquidGlass && indexPath.row == 2) {
        [self presentGlassStylePicker];
        return;
    }

    if (indexPath.section == BPPMenuSectionDownloader) {
        if (indexPath.row == 0) {
            BSBPlayerBridge *b = [BSBPlayerBridge sharedBridge];
            if (b.currentBVID.length > 0) {
                [self startVideoDownloadForBVID:b.currentBVID cid:b.currentCID];
            } else {
                [self showAlertWithTitle:@"未检测到视频" message:@"请先点开任意视频播放，或使用下方「输入 BV 号或链接下载」。"];
            }
        } else if (indexPath.row == 1) {
            [self presentManualDownloadInput];
        }
        return;
    }

    if (indexPath.section == BPPMenuSectionServer) {
        if (indexPath.row == 0) [self presentServerPicker];
        else if (indexPath.row == 1) [self runServerConnectivityTest];
        else if (indexPath.row == 2) [self syncServerList];
        else if (indexPath.row == 3) {
            [[BSBAPIClient sharedClient] clearCache];
            [self showAlertWithTitle:@"缓存已清除" message:@"下次播放视频时将重新从服务器拉取最新空降片段。"];
        }
        return;
    }

    if (indexPath.section == BPPMenuSectionTools) {
        if (indexPath.row == 0) {
            [self presentDiagnosticsAlert];
        } else if (indexPath.row == 2) {
            [cfg resetStatistics];
            [self showAlertWithTitle:@"统计已重置" message:@"空降、净化与弹幕合并计数均已清零。"];
        } else if (indexPath.row == 3) {
            UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"恢复默认设置？"
                                                                             message:@"将把空降策略、净化选项、弹幕合并与外观恢复为默认值。"
                                                                      preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [confirm addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
                [cfg resetToDefaults];
                [[BSBAPIClient sharedClient] clearCache];
            }]];
            [self presentViewController:confirm animated:YES completion:nil];
        }
    }
}

#pragma mark - Pickers & Editors

- (void)presentBlockedKeywordsEditor {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    NSString *current = [cfg.blockedKeywords componentsJoinedByString:@","];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"防剧透 / 标题党屏蔽词"
                                                                   message:@"用英文逗号分隔多个关键词（例如：剧透,决赛结果,震惊），留空则清除。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
        tf.placeholder = @"例如：剧透,标题党,广告";
        tf.text = current;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *raw = alert.textFields.firstObject.text ?: @"";
        NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@",，\n"];
        NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:seps];
        NSMutableArray<NSString *> *cleaned = [NSMutableArray array];
        for (NSString *p in parts) {
            NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length > 0 && ![cleaned containsObject:t]) {
                [cleaned addObject:t];
            }
        }
        cfg.blockedKeywords = cleaned;
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)presentDanmakuWindowPicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"弹幕合并时间窗口"
                                                                   message:@"在此时间间隔内出现的相同/相似弹幕将被合并"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *sec in @[@5.0, @10.0, @15.0, @20.0, @30.0]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%.0f 秒", sec.doubleValue]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            [BSBConfig sharedConfig].danmakuMergeWindow = sec.doubleValue;
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentDanmakuMinCountPicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"最小显示角标数量"
                                                                   message:@"达到该重复次数时才在弹幕末尾附加 ×N 角标"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *cnt in @[@2, @3, @5]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"≥ %ld 条", (long)cnt.integerValue]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            [BSBConfig sharedConfig].danmakuMinMergeCount = cnt.integerValue;
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentDanmakuBadgeStylePicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"合并角标样式"
                                                                   message:@"选择合并后弹幕的计数显示风格"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *styles = @[@(BPPDanmakuBadgeStyleTimes), @(BPPDanmakuBadgeStyleBracket), @(BPPDanmakuBadgeStyleParen)];
    for (NSNumber *sNum in styles) {
        BPPDanmakuBadgeStyle style = (BPPDanmakuBadgeStyle)sNum.integerValue;
        [sheet addAction:[UIAlertAction actionWithTitle:[BSBConfig badgeStyleDisplayName:style]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            [BSBConfig sharedConfig].danmakuBadgeStyle = style;
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentMinDurationPicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"最短跳过片段时长"
                                                                   message:@"短于此时长的片段不会自动跳过"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *val in @[@0.0, @0.5, @1.0, @2.0, @3.0, @5.0]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%.1f 秒", val.doubleValue]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            [BSBConfig sharedConfig].minSegmentDuration = val.doubleValue;
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentServerPicker {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择服务器节点"
                                                                   message:[NSString stringWithFormat:@"当前：%@", cfg.serverURL]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (BSBServerNode *node in cfg.serverNodes) {
        NSString *prefix = [node.url isEqualToString:cfg.serverURL] ? @"✓ " : @"";
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", prefix, node.name]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            cfg.serverURL = node.url;
            [[BSBAPIClient sharedClient] clearCache];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"手动输入自定义服务器地址…" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self presentCustomServerInput];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentCustomServerInput {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"自定义 BSB 服务器地址"
                                                                   message:@"请输入兼容 SponsorBlock 协议的 HTTPS 节点地址"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"https://bsb.prts.cc";
        textField.text = [BSBConfig sharedConfig].serverURL;
        textField.keyboardType = UIKeyboardTypeURL;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *val = alert.textFields.firstObject.text ?: @"";
        if ([val hasPrefix:@"http://"] || [val hasPrefix:@"https://"]) {
            [BSBConfig sharedConfig].serverURL = val;
            [[BSBAPIClient sharedClient] clearCache];
        } else {
            [self showAlertWithTitle:@"地址无效" message:@"请以 https:// 或 http:// 开头。"];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)runServerConnectivityTest {
    NSString *url = [BSBConfig sharedConfig].serverURL;
    UIAlertController *loading = [UIAlertController alertControllerWithTitle:@"正在测试连接…"
                                                                     message:url
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:loading animated:YES completion:^{
        [[BSBAPIClient sharedClient] testServerURL:url completion:^(BOOL ok, NSInteger statusCode, double latencyMs, NSString * _Nullable message) {
            [loading dismissViewControllerAnimated:YES completion:^{
                [self showAlertWithTitle:(ok ? @"节点可用" : @"连接异常")
                                 message:[NSString stringWithFormat:@"%@\n%@", url, message ?: @""]];
            }];
        }];
    }];
}

- (void)syncServerList {
    UIAlertController *loading = [UIAlertController alertControllerWithTitle:@"正在同步节点列表…"
                                                                     message:@"从 BilibiliSponsorBlock/server_list 拉取"
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:loading animated:YES completion:^{
        [[BSBAPIClient sharedClient] syncCommunityServerListWithCompletion:^(BOOL success, NSInteger nodeCount, NSError * _Nullable error) {
            [loading dismissViewControllerAnimated:YES completion:^{
                if (success) {
                    [self showAlertWithTitle:@"同步成功" message:[NSString stringWithFormat:@"已更新 %ld 个社区镜像节点。", (long)nodeCount]];
                } else {
                    [self showAlertWithTitle:@"同步失败" message:(error.localizedDescription ?: @"请检查网络连接")];
                }
            }];
        }];
    }];
}

- (void)presentGlassStylePicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"玻璃材质风格"
                                                                   message:@"在 iOS 26+ 上切换 Regular / Clear 原生液态玻璃"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"标准玻璃 (Regular)" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [BSBConfig sharedConfig].liquidGlassStyle = 0;
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"通透玻璃 (Clear)" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [BSBConfig sharedConfig].liquidGlassStyle = 1;
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentManualDownloadInput {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"输入 BV 号或视频链接"
                                                                   message:@"支持直接粘贴 B 站分享文案、链接或 BV1xxxxxxxxx"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
        tf.placeholder = @"BV1bY4y1v7Mb";
        NSString *clip = [UIPasteboard generalPasteboard].string;
        NSString *detected = [BSBBvidConverter extractBVIDFromString:clip];
        if (detected) {
            tf.text = detected;
        }
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"开始下载" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *raw = alert.textFields.firstObject.text ?: @"";
        NSString *bvid = [BSBBvidConverter extractBVIDFromString:raw];
        if (!bvid) {
            [self showAlertWithTitle:@"无法识别 BV 号" message:@"请确认输入包含有效的 12 位 BV1 编号。"];
            return;
        }
        [self startVideoDownloadForBVID:bvid cid:nil];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)startVideoDownloadForBVID:(NSString *)bvid cid:(nullable NSString *)cid {
    UIAlertController *progressAlert = [UIAlertController alertControllerWithTitle:@"视频下载中"
                                                                           message:[NSString stringWithFormat:@"准备下载 %@...", bvid]
                                                                    preferredStyle:UIAlertControllerStyleAlert];
    [progressAlert addAction:[UIAlertAction actionWithTitle:@"取消下载" style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
        [[BPPVideoDownloader sharedDownloader] cancelCurrentDownload];
    }]];

    [self presentViewController:progressAlert animated:YES completion:^{
        [[BPPVideoDownloader sharedDownloader] downloadVideoForBVID:bvid
                                                                cid:cid
                                                           progress:^(double progress, NSString * _Nonnull statusText) {
            progressAlert.message = statusText;
        } completion:^(NSString * _Nullable localFilePath, NSString * _Nullable videoTitle, NSError * _Nullable error) {
            [progressAlert dismissViewControllerAnimated:YES completion:^{
                if (error || !localFilePath.length) {
                    [self showAlertWithTitle:@"下载失败" message:(error.localizedDescription ?: @"未知错误")];
                    return;
                }
                [self presentExportOptionsForVideoPath:localFilePath title:(videoTitle ?: bvid)];
            }];
        }];
    }];
}

- (void)presentExportOptionsForVideoPath:(NSString *)filePath title:(NSString *)title {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"下载完成"
                                                                   message:title
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存到系统相册" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[BPPVideoDownloader sharedDownloader] saveVideoAtPathToPhotos:filePath completion:^(BOOL success, NSError * _Nullable error) {
            if (success) {
                [self showAlertWithTitle:@"已保存到相册" message:title];
            } else {
                [self showAlertWithTitle:@"保存相册失败"
                                 message:[NSString stringWithFormat:@"%@\n可改用「存储到文件 / 分享」导出。", error.localizedDescription ?: @"请检查相册权限"]];
            }
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"存储到「文件」或分享" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSURL *url = [NSURL fileURLWithPath:filePath];
        UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
        if (avc.popoverPresentationController) {
            avc.popoverPresentationController.sourceView = self.view;
            avc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        }
        [self presentViewController:avc animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    BPPConfigurePopover(sheet, self.view);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentDiagnosticsAlert {
    BSBPlayerBridge *b = [BSBPlayerBridge sharedBridge];
    BPPPurifier *p = [BPPPurifier sharedPurifier];
    BPPDanmakuMerger *d = [BPPDanmakuMerger sharedMerger];
    BPPLiquidGlass *g = [BPPLiquidGlass sharedGlass];

    NSString *info = [NSString stringWithFormat:
                      @"视频: %@ (CID: %@)\n"
                      @"播放器: %@ (%.1fs / %.1fs)\n"
                      @"片段数: %lu · 本次合并弹幕: %ld\n"
                      @"液态玻璃运行时: %@ (%@)\n\n"
                      @"[空降 Hooks (%lu)]\n%@\n\n"
                      @"[净化 Hooks (%lu)]\n%@\n\n"
                      @"[弹幕 Hooks (%lu)]\n%@\n\n"
                      @"[玻璃 Hooks (%lu)]\n%@",
                      b.currentBVID ?: @"无",
                      b.currentCID ?: @"无",
                      b.activePlayerClassName ?: @"未激活",
                      b.lastKnownPlaybackTime,
                      b.lastKnownDuration,
                      (unsigned long)b.currentSegments.count,
                      (long)d.sessionMergedCount,
                      [BPPLiquidGlass isNativeLiquidGlassRuntimeAvailable] ? @"iOS 26+ UIGlassEffect" : @"Material Blur",
                      g.lastNativePatchStatus,
                      (unsigned long)b.hookedTargetSummary.count,
                      b.hookedTargetSummary.count ? [b.hookedTargetSummary componentsJoinedByString:@"\n"] : @"无",
                      (unsigned long)p.hookedTargetSummary.count,
                      p.hookedTargetSummary.count ? [p.hookedTargetSummary componentsJoinedByString:@"\n"] : @"无",
                      (unsigned long)d.hookedTargetSummary.count,
                      d.hookedTargetSummary.count ? [d.hookedTargetSummary componentsJoinedByString:@"\n"] : @"动态待匹配",
                      (unsigned long)g.hookedTargetSummary.count,
                      g.hookedTargetSummary.count ? [g.hookedTargetSummary componentsJoinedByString:@"\n"] : @"无"];
    [self showAlertWithTitle:@"BiliPurePlus 运行诊断" message:info];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
