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

@interface BSBMenuEntry () <UIGestureRecognizerDelegate>
@property (nonatomic, strong, nullable) UIButton *floatingButton;
@property (nonatomic, weak, nullable) UIWindow *gestureWindow;
@property (nonatomic, strong, nullable) UILongPressGestureRecognizer *twoFingerGesture;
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

    // Delay briefly to ensure keyWindow is ready after launch
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self syncTriggersWithConfig];
    });
}

#pragma mark - 1. Native Bilibili Settings Page Injection

- (BOOL)isLikelyBilibiliSettingsViewController:(UIViewController *)vc {
    NSString *clsName = NSStringFromClass([vc class]) ?: @"";
    if ([clsName hasPrefix:@"BSB"] || [clsName hasPrefix:@"UI"] || [clsName hasPrefix:@"_UI"]) {
        return NO;
    }

    // Ignore player / video / alert / modal helper settings controllers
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

    // Must be inside a UINavigationController (typical push from "我的 -> 设置")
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

    // Avoid duplicate injection on repeated viewDidAppear
    if ([objc_getAssociatedObject(vc, kBSBSettingsInjectedAssocKey) boolValue]) {
        return;
    }
    objc_setAssociatedObject(vc, kBSBSettingsInjectedAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // Strategy A: Inject a sleek native-styled card banner into tableHeaderView if empty
    UITableView *tv = [self findMainTableViewIn:vc.view depth:0];
    if (tv && tv.tableHeaderView == nil) {
        CGFloat w = CGRectGetWidth(tv.bounds) > 0 ? CGRectGetWidth(tv.bounds) : CGRectGetWidth(vc.view.bounds);
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 64)];
        container.tag = kBSBInjectedBannerTag;
        container.backgroundColor = [UIColor clearColor];

        UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
        card.frame = CGRectMake(16, 10, MAX(200, w - 32), 48);
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 12.0;
        card.layer.borderWidth = 0.5;
        card.layer.borderColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:0.35].CGColor;
        [card addTarget:self action:@selector(openMenuAction) forControlEvents:UIControlEventTouchUpInside];

        UILabel *leftLbl = [[UILabel alloc] init];
        leftLbl.text = @"哔哩纯净增强 (BiliPurePlus)";
        leftLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        leftLbl.textColor = [UIColor labelColor];
        leftLbl.translatesAutoresizingMaskIntoConstraints = NO;

        UILabel *rightLbl = [[UILabel alloc] init];
        rightLbl.text = @"设置 ›";
        rightLbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        rightLbl.textColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
        rightLbl.translatesAutoresizingMaskIntoConstraints = NO;

        [card addSubview:leftLbl];
        [card addSubview:rightLbl];
        [NSLayoutConstraint activateConstraints:@[
            [leftLbl.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0],
            [leftLbl.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [rightLbl.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0],
            [rightLbl.centerYAnchor constraintEqualToAnchor:card.centerYAnchor]
        ]];

        [container addSubview:card];
        tv.tableHeaderView = container;
    }

    // Strategy B: Also add a clean top-right bar button if rightBarButtonItem is free
    if (!vc.navigationItem.rightBarButtonItem) {
        UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithTitle:@"纯净增强"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(openMenuAction)];
        item.tintColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
        vc.navigationItem.rightBarButtonItem = item;
    }
}

#pragma mark - 2. Two-Finger Long Press & 3. Floating Button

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

        // Sync draggable floating button
        if (cfg.showFloatingButton) {
            [self ensureFloatingButtonOnWindow:window];
            self.floatingButton.hidden = NO;
            [window bringSubviewToFront:self.floatingButton];
        } else {
            self.floatingButton.hidden = YES;
        }
    });
}

- (void)ensureFloatingButtonOnWindow:(UIWindow *)window {
    if (self.floatingButton && self.floatingButton.superview == window) {
        return;
    }
    [self.floatingButton removeFromSuperview];

    CGFloat size = 46.0;
    CGFloat x = CGRectGetWidth(window.bounds) - size - 10.0;
    CGFloat y = CGRectGetHeight(window.bounds) * 0.42;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = kBSBFloatingButtonTag;
    btn.frame = CGRectMake(x, y, size, size);
    btn.backgroundColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:0.88];
    btn.layer.cornerRadius = size * 0.5;
    btn.layer.borderWidth = 1.5;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.7].CGColor;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.30;
    btn.layer.shadowRadius = 6.0;
    btn.layer.shadowOffset = CGSizeMake(0, 3);
    [btn setTitle:@"纯净" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];

    [btn addTarget:self action:@selector(openMenuAction) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingPan:)];
    [btn addGestureRecognizer:pan];

    [window addSubview:btn];
    self.floatingButton = btn;
}

- (void)handleFloatingPan:(UIPanGestureRecognizer *)pan {
    UIView *btn = pan.view;
    UIView *superview = btn.superview;
    if (!btn || !superview) return;

    CGPoint trans = [pan translationInView:superview];
    CGPoint center = CGPointMake(btn.center.x + trans.x, btn.center.y + trans.y);
    [pan setTranslation:CGPointZero inView:superview];

    UIEdgeInsets safe = superview.safeAreaInsets;
    CGFloat halfW = CGRectGetWidth(btn.bounds) * 0.5;
    CGFloat halfH = CGRectGetHeight(btn.bounds) * 0.5;

    center.x = MAX(safe.left + halfW + 6, MIN(CGRectGetWidth(superview.bounds) - safe.right - halfW - 6, center.x));
    center.y = MAX(safe.top + halfH + 6,  MIN(CGRectGetHeight(superview.bounds) - safe.bottom - halfH - 6, center.y));
    btn.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat snapX = (center.x < CGRectGetMidX(superview.bounds))
            ? (safe.left + halfW + 8)
            : (CGRectGetWidth(superview.bounds) - safe.right - halfW - 8);
        [UIView animateWithDuration:0.25
                              delay:0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.5
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            btn.center = CGPointMake(snapX, center.y);
        } completion:nil];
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
