#import "BPPVideoDownloadOverlay.h"
#import "BPPVideoDownloader.h"
#import "BSBConfig.h"
#import "BSBPlayerBridge.h"
#import "BSBToastHUD.h"

#import <objc/message.h>
#include <math.h>

static const NSInteger kBPPVideoDownloadBtnTag = 0x4250444C; // 'BPDL'

static UIColor *BPPDownloadPinkColor(void) {
    return [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
}

#pragma mark - Frosted Adaptive In-Page Download Pill Control

@interface BPPDownloadPillButton : UIControl
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
- (void)updateTitle:(NSString *)title downloading:(BOOL)downloading;
@end

@implementation BPPDownloadPillButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.14;
        self.layer.shadowRadius = 8.0;
        self.layer.shadowOffset = CGSizeMake(0, 3);

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.userInteractionEnabled = NO;
        _blurView.clipsToBounds = YES;
        _blurView.layer.borderWidth = 0.5;
        _blurView.layer.borderColor = [UIColor separatorColor].CGColor;
        [self addSubview:_blurView];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.userInteractionEnabled = NO;
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _titleLabel.textColor = [UIColor labelColor];
        _titleLabel.userInteractionEnabled = NO;
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_iconView, _titleLabel]];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 4.5;
        stack.userInteractionEnabled = NO;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [_blurView.contentView addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:_blurView.contentView.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:_blurView.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:14.0],
            [_iconView.heightAnchor constraintEqualToConstant:14.0]
        ]];

        [self updateTitle:@"下载" downloading:NO];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.blurView.frame = self.bounds;
    self.blurView.layer.cornerRadius = CGRectGetHeight(self.bounds) * 0.5;
}

- (void)updateTitle:(NSString *)title downloading:(BOOL)downloading {
    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:12.5 weight:UIImageSymbolWeightBold];
    NSString *symName = downloading ? @"arrow.down.circle" : @"arrow.down";
    self.iconView.image = [UIImage systemImageNamed:symName withConfiguration:symCfg];
    self.iconView.tintColor = BPPDownloadPinkColor();
    self.titleLabel.text = title;
    self.titleLabel.textColor = downloading ? BPPDownloadPinkColor() : [UIColor labelColor];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    self.blurView.layer.borderColor = [UIColor separatorColor].CGColor;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.93, 0.93) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - BPPVideoDownloadOverlay

@interface BPPVideoDownloadOverlay ()
@property (nonatomic, weak, nullable) BPPDownloadPillButton *currentButton;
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

    UIView *existingView = [container viewWithTag:kBPPVideoDownloadBtnTag];
    if ([existingView isKindOfClass:[BPPDownloadPillButton class]]) {
        [container bringSubviewToFront:existingView];
        self.currentButton = (BPPDownloadPillButton *)existingView;
        self.currentHostVC = vc;
        return;
    }

    CGFloat btnW = 78.0;
    CGFloat btnH = 34.0;
    CGFloat safeTop = container.safeAreaInsets.top;
    CGFloat w = CGRectGetWidth(container.bounds);
    CGFloat h = CGRectGetHeight(container.bounds);

    CGFloat y = safeTop + w * (9.0 / 16.0) + 12.0;
    if (playerView && playerView.window == container.window) {
        CGRect pvRect = [playerView convertRect:playerView.bounds toView:container];
        if (CGRectGetMaxY(pvRect) > 120.0 && CGRectGetMaxY(pvRect) < h - 120.0) {
            y = CGRectGetMaxY(pvRect) + 12.0;
        }
    }
    y = MAX(safeTop + 60.0, MIN(h - 140.0, y));

    BPPDownloadPillButton *btn = [[BPPDownloadPillButton alloc] initWithFrame:CGRectMake(w - btnW - 12.0, y, btnW, btnH)];
    btn.tag = kBPPVideoDownloadBtnTag;
    btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;

    [btn addTarget:self action:@selector(handleDownloadButtonTap:) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [btn addGestureRecognizer:pan];

    [container addSubview:btn];
    [container bringSubviewToFront:btn];

    self.currentButton = btn;
    self.currentHostVC = vc;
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
        [UIView animateWithDuration:0.24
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

- (void)handleDownloadButtonTap:(BPPDownloadPillButton *)sender {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];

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
            [sender updateTitle:@"下载" downloading:NO];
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

    [sender updateTitle:@"解析中" downloading:YES];

    __weak typeof(self) weakSelf = self;
    __weak BPPDownloadPillButton *weakBtn = sender;
    [dl downloadVideoForBVID:bvid cid:cid progress:^(double progress, NSString * _Nonnull statusText) {
        NSInteger pct = (NSInteger)llround(MAX(0.0, MIN(1.0, progress)) * 100.0);
        [weakBtn updateTitle:[NSString stringWithFormat:@"%ld%%", (long)pct] downloading:YES];
    } completion:^(NSString * _Nullable localFilePath, NSString * _Nullable videoTitle, NSError * _Nullable error) {
        [weakBtn updateTitle:@"下载" downloading:NO];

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
