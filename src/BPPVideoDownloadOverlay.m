#import "BPPVideoDownloadOverlay.h"
#import "BPPVideoDownloader.h"
#import "BSBConfig.h"
#import "BSBPlayerBridge.h"
#import "BSBToastHUD.h"

#import <objc/message.h>
#include <math.h>

static const NSInteger kBPPVideoDownloadBtnTag = 0x4250444C; // 'BPDL'

@interface BPPVideoDownloadOverlay ()
@property (nonatomic, weak, nullable) UIButton *currentButton;
@property (nonatomic, weak, nullable) UIViewController *currentHostVC;
@property (nonatomic, assign) BOOL observersInstalled;
@end

@implementation BPPVideoDownloadOverlay

+ (instancetype)sharedOverlay {
    static BPPVideoDownloadOverlay *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BPPVideoDownloadOverlay alloc] init];
    });
    return inst;
}

- (void)installObservers {
    if (self.observersInstalled) return;
    self.observersInstalled = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleConfigChanged)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];
}

- (void)handleConfigChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![BSBConfig sharedConfig].showVideoDownloadButton) {
            [self.currentButton removeFromSuperview];
            self.currentButton = nil;
        } else if (self.currentHostVC && self.currentHostVC.isViewLoaded && self.currentHostVC.view.window) {
            [self ensureButtonOnViewController:self.currentHostVC playerView:nil];
        }
    });
}

#pragma mark - Video Page Detection

- (BOOL)isLikelyVideoDetailViewController:(UIViewController *)vc {
    if (!vc || !vc.isViewLoaded) return NO;
    NSString *cls = NSStringFromClass([vc class]) ?: @"";
    if ([cls hasPrefix:@"BSB"] || [cls hasPrefix:@"BPP"] || [cls hasPrefix:@"UI"] || [cls hasPrefix:@"_UI"]) {
        return NO;
    }

    NSString *lower = cls.lowercaseString;
    if ([lower containsString:@"setting"] ||
        [lower containsString:@"live"] ||
        [lower containsString:@"comment"] ||
        [lower containsString:@"share"] ||
        [lower containsString:@"danmaku"] ||
        [lower containsString:@"tabbar"] ||
        [lower containsString:@"navigation"] ||
        [lower containsString:@"alert"] ||
        [lower containsString:@"search"] ||
        [lower containsString:@"mine"] ||
        [lower containsString:@"home"] ||
        [lower containsString:@"feed"]) {
        return NO;
    }

    BOOL nameMatches =
        [lower containsString:@"videodetail"] ||
        [lower containsString:@"ugcdetail"] ||
        [lower containsString:@"avdetail"] ||
        [lower containsString:@"playerdetail"] ||
        [lower containsString:@"storydetail"] ||
        [lower containsString:@"bilivideo"] ||
        ([lower containsString:@"video"] && [lower containsString:@"detail"]);

    if (!nameMatches) return NO;

    // Prefer top-level page VC pushed in a navigation stack (avoid tiny sub-child VCs)
    if (vc.parentViewController &&
        ![vc.parentViewController isKindOfClass:[UINavigationController class]] &&
        ![vc.parentViewController isKindOfClass:[UITabBarController class]]) {
        return NO;
    }
    return YES;
}

- (nullable UIViewController *)pageViewControllerForView:(UIView *)view {
    UIResponder *r = view;
    UIViewController *found = nil;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) {
            UIViewController *vc = (UIViewController *)r;
            if (![vc isKindOfClass:[UINavigationController class]] &&
                ![vc isKindOfClass:[UITabBarController class]]) {
                found = vc;
                // Keep walking up if vc is a child VC inside a detail container, stop once parent is UINavigationController
                if ([vc.parentViewController isKindOfClass:[UINavigationController class]] || vc.parentViewController == nil) {
                    return vc;
                }
            }
        }
        r = r.nextResponder;
    }
    return found;
}

- (void)attachToVideoViewControllerIfEligible:(UIViewController *)vc {
    if (![BSBConfig sharedConfig].showVideoDownloadButton) return;
    if (![self isLikelyVideoDetailViewController:vc]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensureButtonOnViewController:vc playerView:nil];
    });
}

- (void)attachUsingActivePlayer:(nullable id)player {
    if (![BSBConfig sharedConfig].showVideoDownloadButton || !player) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *playerView = nil;
        if ([player respondsToSelector:@selector(view)]) {
            @try {
                id (*fn)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
                id v = fn(player, @selector(view));
                if ([v isKindOfClass:[UIView class]]) {
                    playerView = (UIView *)v;
                }
            } @catch (NSException *ex) {
                playerView = nil;
            }
        }

        UIViewController *hostVC = nil;
        if (playerView && playerView.window) {
            hostVC = [self pageViewControllerForView:playerView];
        }

        if (!hostVC) return;

        // Avoid attaching to home/feed preview inline auto-play cards
        NSString *clsLower = NSStringFromClass([hostVC class]).lowercaseString ?: @"";
        if ([clsLower containsString:@"home"] ||
            [clsLower containsString:@"feed"] ||
            [clsLower containsString:@"tab"] ||
            [clsLower containsString:@"live"] ||
            [clsLower containsString:@"pegasus"]) {
            return;
        }

        [self ensureButtonOnViewController:hostVC playerView:playerView];
    });
}

#pragma mark - In-Page Button Construction & Layout

- (void)ensureButtonOnViewController:(UIViewController *)vc playerView:(nullable UIView *)playerView {
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    if (![BSBConfig sharedConfig].showVideoDownloadButton) return;

    UIView *container = vc.view;
    if (CGRectGetWidth(container.bounds) < 200.0 || CGRectGetHeight(container.bounds) < 300.0) {
        return;
    }

    UIButton *existing = (UIButton *)[container viewWithTag:kBPPVideoDownloadBtnTag];
    if (existing) {
        [container bringSubviewToFront:existing];
        self.currentButton = existing;
        self.currentHostVC = vc;
        return;
    }

    CGFloat btnW = 84.0;
    CGFloat btnH = 34.0;
    CGFloat safeTop = container.safeAreaInsets.top;
    CGFloat w = CGRectGetWidth(container.bounds);
    CGFloat h = CGRectGetHeight(container.bounds);

    // Position right below the 16:9 portrait video player on the right edge
    CGFloat y = safeTop + w * (9.0 / 16.0) + 12.0;
    if (playerView && playerView.window == container.window) {
        CGRect pvRect = [playerView convertRect:playerView.bounds toView:container];
        if (CGRectGetMaxY(pvRect) > 120.0 && CGRectGetMaxY(pvRect) < h - 120.0) {
            y = CGRectGetMaxY(pvRect) + 12.0;
        }
    }
    y = MAX(safeTop + 60.0, MIN(h - 140.0, y));

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.tag = kBPPVideoDownloadBtnTag;
    btn.frame = CGRectMake(w - btnW - 12.0, y, btnW, btnH);
    btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    btn.layer.cornerRadius = btnH * 0.5;
    btn.layer.borderWidth = 0.75;
    btn.layer.borderColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:0.75].CGColor;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.24;
    btn.layer.shadowRadius = 6.0;
    btn.layer.shadowOffset = CGSizeMake(0, 2);
    btn.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.13 alpha:0.86];
    btn.tintColor = [UIColor whiteColor];

    [self updateButton:btn title:@"下载" downloading:NO];

    [btn addTarget:self action:@selector(handleDownloadButtonTap:) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [btn addGestureRecognizer:pan];

    [container addSubview:btn];
    [container bringSubviewToFront:btn];

    self.currentButton = btn;
    self.currentHostVC = vc;
}

- (void)updateButton:(UIButton *)btn title:(NSString *)title downloading:(BOOL)downloading {
    if (!btn) return;
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(0, 10, 0, 10);
        cfg.imagePadding = 4.0;
        cfg.baseForegroundColor = downloading
            ? [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0]
            : [UIColor whiteColor];
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightSemibold];
        NSString *symName = downloading ? @"arrow.down.circle" : @"arrow.down.circle.fill";
        cfg.image = [UIImage systemImageNamed:symName withConfiguration:symCfg];
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold]};
        cfg.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:attrs];
        btn.configuration = cfg;
    } else {
        [btn setTitle:title forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    }
}

- (void)handleButtonPan:(UIPanGestureRecognizer *)pan {
    UIView *btn = pan.view;
    UIView *superview = btn.superview;
    if (!btn || !superview) return;

    CGPoint trans = [pan translationInView:superview];
    CGPoint c = CGPointMake(btn.center.x + trans.x, btn.center.y + trans.y);
    [pan setTranslation:CGPointZero inView:superview];

    UIEdgeInsets safe = superview.safeAreaInsets;
    CGFloat halfW = CGRectGetWidth(btn.bounds) * 0.5;
    CGFloat halfH = CGRectGetHeight(btn.bounds) * 0.5;

    c.x = MAX(safe.left + halfW + 8.0, MIN(CGRectGetWidth(superview.bounds) - safe.right - halfW - 8.0, c.x));
    c.y = MAX(safe.top + halfH + 8.0, MIN(CGRectGetHeight(superview.bounds) - safe.bottom - halfH - 8.0, c.y));
    btn.center = c;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat snapX = (c.x < CGRectGetMidX(superview.bounds))
            ? (safe.left + halfW + 12.0)
            : (CGRectGetWidth(superview.bounds) - safe.right - halfW - 12.0);
        [UIView animateWithDuration:0.22
                              delay:0
             usingSpringWithDamping:0.84
              initialSpringVelocity:0.5
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            btn.center = CGPointMake(snapX, c.y);
        } completion:nil];
    }
}

#pragma mark - Download Action & Export Sheet

- (nullable UIViewController *)presenterViewController {
    if (self.currentHostVC && self.currentHostVC.view.window) {
        UIViewController *top = self.currentHostVC;
        while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) {
            top = top.presentedViewController;
        }
        return top;
    }
    UIWindow *win = [BSBToastHUD activeKeyWindow];
    UIViewController *root = win.rootViewController;
    while (root.presentedViewController && !root.presentedViewController.isBeingDismissed) {
        root = root.presentedViewController;
    }
    return root;
}

- (void)handleDownloadButtonTap:(UIButton *)sender {
    BPPVideoDownloader *dl = [BPPVideoDownloader sharedDownloader];

    if (dl.isDownloading) {
        UIViewController *presenter = [self presenterViewController];
        if (!presenter) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"正在下载视频"
                                                                       message:@"是否取消当前下载任务？"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"继续下载" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消下载" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [dl cancelCurrentDownload];
            [self updateButton:sender title:@"下载" downloading:NO];
        }]];
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }

    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];
    NSString *bvid = bridge.currentBVID;
    NSString *cid  = bridge.currentCID;

    if (!bvid.length) {
        [[BSBToastHUD sharedHUD] showMessage:@"尚未识别到当前视频 BV 号，请先开始播放"
                                 accentColor:[UIColor systemOrangeColor]
                                 actionTitle:nil
                                    duration:3.0
                               actionHandler:nil];
        return;
    }

    [self updateButton:sender title:@"解析中" downloading:YES];

    __weak typeof(self) weakSelf = self;
    __weak UIButton *weakBtn = sender;
    [dl downloadVideoForBVID:bvid cid:cid progress:^(double progress, NSString * _Nonnull statusText) {
        NSInteger pct = (NSInteger)llround(MAX(0.0, MIN(1.0, progress)) * 100.0);
        [weakSelf updateButton:weakBtn title:[NSString stringWithFormat:@"%ld%%", (long)pct] downloading:YES];
    } completion:^(NSString * _Nullable localFilePath, NSString * _Nullable videoTitle, NSError * _Nullable error) {
        [weakSelf updateButton:weakBtn title:@"下载" downloading:NO];

        if (error || !localFilePath.length) {
            [[BSBToastHUD sharedHUD] showMessage:(error.localizedDescription ?: @"视频下载失败")
                                     accentColor:[UIColor systemRedColor]
                                     actionTitle:nil
                                        duration:4.0
                                   actionHandler:nil];
            return;
        }

        [weakSelf presentExportSheetForPath:localFilePath title:(videoTitle ?: bvid) sourceButton:weakBtn];
    }];
}

- (void)presentExportSheetForPath:(NSString *)filePath title:(NSString *)title sourceButton:(nullable UIView *)sourceBtn {
    UIViewController *presenter = [self presenterViewController];
    if (!presenter) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"视频下载完成"
                                                                   message:title
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存到系统相册" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[BPPVideoDownloader sharedDownloader] saveVideoAtPathToPhotos:filePath completion:^(BOOL success, NSError * _Nullable error) {
            if (success) {
                [[BSBToastHUD sharedHUD] showMessage:@"已保存视频到系统相册"
                                         accentColor:[UIColor systemGreenColor]
                                         actionTitle:nil
                                            duration:3.5
                                       actionHandler:nil];
            } else {
                UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:@"保存相册失败"
                                                                                  message:(error.localizedDescription ?: @"请检查相册写入权限，或改用存储到文件")
                                                                           preferredStyle:UIAlertControllerStyleAlert];
                [errAlert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
                [presenter presentViewController:errAlert animated:YES completion:nil];
            }
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"存储到「文件」或分享" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSURL *fileURL = [NSURL fileURLWithPath:filePath];
        UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL] applicationActivities:nil];
        if (avc.popoverPresentationController) {
            avc.popoverPresentationController.sourceView = sourceBtn ?: presenter.view;
            avc.popoverPresentationController.sourceRect = sourceBtn ? sourceBtn.bounds : CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
        }
        [presenter presentViewController:avc animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = sourceBtn ?: presenter.view;
        sheet.popoverPresentationController.sourceRect = sourceBtn ? sourceBtn.bounds : CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

@end
