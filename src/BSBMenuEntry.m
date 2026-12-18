#import "BSBMenuEntry.h"
#import "BPPVideoDownloadOverlay.h"
#import "BSBConfig.h"
#import "BSBSettingsViewController.h"
#import "BSBToastHUD.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static const NSInteger kBSBInjectedBannerTag   = 0x42534253; // 'BSBS'
static const NSInteger kBSBFloatingButtonTag   = 0x42534246; // 'BSBF'
static const void *kBSBSettingsInjectedAssocKey = &kBSBSettingsInjectedAssocKey;

static UIColor *BPPMenuPinkColor(void) {
    return [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
}

#pragma mark - Refined Native Floating Button Control

@interface BPPFloatingButtonView : UIControl
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIView *edgeBarView;
@property (nonatomic, assign) BPPFloatingButtonStyle visualStyle;
@property (nonatomic, assign) BOOL snappedToLeft;
- (void)applyVisualStyle:(BPPFloatingButtonStyle)style snappedToLeft:(BOOL)left;
@end

@implementation BPPFloatingButtonView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.16;
        self.layer.shadowRadius = 10.0;
        self.layer.shadowOffset = CGSizeMake(0, 4);

        UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:effect];
        _blurView.userInteractionEnabled = NO;
        _blurView.clipsToBounds = YES;
        _blurView.layer.borderWidth = 0.5;
        [self addSubview:_blurView];

        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightSemibold];
        _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3" withConfiguration:symCfg]];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        [_blurView.contentView addSubview:_iconView];

        _edgeBarView = [[UIView alloc] init];
        _edgeBarView.userInteractionEnabled = NO;
        _edgeBarView.hidden = YES;
        _edgeBarView.layer.cornerRadius = 3.0;
        _edgeBarView.layer.masksToBounds = YES;
        [self addSubview:_edgeBarView];
    }
    return self;
}

- (void)applyVisualStyle:(BPPFloatingButtonStyle)style snappedToLeft:(BOOL)left {
    self.visualStyle = style;
    self.snappedToLeft = left;

    if (style == BPPFloatingButtonStyleEdgePill) {
        self.blurView.hidden = YES;
        self.edgeBarView.hidden = NO;
        self.layer.shadowOpacity = 0.18;
        self.layer.shadowRadius = 6.0;
        self.edgeBarView.backgroundColor = [BPPMenuPinkColor() colorWithAlphaComponent:0.82];
    } else {
        self.blurView.hidden = NO;
        self.edgeBarView.hidden = YES;
        self.layer.shadowOpacity = 0.16;
        self.layer.shadowRadius = 10.0;

        if (style == BPPFloatingButtonStyleDarkGlass) {
            self.blurView.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            self.blurView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
            self.iconView.tintColor = [UIColor whiteColor];
        } else {
            self.blurView.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
            self.blurView.layer.borderColor = [UIColor separatorColor].CGColor;
            self.iconView.tintColor = BPPMenuPinkColor();
        }
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (self.visualStyle == BPPFloatingButtonStyleEdgePill) {
        CGFloat barW = 6.0;
        CGFloat barH = 38.0;
        CGFloat barX = self.snappedToLeft ? 4.0 : (CGRectGetWidth(b) - barW - 4.0);
        self.edgeBarView.frame = CGRectMake(barX, (CGRectGetHeight(b) - barH) * 0.5, barW, barH);
    } else {
        self.blurView.frame = b;
        self.blurView.layer.cornerRadius = MIN(CGRectGetWidth(b), CGRectGetHeight(b)) * 0.5;
        self.iconView.frame = self.blurView.contentView.bounds;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.visualStyle == BPPFloatingButtonStyleGlassIcon) {
        self.blurView.layer.borderColor = [UIColor separatorColor].CGColor;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.14
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.90, 0.90) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - BSBMenuEntry

@interface BSBMenuEntry () <UIGestureRecognizerDelegate>
@property (nonatomic, strong, nullable) BPPFloatingButtonView *floatingButton;
@property (nonatomic, weak, nullable) UIWindow *gestureWindow;
@property (nonatomic, strong, nullable) UILongPressGestureRecognizer *twoFingerGesture;
@property (nonatomic, strong, nullable) dispatch_block_t idleFadeWorkItem;
@property (nonatomic, assign) BOOL floatingSnappedLeft;
@property (nonatomic, assign) BOOL installed;

- (void)tryInjectSettingsEntryIntoViewController:(UIViewController *)vc;
@end

#pragma mark - Safe UIViewController viewDidAppear Swizzle

static IMP gOrig_UIViewController_viewDidAppear = NULL;

static void BSB_UIViewController_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    void (*orig)(id, SEL, BOOL) = (void (*)(id, SEL, BOOL))gOrig_UIViewController_viewDidAppear;
    if (orig) {
        orig(self, _cmd, animated);
    }

    if (![self isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)self;

    if ([BSBConfig sharedConfig].enableSettingsInjection) {
        [[BSBMenuEntry sharedEntry] tryInjectSettingsEntryIntoViewController:vc];
    }
    if ([BSBConfig sharedConfig].showVideoDownloadButton) {
        [[BPPVideoDownloadOverlay sharedOverlay] attachToVideoViewControllerIfEligible:vc];
    }
}

#pragma mark - BSBMenuEntry Implementation

@implementation BSBMenuEntry

+ (instancetype)sharedEntry {
    static BSBMenuEntry *entry = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        entry = [[BSBMenuEntry alloc] init];
    });
    return entry;
}

- (void)installMenuTriggers {
    if (self.installed) return;
    self.installed = YES;

    // 1. Hook UIViewController -viewDidAppear: for crash-safe Settings entry injection
    Method m = class_getInstanceMethod([UIViewController class], @selector(viewDidAppear:));
    if (m) {
        gOrig_UIViewController_viewDidAppear = method_setImplementation(m, (IMP)BSB_UIViewController_viewDidAppear);
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(syncTriggersWithConfig)
                                                 name:BSBConfigDidChangeNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(syncTriggersWithConfig)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self syncTriggersWithConfig];
    });
}

#pragma mark - 1. Native Bilibili Settings Page Injection

- (BOOL)isLikelyBilibiliSettingsViewController:(UIViewController *)vc {
    NSString *clsName = NSStringFromClass([vc class]) ?: @"";
    if ([clsName hasPrefix:@"BSB"] || [clsName hasPrefix:@"BPP"] || [clsName hasPrefix:@"UI"] || [clsName hasPrefix:@"_UI"]) {
        return NO;
    }

    NSString *lowerCls = clsName.lowercaseString;
    if ([lowerCls containsString:@"player"] ||
        [lowerCls containsString:@"danmaku"] ||
        [lowerCls containsString:@"subtitle"] ||
        [lowerCls containsString:@"quality"] ||
        [lowerCls containsString:@"live"]) {
        return NO;
    }

    BOOL classLooksLikeSetting =
        [lowerCls containsString:@"setting"] &&
        ([lowerCls containsString:@"bili"] ||
         [lowerCls containsString:@"bb"] ||
         [lowerCls containsString:@"bfc"] ||
         [lowerCls containsString:@"mine"] ||
         [lowerCls containsString:@"app"] ||
         [lowerCls containsString:@"main"]);

    NSString *title = vc.navigationItem.title ?: vc.title ?: @"";
    BOOL titleIsSettings =
        [title isEqualToString:@"设置"] ||
        [title isEqualToString:@"設定"] ||
        [title.lowercaseString isEqualToString:@"settings"];

    if (!classLooksLikeSetting && !titleIsSettings) {
        return NO;
    }

    return vc.navigationController != nil;
}

- (nullable UITableView *)findMainTableViewIn:(UIView *)root depth:(NSInteger)depth {
    if (!root || depth > 5) return nil;
    if ([root isKindOfClass:[UITableView class]]) {
        return (UITableView *)root;
    }
    for (UIView *sub in root.subviews) {
        UITableView *tv = [self findMainTableViewIn:sub depth:depth + 1];
        if (tv) return tv;
    }
    return nil;
}

- (void)tryInjectSettingsEntryIntoViewController:(UIViewController *)vc {
    if (![self isLikelyBilibiliSettingsViewController:vc]) return;

    if ([objc_getAssociatedObject(vc, kBSBSettingsInjectedAssocKey) boolValue]) {
        return;
    }
    objc_setAssociatedObject(vc, kBSBSettingsInjectedAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UITableView *tv = [self findMainTableViewIn:vc.view depth:0];
    if (tv && tv.tableHeaderView == nil) {
        CGFloat w = CGRectGetWidth(tv.bounds) > 0 ? CGRectGetWidth(tv.bounds) : CGRectGetWidth(vc.view.bounds);
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 66)];
        container.tag = kBSBInjectedBannerTag;
        container.backgroundColor = [UIColor clearColor];

        UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
        card.frame = CGRectMake(16, 10, MAX(200, w - 32), 48);
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 12.0;
        card.layer.borderWidth = 0.5;
        card.layer.borderColor = [BPPMenuPinkColor() colorWithAlphaComponent:0.32].CGColor;
        [card addTarget:self action:@selector(openMenuAction) forControlEvents:UIControlEventTouchUpInside];

        UIView *badge = [[UIView alloc] init];
        badge.backgroundColor = BPPMenuPinkColor();
        badge.layer.cornerRadius = 7.0;
        badge.userInteractionEnabled = NO;
        badge.translatesAutoresizingMaskIntoConstraints = NO;

        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold];
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"sparkles" withConfiguration:symCfg]];
        icon.tintColor = [UIColor whiteColor];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        [badge addSubview:icon];

        UILabel *leftLbl = [[UILabel alloc] init];
        leftLbl.text = @"哔哩纯净增强 (BiliPurePlus)";
        leftLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        leftLbl.textColor = [UIColor labelColor];
        leftLbl.userInteractionEnabled = NO;
        leftLbl.translatesAutoresizingMaskIntoConstraints = NO;

        UILabel *rightLbl = [[UILabel alloc] init];
        rightLbl.text = @"设置 ›";
        rightLbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        rightLbl.textColor = BPPMenuPinkColor();
        rightLbl.userInteractionEnabled = NO;
        rightLbl.translatesAutoresizingMaskIntoConstraints = NO;

        [card addSubview:badge];
        [card addSubview:leftLbl];
        [card addSubview:rightLbl];
        [NSLayoutConstraint activateConstraints:@[
            [badge.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
            [badge.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [badge.widthAnchor constraintEqualToConstant:26.0],
            [badge.heightAnchor constraintEqualToConstant:26.0],
            [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
            [leftLbl.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:10.0],
            [leftLbl.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [rightLbl.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0],
            [rightLbl.centerYAnchor constraintEqualToAnchor:card.centerYAnchor]
        ]];

        [container addSubview:card];
        tv.tableHeaderView = container;
    }

    if (!vc.navigationItem.rightBarButtonItem) {
        UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithTitle:@"纯净增强"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(openMenuAction)];
        item.tintColor = BPPMenuPinkColor();
        vc.navigationItem.rightBarButtonItem = item;
    }
}

#pragma mark - 2. Two-Finger Long Press & 3. Refined Floating Button

- (void)syncTriggersWithConfig {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [BSBToastHUD activeKeyWindow];
        if (!window) return;

        BSBConfig *cfg = [BSBConfig sharedConfig];

        // Sync two-finger long press gesture
        if (cfg.enableGestureTrigger) {
            if (self.gestureWindow != window || !self.twoFingerGesture) {
                if (self.twoFingerGesture && self.gestureWindow) {
                    [self.gestureWindow removeGestureRecognizer:self.twoFingerGesture];
                }
                UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTwoFingerLongPress:)];
                lp.numberOfTouchesRequired = 2;
                lp.minimumPressDuration = 0.6;
                lp.cancelsTouchesInView = NO;
                lp.delegate = self;
                [window addGestureRecognizer:lp];
                self.twoFingerGesture = lp;
                self.gestureWindow = window;
            }
            self.twoFingerGesture.enabled = YES;
        } else if (self.twoFingerGesture) {
            self.twoFingerGesture.enabled = NO;
        }

        // Sync refined floating button
        if (cfg.showFloatingButton) {
            [self ensureFloatingButtonOnWindow:window];
            [self applyFloatingButtonLayoutAndStyleInWindow:window animated:NO];
            self.floatingButton.hidden = NO;
            [window bringSubviewToFront:self.floatingButton];
            [self scheduleIdleFadeIfNeeded];
        } else {
            self.floatingButton.hidden = YES;
        }
    });
}

- (CGSize)floatingSizeForStyle:(BPPFloatingButtonStyle)style {
    if (style == BPPFloatingButtonStyleEdgePill) {
        return CGSizeMake(24.0, 48.0);
    }
    return CGSizeMake(42.0, 42.0);
}

- (void)ensureFloatingButtonOnWindow:(UIWindow *)window {
    if (self.floatingButton && self.floatingButton.superview == window) {
        return;
    }
    [self.floatingButton removeFromSuperview];

    BPPFloatingButtonView *btn = [[BPPFloatingButtonView alloc] initWithFrame:CGRectMake(0, 0, 42.0, 42.0)];
    btn.tag = kBSBFloatingButtonTag;
    [btn addTarget:self action:@selector(handleFloatingTap) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingPan:)];
    [btn addGestureRecognizer:pan];

    [window addSubview:btn];
    self.floatingButton = btn;
}

- (void)applyFloatingButtonLayoutAndStyleInWindow:(UIWindow *)window animated:(BOOL)animated {
    if (!self.floatingButton || !window) return;
    BSBConfig *cfg = [BSBConfig sharedConfig];
    BPPFloatingButtonStyle style = cfg.floatingButtonStyle;
    CGSize sz = [self floatingSizeForStyle:style];

    UIEdgeInsets safe = window.safeAreaInsets;
    CGFloat w = CGRectGetWidth(window.bounds);
    CGFloat h = CGRectGetHeight(window.bounds);
    CGFloat edgeMargin = (style == BPPFloatingButtonStyleEdgePill) ? 0.0 : 10.0;

    CGFloat targetY = h * (CGFloat)cfg.floatingButtonYRatio;
    targetY = MAX(safe.top + sz.height * 0.5 + 12.0, MIN(h - safe.bottom - sz.height * 0.5 - 12.0, targetY));

    CGFloat targetX = self.floatingSnappedLeft
        ? (safe.left + sz.width * 0.5 + edgeMargin)
        : (w - safe.right - sz.width * 0.5 - edgeMargin);

    void (^apply)(void) = ^{
        self.floatingButton.bounds = CGRectMake(0, 0, sz.width, sz.height);
        self.floatingButton.center = CGPointMake(targetX, targetY);
        [self.floatingButton applyVisualStyle:style snappedToLeft:self.floatingSnappedLeft];
        if (!cfg.floatingButtonAutoFade) {
            self.floatingButton.alpha = 1.0;
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.26
                              delay:0
             usingSpringWithDamping:0.84
              initialSpringVelocity:0.5
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

- (void)wakeFloatingButton {
    if (self.idleFadeWorkItem) {
        dispatch_block_cancel(self.idleFadeWorkItem);
        self.idleFadeWorkItem = nil;
    }
    if (!self.floatingButton) return;
    [UIView animateWithDuration:0.18 animations:^{
        self.floatingButton.alpha = 1.0;
    }];
}

- (void)scheduleIdleFadeIfNeeded {
    if (self.idleFadeWorkItem) {
        dispatch_block_cancel(self.idleFadeWorkItem);
        self.idleFadeWorkItem = nil;
    }
    BSBConfig *cfg = [BSBConfig sharedConfig];
    if (!cfg.floatingButtonAutoFade || !self.floatingButton || self.floatingButton.hidden) {
        self.floatingButton.alpha = 1.0;
        return;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.floatingButton || strongSelf.floatingButton.hidden) return;
        if (![BSBConfig sharedConfig].floatingButtonAutoFade) return;
        CGFloat targetAlpha = ([BSBConfig sharedConfig].floatingButtonStyle == BPPFloatingButtonStyleEdgePill) ? 0.45 : 0.42;
        [UIView animateWithDuration:0.40 animations:^{
            strongSelf.floatingButton.alpha = targetAlpha;
        }];
    });
    self.idleFadeWorkItem = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

- (void)handleFloatingTap {
    [self wakeFloatingButton];
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self openMenuAction];
    [self scheduleIdleFadeIfNeeded];
}

- (void)handleFloatingPan:(UIPanGestureRecognizer *)pan {
    UIView *btn = pan.view;
    UIView *superview = btn.superview;
    if (!btn || !superview) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        [self wakeFloatingButton];
    }

    CGPoint trans = [pan translationInView:superview];
    CGPoint center = CGPointMake(btn.center.x + trans.x, btn.center.y + trans.y);
    [pan setTranslation:CGPointZero inView:superview];

    UIEdgeInsets safe = superview.safeAreaInsets;
    CGFloat halfW = CGRectGetWidth(btn.bounds) * 0.5;
    CGFloat halfH = CGRectGetHeight(btn.bounds) * 0.5;

    center.x = MAX(safe.left + halfW, MIN(CGRectGetWidth(superview.bounds) - safe.right - halfW, center.x));
    center.y = MAX(safe.top + halfH + 8.0, MIN(CGRectGetHeight(superview.bounds) - safe.bottom - halfH - 8.0, center.y));
    btn.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        self.floatingSnappedLeft = (center.x < CGRectGetMidX(superview.bounds));
        CGFloat h = CGRectGetHeight(superview.bounds);
        if (h > 0) {
            [BSBConfig sharedConfig].floatingButtonYRatio = (double)(center.y / h);
        }
        [self applyFloatingButtonLayoutAndStyleInWindow:(UIWindow *)superview animated:YES];
        [self scheduleIdleFadeIfNeeded];
    }
}

- (void)handleTwoFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [haptic impactOccurred];
        [BSBSettingsViewController presentMenu];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)openMenuAction {
    [BSBSettingsViewController presentMenu];
}

@end
