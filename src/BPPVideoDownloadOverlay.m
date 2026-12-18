#import "BPPVideoDownloadOverlay.h"
#import "BPPVideoDownloader.h"
#import "BSBBvidConverter.h"
#import "BSBConfig.h"
#import "BSBPlayerBridge.h"
#import "BSBToastHUD.h"

#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>

static const NSInteger kBPPInlineDownloadItemTag   = 0x42504944; // 'BPID'
static const NSInteger kBPPFallbackDownloadPillTag = 0x4250444C; // 'BPDL'
static const void *kBPPTrackedActionRowKey         = &kBPPTrackedActionRowKey;

static UIColor *BPPDownloadPinkColor(void) {
    return [UIColor colorWithRed:0.984 green:0.447 blue:0.600 alpha:1.0];
}

static UIColor *BPPNativeIconGrayColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithRed:0.635 green:0.655 blue:0.682 alpha:1.0];
        }
        return [UIColor colorWithRed:0.380 green:0.400 blue:0.427 alpha:1.0]; // #61666D
    }];
}

static UIColor *BPPNativeCaptionGrayColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithRed:0.580 green:0.600 blue:0.627 alpha:1.0];
        }
        return [UIColor colorWithRed:0.459 green:0.478 blue:0.510 alpha:1.0]; // #757A82
    }];
}

#pragma mark - Dynamic layoutSubviews Hook for Discovered Action Bar Container

static NSMutableDictionary<NSString *, NSValue *> *gActionRowLayoutOrigMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static void BPP_ActionRow_layoutSubviews(id self, SEL _cmd) {
    Class cls = object_getClass(self);
    IMP origIMP = NULL;
    while (cls && !origIMP) {
        NSValue *val = gActionRowLayoutOrigMap()[NSStringFromClass(cls) ?: @""];
        if (val) {
            origIMP = (IMP)[val pointerValue];
            break;
        }
        cls = class_getSuperclass(cls);
    }
    if (origIMP) {
        void (*orig)(id, SEL) = (void (*)(id, SEL))origIMP;
        orig(self, _cmd);
    }

    if ([self isKindOfClass:[UIView class]]) {
        UIView *v = (UIView *)self;
        if ([objc_getAssociatedObject(v, kBPPTrackedActionRowKey) boolValue] ||
            [v viewWithTag:kBPPInlineDownloadItemTag] != nil) {
            [[BPPVideoDownloadOverlay sharedOverlay] layoutInlineButtonInActionRow:v];
        }
    }
}

#pragma mark - 1. Native Action-Bar Embedded Button (Matches Like/Coin/Fav/Share)

@interface BPPNativeActionDownloadButton : UIControl
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *captionLabel;
@property (nonatomic, strong) UIColor *normalCaptionColor;
@property (nonatomic, strong) UIFont *normalCaptionFont;
- (void)matchSiblingCaptionFont:(nullable UIFont *)font color:(nullable UIColor *)color;
- (void)updateTitle:(NSString *)title downloading:(BOOL)downloading;
@end

@implementation BPPNativeActionDownloadButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _normalCaptionColor = BPPNativeCaptionGrayColor();
        _normalCaptionFont = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.userInteractionEnabled = NO;
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.font = _normalCaptionFont;
        _captionLabel.textColor = _normalCaptionColor;
        _captionLabel.textAlignment = NSTextAlignmentCenter;
        _captionLabel.userInteractionEnabled = NO;
        _captionLabel.translatesAutoresizingMaskIntoConstraints = NO;

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_iconView, _captionLabel]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 4.5;
        stack.userInteractionEnabled = NO;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:23.0],
            [_iconView.heightAnchor constraintEqualToConstant:23.0]
        ]];

        [self updateTitle:@"下载" downloading:NO];
    }
    return self;
}

- (void)matchSiblingCaptionFont:(nullable UIFont *)font color:(nullable UIColor *)color {
    if (font && font.pointSize >= 9.0 && font.pointSize <= 14.0) {
        self.normalCaptionFont = font;
        self.captionLabel.font = font;
    }
    if (color) {
        self.normalCaptionColor = color;
        self.captionLabel.textColor = color;
    }
}

- (void)updateTitle:(NSString *)title downloading:(BOOL)downloading {
    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightMedium];
    NSString *symName = downloading ? @"arrow.down.circle" : @"arrow.down.circle.fill";
    self.iconView.image = [UIImage systemImageNamed:symName withConfiguration:symCfg];
    self.iconView.tintColor = downloading ? BPPDownloadPinkColor() : BPPNativeIconGrayColor();
    self.captionLabel.text = title;
    self.captionLabel.textColor = downloading ? BPPDownloadPinkColor() : self.normalCaptionColor;
    self.captionLabel.font = downloading
        ? [UIFont monospacedDigitSystemFontOfSize:self.normalCaptionFont.pointSize weight:UIFontWeightSemibold]
        : self.normalCaptionFont;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.88, 0.88) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - 2. Graceful Fallback Frosted Pill (Only for Pages Without a Horizontal Action Row)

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

#pragma mark - BPPVideoDownloadOverlay Implementation

@interface BPPVideoDownloadOverlay ()
@property (nonatomic, weak, nullable) BPPNativeActionDownloadButton *inlineButton;
@property (nonatomic, weak, nullable) UIView *trackedActionRow;
@property (nonatomic, weak, nullable) BPPDownloadPillButton *fallbackPill;
@property (nonatomic, weak, nullable) UIViewController *currentHostVC;
@property (nonatomic, copy, readwrite) NSString *lastAttachStatus;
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

- (instancetype)init {
    self = [super init];
    if (self) {
        _lastAttachStatus = @"待进入视频页";
    }
    return self;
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
            [self.inlineButton removeFromSuperview];
            self.inlineButton = nil;
            [self.fallbackPill removeFromSuperview];
            self.fallbackPill = nil;
            if (self.trackedActionRow) {
                [self.trackedActionRow setNeedsLayout];
            }
        } else if (self.currentHostVC && self.currentHostVC.isViewLoaded && self.currentHostVC.view.window) {
            [self scheduleAttachOnViewController:self.currentHostVC playerView:nil];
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
    if (![self isLikelyVideoDetailViewController:vc]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.currentHostVC = vc;
        // Always kick off BVID discovery from VC properties (helps both SponsorBlock & Downloader!)
        [[BSBPlayerBridge sharedBridge] discoverVideoIdentityFromObject:vc];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (vc.view.window) {
                [[BSBPlayerBridge sharedBridge] discoverVideoIdentityFromObject:vc];
            }
        });

        if ([BSBConfig sharedConfig].showVideoDownloadButton) {
            [self scheduleAttachOnViewController:vc playerView:nil];
        }
    });
}

- (void)attachUsingActivePlayer:(nullable id)player {
    if (!player) return;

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

        self.currentHostVC = hostVC;
        [[BSBPlayerBridge sharedBridge] discoverVideoIdentityFromObject:hostVC];

        if ([BSBConfig sharedConfig].showVideoDownloadButton) {
            [self scheduleAttachOnViewController:hostVC playerView:playerView];
        }
    });
}

- (void)scheduleAttachOnViewController:(UIViewController *)vc playerView:(nullable UIView *)playerView {
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    self.currentHostVC = vc;

    if ([self tryEmbedInNativeActionRowOfViewController:vc]) {
        return;
    }

    // Retry briefly while Bilibili finishes async layout of the video detail action row
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakVC = vc;
    __weak UIView *weakPV = playerView;

    NSArray<NSNumber *> *delays = @[@0.25, @0.75, @1.45];
    for (NSUInteger i = 0; i < delays.count; i++) {
        BOOL isFinalAttempt = (i == delays.count - 1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i].doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            __strong UIViewController *strongVC = weakVC;
            if (!strongSelf || !strongVC || !strongVC.isViewLoaded || !strongVC.view.window) return;
            if (![BSBConfig sharedConfig].showVideoDownloadButton) return;

            if (strongSelf.inlineButton && strongSelf.inlineButton.window == strongVC.view.window) {
                return;
            }
            if ([strongSelf tryEmbedInNativeActionRowOfViewController:strongVC]) {
                return;
            }
            if (isFinalAttempt) {
                [strongSelf ensureFallbackPillOnViewController:strongVC playerView:weakPV];
            }
        });
    }
}

#pragma mark - Native Action Row Discovery & Inline Embedding

- (nullable UILabel *)findDislikeAnchorLabelInView:(UIView *)root depth:(NSInteger)depth {
    if (!root || root.hidden || root.alpha < 0.05 || depth > 14) return nil;
    if ([root isKindOfClass:[UILabel class]]) {
        NSString *t = [(UILabel *)root text];
        if ([t isEqualToString:@"不喜欢"] || [t isEqualToString:@"不喜歡"] || [t isEqualToString:@"点踩"]) {
            return (UILabel *)root;
        }
    }
    for (UIView *sub in root.subviews) {
        UILabel *found = [self findDislikeAnchorLabelInView:sub depth:depth + 1];
        if (found) return found;
    }
    return nil;
}

- (NSArray<UIView *> *)horizontalActionItemsInContainer:(UIView *)container {
    CGFloat rowW = CGRectGetWidth(container.bounds);
    if (rowW < 240.0) return @[];

    NSMutableArray<UIView *> *items = [NSMutableArray array];
    for (UIView *sub in container.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if (sub.tag == kBPPInlineDownloadItemTag || sub.tag == kBPPFallbackDownloadPillTag) continue;
        CGRect f = sub.frame;
        if (f.size.width >= 26.0 && f.size.width <= rowW * 0.36 && f.size.height >= 26.0) {
            [items addObject:sub];
        }
    }
    if (items.count < 4 || items.count > 6) return @[];

    // Sort left-to-right
    [items sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX(a.frame);
        CGFloat bx = CGRectGetMidX(b.frame);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    // Verify horizontal alignment (all items share nearly the same vertical midline)
    CGFloat firstMidY = CGRectGetMidY(items.firstObject.frame);
    for (UIView *v in items) {
        if (fabs(CGRectGetMidY(v.frame) - firstMidY) > 16.0) {
            return @[];
        }
    }

    // Verify they span across the row width
    CGFloat span = CGRectGetMaxX(items.lastObject.frame) - CGRectGetMinX(items.firstObject.frame);
    if (span < rowW * 0.55) return @[];

    return items;
}

- (nullable UIView *)findActionRowContainerFromAnchor:(UILabel *)anchorLabel {
    UIView *cur = anchorLabel.superview;
    for (int hop = 0; hop < 6 && cur != nil; hop++) {
        CGRect b = cur.bounds;
        if (b.size.width >= 260.0 && b.size.height >= 36.0 && b.size.height <= 104.0) {
            if ([cur isKindOfClass:[UIStackView class]]) {
                UIStackView *sv = (UIStackView *)cur;
                if (sv.axis == UILayoutConstraintAxisHorizontal && sv.arrangedSubviews.count >= 4 && sv.arrangedSubviews.count <= 6) {
                    return sv;
                }
            }
            if ([self horizontalActionItemsInContainer:cur].count >= 4) {
                return cur;
            }
        }
        cur = cur.superview;
    }
    return nil;
}

- (void)ensureLayoutHookOnActionRowClass:(Class)cls {
    if (!cls) return;
    NSString *clsName = NSStringFromClass(cls) ?: @"";
    if (!clsName.length || gActionRowLayoutOrigMap()[clsName] != nil) return;

    // Avoid hooking UIView itself globally — only hook concrete container subclass
    if (cls == [UIView class] || cls == [UIStackView class]) return;

    Method m = class_getInstanceMethod(cls, @selector(layoutSubviews));
    if (!m) return;

    // Ensure the class has its own implementation before swapping so we don't mutate UIView's IMP
    IMP origIMP = method_getImplementation(m);
    if (class_addMethod(cls, @selector(layoutSubviews), (IMP)BPP_ActionRow_layoutSubviews, method_getTypeEncoding(m))) {
        gActionRowLayoutOrigMap()[clsName] = [NSValue valueWithPointer:(const void *)origIMP];
    } else {
        IMP prev = method_setImplementation(m, (IMP)BPP_ActionRow_layoutSubviews);
        if (prev) {
            gActionRowLayoutOrigMap()[clsName] = [NSValue valueWithPointer:(const void *)prev];
        }
    }
}

- (BOOL)tryEmbedInNativeActionRowOfViewController:(UIViewController *)vc {
    if (!vc || !vc.isViewLoaded || !vc.view) return NO;

    UILabel *anchorLabel = [self findDislikeAnchorLabelInView:vc.view depth:0];
    if (!anchorLabel) return NO;

    UIView *row = [self findActionRowContainerFromAnchor:anchorLabel];
    if (!row) return NO;

    // Remove fallback floating pill if it was shown previously
    UIView *oldPill = [vc.view viewWithTag:kBPPFallbackDownloadPillTag];
    [oldPill removeFromSuperview];
    self.fallbackPill = nil;

    BPPNativeActionDownloadButton *existing = (BPPNativeActionDownloadButton *)[row viewWithTag:kBPPInlineDownloadItemTag];
    if ([existing isKindOfClass:[BPPNativeActionDownloadButton class]]) {
        self.inlineButton = existing;
        self.trackedActionRow = row;
        [self layoutInlineButtonInActionRow:row];
        self.lastAttachStatus = [NSString stringWithFormat:@"原生内嵌 (%@)", NSStringFromClass([row class]) ?: @"ActionRow"];
        return YES;
    }

    BPPNativeActionDownloadButton *btn = [[BPPNativeActionDownloadButton alloc] initWithFrame:CGRectMake(0, 0, 56.0, 52.0)];
    btn.tag = kBPPInlineDownloadItemTag;
    [btn matchSiblingCaptionFont:anchorLabel.font color:anchorLabel.textColor];
    [btn addTarget:self action:@selector(handleDownloadButtonTap:) forControlEvents:UIControlEventTouchUpInside];

    objc_setAssociatedObject(row, kBPPTrackedActionRowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if ([row isKindOfClass:[UIStackView class]]) {
        UIStackView *sv = (UIStackView *)row;
        [sv addArrangedSubview:btn];
    } else {
        [self ensureLayoutHookOnActionRowClass:[row class]];
        [row addSubview:btn];
        [self layoutInlineButtonInActionRow:row];
    }

    self.inlineButton = btn;
    self.trackedActionRow = row;
    self.lastAttachStatus = [NSString stringWithFormat:@"原生内嵌 (%@)", NSStringFromClass([row class]) ?: @"ActionRow"];
    return YES;
}

- (void)layoutInlineButtonInActionRow:(UIView *)row {
    if (!row || [row isKindOfClass:[UIStackView class]]) return;

    UIView *dlBtn = [row viewWithTag:kBPPInlineDownloadItemTag];
    if (!dlBtn) return;

    if (![BSBConfig sharedConfig].showVideoDownloadButton) {
        dlBtn.hidden = YES;
        return;
    }
    dlBtn.hidden = NO;

    NSArray<UIView *> *origItems = [self horizontalActionItemsInContainer:row];
    if (origItems.count < 4) return;

    CGFloat rowW = CGRectGetWidth(row.bounds);
    NSUInteger totalSlots = origItems.count + 1;
    CGFloat slotW = floor(rowW / (CGFloat)totalSlots);
    if (slotW < 40.0) return;

    UIView *ref = origItems.firstObject;
    CGFloat refY = CGRectGetMinY(ref.frame);
    CGFloat refH = CGRectGetHeight(ref.frame);

    for (NSUInteger i = 0; i < origItems.count; i++) {
        UIView *item = origItems[i];
        CGRect f = item.frame;
        if (f.size.width > slotW) {
            f.size.width = slotW;
            item.frame = f;
        }
        item.center = CGPointMake(slotW * ((CGFloat)i + 0.5), item.center.y);
    }

    dlBtn.frame = CGRectMake(slotW * (CGFloat)origItems.count, refY, slotW, refH);
    [row bringSubviewToFront:dlBtn];
}

#pragma mark - Graceful Fallback Floating Pill

- (void)ensureFallbackPillOnViewController:(UIViewController *)vc playerView:(nullable UIView *)playerView {
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    if (![BSBConfig sharedConfig].showVideoDownloadButton) return;
    if (self.inlineButton && self.inlineButton.window == vc.view.window) return;

    UIView *container = vc.view;
    if (CGRectGetWidth(container.bounds) < 200.0 || CGRectGetHeight(container.bounds) < 300.0) {
        return;
    }

    UIView *existingView = [container viewWithTag:kBPPFallbackDownloadPillTag];
    if ([existingView isKindOfClass:[BPPDownloadPillButton class]]) {
        [container bringSubviewToFront:existingView];
        self.fallbackPill = (BPPDownloadPillButton *)existingView;
        self.lastAttachStatus = @"悬浮胶囊（未匹配到横向操作栏）";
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
    btn.tag = kBPPFallbackDownloadPillTag;
    btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    [btn addTarget:self action:@selector(handleDownloadButtonTap:) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [btn addGestureRecognizer:pan];

    [container addSubview:btn];
    [container bringSubviewToFront:btn];

    self.fallbackPill = btn;
    self.lastAttachStatus = @"悬浮胶囊（未匹配到横向操作栏）";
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

- (void)updateSender:(id)sender title:(NSString *)title downloading:(BOOL)downloading {
    if ([sender isKindOfClass:[BPPNativeActionDownloadButton class]]) {
        [(BPPNativeActionDownloadButton *)sender updateTitle:title downloading:downloading];
    } else if ([sender isKindOfClass:[BPPDownloadPillButton class]]) {
        [(BPPDownloadPillButton *)sender updateTitle:title downloading:downloading];
    }
}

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

- (void)handleDownloadButtonTap:(UIControl *)sender {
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
            [self updateSender:sender title:@"下载" downloading:NO];
        }]];
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }

    BSBPlayerBridge *bridge = [BSBPlayerBridge sharedBridge];

    // On-demand deep scan of the video VC & player object graph right at tap time (gRPC-proof!)
    UIViewController *vcToScan = [self pageViewControllerForView:sender] ?: self.currentHostVC;
    if (vcToScan) {
        [bridge discoverVideoIdentityFromObject:vcToScan];
        if (!bridge.currentBVID.length && vcToScan.navigationController.topViewController && vcToScan.navigationController.topViewController != vcToScan) {
            [bridge discoverVideoIdentityFromObject:vcToScan.navigationController.topViewController];
        }
    }

    NSString *bvid = bridge.currentBVID;
    NSString *cid  = bridge.currentCID;

    if (!bvid.length) {
        // Also check clipboard if user just copied the link, otherwise offer manual paste dialog
        NSString *clipBV = [BSBBvidConverter extractBVIDFromString:[UIPasteboard generalPasteboard].string];
        if (clipBV.length == 12) {
            [self startDownloadWithBVID:clipBV cid:nil sender:sender];
            return;
        }
        [self presentManualBVIDPromptForSender:sender];
        return;
    }

    [self startDownloadWithBVID:bvid cid:cid sender:sender];
}

- (void)presentManualBVIDPromptForSender:(UIControl *)sender {
    UIViewController *presenter = [self presenterViewController];
    if (!presenter) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"输入或粘贴视频链接下载"
                                                                   message:@"未能自动读取到该页 BV 号，可先点「分享 → 复制链接」后再点下载，或直接在此粘贴 BV 号。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
        tf.placeholder = @"粘贴分享链接或 BV1xxxxxxxxx";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"开始下载" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *raw = alert.textFields.firstObject.text ?: @"";
        NSString *bv = [BSBBvidConverter extractBVIDFromString:raw];
        if (!bv) {
            [[BSBToastHUD sharedHUD] showMessage:@"未识别到有效的 BV 号"
                                     accentColor:[UIColor systemOrangeColor]
                                     actionTitle:nil
                                        duration:3.0
                                   actionHandler:nil];
            return;
        }
        [self startDownloadWithBVID:bv cid:nil sender:sender];
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

- (void)startDownloadWithBVID:(NSString *)bvid cid:(nullable NSString *)cid sender:(UIControl *)sender {
    [self updateSender:sender title:@"解析中" downloading:YES];

    __weak typeof(self) weakSelf = self;
    __weak UIControl *weakBtn = sender;
    [[BPPVideoDownloader sharedDownloader] downloadVideoForBVID:bvid cid:cid progress:^(double progress, NSString * _Nonnull statusText) {
        NSInteger pct = (NSInteger)llround(MAX(0.0, MIN(1.0, progress)) * 100.0);
        [weakSelf updateSender:weakBtn title:[NSString stringWithFormat:@"%ld%%", (long)pct] downloading:YES];
    } completion:^(NSString * _Nullable localFilePath, NSString * _Nullable videoTitle, NSError * _Nullable error) {
        [weakSelf updateSender:weakBtn title:@"下载" downloading:NO];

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
