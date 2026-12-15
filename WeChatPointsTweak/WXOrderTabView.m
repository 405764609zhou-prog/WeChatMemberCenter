#import "WXOrderTabView.h"
#import "WXOrderSheetVCs.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXOrderCoordinator.h"
#import "WXAppLock.h"
#import "WXMemberUI.h"
#import "WXSettings.h"

static UIColor *WXOrderGreen(void) {
    return [UIColor colorWithRed:0.02 green:0.70 blue:0.32 alpha:1];
}

@interface WXOrderTabView () <UITextFieldDelegate>
@property (nonatomic, weak) UIViewController *host;
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) UITextField *product;
@property (nonatomic, strong) UITextField *spec;
@property (nonatomic, strong) UITextField *meters;
@property (nonatomic, strong) UITextField *price;
@property (nonatomic, strong) UITextField *remark;
@property (nonatomic, strong) UILabel *pieceCount;
@property (nonatomic, strong) UILabel *summary;
@property (nonatomic, strong) UIButton *pending;
@property (nonatomic, strong) UIButton *overrideButton;
@property (nonatomic, strong) UIButton *submit;
@property (nonatomic, strong) UIStackView *savedRows;
@property (nonatomic, strong) UIScrollView *savedScroll;
@property (nonatomic, strong) NSLayoutConstraint *savedHeight;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@property (nonatomic, strong) NSNumber *manualPoints;
@property (nonatomic, copy) NSString *freight;
@property (nonatomic, copy) NSString *catalogName;
@property (nonatomic, copy) NSDictionary *editingOrder;
@property (nonatomic, assign) NSUInteger editingIndex;
@property (nonatomic, assign) BOOL priceOverridden;
@end

@implementation WXOrderTabView

- (instancetype)initWithHost:(UIViewController *)host customer:(NSString *)customer name:(NSString *)name {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _host = host;
    _customer = [customer copy];
    _name = [name copy];
    _items = [NSMutableArray array];
    _editingIndex = NSNotFound;
    _freight = @"";

    self.pending = [self button:@"" action:@selector(showPending)];
    self.pending.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.pending.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 6);
    self.pending.backgroundColor = [WXOrderGreen() colorWithAlphaComponent:0.10];

    self.product = [self field:@"品名" keyboard:UIKeyboardTypeDefault];
    self.spec = [self field:@"规格" keyboard:UIKeyboardTypeDefault];
    self.meters = [self field:@"38+42.5+25" keyboard:UIKeyboardTypeNumbersAndPunctuation];
    self.price = [self field:@"单价/米" keyboard:UIKeyboardTypeDecimalPad];
    self.remark = [self field:@"备注（选填）" keyboard:UIKeyboardTypeDefault];
    self.remark.accessibilityLabel = @"订单备注";
    self.product.accessibilityIdentifier = @"sales-order-product";
    self.spec.accessibilityIdentifier = @"sales-order-spec";
    self.meters.accessibilityIdentifier = @"sales-order-meters";
    self.price.accessibilityIdentifier = @"sales-order-price";
    UILabel *dot = WXUILabel(@"·", UIFontTextStyleSubheadline, UIColor.tertiaryLabelColor);
    UIButton *catalog = [self button:@"常用库 ⌄" action:@selector(showCatalog)];
    [catalog setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *names = WXUIStack(@[self.product,dot,self.spec,catalog], UILayoutConstraintAxisHorizontal, 5);
    names.alignment = UIStackViewAlignmentCenter;
    [self.product.widthAnchor constraintGreaterThanOrEqualToAnchor:self.spec.widthAnchor constant:16].active = YES;

    self.pieceCount = WXUILabel(@"", UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    self.pieceCount.adjustsFontSizeToFitWidth = YES;
    [self.pieceCount setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *meterBox = WXUIStack(@[self.meters,self.pieceCount], UILayoutConstraintAxisHorizontal, 4);
    meterBox.alignment = UIStackViewAlignmentCenter;
    UIView *meterField = [self box:meterBox];
    UIView *priceField = [self box:self.price];
    UIStackView *quantities = WXUIStack(@[meterField, priceField], UILayoutConstraintAxisHorizontal, 7);
    [priceField.widthAnchor constraintEqualToAnchor:meterField.widthAnchor multiplier:0.43].active = YES;

    NSMutableArray *chips = [NSMutableArray array];
    for (NSNumber *meters in @[@50,@100,@200,@500]) {
        UIButton *chip = [self button:[NSString stringWithFormat:@"%@米", meters] action:@selector(useChip:)];
        chip.tag = meters.integerValue;
        chip.backgroundColor = UIColor.tertiarySystemFillColor;
        [chip setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        [chips addObject:chip];
    }
    UIButton *color = [self button:@"+加色" action:@selector(addColor)];
    UIButton *item = [self button:@"+加品" action:@selector(addProduct)];
    [chips addObjectsFromArray:@[color,item]];
    UIStackView *hints = WXUIStack(chips, UILayoutConstraintAxisHorizontal, 4);
    hints.distribution = UIStackViewDistributionFillEqually;

    self.savedScroll = [UIScrollView new];
    self.savedScroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.savedHeight = [self.savedScroll.heightAnchor constraintEqualToConstant:0];
    self.savedHeight.priority = UILayoutPriorityDefaultHigh;
    self.savedHeight.active = YES;
    self.savedRows = WXUIStack(@[], UILayoutConstraintAxisVertical, 0);
    [self pin:self.savedRows toScroll:self.savedScroll];
    self.summary = WXUILabel(@"", UIFontTextStyleSubheadline, UIColor.labelColor);
    self.summary.numberOfLines = 1;
    self.summary.adjustsFontSizeToFitWidth = YES;
    self.summary.minimumScaleFactor = 0.72;
    self.summary.accessibilityIdentifier = @"sales-order-summary";
    self.overrideButton = [self button:@"改价/改分" action:@selector(showOverride)];
    [self.overrideButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *total = WXUIStack(@[self.summary,self.overrideButton], UILayoutConstraintAxisHorizontal, 7);
    total.alignment = UIStackViewAlignmentCenter;
    self.submit = [self button:@"生成确认单（待确认）" action:@selector(save)];
    self.submit.accessibilityIdentifier = @"sales-order-submit";
    self.submit.backgroundColor = WXOrderGreen();
    [self.submit setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.submit.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.submit.titleLabel.adjustsFontSizeToFitWidth = YES;
    [self.submit.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    UIStackView *body = WXUIStack(@[self.pending,self.savedScroll,[self box:names],quantities,hints,[self box:self.remark],
        total,self.submit], UILayoutConstraintAxisVertical, 7);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [body.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:self.topAnchor], [body.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];
    [self reloadRows];
    [self reloadPending];
    [self update];
    return self;
}

- (void)pin:(UIView *)child toScroll:(UIScrollView *)scroll {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [child.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [child.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [child.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [child.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor]
    ]];
}

- (UIView *)box:(UIView *)content {
    UIView *box = [UIView new];
    box.backgroundColor = UIColor.tertiarySystemFillColor;
    box.layer.cornerRadius = 12;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [box.heightAnchor constraintGreaterThanOrEqualToConstant:46],
        [content.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:9],
        [content.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-9],
        [content.topAnchor constraintEqualToAnchor:box.topAnchor], [content.bottomAnchor constraintEqualToAnchor:box.bottomAnchor]
    ]];
    return box;
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:WXOrderGreen() forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.65;
    button.layer.cornerRadius = 12;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    if (action) [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UITextField *)field:(NSString *)placeholder keyboard:(UIKeyboardType)keyboard {
    UITextField *field = [UITextField new];
    field.placeholder = placeholder;
    field.accessibilityLabel = placeholder;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.adjustsFontForContentSizeCategory = YES;
    field.returnKeyType = UIReturnKeyDone;
    field.keyboardType = keyboard;
    field.delegate = self;
    field.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self action:@selector(doneTyping)];
    [field setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [field addTarget:self action:@selector(update) forControlEvents:UIControlEventEditingChanged];
    return field;
}

- (void)doneTyping { [self endEditing:YES]; }
- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return YES; }
- (void)textFieldDidBeginEditing:(UITextField *)field {
    UIView *ancestor = self.superview;
    while (ancestor && ![ancestor isKindOfClass:UIScrollView.class]) ancestor = ancestor.superview;
    UIScrollView *scroll = (UIScrollView *)ancestor;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.32 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (field.isFirstResponder && scroll.window) {
            [scroll scrollRectToVisible:CGRectInset([field convertRect:field.bounds toView:scroll], 0, -12) animated:YES];
        }
    });
}

- (void)reloadPending {
    NSUInteger count = self.editingOrder ? 0 : [WXOrderStore ordersForCustomer:self.customer status:@"pending"].count;
    self.pending.hidden = count == 0 || !self.activeChat;
    [self.pending setTitle:[NSString stringWithFormat:@"●  有 %lu 笔待确认订单 · 去确认 ›", (unsigned long)count]
        forState:UIControlStateNormal];
}

- (NSDictionary *)currentItem:(NSError **)error {
    BOOL catalog = [self.catalogName isEqual:self.product.text];
    return [WXOrderEngine buildLineItemWithProductID:catalog ? self.catalogName : nil productName:self.product.text
        spec:self.spec.text lengthsRaw:self.meters.text unit:@"米" unitPrice:self.price.text source:catalog ? @"catalog" : @"manual" error:error];
}

- (NSArray *)itemsWithCurrent:(BOOL)strict error:(NSError **)error {
    NSMutableArray *items = [self.items mutableCopy];
    if (!self.product.text.length && !self.spec.text.length && !self.meters.text.length && !self.price.text.length)
        return items;
    NSDictionary *item = [self currentItem:error];
    if (!item) return strict ? nil : items;
    if (self.editingIndex < items.count) items[self.editingIndex] = item;
    else [items addObject:item];
    return items;
}

- (void)update {
    WXOrderParsedYardage *meter = [WXOrderEngine parseYardageInput:self.meters.text];
    self.pieceCount.text = meter ? [NSString stringWithFormat:@"%ld匹 · %@米", (long)meter.pieceCount,
        [WXOrderEngine decimalFromString:meter.totalMeterage].stringValue] : @"";
    NSDictionary *totals = [WXOrderEngine summarizeItems:[self itemsWithCurrent:NO error:nil] shippingSubsidy:self.freight error:nil];
    NSNumber *points = [totals[@"default_points"] integerValue] ? (self.manualPoints ?: totals[@"default_points"]) : @0;
    NSString *amount = totals[@"goods_amount"] ?: @"0.00";
    self.summary.text = self.freight.length && [WXOrderEngine centsFromDecimalString:self.freight] > 0 ?
        [NSString stringWithFormat:@"实付 ¥%@（含抵扣 ¥%@）· 送 %@分", totals[@"payable_amount"] ?: @"—", self.freight, points]
        : [NSString stringWithFormat:@"合计 $%@ · 送 %@分", amount, points];
    BOOL modified = self.priceOverridden || self.manualPoints != nil || self.freight.length;
    [self.overrideButton setTitle:modified ? @"已微调" : @"改价/改分" forState:UIControlStateNormal];
    [self.overrideButton setTitleColor:modified ? UIColor.systemOrangeColor : WXOrderGreen() forState:UIControlStateNormal];
}

- (void)useChip:(UIButton *)sender {
    self.meters.text = [NSString stringWithFormat:@"%ld", (long)sender.tag];
    [self update];
}

- (void)showPending {
    [self endEditing:YES];
    if (!self.activeChat) return;
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentPendingForCustomer:self.customer from:self.host activeChat:self.activeChat
        notice:self.notice changed:^{ [weakSelf reloadPending]; if (weakSelf.ordersChanged) weakSelf.ordersChanged(); }];
}

- (void)showCatalog {
    [self endEditing:YES];
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentProductPickerFrom:self.host selected:^(NSDictionary *product) {
        weakSelf.product.text = product[@"name"];
        weakSelf.catalogName = product[@"name"];
        weakSelf.price.text = product[@"price"];
        [weakSelf update];
    }];
}

- (void)reloadRows {
    for (UIView *row in self.savedRows.arrangedSubviews) [row removeFromSuperview];
    [self.items enumerateObjectsUsingBlock:^(NSDictionary *item, NSUInteger idx, BOOL *stop) {
        NSString *caption = [NSString stringWithFormat:@"%@%@  %@米", item[@"product_name"], [item[@"spec"] length] ?
            [NSString stringWithFormat:@" · %@", item[@"spec"]] : @"", item[@"quantity"]];
        UIButton *row = [self button:caption action:@selector(selectRow:)];
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.tag = (NSInteger)idx;
        UIButton *remove = [self button:@"移除" action:@selector(removeRow:)];
        remove.tag = (NSInteger)idx;
        [remove.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        [self.savedRows addArrangedSubview:WXUIStack(@[row,remove], UILayoutConstraintAxisHorizontal, 8)];
    }];
    self.savedScroll.hidden = self.items.count == 0;
    self.savedHeight.constant = MIN(88, 44 * self.items.count);
}

- (void)loadItem:(NSDictionary *)item {
    self.product.text = item[@"product_name"];
    self.spec.text = item[@"spec"];
    self.meters.text = [item[@"lengths"] componentsJoinedByString:@"+"];
    self.price.text = item[@"unit_price"];
    self.catalogName = [item[@"source"] isEqual:@"catalog"] ? item[@"product_name"] : nil;
}

- (void)selectRow:(UIButton *)sender {
    if (self.editingIndex == (NSUInteger)sender.tag) return;
    if (self.product.text.length || self.meters.text.length) {
        NSError *error = nil;
        NSArray *items = [self itemsWithCurrent:YES error:&error];
        if (!items) { [WXOrderSheetVCs showError:error.localizedDescription from:self.host]; return; }
        self.items = [items mutableCopy];
    }
    self.editingIndex = (NSUInteger)sender.tag;
    [self loadItem:self.items[self.editingIndex]];
    [self reloadRows];
    [self update];
}

- (void)removeRow:(UIButton *)sender {
    NSUInteger index = (NSUInteger)sender.tag;
    if (index >= self.items.count) return;
    [self.items removeObjectAtIndex:index];
    if (index == self.editingIndex) {
        self.editingIndex = NSNotFound;
        [self loadItem:@{}];
    } else if (self.editingIndex != NSNotFound && index < self.editingIndex) self.editingIndex--;
    [self reloadRows];
    [self update];
}

- (void)appendKeepingProduct:(BOOL)keepProduct {
    NSError *error = nil;
    NSArray *items = [self itemsWithCurrent:YES error:&error];
    if (!items || ![WXOrderEngine summarizeItems:items shippingSubsidy:nil error:&error] || items.count >= 20) {
        [WXOrderSheetVCs showError:error.localizedDescription ?: @"每单最多录入 20 款。" from:self.host];
        return;
    }
    self.items = [items mutableCopy];
    self.editingIndex = NSNotFound;
    self.spec.text = self.meters.text = @"";
    if (!keepProduct) { self.product.text = self.price.text = @""; self.catalogName = nil; }
    [self reloadRows];
    [self update];
    [(keepProduct ? self.spec : self.product) becomeFirstResponder];
}

- (void)addColor { [self appendKeepingProduct:YES]; }
- (void)addProduct { [self appendKeepingProduct:NO]; }

- (void)showOverride {
    [self endEditing:YES];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"改价/改分"
        message:@"可调整当前款的单价、整单运费抵扣及赠分。赠分留空按米数自动计算。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"当前款单价/米"; field.text = self.price.text; field.keyboardType = UIKeyboardTypeDecimalPad; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"运费抵扣（元）"; field.text = self.freight; field.keyboardType = UIKeyboardTypeDecimalPad; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"手工赠分"; field.text = self.manualPoints.stringValue; field.keyboardType = UIKeyboardTypeNumberPad; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"应用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *price = alert.textFields[0].text ?: @"", *freight = alert.textFields[1].text ?: @"", *points = alert.textFields[2].text ?: @"";
        BOOL (^valid)(NSString *, NSString *) = ^BOOL(NSString *value, NSString *pattern) {
            return !value.length || [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
        };
        if (!valid(price, @"^[0-9]{1,6}(\\.[0-9]{1,2})?$") || !valid(freight, @"^[0-9]{1,12}(\\.[0-9]{1,2})?$") ||
            !valid(points, @"^[0-9]{1,6}$") || points.integerValue > 100000) {
            dispatch_async(dispatch_get_main_queue(), ^{ [WXOrderSheetVCs showError:@"请输入有效金额和 0 至 100,000 的整数积分。" from:self.host]; });
            return;
        }
        self.priceOverridden |= ![self.price.text isEqual:price];
        self.price.text = price;
        self.freight = freight;
        self.manualPoints = points.length ? @(points.integerValue) : nil;
        [self update];
    }]];
    [self.host presentViewController:alert animated:YES completion:nil];
}

- (void)editExistingOrder:(NSDictionary *)order {
    self.editingOrder = order;
    self.items = [order[@"items_json"] mutableCopy];
    self.freight = [order[@"shipping_subsidy"] isEqual:@"0.00"] ? @"" : order[@"shipping_subsidy"];
    self.manualPoints = [order[@"points_awarded"] isEqual:order[@"default_points"]] ? nil : order[@"points_awarded"];
    self.remark.placeholder = @"改单原因（必填）";
    self.pending.hidden = YES;
    [self.submit setTitle:@"保存改单" forState:UIControlStateNormal];
    [self reloadRows];
    [self update];
}

- (void)save {
    [self endEditing:YES];
    NSError *error = nil;
    NSArray *items = [self itemsWithCurrent:YES error:&error];
    if (!items) { [WXOrderSheetVCs showError:error.localizedDescription from:self.host]; return; }
    if (self.editingOrder) {
        [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
            NSError *editError = nil;
            NSDictionary *updated = authorized ? [WXOrderCoordinator editOrder:self.editingOrder items:items freight:self.freight
                points:self.manualPoints reason:self.remark.text error:&editError] : nil;
            if (updated) [self.host.navigationController popViewControllerAnimated:YES];
            else if (editError) [WXOrderSheetVCs showError:editError.localizedDescription from:self.host];
        }];
        return;
    }
    if (self.canCreate && !self.canCreate()) {
        [WXOrderSheetVCs showError:@"当前聊天与订单客户不匹配。" from:self.host];
        return;
    }
    NSDictionary *order = [WXOrderCoordinator createOrderForCustomer:self.customer name:self.name items:items freight:self.freight
        points:self.manualPoints remark:self.remark.text previewOnly:NO error:&error];
    if (!order) { [WXOrderSheetVCs showError:error.localizedDescription from:self.host]; return; }
    if (!WXSettings.shared.testMode) {
        [self.items removeAllObjects];
        self.editingIndex = NSNotFound;
        [self loadItem:@{}];
        self.remark.text = self.freight = @"";
        self.manualPoints = nil;
        self.priceOverridden = NO;
        [self reloadRows];
        [self reloadPending];
        [self update];
    }
    [WXOrderSheetVCs presentSlip:order from:self.host];
}
@end
