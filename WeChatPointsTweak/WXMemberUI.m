#import "WXMemberUI.h"
#import <objc/message.h>

const CGFloat WXUISpacing = 12.0;
const CGFloat WXUISectionSpacing = 22.0;
const CGFloat WXUIPageInset = 16.0;
const CGFloat WXUICardRadius = 20.0;
const CGFloat WXUIControlRadius = 12.0;
const CGFloat WXUIMinimumTarget = 44.0;

static UIColor *WXUIRGB(NSUInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0
                           alpha:1.0];
}

static UIColor *WXUIDynamic(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

UIColor *WXUIAccent(void) {
    return WXUIDynamic(WXUIRGB(0x07C160), WXUIRGB(0x2BD974));
}

UIColor *WXUIDeepGreen(void) {
    return WXUIDynamic(WXUIRGB(0x07C160), WXUIRGB(0x06AD56));
}

UIColor *WXUIHonor(void) {
    return WXUIDynamic(WXUIRGB(0xD49B27), WXUIRGB(0xF2C96B));
}

UIColor *WXUIBlueColor(void) {
    return WXUIDynamic(WXUIRGB(0x007AFF), WXUIRGB(0x0A84FF));
}

UIColor *WXUINeutralColor(void) {
    return WXUIDynamic(WXUIRGB(0x8E8E93), WXUIRGB(0x98989D));
}

UIColor *WXUIBackground(void) {
    return WXUIDynamic(WXUIRGB(0xF2F2F7), WXUIRGB(0x000000));
}

UIColor *WXUISurface(void) {
    return WXUIDynamic(WXUIRGB(0xFFFFFF), WXUIRGB(0x1C1C1E));
}

UIColor *WXUISecondarySurface(void) {
    return WXUIDynamic(WXUIRGB(0xF2F2F7), WXUIRGB(0x2C2C2E));
}

UIColor *WXUIAccentSurface(void) {
    return WXUIDynamic([WXUIRGB(0x07C160) colorWithAlphaComponent:0.11],
                       [WXUIRGB(0x2BD974) colorWithAlphaComponent:0.16]);
}

UIColor *WXUISeparator(void) {
    return WXUIDynamic([UIColor colorWithRed:60/255.0 green:60/255.0 blue:67/255.0 alpha:0.11],
                       [UIColor colorWithRed:84/255.0 green:84/255.0 blue:88/255.0 alpha:0.45]);
}

UIColor *WXUIWarningColor(void) {
    return WXUIDynamic(WXUIRGB(0xFF9500), WXUIRGB(0xFF9F0A));
}

UIColor *WXUIDangerColor(void) {
    return WXUIDynamic(WXUIRGB(0xFF3B30), WXUIRGB(0xFF453A));
}

CGFloat WXUIAdaptivePageInset(CGFloat containerWidth) {
    if (containerWidth > 0 && containerWidth < 360.0) return 14.0;
    return WXUIPageInset;
}

NSString *WXUIFirstCharacter(NSString *text, NSString *fallback) {
    NSString *clean = [text isKindOfClass:[NSString class]]
        ? [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
        : @"";
    if (!clean.length) return fallback.length ? fallback : @"客";
    NSRange first = [clean rangeOfComposedCharacterSequenceAtIndex:0];
    if (first.location == NSNotFound || first.length == 0) return fallback.length ? fallback : @"客";
    return [clean substringWithRange:first];
}

UIFont *WXUIFont(CGFloat size, UIFontWeight weight) {
    UIFontTextStyle role = size <= 12 ? UIFontTextStyleCaption1 :
        (size <= 14 ? UIFontTextStyleFootnote : (size <= 16 ? UIFontTextStyleSubheadline :
        (size <= 18 ? UIFontTextStyleBody : (size < 26 ? UIFontTextStyleTitle2 : UIFontTextStyleLargeTitle))));
    return [[UIFontMetrics metricsForTextStyle:role] scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
}

UIFont *WXUIMonospacedFont(CGFloat size, UIFontWeight weight) {
    UIFontTextStyle role = size >= 26 ? UIFontTextStyleLargeTitle :
        (size >= 20 ? UIFontTextStyleTitle2 : UIFontTextStyleHeadline);
    UIFont *base = [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
    return [[UIFontMetrics metricsForTextStyle:role] scaledFontForFont:base maximumPointSize:size * 1.40];
}

UILabel *WXUILabel(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = color ?: UIColor.labelColor;
    return label;
}

UILabel *WXUISectionHeader(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = WXUIFont(17.0, UIFontWeightSemibold);
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = UIColor.labelColor;
    label.accessibilityTraits |= UIAccessibilityTraitHeader;
    return label;
}

UILabel *WXUIPageTitleLabel(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = WXUIFont(28.0, UIFontWeightBold);
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = UIColor.labelColor;
    label.accessibilityTraits |= UIAccessibilityTraitHeader;
    return label;
}

UIImage *WXUISymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:size weight:weight];
    return [UIImage systemImageNamed:name withConfiguration:config] ?: [UIImage systemImageNamed:@"circle" withConfiguration:config];
}

UIImage *WXUIIconBadge(NSString *symbol, UIColor *tint) {
    UIColor *color = tint ?: WXUIAccent();
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 180;
    });
    CGFloat scale = UITraitCollection.currentTraitCollection.displayScale;
    if (scale <= 0) scale = UIScreen.mainScreen.scale;
    UITraitCollection *scaleTrait = [UITraitCollection traitCollectionWithDisplayScale:scale];
    UITraitCollection *light = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
        scaleTrait, [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight]]];
    UITraitCollection *dark = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
        scaleTrait, [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]]];
    NSArray *key = @[symbol ?: @"circle", [color resolvedColorWithTraitCollection:light],
        [color resolvedColorWithTraitCollection:dark], @(scale)];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;
    UIImage *glyph = WXUISymbol(symbol, 16, UIImageSymbolWeightMedium);
    UIImageAsset *asset = [UIImageAsset new];
    UIImage *lightImage = nil;
    for (UITraitCollection *traits in @[light, dark]) {
        UIColor *resolved = [color resolvedColorWithTraitCollection:traits];
        CGSize size = CGSizeMake(34, 34);
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [[resolved colorWithAlphaComponent:0.12] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, size} cornerRadius:10] fill];
            UIImage *colored = [glyph imageWithTintColor:resolved renderingMode:UIImageRenderingModeAlwaysOriginal];
            [colored drawAtPoint:CGPointMake((size.width - colored.size.width) / 2, (size.height - colored.size.height) / 2)];
        }];
        [asset registerImage:image withTraitCollection:traits];
        if (!lightImage) lightImage = [asset imageWithTraitCollection:traits];
    }
    if (lightImage) [cache setObject:lightImage forKey:key];
    return lightImage;
}

UIView *WXUIIconBadgeView(NSString *symbol, UIColor *tint, CGFloat size) {
    CGFloat dim = size > 0 ? size : 34.0;
    UIColor *accent = tint ?: WXUIAccent();
    UIView *box = [UIView new];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.backgroundColor = [accent colorWithAlphaComponent:0.12];
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.cornerRadius = round(dim * 0.295);
    box.userInteractionEnabled = NO;

    UIImageView *iv = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, round(dim * 0.47), UIImageSymbolWeightMedium)];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.tintColor = accent;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.userInteractionEnabled = NO;
    [box addSubview:iv];

    [NSLayoutConstraint activateConstraints:@[
        [box.widthAnchor constraintEqualToConstant:dim],
        [box.heightAnchor constraintEqualToConstant:dim],
        [iv.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],
    ]];
    return box;
}

void WXUIStyleCard(UIView *card, UIColor *color) {
    card.backgroundColor = color ?: WXUISurface();
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = WXUICardRadius;
    card.layer.borderWidth = 0.0;
}

void WXUIStyleInsetCard(UIView *card) {
    card.backgroundColor = WXUISecondarySurface();
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = 14.0;
    card.layer.borderWidth = 0.0;
}

UIStackView *WXUIStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    return stack;
}

UIView *WXUICardWithContent(UIView *content, UIColor *color, CGFloat inset) {
    UIView *card = [UIView new];
    WXUIStyleCard(card, color);
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-inset],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:inset],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-inset]
    ]];
    return card;
}

/// 将诸如 "1,200 米" / "¥50.00" / "100,000,000 米" 拆成单行等宽自适应标签
UIView *WXUIStat(NSString *title, NSString *value, NSString *symbol) {
    NSString *raw = value ?: @"—";
    NSString *numPart = raw;
    NSString *unitPart = @"";
    NSRange space = [raw rangeOfString:@" " options:NSBackwardsSearch];
    if (space.location != NSNotFound && space.location > 0 && space.location + 1 < raw.length) {
        NSString *tail = [raw substringFromIndex:space.location + 1];
        if (tail.length <= 4) {
            numPart = [raw substringToIndex:space.location];
            unitPart = tail;
        }
    }
    WXUIBentoMetricView *metric = [[WXUIBentoMetricView alloc] initWithTitle:title symbol:symbol tint:WXUIAccent()];
    [metric setValue:numPart unit:unitPart accentColor:UIColor.labelColor fontSize:20.0];
    return metric;
}

UIButton *WXUIAction(NSString *title, NSString *symbol, BOOL primary) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    if (symbol.length) {
        [button setImage:WXUISymbol(symbol, 15, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
        button.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 6);
    }
    button.tintColor = primary ? UIColor.whiteColor : WXUIAccent();
    button.backgroundColor = primary ? WXUIDeepGreen() : WXUIAccentSurface();
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.cornerRadius = 14.0;
    button.titleLabel.font = WXUIFont(16.0, UIFontWeightSemibold);
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.contentEdgeInsets = UIEdgeInsetsMake(12, 16, 12, 16);
    NSLayoutConstraint *minHeight = [button.heightAnchor constraintGreaterThanOrEqualToConstant:48.0];
    minHeight.priority = 999;
    minHeight.active = YES;
    return button;
}

UIView *WXUIStatusPill(NSString *text, UIColor *dotColor, UIColor *textColor, UIColor *backgroundColor, UILabel **outLabel, UIView **outDot) {
    UIView *pill = [UIView new];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = backgroundColor ?: WXUIAccentSurface();
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.cornerRadius = 12.0;
    NSMutableArray *items = [NSMutableArray array];
    if (dotColor) {
        UIView *dot = [UIView new];
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        dot.backgroundColor = dotColor;
        dot.layer.cornerRadius = 3.5;
        [dot.widthAnchor constraintEqualToConstant:7.0].active = YES;
        [dot.heightAnchor constraintEqualToConstant:7.0].active = YES;
        [items addObject:dot];
        if (outDot) *outDot = dot;
    } else if (outDot) {
        *outDot = nil;
    }
    UILabel *label = WXUILabel(text ?: @"", UIFontTextStyleCaption1, textColor ?: WXUIAccent());
    label.font = WXUIFont(12.0, UIFontWeightSemibold);
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [items addObject:label];
    if (outLabel) *outLabel = label;

    UIStackView *row = WXUIStack(items, UILayoutConstraintAxisHorizontal, 5.0);
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.alignment = UIStackViewAlignmentCenter;
    [row setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [row setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [pill addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:10.0],
        [row.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-10.0],
        [row.topAnchor constraintEqualToAnchor:pill.topAnchor constant:4.5],
        [row.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-4.5],
    ]];
    [pill setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [pill setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return pill;
}

void WXUISetTableHeader(UITableView *table, UIView *content) {
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width <= 0) width = CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat inset = WXUIAdaptivePageInset(width);
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 1)];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [wrapper addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-inset],
        [content.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:8],
        [content.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-10]
    ]];
    table.tableHeaderView = wrapper;
    WXUIFitTableHeader(table);
}

void WXUIFitTableHeader(UITableView *table) {
    UIView *header = table.tableHeaderView;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (!header || width <= 0) return;
    CGSize fit = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGRect frame = CGRectMake(0, 0, width, ceil(fit.height));
    if (CGRectEqualToRect(frame, header.frame)) return;
    header.frame = frame;
    table.tableHeaderView = header;
}

@interface WXUIFormScrollView : UIScrollView
@property (nonatomic, strong) id keyboardObserver;
@end

@implementation WXUIFormScrollView
- (void)dealloc {
    if (_keyboardObserver) [NSNotificationCenter.defaultCenter removeObserver:_keyboardObserver];
}
@end

UIScrollView *WXUIInstallForm(UIViewController *controller, UIView *content) {
    UIView *view = controller.view;
    WXUIFormScrollView *scroll = [WXUIFormScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    scroll.alwaysBounceVertical = YES;
    [view addSubview:scroll];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    UILayoutGuide *safe = view.safeAreaLayoutGuide;
    UILayoutGuide *area = scroll.contentLayoutGuide;
    CGFloat inset = WXUIAdaptivePageInset(CGRectGetWidth(UIScreen.mainScreen.bounds));
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [area.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [content.leadingAnchor constraintEqualToAnchor:area.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:area.trailingAnchor constant:-inset],
        [content.topAnchor constraintEqualToAnchor:area.topAnchor constant:12],
        [content.bottomAnchor constraintEqualToAnchor:area.bottomAnchor constant:-28]
    ]];
    if (@available(iOS 15.0, *)) {
        [scroll.bottomAnchor constraintEqualToAnchor:view.keyboardLayoutGuide.topAnchor].active = YES;
    } else {
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor].active = YES;
        __weak UIScrollView *weakScroll = scroll;
        scroll.keyboardObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillChangeFrameNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                UIScrollView *form = weakScroll;
                if (!form.window) return;
                CGRect keyboard = [form convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]
                    fromCoordinateSpace:form.window.screen.coordinateSpace];
                UIEdgeInsets kInset = UIEdgeInsetsMake(0, 0, MAX(0, CGRectGetMaxY(form.bounds) - CGRectGetMinY(keyboard)), 0);
                form.contentInset = kInset;
                form.scrollIndicatorInsets = kInset;
            }];
    }
    return scroll;
}

void WXUIStylePage(UIViewController *page) {
    page.view.backgroundColor = WXUIBackground();
    page.view.tintColor = WXUIAccent();
    page.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;

    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithDefaultBackground];
    bar.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    bar.backgroundColor = [WXUIBackground() colorWithAlphaComponent:0.86];
    bar.shadowColor = WXUISeparator();
    bar.titleTextAttributes = @{
        NSForegroundColorAttributeName: UIColor.labelColor,
        NSFontAttributeName: WXUIFont(17.0, UIFontWeightSemibold)
    };
    bar.largeTitleTextAttributes = @{
        NSForegroundColorAttributeName: UIColor.labelColor,
        NSFontAttributeName: WXUIFont(28.0, UIFontWeightBold)
    };

    UINavigationBarAppearance *edge = [UINavigationBarAppearance new];
    [edge configureWithTransparentBackground];
    edge.backgroundColor = WXUIBackground();
    edge.shadowColor = UIColor.clearColor;
    edge.titleTextAttributes = bar.titleTextAttributes;
    edge.largeTitleTextAttributes = bar.largeTitleTextAttributes;

    page.navigationItem.standardAppearance = bar;
    page.navigationItem.scrollEdgeAppearance = edge;
    page.navigationItem.compactAppearance = bar;
    if (page.navigationController) {
        page.navigationController.navigationBar.tintColor = WXUIAccent();
    }
    if ([page isKindOfClass:UITableViewController.class]) {
        UITableView *table = ((UITableViewController *)page).tableView;
        table.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
        table.separatorColor = WXUISeparator();
        table.backgroundColor = WXUIBackground();
        table.cellLayoutMarginsFollowReadableWidth = NO;
    }
}

void WXUIStyleCell(UITableViewCell *cell) {
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    if (!cell.backgroundColor || [cell.backgroundColor isEqual:UIColor.secondarySystemGroupedBackgroundColor]) {
        cell.backgroundColor = WXUISurface();
    }
}

void WXUISafePresent(UIViewController *presenter, UIViewController *target, BOOL animated, void (^completion)(void)) {
    if (!presenter || !target) return;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            WXUISafePresent(presenter, target, animated, completion);
        });
        return;
    }
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController != nil) {
        if ([presenter.presentedViewController isKindOfClass:target.class]) return;
        return;
    }
    [presenter presentViewController:target animated:animated completion:completion];
}

#pragma mark - Liquid Glass Helper (iOS 26 Runtime Probe + System Material Fallback)

static UIVisualEffect *WXUICreateLiquidGlassEffect(BOOL ultraThin) {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        SEL styleSel = NSSelectorFromString(@"effectWithStyle:");
        if (glassCls && [glassCls respondsToSelector:styleSel]) {
            @try {
                UIVisualEffect *effect = ((UIVisualEffect * (*)(Class, SEL, NSInteger))objc_msgSend)(glassCls, styleSel, ultraThin ? 1 : 0);
                if ([effect isKindOfClass:[UIVisualEffect class]]) {
                    SEL interactiveSel = NSSelectorFromString(@"setInteractive:");
                    if ([effect respondsToSelector:interactiveSel]) {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSel, YES);
                    }
                    return effect;
                }
            } @catch (NSException *e) { }
        }
    }
    return [UIBlurEffect effectWithStyle:(ultraThin ? UIBlurEffectStyleSystemUltraThinMaterial : UIBlurEffectStyleSystemChromeMaterial)];
}

@interface WXUILiquidGlassView ()
@property (nonatomic, strong) UIVisualEffectView *effectView;
@property (nonatomic, assign) BOOL circular;
@end

@implementation WXUILiquidGlassView
- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius circular:(BOOL)circular {
    if (self = [super initWithFrame:CGRectZero]) {
        _glassCornerRadius = cornerRadius;
        _circular = circular;
        self.backgroundColor = UIColor.clearColor;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOffset = CGSizeMake(0, 6);
        self.layer.shadowRadius = 16.0;
        self.layer.shadowOpacity = 0.08;

        _effectView = [[UIVisualEffectView alloc] initWithEffect:WXUICreateLiquidGlassEffect(circular)];
        _effectView.translatesAutoresizingMaskIntoConstraints = NO;
        _effectView.clipsToBounds = YES;
        _effectView.layer.cornerCurve = kCACornerCurveContinuous;
        _effectView.layer.cornerRadius = cornerRadius;
        _effectView.layer.borderWidth = 0.6;
        [self addSubview:_effectView];
        [NSLayoutConstraint activateConstraints:@[
            [_effectView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_effectView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_effectView.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_effectView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        ]];
        [self updateSpecularAppearance];
    }
    return self;
}

- (UIView *)glassContentView {
    return self.effectView.contentView;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat radius = self.circular ? (MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) / 2.0) : self.glassCornerRadius;
    self.effectView.layer.cornerRadius = radius;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:radius].CGPath;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self updateSpecularAppearance];
        }
    }
}

- (void)updateSpecularAppearance {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    self.effectView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:(dark ? 0.16 : 0.70)].CGColor;
    self.effectView.backgroundColor = dark ? [UIColor colorWithWhite:0.12 alpha:0.42]
                                           : [UIColor colorWithWhite:1.0 alpha:0.55];
    self.layer.shadowOpacity = dark ? 0.24 : 0.08;
}
@end

#pragma mark - Glass Circular Button

@interface WXUIGlassButton ()
@property (nonatomic, strong) WXUILiquidGlassView *glass;
@property (nonatomic, strong, readwrite) UIImageView *iconView;
@end

@implementation WXUIGlassButton
+ (instancetype)circleButtonWithSymbol:(NSString *)symbol accessibilityLabel:(NSString *)label target:(id)target action:(SEL)action {
    WXUIGlassButton *btn = [[WXUIGlassButton alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.isAccessibilityElement = YES;
    btn.accessibilityLabel = label;
    btn.accessibilityTraits = UIAccessibilityTraitButton;

    WXUILiquidGlassView *glass = [[WXUILiquidGlassView alloc] initWithCornerRadius:18.0 circular:YES];
    glass.translatesAutoresizingMaskIntoConstraints = NO;
    glass.userInteractionEnabled = NO;
    [btn addSubview:glass];
    btn.glass = glass;

    UIImageView *iv = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 14.5, UIImageSymbolWeightSemibold)];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.tintColor = UIColor.labelColor;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    [glass.glassContentView addSubview:iv];
    btn.iconView = iv;

    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:44.0],
        [btn.heightAnchor constraintEqualToConstant:44.0],
        [glass.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
        [glass.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [glass.widthAnchor constraintEqualToConstant:34.0],
        [glass.heightAnchor constraintEqualToConstant:34.0],
        [iv.centerXAnchor constraintEqualToAnchor:glass.glassContentView.centerXAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:glass.glassContentView.centerYAnchor],
    ]];
    [btn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [btn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    if (target && action) [btn addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

+ (UIBarButtonItem *)barButtonItemWithSymbol:(NSString *)symbol title:(NSString *)title accessibilityIdentifier:(NSString *)identifier target:(id)target action:(SEL)action {
    WXUIGlassButton *btn = [self circleButtonWithSymbol:symbol accessibilityLabel:title target:target action:action];
    btn.accessibilityIdentifier = identifier;
    return [[UIBarButtonItem alloc] initWithCustomView:btn];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.14 animations:^{
        self.glass.transform = highlighted ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.78 : 1.0;
    }];
}
@end

#pragma mark - Equal-Weight Bento Metric Components (Clean White Surface + Synced Row Font Size)

@interface WXUIBentoMetricView ()
@property (nonatomic, strong, readwrite) UIImageView *iconView;
@property (nonatomic, strong, readwrite) UILabel *titleLabel;
@property (nonatomic, strong, readwrite) UILabel *valueLabel;
@property (nonatomic, copy) NSString *rawValueText;
@property (nonatomic, copy) NSString *rawUnitText;
@property (nonatomic, strong) UIColor *rawAccentColor;
@property (nonatomic, assign) CGFloat baseFontSize;
@end

@implementation WXUIBentoMetricView
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint {
    if (self = [super initWithFrame:CGRectZero]) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        // 彻底去掉白卡里套灰盒的沉闷感，保持通透白底留白
        self.backgroundColor = UIColor.clearColor;
        _baseFontSize = 22.0;

        _iconView = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 13.0, UIImageSymbolWeightMedium)];
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.tintColor = tint ?: WXUIAccent();
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [_iconView.widthAnchor constraintEqualToConstant:15.0].active = YES;
        [_iconView.heightAnchor constraintEqualToConstant:15.0].active = YES;

        _titleLabel = [UILabel new];
        _titleLabel.text = title ?: @"";
        _titleLabel.font = WXUIFont(12.5, UIFontWeightMedium);
        _titleLabel.adjustsFontForContentSizeCategory = YES;
        _titleLabel.textColor = UIColor.secondaryLabelColor;
        _titleLabel.numberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        UIStackView *headRow = WXUIStack(@[_iconView, _titleLabel], UILayoutConstraintAxisHorizontal, 4.0);
        headRow.alignment = UIStackViewAlignmentCenter;

        _valueLabel = [UILabel new];
        _valueLabel.numberOfLines = 1;
        _valueLabel.adjustsFontSizeToFitWidth = YES;
        _valueLabel.minimumScaleFactor = 0.58;
        _valueLabel.allowsDefaultTighteningForTruncation = YES;
        _valueLabel.lineBreakMode = NSLineBreakByClipping;
        _valueLabel.adjustsFontForContentSizeCategory = NO;

        UIStackView *col = WXUIStack(@[headRow, _valueLabel], UILayoutConstraintAxisVertical, 6.0);
        col.alignment = UIStackViewAlignmentFill;
        col.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:col];
        [NSLayoutConstraint activateConstraints:@[
            [col.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.0],
            [col.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
            [col.topAnchor constraintEqualToAnchor:self.topAnchor constant:6.0],
            [col.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6.0],
        ]];
        [self setValue:@"—" unit:@"" accentColor:UIColor.labelColor fontSize:22.0];
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    BOOL largeText = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    self.titleLabel.numberOfLines = largeText ? 2 : 1;
}

- (CGFloat)requiredValueWidthAtFontSize:(CGFloat)fontSize {
    NSAttributedString *attr = [WXMemberUI attributedMetricValue:(self.rawValueText.length ? self.rawValueText : @"—")
                                                            unit:self.rawUnitText
                                                        baseSize:fontSize
                                                       textColor:(self.rawAccentColor ?: UIColor.labelColor)
                                                       unitColor:UIColor.secondaryLabelColor];
    CGRect rect = [attr boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
                                     options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                     context:nil];
    return ceil(rect.size.width);
}

- (CGFloat)requiredValueWidth {
    return [self requiredValueWidthAtFontSize:self.baseFontSize];
}

- (void)applySyncedFontSize:(CGFloat)fontSize {
    UIColor *primary = self.rawAccentColor ?: UIColor.labelColor;
    self.valueLabel.attributedText = [WXMemberUI attributedMetricValue:(self.rawValueText.length ? self.rawValueText : @"—")
                                                                  unit:self.rawUnitText
                                                              baseSize:fontSize
                                                             textColor:primary
                                                             unitColor:UIColor.secondaryLabelColor];
}

- (void)setValue:(NSString *)value unit:(NSString *)unit accentColor:(UIColor *)color {
    [self setValue:value unit:unit accentColor:color fontSize:22.0];
}

- (void)setValue:(NSString *)value unit:(NSString *)unit accentColor:(UIColor *)color fontSize:(CGFloat)fontSize {
    self.rawValueText = value.length ? value : @"—";
    self.rawUnitText = unit ?: @"";
    self.rawAccentColor = color ?: UIColor.labelColor;
    self.baseFontSize = fontSize > 0 ? fontSize : 22.0;
    [self applySyncedFontSize:self.baseFontSize];
    self.accessibilityLabel = [NSString stringWithFormat:@"%@ %@%@",
        self.titleLabel.text ?: @"", self.rawValueText,
        self.rawUnitText.length ? [@" " stringByAppendingString:self.rawUnitText] : @""];
    if (self.onContentChange) self.onContentChange();
}
@end

@interface WXUIBentoGridCard ()
@property (nonatomic, copy, readwrite) NSArray<WXUIBentoMetricView *> *metrics;
@property (nonatomic, strong, readwrite) UIStackView *gridStack;
@property (nonatomic, strong) UIStackView *headerStack;
@property (nonatomic, strong) UILabel *cardTitleLabel;
@property (nonatomic, strong) UIView *accessoryContainer;
@property (nonatomic, strong) UIView *footerContainer;
@property (nonatomic, strong) NSLayoutConstraint *outerLeading;
@property (nonatomic, strong) NSLayoutConstraint *outerTrailing;
@property (nonatomic, strong) NSLayoutConstraint *outerTop;
@property (nonatomic, strong) NSLayoutConstraint *outerBottom;
@property (nonatomic, assign) CGFloat lastLayoutWidth;
@property (nonatomic, assign) NSUInteger lastColumnCount;
@property (nonatomic, assign) BOOL needsColumnEval;
@end

@implementation WXUIBentoGridCard
- (instancetype)initWithMetrics:(NSArray<WXUIBentoMetricView *> *)metrics title:(NSString *)title {
    if (self = [super initWithFrame:CGRectZero]) {
        _metrics = [metrics copy];
        WXUIStyleCard(self, nil);

        _cardTitleLabel = WXUILabel(title ?: @"", UIFontTextStyleHeadline, UIColor.labelColor);
        _cardTitleLabel.font = WXUIFont(15.5, UIFontWeightSemibold);
        [_cardTitleLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        _accessoryContainer = [UIView new];
        _accessoryContainer.hidden = YES;

        _headerStack = WXUIStack(@[_cardTitleLabel, _accessoryContainer], UILayoutConstraintAxisHorizontal, 8.0);
        _headerStack.alignment = UIStackViewAlignmentCenter;
        _headerStack.hidden = (title.length == 0);

        _gridStack = WXUIStack(@[], UILayoutConstraintAxisVertical, 10.0);

        _footerContainer = [UIView new];
        _footerContainer.hidden = YES;

        UIStackView *outer = WXUIStack(@[_headerStack, _gridStack, _footerContainer], UILayoutConstraintAxisVertical, 12.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:outer];
        _outerLeading = [outer.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0];
        _outerTrailing = [outer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0];
        _outerTop = [outer.topAnchor constraintEqualToAnchor:self.topAnchor constant:14.0];
        _outerBottom = [outer.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14.0];
        [NSLayoutConstraint activateConstraints:@[_outerLeading, _outerTrailing, _outerTop, _outerBottom]];
        __weak typeof(self) weakSelf = self;
        for (WXUIBentoMetricView *m in _metrics) {
            m.onContentChange = ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                s.needsColumnEval = YES;
                CGFloat curW = CGRectGetWidth(s.bounds);
                if (curW > 0) {
                    s.lastLayoutWidth = curW;
                    s.needsColumnEval = NO;
                    [s rebuildGridForWidth:curW force:NO];
                }
                [s setNeedsLayout];
            };
        }
        [self rebuildGridForWidth:350.0 force:YES];
    }
    return self;
}

- (void)updateHeaderView:(UIView *)accessoryView {
    for (UIView *v in self.accessoryContainer.subviews) [v removeFromSuperview];
    if (accessoryView) {
        accessoryView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.accessoryContainer addSubview:accessoryView];
        [NSLayoutConstraint activateConstraints:@[
            [accessoryView.leadingAnchor constraintEqualToAnchor:self.accessoryContainer.leadingAnchor],
            [accessoryView.trailingAnchor constraintEqualToAnchor:self.accessoryContainer.trailingAnchor],
            [accessoryView.topAnchor constraintEqualToAnchor:self.accessoryContainer.topAnchor],
            [accessoryView.bottomAnchor constraintEqualToAnchor:self.accessoryContainer.bottomAnchor],
        ]];
        self.accessoryContainer.hidden = NO;
        self.headerStack.hidden = NO;
    } else {
        self.accessoryContainer.hidden = YES;
        self.headerStack.hidden = (self.cardTitleLabel.text.length == 0);
    }
}

- (void)setEmbedded:(BOOL)embedded {
    _embedded = embedded;
    CGFloat pad = embedded ? 0.0 : 16.0;
    self.outerLeading.constant = pad;
    self.outerTrailing.constant = -pad;
    self.outerTop.constant = embedded ? 4.0 : 14.0;
    self.outerBottom.constant = embedded ? 0.0 : -14.0;
    if (embedded) {
        self.backgroundColor = UIColor.clearColor;
        self.layer.borderWidth = 0.0;
        self.layer.cornerRadius = 0.0;
    } else {
        WXUIStyleCard(self, nil);
    }
    self.needsColumnEval = YES;
    [self setNeedsLayout];
}

- (void)setFooterView:(UIView *)footerView {
    for (UIView *v in [self.footerContainer.subviews copy]) [v removeFromSuperview];
    if (footerView) {
        footerView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.footerContainer addSubview:footerView];
        [NSLayoutConstraint activateConstraints:@[
            [footerView.leadingAnchor constraintEqualToAnchor:self.footerContainer.leadingAnchor],
            [footerView.trailingAnchor constraintEqualToAnchor:self.footerContainer.trailingAnchor],
            [footerView.topAnchor constraintEqualToAnchor:self.footerContainer.topAnchor],
            [footerView.bottomAnchor constraintEqualToAnchor:self.footerContainer.bottomAnchor],
        ]];
        self.footerContainer.hidden = NO;
    } else {
        self.footerContainer.hidden = YES;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w > 0 && (self.needsColumnEval || fabs(w - self.lastLayoutWidth) > 2.0)) {
        self.lastLayoutWidth = w;
        self.needsColumnEval = NO;
        if ([self rebuildGridForWidth:w force:NO]) {
            [super layoutSubviews];
        }
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) {
        [self rebuildGridForWidth:MAX(280.0, CGRectGetWidth(self.bounds)) force:YES];
    }
}

- (NSUInteger)optimalColumnsForCardWidth:(CGFloat)cardWidth {
    BOOL largeText = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    if (largeText || self.metrics.count <= 1) return 1;
    CGFloat gridW = MAX(0.0, cardWidth - (self.embedded ? 0.0 : 32.0));
    CGFloat maxReqWidth = 0.0;
    for (WXUIBentoMetricView *m in self.metrics) {
        maxReqWidth = MAX(maxReqWidth, [m requiredValueWidthAtFontSize:22.0]);
    }
    NSUInteger maxCols = MIN(3, self.metrics.count);
    for (NSUInteger cols = maxCols; cols >= 2; cols--) {
        CGFloat tileW = (gridW - (cols - 1) * 16.0) / (CGFloat)cols;
        CGFloat labelAvailW = tileW - 8.0;
        if (labelAvailW < 60.0) continue;
        if (maxReqWidth * 0.68 <= labelAvailW) {
            return cols;
        }
    }
    return 1;
}

- (void)syncRowFontSizesForSlice:(NSArray<WXUIBentoMetricView *> *)slice cardWidth:(CGFloat)cardWidth {
    if (!slice.count) return;
    CGFloat gridW = MAX(0.0, cardWidth - (self.embedded ? 0.0 : 32.0));
    CGFloat tileW = (gridW - (slice.count - 1) * 16.0) / (CGFloat)slice.count;
    CGFloat labelAvailW = MAX(48.0, tileW - 8.0);
    CGFloat chosen = 22.0;
    for (CGFloat size = 22.0; size >= 14.0; size -= 1.0) {
        BOOL allFit = YES;
        for (WXUIBentoMetricView *m in slice) {
            if ([m requiredValueWidthAtFontSize:size] > labelAvailW) {
                allFit = NO;
                break;
            }
        }
        if (allFit) { chosen = size; break; }
        chosen = size;
    }
    for (WXUIBentoMetricView *m in slice) {
        [m applySyncedFontSize:chosen];
    }
}

- (BOOL)rebuildGridForWidth:(CGFloat)width force:(BOOL)force {
    NSUInteger cols = [self optimalColumnsForCardWidth:width];
    BOOL needRebuild = force || cols != self.lastColumnCount || self.gridStack.arrangedSubviews.count == 0;
    self.lastColumnCount = cols;

    if (needRebuild) {
        for (UIView *sub in [self.gridStack.arrangedSubviews copy]) {
            [self.gridStack removeArrangedSubview:sub];
            [sub removeFromSuperview];
        }
        NSUInteger idx = 0;
        while (idx < self.metrics.count) {
            NSUInteger take = MIN(cols, self.metrics.count - idx);
            NSArray<WXUIBentoMetricView *> *slice = [self.metrics subarrayWithRange:NSMakeRange(idx, take)];
            UIView *rowContainer = [UIView new];
            UIStackView *row = WXUIStack(slice, UILayoutConstraintAxisHorizontal, 16.0);
            row.distribution = UIStackViewDistributionFillEqually;
            row.alignment = UIStackViewAlignmentFill;
            row.translatesAutoresizingMaskIntoConstraints = NO;
            [rowContainer addSubview:row];
            [NSLayoutConstraint activateConstraints:@[
                [row.leadingAnchor constraintEqualToAnchor:rowContainer.leadingAnchor],
                [row.trailingAnchor constraintEqualToAnchor:rowContainer.trailingAnchor],
                [row.topAnchor constraintEqualToAnchor:rowContainer.topAnchor],
                [row.bottomAnchor constraintEqualToAnchor:rowContainer.bottomAnchor],
            ]];
            // 列间 0.5pt 极细竖分割线，代替沉闷灰盒子
            for (NSUInteger d = 1; d < slice.count; d++) {
                UIView *vLine = [UIView new];
                vLine.translatesAutoresizingMaskIntoConstraints = NO;
                vLine.backgroundColor = WXUISeparator();
                [rowContainer addSubview:vLine];
                WXUIBentoMetricView *leftItem = slice[d - 1];
                WXUIBentoMetricView *rightItem = slice[d];
                UILayoutGuide *gap = [UILayoutGuide new];
                [rowContainer addLayoutGuide:gap];
                [NSLayoutConstraint activateConstraints:@[
                    [gap.leadingAnchor constraintEqualToAnchor:leftItem.trailingAnchor],
                    [gap.trailingAnchor constraintEqualToAnchor:rightItem.leadingAnchor],
                    [vLine.centerXAnchor constraintEqualToAnchor:gap.centerXAnchor],
                    [vLine.widthAnchor constraintEqualToConstant:0.5],
                    [vLine.topAnchor constraintEqualToAnchor:rowContainer.topAnchor constant:8.0],
                    [vLine.bottomAnchor constraintEqualToAnchor:rowContainer.bottomAnchor constant:-8.0],
                ]];
            }
            [self.gridStack addArrangedSubview:rowContainer];
            idx += take;
            if (idx < self.metrics.count) {
                UIView *hSep = [UIView new];
                hSep.backgroundColor = WXUISeparator();
                [hSep.heightAnchor constraintEqualToConstant:0.5].active = YES;
                [self.gridStack addArrangedSubview:hSep];
            }
        }
    }

    NSUInteger idx = 0;
    while (idx < self.metrics.count) {
        NSUInteger take = MIN(cols, self.metrics.count - idx);
        NSArray<WXUIBentoMetricView *> *slice = [self.metrics subarrayWithRange:NSMakeRange(idx, take)];
        [self syncRowFontSizesForSlice:slice cardWidth:width];
        idx += take;
    }
    if (needRebuild) [self invalidateIntrinsicContentSize];
    return needRebuild;
}
@end

#pragma mark - WXUIConfirmModalVC (Apple-Native Card Confirmation Dialog)

@interface WXUIConfirmModalVC ()
@property (nonatomic, copy, readwrite) NSString *message;
@property (nonatomic, copy) NSString *confirmTitle;
@property (nonatomic, copy) NSString *cancelTitle;
@property (nonatomic, assign) BOOL destructive;
@property (nonatomic, copy) dispatch_block_t onConfirm;
@property (nonatomic, strong) UIView *cardView;
@end

@implementation WXUIConfirmModalVC

+ (instancetype)confirmWithTitle:(NSString *)title
                         message:(NSString *)message
                    confirmTitle:(NSString *)confirmTitle
                     cancelTitle:(NSString *)cancelTitle
                     destructive:(BOOL)destructive
                       onConfirm:(dispatch_block_t)onConfirm {
    WXUIConfirmModalVC *vc = [WXUIConfirmModalVC new];
    vc.title = title ?: @"请确认";
    vc.message = message ?: @"";
    vc.confirmTitle = confirmTitle.length ? confirmTitle : @"确认";
    vc.cancelTitle = cancelTitle.length ? cancelTitle : @"取消";
    vc.destructive = destructive;
    vc.onConfirm = onConfirm;
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    return vc;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.38];

    UIControl *backdrop = [UIControl new];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    backdrop.backgroundColor = UIColor.clearColor;
    [backdrop addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:backdrop];

    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    WXUIStyleCard(card, nil);
    card.layer.cornerRadius = 22.0;
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.shadowOpacity = 0.14;
    card.layer.shadowRadius = 24.0;
    card.layer.shadowOffset = CGSizeMake(0, 10);
    [self.view addSubview:card];
    self.cardView = card;

    UILabel *titleLbl = WXUILabel(self.title, UIFontTextStyleHeadline, UIColor.labelColor);
    titleLbl.font = WXUIFont(18.0, UIFontWeightBold);
    titleLbl.textAlignment = NSTextAlignmentLeft;
    [titleLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    WXUIGlassButton *closeBtn = [WXUIGlassButton circleButtonWithSymbol:@"xmark"
                                                     accessibilityLabel:@"关闭"
                                                                 target:self
                                                                 action:@selector(cancelTapped)];
    [closeBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [closeBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *headerRow = WXUIStack(@[titleLbl, closeBtn], UILayoutConstraintAxisHorizontal, 8.0);
    headerRow.alignment = UIStackViewAlignmentCenter;

    NSMutableArray<UIView *> *sections = [NSMutableArray arrayWithObject:headerRow];
    if (self.message.length > 0) {
        UIStackView *infoStack = WXUIStack(@[], UILayoutConstraintAxisVertical, 0.0);
        NSArray<NSString *> *rawLines = [self.message componentsSeparatedByString:@"\n"];
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (NSString *line in rawLines) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (trimmed.length > 0) [lines addObject:trimmed];
        }
        NSCharacterSet *colons = [NSCharacterSet characterSetWithCharactersInString:@"：:"];
        for (NSUInteger i = 0; i < lines.count; i++) {
            NSString *line = lines[i];
            NSRange colon = [line rangeOfCharacterFromSet:colons];
            UIView *rowView = nil;
            if (colon.location != NSNotFound && colon.location > 0 && colon.location <= 12 && colon.location + 1 < line.length) {
                NSString *k = [line substringToIndex:colon.location];
                NSString *v = [[line substringFromIndex:colon.location + 1]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                UILabel *kLbl = WXUILabel(k, UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
                kLbl.font = WXUIFont(13.5, UIFontWeightMedium);
                kLbl.textAlignment = NSTextAlignmentLeft;
                kLbl.numberOfLines = 1;
                [kLbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [kLbl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

                UILabel *vLbl = WXUILabel(v, UIFontTextStyleSubheadline, UIColor.labelColor);
                vLbl.font = WXUIMonospacedFont(14.5, UIFontWeightSemibold);
                vLbl.textAlignment = NSTextAlignmentRight;
                vLbl.numberOfLines = 0;
                [vLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

                UIStackView *kv = WXUIStack(@[kLbl, vLbl], UILayoutConstraintAxisHorizontal, 12.0);
                kv.alignment = UIStackViewAlignmentFirstBaseline;
                rowView = kv;
            } else {
                UILabel *plain = WXUILabel(line, UIFontTextStyleSubheadline, UIColor.labelColor);
                plain.font = WXUIFont(14.0, UIFontWeightRegular);
                plain.textAlignment = NSTextAlignmentLeft;
                plain.numberOfLines = 0;
                rowView = plain;
            }
            UIView *wrap = [UIView new];
            rowView.translatesAutoresizingMaskIntoConstraints = NO;
            [wrap addSubview:rowView];
            [NSLayoutConstraint activateConstraints:@[
                [rowView.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor],
                [rowView.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor],
                [rowView.topAnchor constraintEqualToAnchor:wrap.topAnchor constant:8.0],
                [rowView.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor constant:-8.0],
            ]];
            [infoStack addArrangedSubview:wrap];
            if (i + 1 < lines.count) {
                UIView *sep = [UIView new];
                sep.backgroundColor = WXUISeparator();
                [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;
                [infoStack addArrangedSubview:sep];
            }
        }
        UIView *infoBox = [UIView new];
        WXUIStyleInsetCard(infoBox);
        UIScrollView *infoScroll = [UIScrollView new];
        infoScroll.translatesAutoresizingMaskIntoConstraints = NO;
        infoScroll.showsVerticalScrollIndicator = YES;
        [infoBox addSubview:infoScroll];
        infoStack.translatesAutoresizingMaskIntoConstraints = NO;
        [infoScroll addSubview:infoStack];
        NSLayoutConstraint *fitH = [infoScroll.heightAnchor constraintEqualToAnchor:infoScroll.contentLayoutGuide.heightAnchor];
        fitH.priority = UILayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            [infoScroll.leadingAnchor constraintEqualToAnchor:infoBox.leadingAnchor constant:14.0],
            [infoScroll.trailingAnchor constraintEqualToAnchor:infoBox.trailingAnchor constant:-14.0],
            [infoScroll.topAnchor constraintEqualToAnchor:infoBox.topAnchor constant:4.0],
            [infoScroll.bottomAnchor constraintEqualToAnchor:infoBox.bottomAnchor constant:-4.0],
            [infoScroll.heightAnchor constraintLessThanOrEqualToConstant:340.0],
            fitH,
            [infoStack.leadingAnchor constraintEqualToAnchor:infoScroll.contentLayoutGuide.leadingAnchor],
            [infoStack.trailingAnchor constraintEqualToAnchor:infoScroll.contentLayoutGuide.trailingAnchor],
            [infoStack.topAnchor constraintEqualToAnchor:infoScroll.contentLayoutGuide.topAnchor],
            [infoStack.bottomAnchor constraintEqualToAnchor:infoScroll.contentLayoutGuide.bottomAnchor],
            [infoStack.widthAnchor constraintEqualToAnchor:infoScroll.frameLayoutGuide.widthAnchor],
        ]];
        [sections addObject:infoBox];
    }

    UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [cancelBtn setTitle:self.cancelTitle forState:UIControlStateNormal];
    [cancelBtn setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    cancelBtn.titleLabel.font = WXUIFont(15.5, UIFontWeightSemibold);
    cancelBtn.titleLabel.adjustsFontForContentSizeCategory = YES;
    cancelBtn.backgroundColor = WXUISecondarySurface();
    cancelBtn.layer.cornerCurve = kCACornerCurveContinuous;
    cancelBtn.layer.cornerRadius = 13.0;
    [cancelBtn.heightAnchor constraintGreaterThanOrEqualToConstant:46.0].active = YES;
    [cancelBtn addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];

    UIButton *confirmBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [confirmBtn setTitle:self.confirmTitle forState:UIControlStateNormal];
    [confirmBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    confirmBtn.titleLabel.font = WXUIFont(15.5, UIFontWeightSemibold);
    confirmBtn.titleLabel.adjustsFontForContentSizeCategory = YES;
    confirmBtn.backgroundColor = self.destructive ? WXUIDangerColor() : WXUIDeepGreen();
    confirmBtn.layer.cornerCurve = kCACornerCurveContinuous;
    confirmBtn.layer.cornerRadius = 13.0;
    [confirmBtn.heightAnchor constraintGreaterThanOrEqualToConstant:46.0].active = YES;
    [confirmBtn addTarget:self action:@selector(confirmTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *actions = WXUIStack(@[cancelBtn, confirmBtn], UILayoutConstraintAxisHorizontal, 10.0);
    actions.distribution = UIStackViewDistributionFillEqually;
    [sections addObject:actions];

    UIStackView *outer = WXUIStack(sections, UILayoutConstraintAxisVertical, 14.0);
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:outer];

    CGFloat inset = WXUIAdaptivePageInset(CGRectGetWidth(UIScreen.mainScreen.bounds));
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *prefW = [card.widthAnchor constraintEqualToConstant:344.0];
    prefW.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:inset],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-inset],
        [card.widthAnchor constraintLessThanOrEqualToConstant:360.0],
        prefW,
        [outer.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [outer.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [outer.topAnchor constraintEqualToAnchor:card.topAnchor constant:14.0],
        [outer.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0],
    ]];
}

- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)confirmTapped {
    dispatch_block_t handler = self.onConfirm;
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) handler();
    }];
}

@end

#pragma mark - WXMemberUI Factories

@implementation WXMemberUI
+ (UIAlertController *)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                                  preferredStyle:(UIAlertControllerStyle)style {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:style];
    alert.view.tintColor = WXUIAccent();
    return alert;
}

+ (UIView *)formInputFieldContainerWithTitle:(NSString *)title required:(BOOL)required field:(UIView *)field {
    NSMutableAttributedString *labelStr = [[NSMutableAttributedString alloc] initWithString:title ?: @"" attributes:@{
        NSFontAttributeName: WXUIFont(14.0, UIFontWeightSemibold),
        NSForegroundColorAttributeName: UIColor.labelColor
    }];
    if (required) {
        [labelStr appendAttributedString:[[NSAttributedString alloc] initWithString:@" *" attributes:@{
            NSFontAttributeName: WXUIFont(14.0, UIFontWeightBold),
            NSForegroundColorAttributeName: WXUIDangerColor()
        }]];
    }
    UILabel *caption = [UILabel new];
    caption.attributedText = labelStr;
    caption.adjustsFontForContentSizeCategory = YES;
    caption.numberOfLines = 0;

    return WXUIStack(@[caption, field], UILayoutConstraintAxisVertical, 7.0);
}

+ (UITextField *)styledTextFieldWithPlaceholder:(NSString *)placeholder {
    UITextField *tf = [UITextField new];
    tf.borderStyle = UITextBorderStyleNone;
    tf.backgroundColor = WXUISecondarySurface();
    tf.layer.cornerCurve = kCACornerCurveContinuous;
    tf.layer.cornerRadius = 12.0;
    tf.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    tf.adjustsFontForContentSizeCategory = YES;
    tf.placeholder = placeholder;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 1)];
    tf.leftView = pad;
    tf.leftViewMode = UITextFieldViewModeAlways;
    [tf.heightAnchor constraintGreaterThanOrEqualToConstant:46.0].active = YES;
    return tf;
}

+ (UISegmentedControl *)styledSegmentedControlWithItems:(NSArray<NSString *> *)items {
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:items];
    seg.backgroundColor = WXUISecondarySurface();
    seg.selectedSegmentTintColor = WXUISurface();
    [seg setTitleTextAttributes:@{
        NSForegroundColorAttributeName: UIColor.secondaryLabelColor,
        NSFontAttributeName: WXUIFont(14.0, UIFontWeightMedium)
    } forState:UIControlStateNormal];
    [seg setTitleTextAttributes:@{
        NSForegroundColorAttributeName: UIColor.labelColor,
        NSFontAttributeName: WXUIFont(14.0, UIFontWeightSemibold)
    } forState:UIControlStateSelected];
    [seg.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    return seg;
}

+ (UIButton *)quickChipButtonWithTitle:(NSString *)title selected:(BOOL)selected {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = WXUIFont(13.0, selected ? UIFontWeightSemibold : UIFontWeightMedium);
    btn.titleLabel.adjustsFontForContentSizeCategory = YES;
    btn.backgroundColor = selected ? WXUIAccentSurface() : WXUISecondarySurface();
    [btn setTitleColor:(selected ? WXUIAccent() : UIColor.labelColor) forState:UIControlStateNormal];
    btn.layer.cornerCurve = kCACornerCurveContinuous;
    btn.layer.cornerRadius = 16.0;
    btn.layer.borderWidth = selected ? 1.0 : 0.0;
    btn.layer.borderColor = selected ? [WXUIAccent() colorWithAlphaComponent:0.45].CGColor : nil;
    btn.contentEdgeInsets = UIEdgeInsetsMake(7, 13, 7, 13);
    [btn.heightAnchor constraintGreaterThanOrEqualToConstant:34.0].active = YES;
    return btn;
}

+ (UIView *)quickChipBarWithTitles:(NSArray<NSString *> *)titles
                          onSelect:(void (^)(NSUInteger index, NSString *title))onSelect {
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.alwaysBounceHorizontal = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *row = WXUIStack(@[], UILayoutConstraintAxisHorizontal, 8.0);
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:row];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *t = titles[i];
        UIButton *chip = [self quickChipButtonWithTitle:t selected:NO];
        [chip addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            if (onSelect) onSelect(i, t);
        }] forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:chip];
    }
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:36.0],
    ]];
    return scroll;
}

+ (NSAttributedString *)attributedMetricValue:(NSString *)value unit:(NSString *)unit baseSize:(CGFloat)baseSize textColor:(UIColor *)textColor unitColor:(UIColor *)unitColor {
    NSString *vStr = value ?: @"—";
    CGFloat unitSize = MAX(11.5, round(baseSize * 0.55));
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:vStr attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:baseSize weight:UIFontWeightBold],
        NSForegroundColorAttributeName: textColor ?: UIColor.labelColor
    }];
    if (unit.length > 0) {
        NSString *uStr = [@" " stringByAppendingString:unit];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:uStr attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:unitSize weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: unitColor ?: UIColor.secondaryLabelColor
        }]];
    }
    return attr;
}

+ (void)applyHairlineBorderToLayer:(CALayer *)layer traitCollection:(UITraitCollection *)traits {
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    layer.borderWidth = 0.5;
    layer.borderColor = [UIColor colorWithWhite:(dark ? 1.0 : 0.1) alpha:(dark ? 0.12 : 0.08)].CGColor;
}

+ (UIToolbar *)keyboardDoneToolbarWithTarget:(id)target action:(SEL)action {
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, 44.0)];
    bar.tintColor = WXUIAccent();
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:target action:action];
    bar.items = @[flex, done];
    [bar sizeToFit];
    return bar;
}

+ (UIColor *)translucentGlassCardBackground {
    return WXUIDynamic([UIColor colorWithWhite:1.0 alpha:0.62],
                       [UIColor colorWithWhite:1.0 alpha:0.10]);
}

+ (UIColor *)translucentGlassBorderColor {
    return WXUIDynamic([UIColor colorWithWhite:1.0 alpha:0.82],
                       [UIColor colorWithWhite:1.0 alpha:0.18]);
}

+ (void)showToast:(NSString *)message {
    if (!message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = nil;
        if (@available(iOS 13.0, *)) {
            for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
                if (sc.activationState != UISceneActivationStateForegroundActive ||
                    ![sc isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (!w.hidden && w.isKeyWindow && ![NSStringFromClass(w.class) isEqualToString:@"WXRepPassWindow"]) {
                        win = w; break;
                    }
                }
                if (!win) {
                    for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                        if (!w.hidden && ![NSStringFromClass(w.class) isEqualToString:@"WXRepPassWindow"]) {
                            win = w; break;
                        }
                    }
                }
                if (win) break;
            }
        }
        if (!win) return;
        UIView *old = [win viewWithTag:98431];
        if (old) [old removeFromSuperview];

        UIView *pill = [UIView new];
        pill.tag = 98431;
        pill.translatesAutoresizingMaskIntoConstraints = NO;
        pill.userInteractionEnabled = NO;
        pill.backgroundColor = WXUIDynamic([UIColor colorWithWhite:0.12 alpha:0.90],
                                           [UIColor colorWithWhite:0.22 alpha:0.94]);
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.layer.cornerRadius = 18.0;
        pill.layer.shadowColor = UIColor.blackColor.CGColor;
        pill.layer.shadowOpacity = 0.16;
        pill.layer.shadowRadius = 12.0;
        pill.layer.shadowOffset = CGSizeMake(0, 4);

        UILabel *lbl = [UILabel new];
        lbl.translatesAutoresizingMaskIntoConstraints = NO;
        lbl.text = message;
        lbl.font = WXUIFont(13.5, UIFontWeightSemibold);
        lbl.textColor = UIColor.whiteColor;
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.numberOfLines = 2;
        [pill addSubview:lbl];
        [win addSubview:pill];

        [NSLayoutConstraint activateConstraints:@[
            [lbl.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:16.0],
            [lbl.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-16.0],
            [lbl.topAnchor constraintEqualToAnchor:pill.topAnchor constant:9.5],
            [lbl.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-9.5],
            [pill.centerXAnchor constraintEqualToAnchor:win.safeAreaLayoutGuide.centerXAnchor],
            [pill.bottomAnchor constraintEqualToAnchor:win.safeAreaLayoutGuide.bottomAnchor constant:-52.0],
            [pill.widthAnchor constraintLessThanOrEqualToAnchor:win.safeAreaLayoutGuide.widthAnchor constant:-48.0],
        ]];
        pill.alpha = 0.0;
        pill.transform = CGAffineTransformMakeTranslation(0, 12.0);
        [UIView animateWithDuration:0.20 animations:^{
            pill.alpha = 1.0;
            pill.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.22 animations:^{
                    pill.alpha = 0.0;
                } completion:^(BOOL f) {
                    [pill removeFromSuperview];
                }];
            });
        }];
    });
}
@end
