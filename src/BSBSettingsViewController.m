#import "BSBSettingsViewController.h"
#import "BSBAPIClient.h"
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
        return [NSString stringWithFormat:@"%ld 小时 %ld 分 %ld 秒", (long)hours, (long)mins, (long)secs];
    }
    if (mins > 0) {
        return [NSString stringWithFormat:@"%ld 分 %ld 秒", (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%ld 秒", (long)secs];
}

static UIImage *BSBColorDotImage(UIColor *color, CGFloat diameter) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        [color setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, diameter, diameter)] fill];
    }];
}

#pragma mark - Current Video Segments Sub-Controller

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
        BOOL ok = [bridge seekActivePlayerToTime:jumpTarget];
        if (ok) {
            [self dismissViewControllerAnimated:YES completion:nil];
        } else {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法跳转"
                                                                           message:@"当前未检测到活跃的视频播放器实例，请先开始播放视频。"
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        }
    }
}

@end

#pragma mark - Main Plugin Settings Menu Controller

typedef NS_ENUM(NSInteger, BSBSection) {
    BSBSectionOverview   = 0,
    BSBSectionCategories = 1,
    BSBSectionPlayback   = 2,
    BSBSectionMenuEntry  = 3,
    BSBSectionServer     = 4,
    BSBSectionTools      = 5,
    BSBSectionCount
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

        // Avoid stacking duplicate menus if already presented
        if ([top isKindOfClass:[BSBSettingsViewController class]]) {
            return;
        }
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
    self.title = @"空降助手设置";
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
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 84)];
    header.backgroundColor = [UIColor clearColor];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = @"BiliSponsorBlock · 哔哩哔哩空降助手";
    titleLbl.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    titleLbl.textColor = BSBPinkColor();
    titleLbl.textAlignment = NSTextAlignmentCenter;
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *statsLbl = [[UILabel alloc] init];
    statsLbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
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
    self.headerStatsLabel.text = [NSString stringWithFormat:@"累计自动跳过 %ld 次 · 已为您节省 %@\n零依赖纯动态库注入版 v1.0",
                                  (long)cfg.totalSkippedCount,
                                  BSBFormatSavedTime(cfg.totalSavedSeconds)];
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
    return BSBSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ((BSBSection)section) {
        case BSBSectionOverview:   return 2;
        case BSBSectionCategories: return (NSInteger)[BSBConfig allCategories].count;
        case BSBSectionPlayback:   return 4;
        case BSBSectionMenuEntry:  return 3;
        case BSBSectionServer:     return 4;
        case BSBSectionTools:      return 4;
        default:                   return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ((BSBSection)section) {
        case BSBSectionOverview:   return @"总控与当前视频";
        case BSBSectionCategories: return @"片段分类独立策略";
        case BSBSectionPlayback:   return @"跳过与播放器外观";
        case BSBSectionMenuEntry:  return @"插件菜单唤出方式";
        case BSBSectionServer:     return @"服务器节点 (Re:BilibiliSponsorBlock)";
        case BSBSectionTools:      return @"诊断与维护";
        default:                   return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == BSBSectionMenuEntry) {
        return @"建议至少保留一种唤出方式，避免无法重新进入插件设置。";
    }
    if (section == BSBSectionServer) {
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

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == BSBSectionOverview) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"启用空降助手";
            cell.accessoryView = [self makeSwitchWithTag:100 isOn:cfg.enabled];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = @"当前视频空降片段";
        cell.detailTextLabel.text = bridge.currentBVID
            ? [NSString stringWithFormat:@"%@ · %lu 个片段", bridge.currentBVID, (unsigned long)bridge.currentSegments.count]
            : (bridge.lastStatusMessage ?: @"未检测到正在播放的视频");
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == BSBSectionCategories) {
        BSBCategoryInfo *cat = [BSBConfig allCategories][(NSUInteger)indexPath.row];
        BSBActionPolicy policy = [cfg policyForCategory:cat.key];

        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.imageView.image = BSBColorDotImage(cat.color, 12.0);
        cell.textLabel.text = cat.displayName;
        cell.detailTextLabel.text = [BSBConfig policyDisplayName:policy];
        cell.detailTextLabel.textColor = (policy == BSBActionPolicyDisabled) ? [UIColor tertiaryLabelColor] : BSBPinkColor();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == BSBSectionPlayback) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"显示跳过提示条";
            cell.detailTextLabel.text = @"自动跳过后显示 5 秒撤销按钮";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryView = [self makeSwitchWithTag:200 isOn:cfg.showSkipToast];
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"进度条彩色片段标记";
            cell.detailTextLabel.text = @"在播放器进度条上高亮标注空降区间";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryView = [self makeSwitchWithTag:201 isOn:cfg.showProgressBarMarkers];
            return cell;
        }
        if (indexPath.row == 2) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"拖进片段中间时仍跳过";
            cell.detailTextLabel.text = @"关闭时仅从片段开头进入才自动跳过";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryView = [self makeSwitchWithTag:202 isOn:cfg.skipOnSeekIntoMiddle];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = @"最短跳过片段时长";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f 秒", cfg.minSegmentDuration];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == BSBSectionMenuEntry) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        if (indexPath.row == 0) {
            cell.textLabel.text = @"自动注入 B 站设置页";
            cell.detailTextLabel.text = @"在「我的 → 设置」顶部注入空降助手入口";
            cell.accessoryView = [self makeSwitchWithTag:300 isOn:cfg.enableSettingsInjection];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"双指长按唤出菜单";
            cell.detailTextLabel.text = @"任意页面双指长按 0.6 秒打开设置菜单";
            cell.accessoryView = [self makeSwitchWithTag:301 isOn:cfg.enableGestureTrigger];
        } else {
            cell.textLabel.text = @"显示边缘悬浮球";
            cell.detailTextLabel.text = @"可拖动并自动贴边的快捷入口按钮";
            cell.accessoryView = [self makeSwitchWithTag:302 isOn:cfg.showFloatingButton];
        }
        return cell;
    }

    if (indexPath.section == BSBSectionServer) {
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

    // BSBSectionTools
    if (indexPath.row == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = @"运行状态与 Hook 诊断";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"已挂载 %lu 个 Hook · 播放器: %@",
                                     (unsigned long)bridge.hookedTargetSummary.count,
                                     bridge.activePlayerClassName ?: @"待激活"];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"输出调试日志 (NSLog)";
        cell.accessoryView = [self makeSwitchWithTag:400 isOn:cfg.enableDebugLog];
        return cell;
    }
    if (indexPath.row == 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"清空跳过统计数据";
        cell.textLabel.textColor = [UIColor systemOrangeColor];
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"恢复默认设置";
    cell.textLabel.textColor = [UIColor systemRedColor];
    return cell;
}

#pragma mark - Actions & Switch Callbacks

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        case 100: cfg.enabled = sw.isOn; break;
        case 200: cfg.showSkipToast = sw.isOn; break;
        case 201: cfg.showProgressBarMarkers = sw.isOn; break;
        case 202: cfg.skipOnSeekIntoMiddle = sw.isOn; break;
        case 300: cfg.enableSettingsInjection = sw.isOn; break;
        case 301: cfg.enableGestureTrigger = sw.isOn; break;
        case 302: cfg.showFloatingButton = sw.isOn; break;
        case 400: cfg.enableDebugLog = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == BSBSectionOverview && indexPath.row == 1) {
        BSBVideoSegmentsViewController *vc = [[BSBVideoSegmentsViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }

    if (indexPath.section == BSBSectionCategories) {
        BSBCategoryInfo *cat = [BSBConfig allCategories][(NSUInteger)indexPath.row];
        [self presentPolicyPickerForCategory:cat];
        return;
    }

    if (indexPath.section == BSBSectionPlayback && indexPath.row == 3) {
        [self presentMinDurationPicker];
        return;
    }

    if (indexPath.section == BSBSectionServer) {
        if (indexPath.row == 0) {
            [self presentServerPicker];
        } else if (indexPath.row == 1) {
            [self runServerConnectivityTest];
        } else if (indexPath.row == 2) {
            [self syncServerList];
        } else if (indexPath.row == 3) {
            [[BSBAPIClient sharedClient] clearCache];
            [self showAlertWithTitle:@"缓存已清除" message:@"下次播放视频时将重新从服务器获取最新空降片段。"];
        }
        return;
    }

    if (indexPath.section == BSBSectionTools) {
        if (indexPath.row == 0) {
            [self presentDiagnosticsAlert];
        } else if (indexPath.row == 2) {
            [cfg resetStatistics];
            [self showAlertWithTitle:@"统计已重置" message:@"累计跳过次数和节省时长已清零。"];
        } else if (indexPath.row == 3) {
            UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"恢复默认设置？"
                                                                             message:@"将把所有分类策略、服务器节点与开关恢复为出厂默认值。"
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

#pragma mark - Picker Sheets & Helpers

- (void)presentPolicyPickerForCategory:(BSBCategoryInfo *)cat {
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
        if (p == current) {
            title = [@"✓ " stringByAppendingString:title];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [cfg setPolicy:p forCategory:cat.key];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self configurePopoverIfNeeded:sheet];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentMinDurationPicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"最短跳过片段时长"
                                                                   message:@"短于此时长的片段不会自动跳过"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *options = @[@0.0, @0.5, @1.0, @2.0, @3.0, @5.0];
    for (NSNumber *val in options) {
        NSString *title = [NSString stringWithFormat:@"%.1f 秒", val.doubleValue];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [BSBConfig sharedConfig].minSegmentDuration = val.doubleValue;
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self configurePopoverIfNeeded:sheet];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentServerPicker {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择服务器节点"
                                                                   message:[NSString stringWithFormat:@"当前：%@", cfg.serverURL]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (BSBServerNode *node in cfg.serverNodes) {
        NSString *prefix = [node.url isEqualToString:cfg.serverURL] ? @"✓ " : @"";
        NSString *title = [NSString stringWithFormat:@"%@%@", prefix, node.name];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            cfg.serverURL = node.url;
            [[BSBAPIClient sharedClient] clearCache];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"手动输入自定义服务器地址…" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self presentCustomServerInput];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self configurePopoverIfNeeded:sheet];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentCustomServerInput {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"自定义 BSB 服务器地址"
                                                                   message:@"请输入兼容 SponsorBlock 协议的 HTTPS 节点地址（不含末尾斜杠）"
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
                    [self showAlertWithTitle:@"同步失败" message:(error.localizedDescription ?: @"请检查网络连接（可能需要代理访问 GitHub）")];
                }
            }];
        }];
    }];
}

- (void)presentDiagnosticsAlert {
    BSBPlayerBridge *b = [BSBPlayerBridge sharedBridge];
    NSString *hooks = b.hookedTargetSummary.count > 0
        ? [b.hookedTargetSummary componentsJoinedByString:@"\n"]
        : @"（暂无）";
    NSString *info = [NSString stringWithFormat:
                      @"当前视频: %@ (CID: %@)\n"
                      @"播放器类: %@\n"
                      @"当前进度: %.1fs / %.1fs\n"
                      @"片段数量: %lu\n"
                      @"状态: %@\n\n"
                      @"已挂载的 Runtime Hook:\n%@",
                      b.currentBVID ?: @"无",
                      b.currentCID ?: @"无",
                      b.activePlayerClassName ?: @"未激活",
                      b.lastKnownPlaybackTime,
                      b.lastKnownDuration,
                      (unsigned long)b.currentSegments.count,
                      b.lastStatusMessage ?: @"-",
                      hooks];
    [self showAlertWithTitle:@"运行诊断信息" message:info];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)configurePopoverIfNeeded:(UIAlertController *)sheet {
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
    }
}

@end
