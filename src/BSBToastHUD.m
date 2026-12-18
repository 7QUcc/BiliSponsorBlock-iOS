#import "BSBToastHUD.h"
#import "BPPLiquidGlass.h"
#import "BSBConfig.h"

static const NSInteger kBSBMarkerOverlayTag = 0x4253424D; // 'BSBM'

@interface BSBToastHUD ()
@property (nonatomic, strong, nullable) UIView *pillView;
@property (nonatomic, copy, nullable) dispatch_block_t currentAction;
@property (nonatomic, strong, nullable) NSTimer *dismissTimer;
@end

@implementation BSBToastHUD

+ (instancetype)sharedHUD {
    static BSBToastHUD *hud = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        hud = [[BSBToastHUD alloc] init];
    });
    return hud;
}

+ (nullable UIWindow *)activeKeyWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (scene.activationState == UISceneActivationStateForegroundActive &&
                [scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                for (UIWindow *w in ws.windows) {
                    if (w.isKeyWindow && !w.isHidden) {
                        return w;
                    }
                }
                if (ws.windows.firstObject) {
                    return ws.windows.firstObject;
                }
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [UIApplication sharedApplication].keyWindow ?: [UIApplication sharedApplication].windows.firstObject;
#pragma clang diagnostic pop
}

- (void)showMessage:(NSString *)message
        accentColor:(UIColor *)accentColor
        actionTitle:(nullable NSString *)actionTitle
           duration:(NSTimeInterval)duration
      actionHandler:(nullable dispatch_block_t)actionHandler {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dismissImmediate];

        UIWindow *window = [BSBToastHUD activeKeyWindow];
        if (!window) return;

        self.currentAction = actionHandler;

        BOOL useGlass = [BSBConfig sharedConfig].liquidGlassEnabled;
        UIView *pill = [[UIView alloc] init];
        pill.backgroundColor = useGlass ? [UIColor clearColor] : [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:0.90];
        pill.layer.cornerRadius = 19.0;
        pill.layer.borderWidth = useGlass ? 0.5 : 0.75;
        pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:(useGlass ? 0.28 : 0.14)].CGColor;
        pill.layer.shadowColor = [UIColor blackColor].CGColor;
        pill.layer.shadowOpacity = 0.25;
        pill.layer.shadowRadius = 10.0;
        pill.layer.shadowOffset = CGSizeMake(0, 4);
        pill.translatesAutoresizingMaskIntoConstraints = NO;
        pill.alpha = 0.0;
        pill.transform = CGAffineTransformMakeTranslation(0, 12);

        if (useGlass) {
            UIVisualEffectView *bg = [[UIVisualEffectView alloc] initWithEffect:[BPPLiquidGlass makeGlassEffectInteractive:YES]];
            bg.translatesAutoresizingMaskIntoConstraints = NO;
            bg.layer.cornerRadius = 19.0;
            bg.clipsToBounds = YES;
            bg.userInteractionEnabled = NO;
            [pill addSubview:bg];
            [NSLayoutConstraint activateConstraints:@[
                [bg.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor],
                [bg.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor],
                [bg.topAnchor constraintEqualToAnchor:pill.topAnchor],
                [bg.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor]
            ]];
        }

        UIView *dot = [[UIView alloc] init];
        dot.backgroundColor = accentColor ?: [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
        dot.layer.cornerRadius = 4.5;
        dot.translatesAutoresizingMaskIntoConstraints = NO;

        UILabel *label = [[UILabel alloc] init];
        label.text = message;
        label.textColor = useGlass ? [UIColor labelColor] : [UIColor whiteColor];
        label.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        label.numberOfLines = 1;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.translatesAutoresizingMaskIntoConstraints = NO;

        UIStackView *stack = [[UIStackView alloc] init];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 8.0;
        stack.translatesAutoresizingMaskIntoConstraints = NO;

        [stack addArrangedSubview:dot];
        [stack addArrangedSubview:label];

        if (actionTitle.length > 0 && actionHandler != nil) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            if (@available(iOS 15.0, *)) {
                UIButtonConfiguration *btnCfg = [UIButtonConfiguration plainButtonConfiguration];
                btnCfg.contentInsets = NSDirectionalEdgeInsetsMake(4, 10, 4, 10);
                btnCfg.baseForegroundColor = [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
                btnCfg.background.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
                btnCfg.background.cornerRadius = 12.0;
                NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]};
                btnCfg.attributedTitle = [[NSAttributedString alloc] initWithString:actionTitle attributes:attrs];
                btn.configuration = btnCfg;
            } else {
                [btn setTitle:actionTitle forState:UIControlStateNormal];
                [btn setTitleColor:[UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0] forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
                btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
                btn.layer.cornerRadius = 12.0;
            }
            [btn addTarget:self action:@selector(handleActionTap) forControlEvents:UIControlEventTouchUpInside];
            [btn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [stack addArrangedSubview:btn];
        }

        [pill addSubview:stack];
        [window addSubview:pill];

        CGFloat bottomOffset = (window.bounds.size.width > window.bounds.size.height) ? -72.0 : -118.0;

        [NSLayoutConstraint activateConstraints:@[
            [dot.widthAnchor constraintEqualToConstant:9.0],
            [dot.heightAnchor constraintEqualToConstant:9.0],

            [stack.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:14.0],
            [stack.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-12.0],
            [stack.topAnchor constraintEqualToAnchor:pill.topAnchor constant:8.0],
            [stack.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-8.0],

            [pill.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
            [pill.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor constant:bottomOffset],
            [pill.widthAnchor constraintLessThanOrEqualToAnchor:window.widthAnchor multiplier:0.88]
        ]];

        self.pillView = pill;

        [UIView animateWithDuration:0.22
                              delay:0
             usingSpringWithDamping:0.85
              initialSpringVelocity:0.6
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            pill.alpha = 1.0;
            pill.transform = CGAffineTransformIdentity;
        } completion:nil];

        NSTimeInterval ttl = duration > 0 ? duration : 4.5;
        self.dismissTimer = [NSTimer scheduledTimerWithTimeInterval:ttl
                                                             target:self
                                                           selector:@selector(dismiss)
                                                           userInfo:nil
                                                            repeats:NO];
    });
}

- (void)handleActionTap {
    dispatch_block_t action = self.currentAction;
    [self dismiss];
    if (action) {
        action();
    }
}

- (void)dismissImmediate {
    [self.dismissTimer invalidate];
    self.dismissTimer = nil;
    self.currentAction = nil;
    [self.pillView removeFromSuperview];
    self.pillView = nil;
}

- (void)dismiss {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.dismissTimer invalidate];
        self.dismissTimer = nil;
        UIView *target = self.pillView;
        self.pillView = nil;
        self.currentAction = nil;
        if (!target) return;

        [UIView animateWithDuration:0.18 animations:^{
            target.alpha = 0.0;
            target.transform = CGAffineTransformMakeTranslation(0, 8);
        } completion:^(BOOL finished) {
            [target removeFromSuperview];
        }];
    });
}

#pragma mark - Progress Bar Colored Segment Overlay

- (void)updateProgressMarkersOnView:(nullable UIView *)progressView
                           segments:(NSArray<BSBSegment *> *)segments
                      videoDuration:(double)duration {
    if (!progressView || duration <= 0.5 || !BSBConfig.sharedConfig.showProgressBarMarkers) {
        [self clearProgressMarkersOnView:progressView];
        return;
    }

    UIView *overlay = [progressView viewWithTag:kBSBMarkerOverlayTag];
    if (!overlay) {
        overlay = [[UIView alloc] init];
        overlay.tag = kBSBMarkerOverlayTag;
        overlay.userInteractionEnabled = NO;
        overlay.backgroundColor = [UIColor clearColor];
        [progressView addSubview:overlay];
    }

    CGRect trackRect = progressView.bounds;
    if ([progressView isKindOfClass:[UISlider class]]) {
        UISlider *slider = (UISlider *)progressView;
        trackRect = [slider trackRectForBounds:slider.bounds];
        if (CGRectGetHeight(trackRect) < 2.5) {
            trackRect.origin.y -= 1.0;
            trackRect.size.height = 3.5;
        }
    } else {
        CGFloat barHeight = MIN(4.0, MAX(2.5, CGRectGetHeight(trackRect) * 0.25));
        trackRect = CGRectMake(0, (CGRectGetHeight(trackRect) - barHeight) * 0.5, CGRectGetWidth(trackRect), barHeight);
    }

    if (CGRectGetWidth(trackRect) < 20.0) {
        return;
    }

    overlay.frame = trackRect;
    overlay.layer.cornerRadius = CGRectGetHeight(trackRect) * 0.5;
    overlay.clipsToBounds = YES;

    for (UIView *sub in [overlay.subviews copy]) {
        [sub removeFromSuperview];
    }

    CGFloat totalW = CGRectGetWidth(trackRect);
    CGFloat barH   = CGRectGetHeight(trackRect);
    BSBConfig *cfg = [BSBConfig sharedConfig];

    for (BSBSegment *seg in segments) {
        BSBActionPolicy policy = [cfg policyForCategory:seg.category];
        if (policy == BSBActionPolicyDisabled) continue;
        if ([seg.actionType isEqualToString:@"full"]) continue;

        double startRatio = MAX(0.0, MIN(1.0, seg.startTime / duration));
        double endRatio   = MAX(startRatio, MIN(1.0, seg.endTime / duration));

        CGFloat x = (CGFloat)(startRatio * totalW);
        CGFloat w = [seg.actionType isEqualToString:@"poi"]
                    ? 4.0
                    : MAX(2.5, (CGFloat)((endRatio - startRatio) * totalW));

        BSBCategoryInfo *info = [BSBConfig categoryInfoForKey:seg.category];
        UIColor *color = info ? info.color : [UIColor greenColor];

        UIView *mark = [[UIView alloc] initWithFrame:CGRectMake(x, 0, w, barH)];
        mark.backgroundColor = [color colorWithAlphaComponent:0.88];
        mark.userInteractionEnabled = NO;
        [overlay addSubview:mark];
    }
}

- (void)clearProgressMarkersOnView:(nullable UIView *)progressView {
    if (!progressView) return;
    UIView *overlay = [progressView viewWithTag:kBSBMarkerOverlayTag];
    [overlay removeFromSuperview];
}

@end
