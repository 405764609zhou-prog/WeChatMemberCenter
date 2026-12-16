#import "WXOrderTabView.h"
#import "WXOrderSheetVCs.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXOrderCoordinator.h"
#import "WXSalesOrderDraft.h"
#import "WXFreightStore.h"
#import "WXFreightFormVC.h"
#import "WXPointsStore.h"
#import "WXMemberUI.h"
#import "WXSettings.h"
#import "WXAppLock.h"

static UIColor *WXOrderGreen(void) { return [UIColor colorWithRed:0.02 green:0.68 blue:0.32 alpha:1]; }
static NSString *WXOrderDecimal(NSString *value) { return [WXOrderEngine decimalFromString:value].stringValue; }
static void WXOrderAttachYuanLeftView(UITextField *field) {
    UILabel *prefix = [UILabel new];
    prefix.text = @" ¥ ";
    prefix.font = field.font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    prefix.textColor = UIColor.labelColor;
    [prefix sizeToFit];
    field.leftView = prefix;
    field.leftViewMode = UITextFieldViewModeAlways;
}

static NSString *WXOrderNormalizeDecimalTyping(NSString *raw) {
    if (!raw.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar ch = [raw characterAtIndex:i];
        if (ch >= 0xFF10 && ch <= 0xFF19) ch = (unichar)('0' + (ch - 0xFF10));
        else if (ch == 0xFF0E || ch == 0x3002) ch = '.';
        [out appendFormat:@"%C", ch];
    }
    return out;
}

@interface WXOrderTabView () <UITextFieldDelegate>
@property (nonatomic, weak) UIViewController *host;
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, copy) NSString *customerName;
@property (nonatomic, strong) WXSalesOrderDraft *draft;
@property (nonatomic, copy) NSDictionary *confirmedEdit;
@property (nonatomic, copy) NSDictionary<NSString *, UITextField *> *inputs;
@property (nonatomic, strong) UITextField *remark;
@property (nonatomic, strong) UITextField *freight;
@property (nonatomic, weak) UITextField *focusedField;
@property (nonatomic, strong) UILabel *pieceBadge;
@property (nonatomic, strong) UILabel *summary;
@property (nonatomic, strong) UILabel *freightBalance;
@property (nonatomic, strong) UILabel *warningText;
@property (nonatomic, strong) UIButton *warningDebit;
@property (nonatomic, strong) UIButton *submit;
@property (nonatomic, strong) UIView *footerView;
@property (nonatomic, strong) UIView *freightCard;
@property (nonatomic, strong) UIView *warningCard;
@property (nonatomic, strong) UIView *groupCard;
@property (nonatomic, strong) UIButton *groupTitle;
@property (nonatomic, strong) UIButton *fold;
@property (nonatomic, strong) UIScrollView *groupScroll;
@property (nonatomic, strong) UIStackView *groupRows;
@property (nonatomic, strong) UIStackView *suggestions;
@property (nonatomic, strong) NSLayoutConstraint *groupsHeight;
@property (nonatomic, copy) NSArray *matches;
@property (nonatomic, copy) NSDictionary *warning;
@property (nonatomic) NSInteger availableCents;
@property (nonatomic) BOOL freightLoaded;
@property (nonatomic) BOOL collapsed;
@end

@implementation WXOrderTabView

- (instancetype)initWithHost:(UIViewController *)host customer:(NSString *)customer name:(NSString *)name {
    return [self initWithHost:host customer:customer name:name isolatedDraft:NO];
}

- (instancetype)initWithHost:(UIViewController *)host customer:(NSString *)customer name:(NSString *)name isolatedDraft:(BOOL)isolated {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _host = host;
    _customer = [customer copy];
    _customerName = [name copy];
    _draft = isolated ? [WXSalesOrderDraft new] : [WXSalesOrderDraft draftForCustomer:customer];
    _requiresLockedChat = !isolated;
    [self build];
    [self loadFreightState];
    [self populateFields];
    return self;
}

- (UIButton *)button:(NSString *)title solid:(BOOL)solid minHeight:(CGFloat)minHeight target:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:solid ? UIColor.whiteColor : WXOrderGreen() forState:UIControlStateNormal];
    b.titleLabel.font = WXUIFont(solid ? 13.5 : 13.0, UIFontWeightSemibold);
    b.titleLabel.numberOfLines = 1;
    b.titleLabel.adjustsFontSizeToFitWidth = NO;
    b.backgroundColor = solid ? WXOrderGreen() : UIColor.clearColor;
    b.layer.cornerRadius = 9.0;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    NSLayoutConstraint *touch = [b.heightAnchor constraintGreaterThanOrEqualToConstant:minHeight];
    touch.priority = 999;
    touch.active = YES;
    if (action) [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UITextField *)field:(NSString *)identifier placeholder:(NSString *)placeholder keyboard:(UIKeyboardType)keyboard {
    UITextField *f = [UITextField new];
    f.accessibilityIdentifier = [@"sales-order-" stringByAppendingString:identifier];
    f.accessibilityLabel = placeholder;
    f.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    f.adjustsFontForContentSizeCategory = YES;
    f.adjustsFontSizeToFitWidth = NO;
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.borderStyle = UITextBorderStyleNone;
    f.textColor = UIColor.labelColor;
    f.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder
        attributes:@{NSForegroundColorAttributeName:UIColor.placeholderTextColor}];
    f.tintColor = WXOrderGreen();
    f.keyboardType = keyboard;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = self;
    f.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self action:@selector(doneTyping)];
    [f setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [f setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [f.heightAnchor constraintGreaterThanOrEqualToConstant:28].active = YES;
    [f addTarget:self action:@selector(fieldChanged:) forControlEvents:UIControlEventEditingChanged];
    return f;
}

- (UIView *)singleLineBox:(NSArray<UIView *> *)controls height:(CGFloat)height {
    UIStackView *line = WXUIStack(controls, UILayoutConstraintAxisHorizontal, 6.0);
    line.alignment = UIStackViewAlignmentCenter;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *box = [UIView new];
    box.backgroundColor = WXUISecondarySurface();
    box.layer.cornerRadius = 10.0;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 0.5;
    box.layer.borderColor = WXUISeparator().CGColor;
    box.clipsToBounds = YES;
    [box addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:10.0],
        [line.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10.0],
        [line.topAnchor constraintEqualToAnchor:box.topAnchor constant:3.0],
        [line.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-3.0],
        [box.heightAnchor constraintGreaterThanOrEqualToConstant:height],
    ]];
    return box;
}

- (UIView *)collapsible:(UIView *)view {
    UIView *wrapper = [UIView new];
    wrapper.clipsToBounds = YES;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [wrapper addSubview:view];
    NSLayoutConstraint *bottom = [view.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor];
    bottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[bottom,
        [view.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:wrapper.topAnchor]]];
    return wrapper;
}

- (UIView *)fabricCard {
    self.inputs = @{
        @"product":[self field:@"product" placeholder:@"品名（搜索或输入）" keyboard:UIKeyboardTypeDefault],
        @"height":[self field:@"height" placeholder:@"高度（如 2.8）" keyboard:UIKeyboardTypeDecimalPad],
        @"color":[self field:@"spec" placeholder:@"色号（如 03#米白）" keyboard:UIKeyboardTypeDefault],
        @"meters":[self field:@"meters" placeholder:@"米数（如 38+42.5）" keyboard:UIKeyboardTypeNumbersAndPunctuation],
        @"price":[self field:@"price" placeholder:@"单价" keyboard:UIKeyboardTypeDecimalPad]
    };

    // Row 1: 品名单行输入框 + 右侧原生绿色胶囊「常用产品库」
    UIImageView *search = [[UIImageView alloc] initWithImage:WXUISymbol(@"magnifyingglass", 13.5, UIImageSymbolWeightMedium)];
    search.tintColor = UIColor.secondaryLabelColor;
    search.contentMode = UIViewContentModeScaleAspectFit;
    [search.widthAnchor constraintEqualToConstant:15.0].active = YES;
    [search setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [search setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *productBox = [self singleLineBox:@[search, self.inputs[@"product"]] height:38.0];
    [productBox setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [productBox setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *catalog = [UIButton buttonWithType:UIButtonTypeSystem];
    catalog.accessibilityIdentifier = @"sales-order-catalog";
    catalog.accessibilityLabel = @"常用产品库";
    [catalog setTitle:@"常用产品库 ▾" forState:UIControlStateNormal];
    [catalog setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    catalog.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
    catalog.titleLabel.numberOfLines = 1;
    catalog.titleLabel.adjustsFontSizeToFitWidth = NO;
    catalog.backgroundColor = WXOrderGreen();
    catalog.layer.cornerRadius = 10.0;
    catalog.layer.cornerCurve = kCACornerCurveContinuous;
    catalog.clipsToBounds = YES;
    catalog.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
    [catalog.heightAnchor constraintEqualToConstant:38.0].active = YES;
    [catalog setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [catalog setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [catalog addTarget:self action:@selector(showCatalog) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *row1 = WXUIStack(@[productBox, catalog], UILayoutConstraintAxisHorizontal, 6.0);
    row1.alignment = UIStackViewAlignmentFill;

    self.suggestions = WXUIStack(@[], UILayoutConstraintAxisVertical, 1.0);
    self.suggestions.hidden = YES;

    // Row 2: 高度（如 2.8） + 色号（如 03#米白）
    UIStackView *row2 = WXUIStack(@[
        [self singleLineBox:@[self.inputs[@"height"]] height:36.0],
        [self singleLineBox:@[self.inputs[@"color"]] height:36.0]
    ], UILayoutConstraintAxisHorizontal, 6.0);
    row2.distribution = UIStackViewDistributionFillEqually;

    // Row 3: 米数（带右侧互斥角标） + 单价
    self.pieceBadge = WXUILabel(@"", UIFontTextStyleCaption2, WXOrderGreen());
    self.pieceBadge.font = WXUIFont(11.5, UIFontWeightSemibold);
    self.pieceBadge.accessibilityIdentifier = @"sales-order-piece-badge";
    self.pieceBadge.backgroundColor = WXUIAccentSurface();
    self.pieceBadge.layer.cornerRadius = 6.0;
    self.pieceBadge.clipsToBounds = YES;
    self.pieceBadge.textAlignment = NSTextAlignmentCenter;
    self.pieceBadge.hidden = YES;
    [self.pieceBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.pieceBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *metersBox = [self singleLineBox:@[self.inputs[@"meters"], self.pieceBadge] height:36.0];
    UILabel *yen = WXUILabel(@"¥", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
    [yen setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [yen setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *priceBox = [self singleLineBox:@[yen, self.inputs[@"price"]] height:36.0];

    UIStackView *row3 = WXUIStack(@[metersBox, priceBox], UILayoutConstraintAxisHorizontal, 6.0);
    NSLayoutConstraint *priceRatio = [priceBox.widthAnchor constraintEqualToAnchor:metersBox.widthAnchor multiplier:0.48];
    priceRatio.priority = 999;
    priceRatio.active = YES;
    [priceBox.widthAnchor constraintGreaterThanOrEqualToConstant:104.0].active = YES;

    // Row 4: 2.8 / 3.2 / 3.4 / 3.6 快捷胶囊 + 唯一绿色「+ 新增」按钮
    NSMutableArray<UIView *> *chips = [NSMutableArray array];
    for (NSString *value in @[@"2.8", @"3.2", @"3.4", @"3.6"]) {
        UIButton *chip = [self button:value solid:NO minHeight:32.0 target:@selector(useHeight:)];
        chip.backgroundColor = WXUISecondarySurface();
        chip.layer.cornerRadius = 8.0;
        chip.layer.borderWidth = 0.5;
        chip.layer.borderColor = WXUISeparator().CGColor;
        [chips addObject:chip];
    }
    UIStackView *chipRow = WXUIStack(chips, UILayoutConstraintAxisHorizontal, 5.0);
    chipRow.distribution = UIStackViewDistributionFillEqually;

    UIButton *add = [self button:@"+ 新增" solid:YES minHeight:34.0 target:@selector(addProduct)];
    add.accessibilityIdentifier = @"sales-order-add";
    add.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [add.widthAnchor constraintGreaterThanOrEqualToConstant:76.0].active = YES;
    [add setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [add setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *row4 = WXUIStack(@[chipRow, add], UILayoutConstraintAxisHorizontal, 6.0);
    row4.alignment = UIStackViewAlignmentCenter;

    return WXUICardWithContent(WXUIStack(@[row1, self.suggestions, row2, row3, row4],
        UILayoutConstraintAxisVertical, 6.0), nil, 8.0);
}

- (void)build {
    UIView *fabric = [self fabricCard];
    self.remark = [self field:@"remark" placeholder:@"备注（选填，如：顺丰到付）" keyboard:UIKeyboardTypeDefault];
    self.freight = [self field:@"freight" placeholder:@"0.00" keyboard:UIKeyboardTypeDecimalPad];

    // 已添商品折叠卡（多品时展示，单品隐藏）
    self.groupTitle = [self button:@"" solid:NO minHeight:32.0 target:@selector(toggleGroups)];
    self.groupTitle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.fold = [self button:@"收起 ⌃" solid:NO minHeight:32.0 target:@selector(toggleGroups)];
    [self.fold setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.fold setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.groupRows = WXUIStack(@[], UILayoutConstraintAxisVertical, 0);
    self.groupScroll = [UIScrollView new];
    self.groupScroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.groupRows.translatesAutoresizingMaskIntoConstraints = NO;
    [self.groupScroll addSubview:self.groupRows];
    self.groupsHeight = [self.groupScroll.heightAnchor constraintEqualToConstant:0];
    self.groupsHeight.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[self.groupsHeight,
        [self.groupRows.leadingAnchor constraintEqualToAnchor:self.groupScroll.contentLayoutGuide.leadingAnchor],
        [self.groupRows.trailingAnchor constraintEqualToAnchor:self.groupScroll.contentLayoutGuide.trailingAnchor],
        [self.groupRows.topAnchor constraintEqualToAnchor:self.groupScroll.contentLayoutGuide.topAnchor],
        [self.groupRows.bottomAnchor constraintEqualToAnchor:self.groupScroll.contentLayoutGuide.bottomAnchor],
        [self.groupRows.widthAnchor constraintEqualToAnchor:self.groupScroll.frameLayoutGuide.widthAnchor]]];
    UIStackView *groupHead = WXUIStack(@[self.groupTitle, self.fold], UILayoutConstraintAxisHorizontal, 6.0);
    self.groupCard = [self collapsible:WXUICardWithContent(WXUIStack(@[groupHead, self.groupScroll], UILayoutConstraintAxisVertical, 2.0), nil, 8.0)];
    self.groupCard.accessibilityIdentifier = @"sales-order-added-products";

    // Row 5: 单行紧凑备注框
    UIView *remarkBox = [self singleLineBox:@[self.remark] height:36.0];

    // Row 6a: 条件预警条（余额 > 0 且处于 25/30/55/60/85/90 天节点才显示）
    self.warningText = WXUILabel(@"", UIFontTextStyleCaption1, UIColor.labelColor);
    self.warningText.font = WXUIFont(12.0, UIFontWeightMedium);
    self.warningText.numberOfLines = 1;
    self.warningText.adjustsFontSizeToFitWidth = YES;
    self.warningText.minimumScaleFactor = 0.72;
    self.warningText.accessibilityIdentifier = @"sales-order-freight-warning";
    [self.warningText setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.warningText setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *copy = [self button:@"复制" solid:NO minHeight:24.0 target:@selector(copyReminder)];
    copy.titleLabel.font = WXUIFont(11.5, UIFontWeightSemibold);
    copy.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 6);
    [copy setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [copy setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    self.warningDebit = [self button:@"扣除" solid:NO minHeight:24.0 target:@selector(openManualDebit)];
    [self.warningDebit setTitleColor:WXUIDangerColor() forState:UIControlStateNormal];
    self.warningDebit.titleLabel.font = WXUIFont(11.5, UIFontWeightSemibold);
    self.warningDebit.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 6);
    [self.warningDebit setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.warningDebit setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *warnLine = WXUIStack(@[self.warningText, copy, self.warningDebit], UILayoutConstraintAxisHorizontal, 6.0);
    warnLine.alignment = UIStackViewAlignmentCenter;
    UIView *warnBox = WXUICardWithContent(warnLine, [UIColor.systemOrangeColor colorWithAlphaComponent:0.12], 6.0);
    warnBox.layer.cornerRadius = 9.0;
    [warnBox.heightAnchor constraintGreaterThanOrEqualToConstant:32.0].active = YES;
    self.warningCard = [self collapsible:warnBox];

    // Row 6b: 条件单行运费抵扣条（余额 > 0 才显示）
    self.freightBalance = WXUILabel(@"", UIFontTextStyleCaption1, WXOrderGreen());
    self.freightBalance.font = WXUIFont(12.0, UIFontWeightSemibold);
    [self.freightBalance setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.freightBalance setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *fYen = WXUILabel(@"¥", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
    [fYen setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [fYen setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *all = [self button:@"全抵" solid:NO minHeight:26.0 target:@selector(fillFreight)];
    all.accessibilityIdentifier = @"sales-order-freight-fill";
    all.titleLabel.font = WXUIFont(12.0, UIFontWeightSemibold);
    all.backgroundColor = WXUIAccentSurface();
    all.layer.cornerRadius = 7.0;
    all.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    [all setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [all setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *freightInput = [self singleLineBox:@[self.freightBalance, fYen, self.freight, all] height:36.0];
    self.freightCard = [self collapsible:freightInput];

    UIStackView *body = WXUIStack(@[self.groupCard, fabric, remarkBox, self.warningCard, self.freightCard],
        UILayoutConstraintAxisVertical, 6.0);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:body];
    NSLayoutConstraint *bottom = [body.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
    bottom.priority = 999;
    self.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:self.topAnchor],
        bottom
    ]];

    // 底部紧凑固定汇总栏（单行汇总 + 改价/改分 ✎ + 44pt 绿色「订单预览」）
    self.summary = WXUILabel(@"", UIFontTextStyleFootnote, UIColor.labelColor);
    self.summary.font = WXUIFont(13.5, UIFontWeightSemibold);
    self.summary.numberOfLines = 1;
    self.summary.adjustsFontSizeToFitWidth = YES;
    self.summary.minimumScaleFactor = 0.72;
    self.summary.accessibilityIdentifier = @"sales-order-summary";
    [self.summary setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.summary setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *override = [self button:@"改价/改分 ✎" solid:NO minHeight:28.0 target:@selector(showOverride)];
    override.titleLabel.font = WXUIFont(12.5, UIFontWeightSemibold);
    [override setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [override setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *summaryRow = WXUIStack(@[self.summary, override], UILayoutConstraintAxisHorizontal, 6.0);
    summaryRow.alignment = UIStackViewAlignmentCenter;

    self.submit = [self button:@"订单预览" solid:YES minHeight:44.0 target:@selector(save)];
    self.submit.accessibilityIdentifier = @"sales-order-submit";
    self.submit.titleLabel.font = WXUIFont(16.0, UIFontWeightSemibold);
    self.submit.layer.cornerRadius = 11.0;

    self.footerView = WXUIStack(@[summaryRow, self.submit], UILayoutConstraintAxisVertical, 4.0);
    self.footerView.accessibilityIdentifier = @"sales-order-fixed-footer";
}

- (void)populateFields {
    for (NSString *name in self.inputs) self.inputs[name].text = self.draft.fields[name] ?: @"";
    self.remark.text = self.draft.remark;
    self.freight.text = self.draft.freight;
    [self reloadGroups];
    [self updateTotals];
}

- (void)captureFields {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *name in self.inputs) values[name] = self.inputs[name].text ?: @"";
    self.draft.fields = values;
    self.draft.remark = self.remark.text ?: @"";
    self.draft.freight = self.freight.text ?: @"";
}

- (NSInteger)freightLimitForItems:(NSArray<NSDictionary *> *)items {
    NSDictionary *summary = [WXOrderEngine summarizeItems:items ?: @[] shippingSubsidy:@"" error:nil];
    return MIN(self.availableCents, [WXOrderEngine centsFromDecimalString:summary[@"goods_amount"] ?: @""]);
}

- (NSInteger)freightLimit {
    return [self freightLimitForItems:[self.draft evaluatedDraft][@"items"]];
}

- (void)updateTotals {
    WXOrderParsedYardage *meters = [WXOrderEngine parseYardageInput:self.inputs[@"meters"].text ?: @""];
    self.pieceBadge.hidden = meters == nil;
    self.pieceBadge.text = meters ? [NSString stringWithFormat:@" %ld匹 · %@米 ", (long)meters.pieceCount, WXOrderDecimal(meters.totalMeterage)] : @"";
    NSDictionary *eval = [self.draft evaluatedDraft];
    NSArray<NSDictionary *> *effectiveItems = eval[@"items"];
    BOOL activeValid = [eval[@"activeValid"] boolValue];
    NSInteger cents = [WXOrderEngine centsFromDecimalString:self.draft.freight];
    NSInteger limit = self.confirmedEdit ? NSIntegerMax : [self freightLimitForItems:effectiveItems];
    BOOL zeroBalance = self.freightLoaded && !self.confirmedEdit && self.availableCents <= 0;
    BOOL canClampToGoods = self.freightLoaded && !self.confirmedEdit && activeValid && effectiveItems.count > 0;
    if (!self.freight.markedTextRange && ((zeroBalance && cents > 0) || (canClampToGoods && (cents < 0 || cents > limit)))) {
        NSInteger clamped = MAX(0, MIN(cents, zeroBalance ? 0 : limit));
        self.freight.text = [WXOrderEngine decimalStringFromCents:clamped];
        self.draft.freight = self.freight.text;
        cents = clamped;
    }
    NSString *displayFreight = self.confirmedEdit ? self.draft.freight :
        [WXOrderEngine decimalStringFromCents:MAX(0, MIN(cents, limit))];
    NSDictionary *summary = [WXOrderEngine summarizeItems:effectiveItems ?: @[]
        shippingSubsidy:displayFreight error:nil];
    NSNumber *points = [summary[@"default_points"] integerValue] ? (self.draft.points ?: summary[@"default_points"]) : @0;
    NSString *payableYuan = [WXOrderEngine yuan:summary[@"payable_amount"]];
    NSInteger subsidyCents = [WXOrderEngine centsFromDecimalString:summary[@"shipping_subsidy"] ?: @""];
    if (subsidyCents > 0) {
        self.summary.text = [NSString stringWithFormat:@"实付 %@（抵扣%@）· 送 %@分",
            payableYuan, [WXOrderEngine yuan:summary[@"shipping_subsidy"]], points];
    } else {
        self.summary.text = [NSString stringWithFormat:@"实付 %@ · 送 %@分", payableYuan, points];
    }
}

- (BOOL)isDecimalField:(UITextField *)field {
    return field == self.inputs[@"price"] || field == self.inputs[@"height"] || field == self.freight;
}

- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    if (!string.length || field.markedTextRange || ![self isDecimalField:field]) return YES;
    NSString *normalized = WXOrderNormalizeDecimalTyping(string);
    NSString *current = field.text ?: @"";
    if (range.location > current.length || NSMaxRange(range) > current.length) return YES;
    NSString *candidate = [current stringByReplacingCharactersInRange:range withString:normalized];
    if (!candidate.length) return YES;
    return [candidate rangeOfString:@"^[0-9]{0,7}(\\.[0-9]{0,2})?$" options:NSRegularExpressionSearch].location != NSNotFound;
}

- (void)fieldChanged:(UITextField *)field {
    if (!field.markedTextRange && [self isDecimalField:field]) {
        NSString *sanitized = [WXOrderEngine sanitizedDecimalInput:field.text maxFractionDigits:2];
        if (![sanitized isEqualToString:field.text ?: @""]) field.text = sanitized;
    }
    [self captureFields];
    [self updateTotals];
    if (field == self.inputs[@"product"]) [self reloadSuggestions];
    [self revealFocusedField];
}

- (void)doneTyping { [self endEditing:YES]; }
- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return YES; }

- (void)textFieldDidBeginEditing:(UITextField *)field {
    self.focusedField = field;
    if (field == self.inputs[@"product"]) [self reloadSuggestions];
    [self revealFocusedField];
}

- (void)textFieldDidEndEditing:(UITextField *)field {
    if (self.focusedField == field) self.focusedField = nil;
    if (field == self.inputs[@"product"]) self.suggestions.hidden = YES;
}

- (void)revealFocusedField {
    UITextField *field = self.focusedField;
    if (!field.isFirstResponder) return;
    UIView *ancestor = self.superview;
    while (ancestor && ![ancestor isKindOfClass:UIScrollView.class]) ancestor = ancestor.superview;
    UIScrollView *scroll = (UIScrollView *)ancestor;
    if (!scroll.window) return;
    [scroll layoutIfNeeded];
    [scroll scrollRectToVisible:CGRectInset([field convertRect:field.bounds toView:scroll], 0, -16) animated:NO];
}

- (void)reloadSuggestions {
    for (UIView *row in self.suggestions.arrangedSubviews) [row removeFromSuperview];
    NSString *query = self.inputs[@"product"].text ?: @"";
    NSMutableArray *results = [NSMutableArray array];
    NSDictionary *last = self.draft.savedItems.lastObject;
    if (!query.length && last) [results addObject:@{@"name":last[@"product_name"],@"height":last[@"height"] ?: @"",
        @"price":last[@"unit_price"],@"continue":@YES}];
    if (query.length) [results addObjectsFromArray:[WXOrderStore variantsMatching:query]];
    self.matches = [results subarrayWithRange:NSMakeRange(0, MIN(5, results.count))];
    [self.matches enumerateObjectsUsingBlock:^(NSDictionary *product, NSUInteger index, BOOL *stop) {
        UIButton *match = [self button:[NSString stringWithFormat:@"%@%@ · %@ · %@",
            product[@"continue"] ? @"续录同款：" : @"", product[@"name"], product[@"height"],
            [WXOrderEngine yuan:product[@"price"]]] solid:NO minHeight:34.0 target:@selector(selectMatch:)];
        match.tag = index;
        match.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [self.suggestions addArrangedSubview:match];
    }];
    self.suggestions.hidden = !self.matches.count || self.focusedField != self.inputs[@"product"];
}

- (void)selectMatch:(UIButton *)sender { if (sender.tag < self.matches.count) [self choose:self.matches[sender.tag]]; }

- (void)choose:(NSDictionary *)product {
    self.inputs[@"product"].text = product[@"name"];
    self.inputs[@"height"].text = product[@"height"] ?: @"";
    self.inputs[@"price"].text = product[@"price"];
    self.suggestions.hidden = YES;
    [self.inputs[@"color"] becomeFirstResponder];
    [self captureFields];
    [self updateTotals];
}

- (void)showCatalog {
    [self endEditing:YES];
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentProductPickerFrom:self.host selected:^(NSDictionary *product) { [weakSelf choose:product]; }];
}

- (void)useHeight:(UIButton *)sender {
    self.inputs[@"height"].text = sender.currentTitle;
    [self captureFields];
    [self updateTotals];
}

- (void)reloadGroups {
    for (UIView *row in self.groupRows.arrangedSubviews) [row removeFromSuperview];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:self.draft.savedItems];
    self.groupCard.hidden = groups.count == 0;
    self.groupScroll.hidden = self.collapsed;
    self.groupsHeight.constant = self.collapsed ? 0 : 62 * MIN(3, groups.count);
    NSDictionary *sum = [WXOrderEngine summarizeItems:self.draft.savedItems shippingSubsidy:@"" error:nil];
    [self.groupTitle setTitle:[NSString stringWithFormat:@"已添商品（%lu组 · 共%@米）", (unsigned long)groups.count,
        WXOrderDecimal(sum[@"total_meterage"] ?: @"0")] forState:UIControlStateNormal];
    [self.fold setTitle:self.collapsed ? @"展开 ⌄" : @"收起 ⌃" forState:UIControlStateNormal];
    [groups enumerateObjectsUsingBlock:^(NSDictionary *group, NSUInteger index, BOOL *stop) {
        NSString *title = [NSString stringWithFormat:@"%@%@", group[@"product_name"],
            [group[@"height"] length] ? [NSString stringWithFormat:@" · %@米", group[@"height"]] : @""];
        UILabel *left = WXUILabel(title, UIFontTextStyleSubheadline, UIColor.labelColor);
        left.numberOfLines = 1;
        UILabel *unit = WXUILabel([[WXOrderEngine yuan:group[@"unit_price"]] stringByAppendingString:@"/米"],
            UIFontTextStyleCaption2, UIColor.labelColor);
        unit.backgroundColor = WXUISecondarySurface();
        unit.layer.cornerRadius = 5;
        unit.clipsToBounds = YES;
        [unit setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *amount = WXUILabel([NSString stringWithFormat:@"%@米 · %@", WXOrderDecimal(group[@"quantity"]),
            [WXOrderEngine yuan:group[@"subtotal"]]], UIFontTextStyleSubheadline, UIColor.labelColor);
        [amount setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *colors = WXUILabel([group[@"details"] componentsJoinedByString:@" · "], UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
        UIButton *edit = [self button:@"编辑 ›" solid:NO minHeight:28.0 target:@selector(editGroup:)];
        edit.tag = index;
        [edit.widthAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
        UIStackView *groupFirst = WXUIStack(@[left, unit, amount], UILayoutConstraintAxisHorizontal, 6);
        groupFirst.alignment = UIStackViewAlignmentCenter;
        UIStackView *row = WXUIStack(@[groupFirst,
            WXUIStack(@[colors, edit], UILayoutConstraintAxisHorizontal, 6)], UILayoutConstraintAxisVertical, 0);
        [self.groupRows addArrangedSubview:row];
    }];
}

- (void)toggleGroups { self.collapsed = !self.collapsed; [self reloadGroups]; }

- (void)addProduct {
    [self captureFields];
    NSError *error = nil;
    NSDictionary *line = [self.draft inputLine:&error];
    NSArray *items = line ? [self.draft.savedItems arrayByAddingObject:line] : nil;
    if (!items || ![WXOrderEngine summarizeItems:items shippingSubsidy:@"" error:&error]) {
        [WXOrderSheetVCs showError:error.localizedDescription from:self.host];
        return;
    }
    self.draft.savedItems = items;
    self.draft.fields = @{};
    self.collapsed = NO;
    [self populateFields];
    [self.inputs[@"product"] becomeFirstResponder];
}

- (void)editGroup:(UIButton *)sender {
    [self endEditing:YES];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:self.draft.savedItems];
    if (sender.tag >= groups.count) return;
    NSDictionary *group = groups[sender.tag];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"编辑商品色号" message:group[@"product_name"]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *line in group[@"items"]) {
        NSString *label = [NSString stringWithFormat:@"%@ · %@米", line[@"color"] ?: line[@"spec"] ?: @"未填色号", line[@"quantity"]];
        [alert addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf editLine:line]; });
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self.host presentViewController:alert animated:YES completion:nil];
}

- (void)editLine:(NSDictionary *)line {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"编辑色号明细" message:line[@"product_name"]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = line[@"color"] ?: line[@"spec"] ?: @""; f.placeholder = @"色号（如 03# 米白）";
        f.keyboardType = UIKeyboardTypeDefault;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = line[@"raw_segments"] ?: [line[@"lengths"] componentsJoinedByString:@"+"]; f.placeholder = @"细码（如 38+42.5）";
        f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = line[@"unit_price"]; f.placeholder = @"单价/米"; f.keyboardType = UIKeyboardTypeDecimalPad;
        WXOrderAttachYuanLeftView(f);
    }];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除这个色号" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        WXOrderTabView *tab = weakSelf;
        if (!tab) return;
        NSMutableArray *items = [tab.draft.savedItems mutableCopy];
        [items removeObjectIdenticalTo:line]; tab.draft.savedItems = items;
        [tab reloadGroups]; [tab updateTotals];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        WXOrderTabView *tab = weakSelf;
        UIAlertController *a = weakAlert;
        if (!tab || !a || a.textFields.count < 3) return;
        NSError *error = nil;
        NSDictionary *updated = [WXOrderEngine buildFabricNamed:line[@"product_name"] height:line[@"height"] ?: @""
            color:a.textFields[0].text ?: @"" lengths:a.textFields[1].text ?: @""
            price:a.textFields[2].text ?: @"" error:&error];
        NSMutableArray *items = [tab.draft.savedItems mutableCopy];
        NSUInteger index = [items indexOfObjectIdenticalTo:line];
        if (updated && index != NSNotFound) items[index] = updated;
        if (!updated || ![WXOrderEngine summarizeItems:items shippingSubsidy:@"" error:&error]) {
            NSString *message = error.localizedDescription;
            dispatch_async(dispatch_get_main_queue(), ^{ [WXOrderSheetVCs showError:message from:tab.host]; });
            return;
        }
        tab.draft.savedItems = items; [tab reloadGroups]; [tab updateTotals];
    }]];
    [self.host presentViewController:alert animated:YES completion:nil];
}

- (void)loadFreightState {
    NSDate *now = NSDate.date;
    NSDictionary *account = [WXFreightStore.shared readOnlyOrderFreightForCustomer:self.customer at:now];
    self.availableCents = self.confirmedEdit ? NSIntegerMax : [account[@"balance"] integerValue];
    self.freightLoaded = YES;
    NSInteger displayCents = [account[@"balance"] integerValue];
    self.freightBalance.text = [NSString stringWithFormat:@"运费抵扣(可用%@)",
        [WXOrderEngine yuan:[WXOrderEngine decimalStringFromCents:displayCents]]];
    self.freightCard.hidden = displayCents <= 0 && !self.confirmedEdit;
    NSDate *latest = nil;
    for (NSDictionary *order in [WXOrderStore ordersForCustomer:self.customer status:@"confirmed"]) {
        NSDate *date = order[@"confirmed_date"];
        if ([order[@"total_pieces"] integerValue] > 0 && date) latest = latest ? [latest laterDate:date] : date;
    }
    NSDate *ledgerLatest = [WXPointsStore.sharedStore latestEffectivePurchaseDateForWxid:self.customer];
    if (ledgerLatest) latest = latest ? [latest laterDate:ledgerLatest] : ledgerLatest;
    self.warning = [WXSalesOrderDraft freightWarningForBalance:displayCents lastPurchase:latest lastGrant:account[@"lastGrant"] now:now];
    self.warningCard.hidden = !self.warning || self.confirmedEdit != nil;
    NSInteger remaining = [self.warning[@"remaining"] integerValue];
    self.warningDebit.hidden = remaining > 0 || [self.warning[@"cents"] integerValue] <= 0;
    if (self.warning) {
        NSString *when = remaining > 0 ? [NSString stringWithFormat:@"%ld天后扣", (long)remaining] : @"建议扣";
        self.warningText.text = [NSString stringWithFormat:@"已 %@ 天未拿货 · %@%@%%(%@)",
            self.warning[@"days"], when, self.warning[@"rate"],
            [WXOrderEngine yuan:[WXOrderEngine decimalStringFromCents:[self.warning[@"cents"] integerValue]]]];
    }
}

- (void)refreshFreight {
    [self loadFreightState];
    [self updateTotals];
}

- (void)fillFreight {
    self.freight.text = [WXOrderEngine decimalStringFromCents:[self freightLimit]];
    [self fieldChanged:self.freight];
}

- (void)copyReminder {
    UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"您好，距离上次拿货或补贴发放已有 %@ 天。近期如有补货计划，欢迎联系，我们可以帮您核对库存与运费补贴。", self.warning[@"days"]];
    [WXMemberUI showToast:@"催单提醒已复制"];
}

- (void)openManualDebit {
    if (WXSettings.shared.testMode || !self.warning || [self.warning[@"remaining"] integerValue] > 0) return;
    WXFreightFormVC *form = [WXFreightFormVC new];
    form.title = @"人工扣除运费补贴"; form.scopeText = self.customerName;
    form.balanceText = self.freightBalance.text; form.actionTitle = @"确认扣除";
    form.initialAmount = [WXOrderEngine decimalStringFromCents:[self.warning[@"cents"] integerValue]];
    form.initialNote = [NSString stringWithFormat:@"已 %@ 天未拿货，运费补贴人工调整", self.warning[@"days"]];
    __weak typeof(self) weakSelf = self;
    form.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
        [UIAction actionWithTitle:@"取消" image:nil identifier:nil handler:^(UIAction *action) {
            [weakSelf.host dismissViewControllerAnimated:YES completion:nil];
        }]];
    form.submit = ^(WXFreightFormVC *page, NSInteger cents, NSString *note) {
        WXOrderTabView *tab = weakSelf;
        if (!tab || WXSettings.shared.testMode) return;
        NSDictionary *result = [WXFreightStore.shared apply:@"debit" cents:cents customer:tab.customer expiresAt:nil
            source:@"inactivity_manual" note:note operation:NSUUID.UUID.UUIDString batch:nil at:NSDate.date];
        if (!result[@"entry"]) { [page showMessage:@"扣除未完成" detail:result[@"error"] ?: @"请核对当前余额。"]; return; }
        page.submit = nil;
        [page dismissViewControllerAnimated:YES completion:^{ [tab refreshFreight]; if (tab.ordersChanged) tab.ordersChanged(); }];
    };
    [self.host presentViewController:[[UINavigationController alloc] initWithRootViewController:form] animated:YES completion:nil];
}

- (void)showOverride {
    [self endEditing:YES];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"改价 / 改分"
        message:@"调整当前录入商品单价或本单赠分。已添加商品可在明细中编辑。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"当前单价/米"; f.text = self.inputs[@"price"].text; f.keyboardType = UIKeyboardTypeDecimalPad;
        WXOrderAttachYuanLeftView(f);
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"赠分（留空按米数）"; f.text = self.draft.points.stringValue; f.keyboardType = UIKeyboardTypeNumberPad;
    }];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"清空草稿" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        WXOrderTabView *tab = weakSelf;
        if (!tab || tab.confirmedEdit) return;
        [WXSalesOrderDraft clearDraftForCustomer:tab.customer];
        tab.draft = [WXSalesOrderDraft draftForCustomer:tab.customer];
        [tab populateFields];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"应用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        WXOrderTabView *tab = weakSelf;
        UIAlertController *a = weakAlert;
        if (!tab || !a || a.textFields.count < 2) return;
        NSString *price = a.textFields[0].text ?: @"", *points = a.textFields[1].text ?: @"";
        if ((price.length && [price rangeOfString:@"^[0-9]{1,6}(\\.[0-9]{1,2})?$" options:NSRegularExpressionSearch].location == NSNotFound) ||
            (points.length && ([points rangeOfString:@"^[0-9]{1,6}$" options:NSRegularExpressionSearch].location == NSNotFound || points.integerValue > 100000))) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [WXOrderSheetVCs showError:@"请检查单价及 0 至 100000 的整数赠分。" from:tab.host];
            });
            return;
        }
        tab.inputs[@"price"].text = price;
        tab.draft.points = points.length ? @(points.integerValue) : nil;
        [tab captureFields]; [tab updateTotals];
    }]];
    [self.host presentViewController:alert animated:YES completion:nil];
}

- (void)loadOrder:(NSDictionary *)order {
    self.draft.fields = @{};
    self.draft.savedItems = order[@"items_json"];
    self.draft.remark = order[@"remark"];
    self.draft.freight = order[@"shipping_subsidy"];
    self.draft.points = [order[@"points_awarded"] isEqual:order[@"default_points"]] ? nil : order[@"points_awarded"];
    [self populateFields];
}

- (void)editExistingOrder:(NSDictionary *)order {
    self.confirmedEdit = order;
    self.requiresLockedChat = NO;
    self.draft = [WXSalesOrderDraft new];
    self.availableCents = NSIntegerMax;
    self.freightLoaded = YES;
    [self loadOrder:order];
    self.remark.text = @"";
    self.remark.placeholder = @"改单原因（必填）";
    [self.submit setTitle:@"保存改单" forState:UIControlStateNormal];
    [self captureFields]; [self refreshFreight];
}

- (void)save {
    [self endEditing:YES];
    [self captureFields];
    NSError *error = nil;
    NSArray *items = [self.draft effectiveDraftItems:&error];
    if (!items.count) {
        [WXOrderSheetVCs showError:error.localizedDescription ?: @"请录入至少一项商品。" from:self.host];
        return;
    }
    if (self.confirmedEdit) {
        [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
            if (!authorized) return;
            NSError *failure = nil;
            NSDictionary *updated = [WXOrderCoordinator editOrder:self.confirmedEdit items:items freight:self.draft.freight
                points:self.draft.points reason:self.draft.remark error:&failure];
            if (updated) [self.host.navigationController popViewControllerAnimated:YES];
            else [WXOrderSheetVCs showError:failure.localizedDescription from:self.host];
        }];
        return;
    }
    if ((self.requiresLockedChat || self.lockedChatWxid.length) &&
        ![WXOrderCoordinator customer:self.customer matchesLockedChat:self.lockedChatWxid]) {
        [WXOrderSheetVCs showError:@"当前聊天与订单客户不匹配。" from:self.host];
        return;
    }
    [self refreshFreight];
    NSDictionary *preview = [WXOrderCoordinator createOrderForCustomer:self.customer name:self.customerName items:items
        freight:self.draft.freight points:self.draft.points remark:self.draft.remark previewOnly:YES error:&error];
    if (!preview) {
        [WXOrderSheetVCs showError:error.localizedDescription from:self.host];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentDraftPreview:preview from:self.host lockedChat:self.lockedChatWxid
                      requiresLockedChat:self.requiresLockedChat
                               confirmed:^(NSDictionary *confirmedOrder,
                                           NSArray<NSData *> *pagePNGs,
                                           NSArray<UIImage *> *pageImages,
                                           BOOL textFallbackOnly) {
        WXOrderTabView *tab = weakSelf;
        if (!tab) return;
        if (!WXSettings.shared.testMode) {
            [WXSalesOrderDraft clearDraftForCustomer:tab.customer];
            tab.draft = [WXSalesOrderDraft draftForCustomer:tab.customer];
            [tab populateFields];
            [tab refreshFreight];
            if (tab.ordersChanged) tab.ordersChanged();
        }
        if (tab.onOrderConfirmed) {
            tab.onOrderConfirmed(confirmedOrder, pagePNGs, pageImages, textFallbackOnly);
        }
    }];
}
@end
