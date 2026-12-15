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
    prefix.font = field.font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    prefix.textColor = UIColor.labelColor;
    [prefix sizeToFit];
    field.leftView = prefix;
    field.leftViewMode = UITextFieldViewModeAlways;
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
@property (nonatomic, strong) UILabel *payable;
@property (nonatomic, strong) UILabel *freightBalance;
@property (nonatomic, strong) UILabel *warningText;
@property (nonatomic, strong) UIButton *warningDebit;
@property (nonatomic, strong) UIButton *pending;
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
    [self reloadPending];
    return self;
}

- (UIButton *)button:(NSString *)title solid:(BOOL)solid target:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:solid ? UIColor.whiteColor : WXOrderGreen() forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    b.titleLabel.adjustsFontForContentSizeCategory = YES;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.78;
    b.backgroundColor = solid ? WXOrderGreen() : UIColor.clearColor;
    b.layer.cornerRadius = 10;
    NSLayoutConstraint *touch = [b.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    touch.priority = 999; touch.active = YES;
    if (action) [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UITextField *)field:(NSString *)identifier placeholder:(NSString *)placeholder keyboard:(UIKeyboardType)keyboard {
    UITextField *f = [UITextField new];
    f.accessibilityIdentifier = [@"sales-order-" stringByAppendingString:identifier];
    f.accessibilityLabel = placeholder;
    f.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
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

- (UIView *)inputBox:(NSString *)title controls:(NSArray<UIView *> *)controls {
    UIStackView *line = WXUIStack(controls, UILayoutConstraintAxisHorizontal, 8);
    line.alignment = UIStackViewAlignmentCenter;
    UILabel *caption = WXUILabel(title, UIFontTextStyleCaption2, UIColor.secondaryLabelColor);
    caption.numberOfLines = 0;
    UIStackView *content = title.length ? WXUIStack(@[caption,line], UILayoutConstraintAxisVertical, 1) : line;
    UIView *box = WXUICardWithContent(content, WXUISecondarySurface(), 10);
    box.layer.cornerRadius = 10;
    [box.heightAnchor constraintGreaterThanOrEqualToConstant:54].active = YES;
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
        @"product":[self field:@"product" placeholder:@"搜索或输入品名" keyboard:UIKeyboardTypeDefault],
        @"height":[self field:@"height" placeholder:@"如 2.8 米" keyboard:UIKeyboardTypeDecimalPad],
        @"color":[self field:@"spec" placeholder:@"如 03# 米白" keyboard:UIKeyboardTypeDefault],
        @"meters":[self field:@"meters" placeholder:@"如 38 + 42.5" keyboard:UIKeyboardTypeNumbersAndPunctuation],
        @"price":[self field:@"price" placeholder:@"0.00" keyboard:UIKeyboardTypeDecimalPad]
    };
    UIImageView *search = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
    search.tintColor = UIColor.secondaryLabelColor;
    [search.widthAnchor constraintEqualToConstant:16].active = YES;
    self.suggestions = WXUIStack(@[], UILayoutConstraintAxisVertical, 1);
    self.suggestions.hidden = YES;
    self.pieceBadge = WXUILabel(@"", UIFontTextStyleCaption2, UIColor.secondaryLabelColor);
    self.pieceBadge.accessibilityIdentifier = @"sales-order-piece-badge";
    self.pieceBadge.backgroundColor = WXUIAccentSurface();
    [self.pieceBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.pieceBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *name = [self inputBox:@"品名" controls:@[search,self.inputs[@"product"]]];
    UIStackView *spec = WXUIStack(@[[self inputBox:@"高度（门幅）" controls:@[self.inputs[@"height"]]],
        [self inputBox:@"色号" controls:@[self.inputs[@"color"]]]], UILayoutConstraintAxisHorizontal, 8);
    spec.distribution = UIStackViewDistributionFillEqually;
    UIView *meters = [self inputBox:@"码单细码（匹段米数）" controls:@[self.inputs[@"meters"],self.pieceBadge]];
    UIView *price = [self inputBox:@"单价 / 米" controls:@[WXUILabel(@"¥",UIFontTextStyleBody,UIColor.labelColor),self.inputs[@"price"]]];
    UIStackView *numbers = WXUIStack(@[meters,price], UILayoutConstraintAxisHorizontal, 8);
    [price.widthAnchor constraintEqualToAnchor:meters.widthAnchor multiplier:0.50].active = YES;
    UIButton *catalog = [self button:@"常用产品库 ⌄" solid:YES target:@selector(showCatalog)];
    [catalog.widthAnchor constraintGreaterThanOrEqualToConstant:112].active = YES;
    UIStackView *head = WXUIStack(@[WXUILabel(@"▤ 面料录入",UIFontTextStyleHeadline,UIColor.labelColor),catalog],
        UILayoutConstraintAxisHorizontal, 8);
    head.alignment = UIStackViewAlignmentCenter;
    UIButton *add = [self button:@"+ 新增商品" solid:YES target:@selector(addProduct)];
    add.accessibilityIdentifier = @"sales-order-add";
    [add.widthAnchor constraintGreaterThanOrEqualToConstant:82].active = YES;
    NSMutableArray *chips = [NSMutableArray arrayWithObject:WXUILabel(@"快捷高度",UIFontTextStyleCaption2,UIColor.secondaryLabelColor)];
    for (NSString *value in @[@"2.8",@"3.2",@"3.4",@"3.6"]) {
        UIButton *chip = [self button:value solid:NO target:@selector(useHeight:)];
        chip.backgroundColor = WXUISecondarySurface();
        [chips addObject:chip];
    }
    [chips addObject:add];
    UIStackView *quick = WXUIStack(chips, UILayoutConstraintAxisHorizontal, 5);
    quick.alignment = UIStackViewAlignmentCenter;
    return WXUICardWithContent(WXUIStack(@[head,name,self.suggestions,spec,numbers,quick],
        UILayoutConstraintAxisVertical, 6), nil, 9);
}

- (void)build {
    UIView *fabric = [self fabricCard];
    self.remark = [self field:@"remark" placeholder:@"备注（选填，如：顺丰到付）" keyboard:UIKeyboardTypeDefault];
    self.freight = [self field:@"freight" placeholder:@"0.00" keyboard:UIKeyboardTypeDecimalPad];
    self.pending = [self button:@"" solid:NO target:@selector(showPending)];
    self.pending.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.pending.backgroundColor = WXUIAccentSurface();
    self.groupTitle = [self button:@"" solid:NO target:@selector(toggleGroups)];
    self.groupTitle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.fold = [self button:@"收起 ⌃" solid:NO target:@selector(toggleGroups)];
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
    UIStackView *groupHead = WXUIStack(@[self.groupTitle,self.fold], UILayoutConstraintAxisHorizontal, 8);
    self.groupCard = [self collapsible:WXUICardWithContent(WXUIStack(@[groupHead,self.groupScroll], UILayoutConstraintAxisVertical, 1), nil, 9)];
    self.groupCard.accessibilityIdentifier = @"sales-order-added-products";

    self.freightBalance = WXUILabel(@"", UIFontTextStyleCaption1, WXOrderGreen());
    UIButton *all = [self button:@"全额抵扣" solid:NO target:@selector(fillFreight)];
    all.accessibilityIdentifier = @"sales-order-freight-fill";
    [all setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *freightInput = [self inputBox:@"" controls:@[WXUILabel(@"¥",UIFontTextStyleBody,UIColor.labelColor),self.freight,all]];
    self.freightCard = [self collapsible:WXUICardWithContent(WXUIStack(@[
        WXUIStack(@[WXUILabel(@"运费补贴抵扣",UIFontTextStyleSubheadline,UIColor.labelColor),self.freightBalance],
          UILayoutConstraintAxisHorizontal, 8),freightInput], UILayoutConstraintAxisVertical, 3), nil, 9)];
    self.warningText = WXUILabel(@"", UIFontTextStyleFootnote, UIColor.labelColor);
    self.warningText.numberOfLines = 0;
    self.warningText.accessibilityIdentifier = @"sales-order-freight-warning";
    self.warningDebit = [self button:@"人工扣除" solid:NO target:@selector(openManualDebit)];
    UIButton *copy = [self button:@"复制催单提醒" solid:NO target:@selector(copyReminder)];
    self.warningCard = [self collapsible:WXUICardWithContent(WXUIStack(@[self.warningText,
        WXUIStack(@[copy,self.warningDebit],UILayoutConstraintAxisHorizontal,10)],UILayoutConstraintAxisVertical,0),
        [UIColor.systemOrangeColor colorWithAlphaComponent:0.12],9)];

    UIStackView *body = WXUIStack(@[self.pending,self.groupCard,fabric,[self inputBox:@"" controls:@[self.remark]],
        self.warningCard,self.freightCard], UILayoutConstraintAxisVertical, 8);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:body];
    NSLayoutConstraint *bottom = [body.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
    bottom.priority = 999;
    self.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],[body.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:self.topAnchor],bottom]];
    self.summary = WXUILabel(@"",UIFontTextStyleFootnote,UIColor.labelColor);
    self.summary.adjustsFontSizeToFitWidth = YES;
    self.summary.minimumScaleFactor = 0.75;
    self.summary.accessibilityIdentifier = @"sales-order-summary";
    self.payable = WXUILabel(@"",UIFontTextStyleHeadline,UIColor.labelColor);
    UIButton *override = [self button:@"改价 / 改分 ✎" solid:NO target:@selector(showOverride)];
    [override setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *total = WXUIStack(@[self.payable,override], UILayoutConstraintAxisHorizontal, 8);
    total.alignment = UIStackViewAlignmentCenter;
    NSLayoutConstraint *compact = [override.heightAnchor constraintEqualToConstant:44];
    compact.priority = 998; compact.active = YES;
    self.submit = [self button:@"预览销货确认单（订单预览）" solid:YES target:@selector(save)];
    self.submit.accessibilityIdentifier = @"sales-order-submit";
    self.submit.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.footerView = WXUIStack(@[self.summary,total,self.submit], UILayoutConstraintAxisVertical, 2);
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
    self.pieceBadge.text = meters ? [NSString stringWithFormat:@"%ld匹 · %@米",(long)meters.pieceCount,WXOrderDecimal(meters.totalMeterage)] : @"";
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
    NSString *goods = [WXOrderEngine yuan:summary[@"goods_amount"]];
    self.summary.text = [WXOrderEngine centsFromDecimalString:summary[@"shipping_subsidy"] ?: @""] > 0 ?
        [NSString stringWithFormat:@"货款 %@ · 运费抵扣 −%@ · 赠 %@分",goods,[WXOrderEngine yuan:summary[@"shipping_subsidy"]],points] :
        [NSString stringWithFormat:@"货款 %@ · 赠 %@分",goods,points];
    self.payable.text = [@"实付 " stringByAppendingString:[WXOrderEngine yuan:summary[@"payable_amount"]]];
}
- (void)fieldChanged:(UITextField *)field {
    [self captureFields]; [self updateTotals];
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
    [scroll scrollRectToVisible:CGRectInset([field convertRect:field.bounds toView:scroll],0,-16) animated:NO];
}

- (void)reloadSuggestions {
    for (UIView *row in self.suggestions.arrangedSubviews) [row removeFromSuperview];
    NSString *query = self.inputs[@"product"].text ?: @"";
    NSMutableArray *results = [NSMutableArray array];
    NSDictionary *last = self.draft.savedItems.lastObject;
    if (!query.length && last) [results addObject:@{@"name":last[@"product_name"],@"height":last[@"height"] ?: @"",
        @"price":last[@"unit_price"],@"continue":@YES}];
    if (query.length) [results addObjectsFromArray:[WXOrderStore variantsMatching:query]];
    self.matches = [results subarrayWithRange:NSMakeRange(0,MIN(5,results.count))];
    [self.matches enumerateObjectsUsingBlock:^(NSDictionary *product, NSUInteger index, BOOL *stop) {
        UIButton *match = [self button:[NSString stringWithFormat:@"%@%@ · %@ · %@",
            product[@"continue"] ? @"续录同款：":@"",product[@"name"],product[@"height"],
            [WXOrderEngine yuan:product[@"price"]]] solid:NO target:@selector(selectMatch:)];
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
    [self captureFields]; [self updateTotals];
}
- (void)showCatalog {
    [self endEditing:YES];
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentProductPickerFrom:self.host selected:^(NSDictionary *product) { [weakSelf choose:product]; }];
}
- (void)useHeight:(UIButton *)sender {
    self.inputs[@"height"].text = sender.currentTitle;
    [self captureFields]; [self updateTotals];
}

- (void)reloadGroups {
    for (UIView *row in self.groupRows.arrangedSubviews) [row removeFromSuperview];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:self.draft.savedItems];
    self.groupCard.hidden = groups.count == 0;
    self.groupScroll.hidden = self.collapsed;
    self.groupsHeight.constant = self.collapsed ? 0 : 68 * MIN(3,groups.count);
    NSDictionary *sum = [WXOrderEngine summarizeItems:self.draft.savedItems shippingSubsidy:@"" error:nil];
    [self.groupTitle setTitle:[NSString stringWithFormat:@"已添商品（%lu组 · 共%@米）",(unsigned long)groups.count,
        WXOrderDecimal(sum[@"total_meterage"] ?: @"0")] forState:UIControlStateNormal];
    [self.fold setTitle:self.collapsed ? @"展开 ⌄" : @"收起 ⌃" forState:UIControlStateNormal];
    [groups enumerateObjectsUsingBlock:^(NSDictionary *group,NSUInteger index,BOOL *stop) {
        NSString *title = [NSString stringWithFormat:@"%@%@",group[@"product_name"],
            [group[@"height"] length] ? [NSString stringWithFormat:@" · %@米",group[@"height"]] : @""];
        UILabel *left = WXUILabel(title, UIFontTextStyleSubheadline, UIColor.labelColor);
        left.numberOfLines = 1;
        UILabel *unit = WXUILabel([[WXOrderEngine yuan:group[@"unit_price"]] stringByAppendingString:@"/米"],
            UIFontTextStyleCaption2,UIColor.labelColor);
        unit.backgroundColor = WXUISecondarySurface();
        unit.layer.cornerRadius = 5;
        unit.clipsToBounds = YES;
        [unit setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *amount = WXUILabel([NSString stringWithFormat:@"%@米 · %@",WXOrderDecimal(group[@"quantity"]),
            [WXOrderEngine yuan:group[@"subtotal"]]],UIFontTextStyleSubheadline,UIColor.labelColor);
        [amount setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *colors = WXUILabel([group[@"details"] componentsJoinedByString:@" · "],UIFontTextStyleCaption1,UIColor.secondaryLabelColor);
        UIButton *edit = [self button:@"编辑 ›" solid:NO target:@selector(editGroup:)];
        edit.tag = index;
        [edit.widthAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
        UIStackView *groupFirst = WXUIStack(@[left,unit,amount],UILayoutConstraintAxisHorizontal,6);
        groupFirst.alignment = UIStackViewAlignmentCenter;
        UIStackView *row = WXUIStack(@[groupFirst,
            WXUIStack(@[colors,edit],UILayoutConstraintAxisHorizontal,6)],UILayoutConstraintAxisVertical,0);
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
        [WXOrderSheetVCs showError:error.localizedDescription from:self.host]; return;
    }
    self.draft.savedItems = items; self.draft.fields = @{}; self.collapsed = NO;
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
        NSString *label = [NSString stringWithFormat:@"%@ · %@米",line[@"color"] ?: line[@"spec"] ?: @"未填色号",line[@"quantity"]];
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
    self.freightBalance.text = [@"可用余额 " stringByAppendingString:[WXOrderEngine yuan:[WXOrderEngine decimalStringFromCents:displayCents]]];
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
        NSString *when = remaining > 0 ? [NSString stringWithFormat:@"%ld天后建议扣减",(long)remaining] : @"已到节点，建议人工扣减";
        self.warningText.text = [NSString stringWithFormat:@"运费补贴预警：已 %@ 天未拿货 · %@ %@%%（%@）",
            self.warning[@"days"],when,self.warning[@"rate"],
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
    UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"您好，距离上次拿货或补贴发放已有 %@ 天。近期如有补货计划，欢迎联系，我们可以帮您核对库存与运费补贴。",self.warning[@"days"]];
    [WXMemberUI showToast:@"催单提醒已复制"];
}
- (void)openManualDebit {
    if (WXSettings.shared.testMode || !self.warning || [self.warning[@"remaining"] integerValue] > 0) return;
    WXFreightFormVC *form = [WXFreightFormVC new];
    form.title = @"人工扣除运费补贴"; form.scopeText = self.customerName;
    form.balanceText = self.freightBalance.text; form.actionTitle = @"确认扣除";
    form.initialAmount = [WXOrderEngine decimalStringFromCents:[self.warning[@"cents"] integerValue]];
    form.initialNote = [NSString stringWithFormat:@"已 %@ 天未拿货，运费补贴人工调整",self.warning[@"days"]];
    __weak typeof(self) weakSelf = self;
    form.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
        [UIAction actionWithTitle:@"取消" image:nil identifier:nil handler:^(UIAction *action) {
            [weakSelf.host dismissViewControllerAnimated:YES completion:nil];
        }]];
    form.submit = ^(WXFreightFormVC *page,NSInteger cents,NSString *note) {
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

- (void)reloadPending {
    NSUInteger count = self.lockedChatWxid.length && !self.confirmedEdit ?
        [WXOrderStore ordersForCustomer:self.customer status:@"pending"].count : 0;
    self.pending.hidden = !count;
    [self.pending setTitle:[NSString stringWithFormat:@"● 有 %lu 笔待确认订单 · 去确认 ›",(unsigned long)count] forState:UIControlStateNormal];
}
- (void)showPending {
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentPendingForCustomer:self.customer from:self.host lockedChat:self.lockedChatWxid
        notice:self.notice changed:^{ [weakSelf reloadPending]; [weakSelf refreshFreight]; if (weakSelf.ordersChanged) weakSelf.ordersChanged(); }
        revise:^(NSDictionary *order) { [weakSelf resumePendingOrder:order]; }];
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
    [self populateFields]; [self reloadPending];
}
- (void)resumePendingOrder:(NSDictionary *)order {
    if (![WXOrderCoordinator customer:self.customer matchesLockedChat:order[@"wxid"]]) return;
    self.draft.pendingOrder = order;
    [self loadOrder:order];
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
    [self endEditing:YES]; [self captureFields];
    NSError *error = nil;
    NSArray *items = [self.draft effectiveDraftItems:&error];
    if (!items.count) { [WXOrderSheetVCs showError:error.localizedDescription ?: @"请录入至少一项商品。" from:self.host]; return; }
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
        [WXOrderSheetVCs showError:@"当前聊天与订单客户不匹配。" from:self.host]; return;
    }
    [self refreshFreight];
    NSDictionary *pending = self.draft.pendingOrder;
    NSMutableDictionary *preview = [[WXOrderCoordinator createOrderForCustomer:self.customer name:self.customerName items:items
        freight:self.draft.freight points:self.draft.points remark:self.draft.remark previewOnly:YES error:&error] mutableCopy];
    if (!preview) { [WXOrderSheetVCs showError:error.localizedDescription from:self.host]; return; }
    if (pending) {
        preview[@"order_id"] = pending[@"order_id"]; preview[@"created_at"] = pending[@"created_at"];
    }
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentDraftPreview:preview from:self.host replacing:pending saved:^{
        WXOrderTabView *tab = weakSelf;
        if (!tab || WXSettings.shared.testMode) return;
        [WXSalesOrderDraft clearDraftForCustomer:tab.customer];
        tab.draft = [WXSalesOrderDraft draftForCustomer:tab.customer];
        [tab populateFields]; [tab reloadPending];
    }];
}
@end
