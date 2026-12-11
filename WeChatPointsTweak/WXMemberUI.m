#import "WXMemberUI.h"

const CGFloat WXUISpacing = 12.0;
const CGFloat WXUIPageInset = 16.0;
const CGFloat WXUICardRadius = 18.0;
const CGFloat WXUIControlRadius = 12.0;
const CGFloat WXUIMinimumTarget = 44.0;

static UIColor *WXUIRGB(NSUInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
                           blue:(rgb & 255) / 255.0 alpha:1.0];
}

static UIColor *WXUIDynamic(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

UIColor *WXUIAccent(void) { return WXUIDynamic(WXUIRGB(0x14624C), WXUIRGB(0x83D0B6)); }
UIColor *WXUIDeepGreen(void) { return WXUIRGB(0x104B3C); }
UIColor *WXUIHonor(void) { return WXUIDynamic(WXUIRGB(0x865A15), WXUIRGB(0xEEC987)); }
UIColor *WXUIBackground(void) { return WXUIDynamic(WXUIRGB(0xF6F5F1), UIColor.systemGroupedBackgroundColor); }
UIColor *WXUISurface(void) { return UIColor.secondarySystemGroupedBackgroundColor; }
UIColor *WXUIAccentSurface(void) { return WXUIDynamic(WXUIRGB(0xE7F2EB), WXUIRGB(0x244238)); }

UIFont *WXUIFont(CGFloat size, UIFontWeight weight) {
    UIFontTextStyle role = size <= 12 ? UIFontTextStyleCaption1 :
        (size <= 14 ? UIFontTextStyleFootnote : (size <= 16 ? UIFontTextStyleSubheadline :
        (size <= 18 ? UIFontTextStyleBody : (size < 28 ? UIFontTextStyleTitle2 : UIFontTextStyleLargeTitle))));
    return [[UIFontMetrics metricsForTextStyle:role] scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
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
        cache.countLimit = 160;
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
    UIImage *glyph = WXUISymbol(symbol, 15, UIImageSymbolWeightMedium);
    UIImageAsset *asset = [UIImageAsset new];
    UIImage *lightImage = nil;
    for (UITraitCollection *traits in @[light, dark]) {
        UIColor *resolved = [color resolvedColorWithTraitCollection:traits];
        CGSize size = CGSizeMake(30, 30);
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [[resolved colorWithAlphaComponent:0.13] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, size} cornerRadius:8] fill];
            UIImage *colored = [glyph imageWithTintColor:resolved renderingMode:UIImageRenderingModeAlwaysOriginal];
            [colored drawAtPoint:CGPointMake((size.width - colored.size.width) / 2, (size.height - colored.size.height) / 2)];
        }];
        [asset registerImage:image withTraitCollection:traits];
        if (!lightImage) lightImage = [asset imageWithTraitCollection:traits];
    }
    if (lightImage) [cache setObject:lightImage forKey:key];
    return lightImage;
}

void WXUIStyleCard(UIView *card, UIColor *color) {
    card.backgroundColor = color ?: WXUISurface();
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = WXUICardRadius;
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

UIView *WXUIStat(NSString *title, NSString *value, NSString *symbol) {
    UILabel *caption = WXUILabel(title, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    UILabel *number = WXUILabel(value, UIFontTextStyleHeadline, UIColor.labelColor);
    number.lineBreakMode = NSLineBreakByWordWrapping;
    UIImageView *icon = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 17, UIImageSymbolWeightMedium)];
    icon.tintColor = WXUIAccent();
    icon.contentMode = UIViewContentModeLeft;
    return WXUIStack(@[icon, caption, number], UILayoutConstraintAxisVertical, 4);
}

UIButton *WXUIAction(NSString *title, NSString *symbol, BOOL primary) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    if (symbol.length) [button setImage:WXUISymbol(symbol, 15, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
    button.tintColor = primary ? UIColor.whiteColor : WXUIAccent();
    button.backgroundColor = primary ? WXUIDeepGreen() : WXUIAccentSurface();
    button.layer.cornerRadius = WXUIControlRadius;
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.contentEdgeInsets = UIEdgeInsetsMake(10, 12, 10, 12);
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    return button;
}

void WXUISetTableHeader(UITableView *table, UIView *content) {
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width <= 0) width = CGRectGetWidth(UIScreen.mainScreen.bounds);
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 1)];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [wrapper addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:WXUIPageInset],
        [content.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-WXUIPageInset],
        [content.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:8],
        [content.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-8]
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
    [view addSubview:scroll];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    UILayoutGuide *safe = view.safeAreaLayoutGuide;
    UILayoutGuide *area = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [area.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [content.leadingAnchor constraintEqualToAnchor:area.leadingAnchor constant:WXUIPageInset],
        [content.trailingAnchor constraintEqualToAnchor:area.trailingAnchor constant:-WXUIPageInset],
        [content.topAnchor constraintEqualToAnchor:area.topAnchor constant:12],
        [content.bottomAnchor constraintEqualToAnchor:area.bottomAnchor constant:-20]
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
                UIEdgeInsets inset = UIEdgeInsetsMake(0, 0, MAX(0, CGRectGetMaxY(form.bounds) - CGRectGetMinY(keyboard)), 0);
                form.contentInset = inset;
                form.scrollIndicatorInsets = inset;
            }];
    }
    return scroll;
}

void WXUIStylePage(UIViewController *page) {
    page.view.backgroundColor = WXUIBackground();
    page.view.tintColor = WXUIAccent();
    page.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithDefaultBackground];
    appearance.backgroundColor = WXUIBackground();
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName:UIColor.labelColor};
    appearance.largeTitleTextAttributes = appearance.titleTextAttributes;
    page.navigationItem.standardAppearance = appearance;
    page.navigationItem.scrollEdgeAppearance = appearance;
    page.navigationItem.compactAppearance = appearance;
    if ([page isKindOfClass:UITableViewController.class]) {
        UITableView *table = ((UITableViewController *)page).tableView;
        table.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
        table.separatorColor = UIColor.separatorColor;
        if (table.style != UITableViewStylePlain) table.backgroundColor = WXUIBackground();
    }
}

void WXUIStyleCell(UITableViewCell *cell) {
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
}

@implementation WXMemberUI
+ (UIAlertController *)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                                  preferredStyle:(UIAlertControllerStyle)style {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:style];
    alert.view.tintColor = WXUIAccent();
    return alert;
}
@end
