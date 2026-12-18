#import "BSBSettingsViewController.h"
#import "BPPDanmakuMerger.h"
#import "BPPPurifier.h"
#import "BPPVideoDownloadOverlay.h"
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

static UIImage *BPPIconBadgeImage(NSString *symbolName, UIColor *bgColor) {
    CGFloat size = 29.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        [bgColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:7.0] fill];

        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.5 weight:UIImageSymbolWeightSemibold];
        UIImage *sym = [[UIImage systemImageNamed:symbolName withConfiguration:symCfg] imageWithTintColor:[UIColor whiteColor]
                                                                                            renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (sym) {
            CGSize s = sym.size;
            CGRect r = CGRectMake((size - s.width) * 0.5, (size - s.height) * 0.5, s.width, s.height);
            [sym drawInRect:r];
        }
    }];
}

static void BPPConfigurePopover(UIAlertController *sheet, UIView *sourceView) {
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = sourceView;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(sourceView.bounds), CGRectGetMidY(sourceView.bounds), 1, 1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
    }
}

#pragma mark - Shared Base Settings Controller

@interface BPPBaseSettingsViewController : UITableViewController
- (UISwitch *)makeSwitchWithTag:(NSInteger)tag isOn:(BOOL)isOn;
- (UITableViewCell *)switchCellTitle:(NSString *)title subtitle:(nullable NSString *)subtitle tag:(NSInteger)tag isOn:(BOOL)isOn;
- (UITableViewCell *)valueCellTitle:(NSString *)title detail:(nullable NSString *)detail accentDetail:(BOOL)accent disclosure:(BOOL)disclosure;
- (UITableViewCell *)subtitleCellTitle:(NSString *)title subtitle:(nullable NSString *)subtitle disclosure:(BOOL)disclosure;
- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message;
- (void)handleSwitchChanged:(UISwitch *)sw;
- (void)refreshContent;
@end

@implementation BPPBaseSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.tintColor = BSBPinkColor();
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onExternalUpdate)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onExternalUpdate)
                                                 name:BSBPlayerStateDidUpdateNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onExternalUpdate {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshContent];
    });
}

- (void)refreshContent {
    [self.tableView reloadData];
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
        cell.detailTextLabel.numberOfLines = 0;
    }
    cell.accessoryView = [self makeSwitchWithTag:tag isOn:isOn];
    return cell;
}

- (UITableViewCell *)valueCellTitle:(NSString *)title detail:(nullable NSString *)detail accentDetail:(BOOL)accent disclosure:(BOOL)disclosure {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.detailTextLabel.text = detail;
    cell.detailTextLabel.textColor = accent ? BSBPinkColor() : [UIColor secondaryLabelColor];
    cell.accessoryType = disclosure ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (UITableViewCell *)subtitleCellTitle:(NSString *)title subtitle:(nullable NSString *)subtitle disclosure:(BOOL)disclosure {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.detailTextLabel.text = subtitle;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.numberOfLines = 0;
    cell.accessoryType = disclosure ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    // Overridden by subclasses
}

@end

#pragma mark - Sub-Page 1a: Current Video Segments

@interface BSBVideoSegmentsViewController : BPPBaseSettingsViewController
@end

@implementation BSBVideoSegmentsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"当前视频空降片段";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"刷新"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(reloadSegments)];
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
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [self valueCellTitle:@"当前 BV 号" detail:(bridge.currentBVID ?: @"未检测到") accentDetail:NO disclosure:NO];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [self valueCellTitle:@"当前 CID" detail:(bridge.currentCID ?: @"自动匹配") accentDetail:NO disclosure:NO];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        NSString *bv = bridge.currentBVID;
        BOOL whitelisted = bv.length > 0 && [[BSBConfig sharedConfig].whitelistedBVIDs containsObject:bv];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = whitelisted ? @"将此视频移出白名单" : @"将此视频加入白名单";
        cell.textLabel.textColor = bv.length > 0 ? BSBPinkColor() : [UIColor secondaryLabelColor];
        cell.selectionStyle = bv.length > 0 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSArray<BSBSegment *> *segs = bridge.currentSegments;
    if (segs.count == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = bridge.lastStatusMessage ?: @"暂无空降片段";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    BSBSegment *seg = segs[(NSUInteger)indexPath.row];
    BSBCategoryInfo *info = [BSBConfig categoryInfoForKey:seg.category];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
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

#pragma mark - Sub-Page 1b: SponsorBlock Category Policies

@interface BSBCategoriesViewController : BPPBaseSettingsViewController
@end

@implementation BSBCategoriesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"空降分类独立策略";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[BSBConfig allCategories].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBCategoryInfo *cat = [BSBConfig allCategories][(NSUInteger)indexPath.row];
    BSBActionPolicy policy = [[BSBConfig sharedConfig] policyForCategory:cat.key];

    UITableViewCell *cell = [self valueCellTitle:cat.displayName
                                          detail:[BSBConfig policyDisplayName:policy]
                                    accentDetail:(policy != BSBActionPolicyDisabled)
                                      disclosure:YES];
    cell.imageView.image = BSBColorDotImage(cat.color, 12.0);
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

#pragma mark - Sub-Page 1: SponsorBlock Settings & Servers

@interface BPPSponsorBlockSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPSponsorBlockSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"空降助手";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return 4;
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"功能总控";
    if (section == 1) return @"跳过行为与显示";
    return @"社区服务器节点";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"仅发送 BV 号 SHA-256 前 4 位哈希前缀查询片段，不上传账号信息与观看历史。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            return [self switchCellTitle:@"启用空降助手" subtitle:@"自动跳过恰饭赞助、片头片尾等社区标记片段" tag:100 isOn:cfg.enabled];
        }
        if (indexPath.row == 1) {
            NSString *sub = bridge.currentBVID
                ? [NSString stringWithFormat:@"%@ · %lu 个片段", bridge.currentBVID, (unsigned long)bridge.currentSegments.count]
                : (bridge.lastStatusMessage ?: @"未检测到正在播放的视频");
            return [self subtitleCellTitle:@"当前视频空降片段" subtitle:sub disclosure:YES];
        }
        return [self valueCellTitle:@"片段分类独立策略"
                             detail:[NSString stringWithFormat:@"%lu / %lu 类启用",
                                     (unsigned long)cfg.activeCategoryKeys.count,
                                     (unsigned long)[BSBConfig allCategories].count]
                       accentDetail:YES
                         disclosure:YES];
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) return [self switchCellTitle:@"跳过提示条（带 5 秒撤销）" subtitle:@"自动跳过后可一键撤销回退" tag:101 isOn:cfg.showSkipToast];
        if (indexPath.row == 1) return [self switchCellTitle:@"进度条彩色片段标记" subtitle:@"在播放器进度条上高亮标注空降区间" tag:102 isOn:cfg.showProgressBarMarkers];
        if (indexPath.row == 2) return [self switchCellTitle:@"拖进片段中间时仍跳过" subtitle:@"关闭时仅从开头进入才自动跳过" tag:103 isOn:cfg.skipOnSeekIntoMiddle];
        return [self valueCellTitle:@"最短跳过片段时长"
                             detail:[NSString stringWithFormat:@"%.1f 秒", cfg.minSegmentDuration]
                       accentDetail:NO
                         disclosure:YES];
    }

    if (indexPath.row == 0) {
        UITableViewCell *cell = [self subtitleCellTitle:@"选择服务器节点 / 自定义地址" subtitle:cfg.serverURL disclosure:YES];
        cell.detailTextLabel.textColor = BSBPinkColor();
        return cell;
    }
    if (indexPath.row == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"测试当前节点连通性与延迟";
        cell.textLabel.textColor = BSBPinkColor();
        return cell;
    }
    if (indexPath.row == 2) {
        return [self subtitleCellTitle:@"同步社区最新镜像列表"
                              subtitle:[NSString stringWithFormat:@"当前已载入 %lu 个可用节点", (unsigned long)cfg.serverNodes.count]
                            disclosure:NO];
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"清除本地片段缓存";
    return cell;
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        case 100: cfg.enabled = sw.isOn; break;
        case 101: cfg.showSkipToast = sw.isOn; break;
        case 102: cfg.showProgressBarMarkers = sw.isOn; break;
        case 103: cfg.skipOnSeekIntoMiddle = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[BSBVideoSegmentsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 2) {
            [self.navigationController pushViewController:[[BSBCategoriesViewController alloc] init] animated:YES];
        }
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 3) {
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
        return;
    }
    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            [self presentServerPicker];
        } else if (indexPath.row == 1) {
            [self runServerConnectivityTest];
        } else if (indexPath.row == 2) {
            [self syncServerList];
        } else if (indexPath.row == 3) {
            [[BSBAPIClient sharedClient] clearCache];
            [self showAlertWithTitle:@"缓存已清除" message:@"下次播放视频时将重新从服务器拉取最新空降片段。"];
        }
    }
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

@end

#pragma mark - Sub-Page 2b: Mine Page Granular Purification

@interface BPPMinePurifySettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPMinePurifySettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"「我的」页面精简";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 5;
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"模块开关";
    if (section == 1) return @"自选隐藏项目";
    return @"快捷预设";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"「离线缓存 / 历史记录 / 我的收藏 / 稍后再看」及「设置」入口始终受保护，不会被误隐藏。修改后切换或重启 B 站立即生效。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == 0) {
        return [self switchCellTitle:@"启用「我的」页面精简"
                            subtitle:@"按下方勾选自动清理个人页多余推广与冗余入口"
                                 tag:250
                                isOn:cfg.minePurifyEnabled];
    }

    if (indexPath.section == 1) {
        switch (indexPath.row) {
            case 0: return [self switchCellTitle:@"隐藏大会员推广横幅"
                                        subtitle:@"移除粉色「我的大会员 / 大会员中心」横幅卡片"
                                             tag:251
                                            isOn:cfg.mineHideVipBanner];
            case 1: return [self switchCellTitle:@"隐藏「创作中心」区块"
                                        subtitle:@"隐藏创作中心、稿件管理、创作激励、开播福利与发布按钮"
                                             tag:252
                                            isOn:cfg.mineHideCreatorCenter];
            case 2: return [self switchCellTitle:@"隐藏活动与年度报告横幅"
                                        subtitle:@"移除年度报告、限时福利等插播推广条"
                                             tag:253
                                            isOn:cfg.mineHideActivityBanner];
            case 3: return [self switchCellTitle:@"隐藏「我的服务」推广与娱乐项"
                                        subtitle:@"隐藏小程序、课程、免流量、个性装扮、钱包、游戏、会员购、我的直播等"
                                             tag:254
                                            isOn:cfg.mineHideRecommendServices];
            default: return [self switchCellTitle:@"隐藏「更多服务」次要项"
                                         subtitle:@"隐藏联系客服、青少年模式等非核心入口（始终保留「设置」）"
                                              tag:255
                                             isOn:cfg.mineHideMoreServices];
        }
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"一键极简（开启全部 5 项精简）";
        cell.textLabel.textColor = BSBPinkColor();
    } else {
        cell.textLabel.text = @"全部恢复显示（取消勾选全部 5 项）";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
    }
    return cell;
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        case 250: cfg.minePurifyEnabled = sw.isOn; break;
        case 251: cfg.mineHideVipBanner = sw.isOn; break;
        case 252: cfg.mineHideCreatorCenter = sw.isOn; break;
        case 253: cfg.mineHideActivityBanner = sw.isOn; break;
        case 254: cfg.mineHideRecommendServices = sw.isOn; break;
        case 255: cfg.mineHideMoreServices = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 2) return;

    BSBConfig *cfg = [BSBConfig sharedConfig];
    BOOL enableAll = (indexPath.row == 0);
    cfg.minePurifyEnabled = YES;
    cfg.mineHideVipBanner = enableAll;
    cfg.mineHideCreatorCenter = enableAll;
    cfg.mineHideActivityBanner = enableAll;
    cfg.mineHideRecommendServices = enableAll;
    cfg.mineHideMoreServices = enableAll;
}

@end

#pragma mark - Sub-Page 2: Purifier Settings

@interface BPPPurifierSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPPurifierSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"界面与广告净化";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 1;
    if (section == 2) return 5;
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"净化总控";
    if (section == 1) return @"个人主页精简";
    if (section == 2) return @"开屏与信息流净化";
    return @"底部导航栏与分享";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"已内置双列瀑布流奇偶对齐修复，过滤广告或通栏大图后不会留下半行空缺。";
    }
    if (section == 3) {
        return @"底部导航栏精简选项建议重启 B 站 App 后获得最完整效果。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == 0) {
        return [self switchCellTitle:@"启用净化神器" subtitle:@"控制所有去广告、页面精简与链接净化功能" tag:200 isOn:cfg.purifierEnabled];
    }

    if (indexPath.section == 1) {
        NSString *status = cfg.minePurifyEnabled
            ? [NSString stringWithFormat:@"已精简 %ld / 5 项", (long)[cfg enabledMinePurifyOptionCount]]
            : @"已关闭";
        return [self valueCellTitle:@"「我的」页面精简项" detail:status accentDetail:cfg.minePurifyEnabled disclosure:YES];
    }

    if (indexPath.section == 2) {
        switch (indexPath.row) {
            case 0: return [self switchCellTitle:@"去除开屏广告" subtitle:@"拦截开屏接口并自动跳过开屏广告页" tag:201 isOn:cfg.purifySplashAds];
            case 1: return [self switchCellTitle:@"去除首页与详情页广告" subtitle:@"过滤推广卡片、商单流与 Banner 广告" tag:202 isOn:cfg.purifyFeedAds];
            case 2: return [self switchCellTitle:@"去除首页通栏大视频卡片" subtitle:@"消除整行自动播放大图，保持整齐双列" tag:207 isOn:cfg.purifyHideBigCards];
            case 3: return [self switchCellTitle:@"隐藏首页竖屏/直播卡片" subtitle:@"让首页更专注于常规横屏投稿" tag:204 isOn:cfg.purifyHideVerticalCards];
            default: {
                NSString *detail = cfg.blockedKeywords.count > 0
                    ? [NSString stringWithFormat:@"已设 %lu 个词", (unsigned long)cfg.blockedKeywords.count]
                    : @"未设置";
                return [self valueCellTitle:@"防剧透 / 标题党屏蔽词" detail:detail accentDetail:(cfg.blockedKeywords.count > 0) disclosure:YES];
            }
        }
    }

    if (indexPath.row == 0) return [self switchCellTitle:@"隐藏底部「发布 (+)」按钮" subtitle:@"隐藏底栏中间的粉色投稿加号按钮" tag:205 isOn:cfg.purifyHidePublishTab];
    if (indexPath.row == 1) return [self switchCellTitle:@"隐藏底部「会员购」Tab" subtitle:@"精简底部导航栏商城标签" tag:206 isOn:cfg.purifyHideMallTab];
    return [self switchCellTitle:@"纯净分享链接" subtitle:@"复制/分享时自动移除 vd_source 等追踪参数" tag:203 isOn:cfg.purifyCleanShareURL];
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        case 200: cfg.purifierEnabled = sw.isOn; break;
        case 201: cfg.purifySplashAds = sw.isOn; break;
        case 202: cfg.purifyFeedAds = sw.isOn; break;
        case 203: cfg.purifyCleanShareURL = sw.isOn; break;
        case 204: cfg.purifyHideVerticalCards = sw.isOn; break;
        case 205: cfg.purifyHidePublishTab = sw.isOn; break;
        case 206: cfg.purifyHideMallTab = sw.isOn; break;
        case 207: cfg.purifyHideBigCards = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 0) {
        [self.navigationController pushViewController:[[BPPMinePurifySettingsViewController alloc] init] animated:YES];
        return;
    }
    if (indexPath.section == 2 && indexPath.row == 4) {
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
}

@end

#pragma mark - Sub-Page 3: Danmaku Merger Settings

@interface BPPDanmakuSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPDanmakuSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"弹幕防刷屏合并";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"模块开关" : @"合并参数与过滤";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"自动把时间窗口内相同或高度相似的刷屏弹幕合并为一条，并在末尾显示计数角标。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (indexPath.section == 0) {
        return [self switchCellTitle:@"启用弹幕防刷屏合并" subtitle:@"自动合并重复/高频相似弹幕并显示 ×N" tag:300 isOn:cfg.danmakuMergeEnabled];
    }
    if (indexPath.row == 0) {
        return [self valueCellTitle:@"合并时间窗口" detail:[NSString stringWithFormat:@"%.0f 秒内", cfg.danmakuMergeWindow] accentDetail:NO disclosure:YES];
    }
    if (indexPath.row == 1) {
        return [self valueCellTitle:@"最小合并角标阈值" detail:[NSString stringWithFormat:@"≥ %ld 条", (long)cfg.danmakuMinMergeCount] accentDetail:NO disclosure:YES];
    }
    if (indexPath.row == 2) {
        return [self valueCellTitle:@"合并角标样式" detail:[BSBConfig badgeStyleDisplayName:cfg.danmakuBadgeStyle] accentDetail:YES disclosure:YES];
    }
    return [self switchCellTitle:@"弹幕同步过滤防剧透词" subtitle:@"同步屏蔽「界面与广告净化」中设置的屏蔽词" tag:301 isOn:cfg.danmakuFilterKeywords];
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (sw.tag == 300) cfg.danmakuMergeEnabled = sw.isOn;
    else if (sw.tag == 301) cfg.danmakuFilterKeywords = sw.isOn;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;

    if (indexPath.row == 0) {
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
    } else if (indexPath.row == 1) {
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
    } else if (indexPath.row == 2) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"合并角标样式"
                                                                       message:@"选择合并后弹幕的计数显示风格"
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *sNum in @[@(BPPDanmakuBadgeStyleTimes), @(BPPDanmakuBadgeStyleBracket), @(BPPDanmakuBadgeStyleParen)]) {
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
}

@end

#pragma mark - Sub-Page 4: Video Downloader Settings

@interface BPPDownloaderSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPDownloaderSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"视频下载";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"视频页内按钮" : @"手动下载工具";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"开启后，视频页会在「点赞 / 不喜欢 / 投币 / 收藏 / 分享」同排原生内嵌「下载」按钮，点击即可后台下载并保存到相册或「文件」。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0) {
        return [self switchCellTitle:@"视频页操作栏内嵌下载按钮"
                            subtitle:@"与点赞/投币/收藏/分享同排原生显示「下载」"
                                 tag:600
                                isOn:cfg.showVideoDownloadButton];
    }
    if (indexPath.row == 0) {
        NSString *sub = bridge.currentBVID.length > 0
            ? [NSString stringWithFormat:@"当前识别：%@（点击下载 MP4）", bridge.currentBVID]
            : @"请先点开任意视频播放后再点击此处";
        UITableViewCell *cell = [self subtitleCellTitle:@"立即下载当前播放的视频" subtitle:sub disclosure:YES];
        if (bridge.currentBVID.length > 0) {
            cell.textLabel.textColor = BSBPinkColor();
        }
        return cell;
    }
    return [self subtitleCellTitle:@"输入 BV 号或链接下载" subtitle:@"支持粘贴 BV1xxxxxxxxx 或 B 站分享文案" disclosure:YES];
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    if (sw.tag == 600) {
        [BSBConfig sharedConfig].showVideoDownloadButton = sw.isOn;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;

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

@end

#pragma mark - Sub-Page 5: Menu Entry & Floating Button Appearance

@interface BPPAppearanceSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPAppearanceSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"菜单入口与悬浮球";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"插件菜单唤出方式" : @"悬浮球外观与体验";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"悬浮球支持任意拖动并记忆贴边高度，开启闲置半透明后 3.5 秒无操作自动淡化，不遮挡视频画面。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) return [self switchCellTitle:@"自动注入 B 站设置页" subtitle:@"在「我的 → 设置」顶部和导航栏显示入口" tag:400 isOn:cfg.enableSettingsInjection];
        if (indexPath.row == 1) return [self switchCellTitle:@"双指长按唤出菜单" subtitle:@"任意界面双指长按 0.6 秒震动打开设置" tag:401 isOn:cfg.enableGestureTrigger];
        return [self switchCellTitle:@"显示屏幕边缘悬浮球" subtitle:@"可拖动贴边的快捷菜单入口" tag:402 isOn:cfg.showFloatingButton];
    }
    if (indexPath.row == 0) {
        return [self valueCellTitle:@"悬浮球样式"
                             detail:[BSBConfig floatingStyleDisplayName:cfg.floatingButtonStyle]
                       accentDetail:YES
                         disclosure:YES];
    }
    return [self switchCellTitle:@"闲置自动半透明贴边" subtitle:@"3.5 秒无操作后淡化至低存在感状态" tag:403 isOn:cfg.floatingButtonAutoFade];
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    switch (sw.tag) {
        case 400: cfg.enableSettingsInjection = sw.isOn; break;
        case 401: cfg.enableGestureTrigger = sw.isOn; break;
        case 402: cfg.showFloatingButton = sw.isOn; break;
        case 403: cfg.floatingButtonAutoFade = sw.isOn; break;
        default: break;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 0) {
        BSBConfig *cfg = [BSBConfig sharedConfig];
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择悬浮球样式"
                                                                       message:@"即时预览，自动适配浅色与深色模式"
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *styles = @[
            @(BPPFloatingButtonStyleGlassIcon),
            @(BPPFloatingButtonStyleEdgePill),
            @(BPPFloatingButtonStyleDarkGlass)
        ];
        for (NSNumber *num in styles) {
            BPPFloatingButtonStyle st = (BPPFloatingButtonStyle)num.integerValue;
            NSString *title = [BSBConfig floatingStyleDisplayName:st];
            if (st == cfg.floatingButtonStyle) title = [@"✓ " stringByAppendingString:title];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                cfg.floatingButtonStyle = st;
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        BPPConfigurePopover(sheet, self.view);
        [self presentViewController:sheet animated:YES completion:nil];
    }
}

@end

#pragma mark - Sub-Page 6: Diagnostics & Maintenance

@interface BPPToolsSettingsViewController : BPPBaseSettingsViewController
@end

@implementation BPPToolsSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"运行诊断与维护";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"运行诊断" : @"数据与重置";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            NSUInteger totalHooks = bridge.hookedTargetSummary.count +
                                    [BPPPurifier sharedPurifier].hookedTargetSummary.count +
                                    [BPPDanmakuMerger sharedMerger].hookedTargetSummary.count;
            return [self subtitleCellTitle:@"运行状态与全模块 Hook 诊断"
                                  subtitle:[NSString stringWithFormat:@"已挂载 %lu 个 Hook · 播放器：%@",
                                            (unsigned long)totalHooks,
                                            bridge.activePlayerClassName ?: @"待激活"]
                                disclosure:YES];
        }
        return [self switchCellTitle:@"输出调试日志 (NSLog)" subtitle:@"仅排错时开启" tag:500 isOn:cfg.enableDebugLog];
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"清空所有统计数据";
        cell.textLabel.textColor = [UIColor systemOrangeColor];
    } else {
        cell.textLabel.text = @"恢复全部默认设置";
        cell.textLabel.textColor = [UIColor systemRedColor];
    }
    return cell;
}

- (void)handleSwitchChanged:(UISwitch *)sw {
    if (sw.tag == 500) {
        [BSBConfig sharedConfig].enableDebugLog = sw.isOn;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == 0 && indexPath.row == 0) {
        BSBPlayerBridge *b = [BSBPlayerBridge sharedBridge];
        BPPPurifier *p = [BPPPurifier sharedPurifier];
        BPPDanmakuMerger *d = [BPPDanmakuMerger sharedMerger];

        NSString *info = [NSString stringWithFormat:
                          @"视频：%@ (CID：%@ · 来源：%@)\n"
                          @"播放器：%@ (%.1fs / %.1fs)\n"
                          @"下载按钮：%@\n"
                          @"片段数：%lu · 本次合并弹幕：%ld\n"
                          @"「我的」页精简：%@ (%ld/5)\n\n"
                          @"[空降 Hooks (%lu)]\n%@\n\n"
                          @"[净化 Hooks (%lu)]\n%@\n\n"
                          @"[弹幕 Hooks (%lu)]\n%@",
                          b.currentBVID ?: @"无",
                          b.currentCID ?: @"无",
                          b.lastDetectionSource ?: @"待检测",
                          b.activePlayerClassName ?: @"未激活",
                          b.lastKnownPlaybackTime,
                          b.lastKnownDuration,
                          [BPPVideoDownloadOverlay sharedOverlay].lastAttachStatus ?: @"待挂载",
                          (unsigned long)b.currentSegments.count,
                          (long)d.sessionMergedCount,
                          cfg.minePurifyEnabled ? @"已开启" : @"已关闭",
                          (long)[cfg enabledMinePurifyOptionCount],
                          (unsigned long)b.hookedTargetSummary.count,
                          b.hookedTargetSummary.count ? [b.hookedTargetSummary componentsJoinedByString:@"\n"] : @"无",
                          (unsigned long)p.hookedTargetSummary.count,
                          p.hookedTargetSummary.count ? [p.hookedTargetSummary componentsJoinedByString:@"\n"] : @"无",
                          (unsigned long)d.hookedTargetSummary.count,
                          d.hookedTargetSummary.count ? [d.hookedTargetSummary componentsJoinedByString:@"\n"] : @"动态待匹配"];
        [self showAlertWithTitle:@"BiliPurePlus 运行诊断" message:info];
        return;
    }

    if (indexPath.section == 1 && indexPath.row == 0) {
        [cfg resetStatistics];
        [self showAlertWithTitle:@"统计已重置" message:@"空降、净化与弹幕合并计数均已清零。"];
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"恢复全部默认设置？"
                                                                         message:@"将把空降策略、净化选项、个人页精简、弹幕合并与悬浮球样式恢复为默认值。"
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [cfg resetToDefaults];
            [[BSBAPIClient sharedClient] clearCache];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }
}

@end

#pragma mark - Main Categorized Settings Hub

@interface BSBSettingsViewController ()
@property (nonatomic, strong) UILabel *statSkipValueLabel;
@property (nonatomic, strong) UILabel *statSkipSubLabel;
@property (nonatomic, strong) UILabel *statPurifyValueLabel;
@property (nonatomic, strong) UILabel *statDanmakuValueLabel;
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
    [self setupHeaderDashboard];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshHub)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshHub)
                                                 name:BSBPlayerStateDidUpdateNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIView *)buildStatColumnWithTitle:(NSString *)title
                          valueLabel:(UILabel * __strong *)valOut
                            subLabel:(UILabel * __strong _Nullable *)subOut {
    UIStackView *col = [[UIStackView alloc] init];
    col.axis = UILayoutConstraintAxisVertical;
    col.alignment = UIStackViewAlignmentCenter;
    col.spacing = 2.0;

    UILabel *val = [[UILabel alloc] init];
    val.font = [UIFont monospacedDigitSystemFontOfSize:16.5 weight:UIFontWeightBold];
    val.textColor = [UIColor labelColor];
    val.adjustsFontSizeToFitWidth = YES;
    val.minimumScaleFactor = 0.75;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor secondaryLabelColor];

    [col addArrangedSubview:val];
    [col addArrangedSubview:lbl];

    if (valOut) *valOut = val;
    if (subOut) *subOut = lbl;
    return col;
}

- (void)setupHeaderDashboard {
    CGFloat width = CGRectGetWidth(self.view.bounds) > 0 ? CGRectGetWidth(self.view.bounds) : 375.0;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 124.0)];
    header.backgroundColor = [UIColor clearColor];

    // Brand row: BiliPurePlus + v2.4.0 pill
    UIStackView *brandRow = [[UIStackView alloc] init];
    brandRow.axis = UILayoutConstraintAxisHorizontal;
    brandRow.alignment = UIStackViewAlignmentCenter;
    brandRow.spacing = 8.0;
    brandRow.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = @"BiliPurePlus";
    titleLbl.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor labelColor];

    UILabel *verBadge = [[UILabel alloc] init];
    verBadge.text = @"  v2.4.0  ";
    verBadge.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    verBadge.textColor = BSBPinkColor();
    verBadge.backgroundColor = [BSBPinkColor() colorWithAlphaComponent:0.14];
    verBadge.layer.cornerRadius = 9.0;
    verBadge.layer.masksToBounds = YES;
    [verBadge.heightAnchor constraintEqualToConstant:20.0].active = YES;

    [brandRow addArrangedSubview:titleLbl];
    [brandRow addArrangedSubview:verBadge];

    // Inset 3-column metrics card
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 14.0;
    card.layer.masksToBounds = YES;

    UILabel *skipVal = nil;
    UILabel *skipSub = nil;
    UILabel *purifyVal = nil;
    UILabel *dmVal = nil;

    UIView *col1 = [self buildStatColumnWithTitle:@"空降省时" valueLabel:&skipVal subLabel:&skipSub];
    UIView *col2 = [self buildStatColumnWithTitle:@"累计净化" valueLabel:&purifyVal subLabel:nil];
    UIView *col3 = [self buildStatColumnWithTitle:@"合并弹幕" valueLabel:&dmVal subLabel:nil];

    self.statSkipValueLabel = skipVal;
    self.statSkipSubLabel = skipSub;
    self.statPurifyValueLabel = purifyVal;
    self.statDanmakuValueLabel = dmVal;

    UIStackView *statsStack = [[UIStackView alloc] initWithArrangedSubviews:@[col1, col2, col3]];
    statsStack.axis = UILayoutConstraintAxisHorizontal;
    statsStack.distribution = UIStackViewDistributionFillEqually;
    statsStack.alignment = UIStackViewAlignmentCenter;
    statsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:statsStack];

    [header addSubview:brandRow];
    [header addSubview:card];

    [NSLayoutConstraint activateConstraints:@[
        [brandRow.topAnchor constraintEqualToAnchor:header.topAnchor constant:10.0],
        [brandRow.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],

        [card.topAnchor constraintEqualToAnchor:brandRow.bottomAnchor constant:12.0],
        [card.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20.0],
        [card.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20.0],
        [card.heightAnchor constraintEqualToConstant:66.0],

        [statsStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:8.0],
        [statsStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8.0],
        [statsStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:8.0],
        [statsStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-8.0]
    ]];

    self.tableView.tableHeaderView = header;
    [self updateHeaderStats];
}

- (void)updateHeaderStats {
    BSBConfig *cfg = [BSBConfig sharedConfig];
    self.statSkipValueLabel.text = BSBFormatSavedTime(cfg.totalSavedSeconds);
    self.statSkipSubLabel.text = [NSString stringWithFormat:@"空降 %ld 次", (long)cfg.totalSkippedCount];
    self.statPurifyValueLabel.text = [NSString stringWithFormat:@"%ld", (long)cfg.totalPurifiedCount];
    self.statDanmakuValueLabel.text = [NSString stringWithFormat:@"%ld", (long)cfg.totalMergedDanmakuCount];
}

- (void)refreshHub {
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
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 4;
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"核心功能模块";
    if (section == 1) return @"外观与快捷入口";
    return @"系统与维护";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"所有模块均可独立开关，不依赖越狱框架。";
    }
    return nil;
}

- (UITableViewCell *)hubCellWithSymbol:(NSString *)symbol
                                 color:(UIColor *)color
                                 title:(NSString *)title
                                detail:(NSString *)detail
                                active:(BOOL)active {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.imageView.image = BPPIconBadgeImage(symbol, color);
    cell.textLabel.text = title;
    cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    cell.detailTextLabel.text = detail;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = active ? [UIColor secondaryLabelColor] : [UIColor tertiaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BSBConfig *cfg = [BSBConfig sharedConfig];

    if (indexPath.section == 0) {
        switch (indexPath.row) {
            case 0: {
                NSString *status = cfg.enabled
                    ? [NSString stringWithFormat:@"已开启 · %lu 类", (unsigned long)cfg.activeCategoryKeys.count]
                    : @"已关闭";
                return [self hubCellWithSymbol:@"bolt.fill"
                                         color:BSBPinkColor()
                                         title:@"空降助手"
                                        detail:status
                                        active:cfg.enabled];
            }
            case 1: {
                NSString *status = cfg.purifierEnabled
                    ? (cfg.minePurifyEnabled
                       ? [NSString stringWithFormat:@"已开启 · 个人页 %ld/5", (long)[cfg enabledMinePurifyOptionCount]]
                       : @"已开启")
                    : @"已关闭";
                return [self hubCellWithSymbol:@"sparkles"
                                         color:[UIColor systemOrangeColor]
                                         title:@"界面与广告净化"
                                        detail:status
                                        active:cfg.purifierEnabled];
            }
            case 2: {
                NSString *status = cfg.danmakuMergeEnabled
                    ? [NSString stringWithFormat:@"已开启 · %.0f 秒", cfg.danmakuMergeWindow]
                    : @"已关闭";
                return [self hubCellWithSymbol:@"text.bubble.fill"
                                         color:[UIColor systemIndigoColor]
                                         title:@"弹幕防刷屏合并"
                                        detail:status
                                        active:cfg.danmakuMergeEnabled];
            }
            default: {
                NSString *status = cfg.showVideoDownloadButton ? @"页内按钮已开" : @"仅菜单手动";
                return [self hubCellWithSymbol:@"arrow.down.circle.fill"
                                         color:[UIColor systemTealColor]
                                         title:@"视频下载"
                                        detail:status
                                        active:cfg.showVideoDownloadButton];
            }
        }
    }

    if (indexPath.section == 1) {
        NSString *status = cfg.showFloatingButton
            ? [BSBConfig floatingStyleDisplayName:cfg.floatingButtonStyle]
            : @"设置页与手势";
        return [self hubCellWithSymbol:@"slider.horizontal.3"
                                 color:[UIColor systemPurpleColor]
                                 title:@"菜单入口与悬浮球"
                                detail:status
                                active:YES];
    }

    BSBPlayerBridge *b = [BSBPlayerBridge sharedBridge];
    NSUInteger totalHooks = b.hookedTargetSummary.count +
                            [BPPPurifier sharedPurifier].hookedTargetSummary.count +
                            [BPPDanmakuMerger sharedMerger].hookedTargetSummary.count;
    return [self hubCellWithSymbol:@"wrench.and.screwdriver.fill"
                             color:[UIColor systemGrayColor]
                             title:@"运行诊断与维护"
                            detail:[NSString stringWithFormat:@"%lu 个 Hook", (unsigned long)totalHooks]
                            active:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *dest = nil;

    if (indexPath.section == 0) {
        switch (indexPath.row) {
            case 0: dest = [[BPPSponsorBlockSettingsViewController alloc] init]; break;
            case 1: dest = [[BPPPurifierSettingsViewController alloc] init]; break;
            case 2: dest = [[BPPDanmakuSettingsViewController alloc] init]; break;
            case 3: dest = [[BPPDownloaderSettingsViewController alloc] init]; break;
            default: break;
        }
    } else if (indexPath.section == 1) {
        dest = [[BPPAppearanceSettingsViewController alloc] init];
    } else if (indexPath.section == 2) {
        dest = [[BPPToolsSettingsViewController alloc] init];
    }

    if (dest) {
        [self.navigationController pushViewController:dest animated:YES];
    }
}

@end
