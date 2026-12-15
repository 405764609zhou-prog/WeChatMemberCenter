#import "WXMemberUI.h"
#import "WXMemberCustomerVC.h"
#import "WXOrderSheetVCs.h"
#import "WXFreightStore.h"
#import "WXFreightFormVC.h"
#import "WXAppLock.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSyncService.h"
#import "WXMemberCommand.h"
#import "WXUIHelper.h"
#import "WXPluginBridge.h"
#import "../Repurchase/WXRepurchaseBall.h"
#import "../Repurchase/WXRepurchaseEngine.h"
#import "../Repurchase/WXRepurchaseVC.h"

static NSString *WXShippingMatch(NSString *text, NSString *pattern) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return @"";
    return [[text substringWithRange:[match rangeAtIndex:1]]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSDictionary *WXShippingFromText(NSString *text) {
    NSString *clean = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"] ?: @"";
    NSString *recipient = WXShippingMatch(clean, @"(?:收货人|收件人|姓名)[：:\\s]*([^\\s，,；;]+)");
    NSString *phone = WXShippingMatch(clean, @"(?<![0-9])(1[3-9][0-9]{9})(?![0-9])");
    NSString *address = WXShippingMatch(clean, @"(?:收货地址|收件地址|详细地址|地址)[：:\\s]*(.+)");
    NSCharacterSet *trimSet = [NSCharacterSet characterSetWithCharactersInString:@" \r\n\t，,；;：:"];
    if (phone.length && (!recipient.length || !address.length)) {
        NSRange number = [clean rangeOfString:phone];
        NSString *before = [[clean substringToIndex:number.location] stringByTrimmingCharactersInSet:trimSet];
        NSString *after  = [[clean substringFromIndex:NSMaxRange(number)] stringByTrimmingCharactersInSet:trimSet];
        // 兼容顺丰格式：「地址 + 手机号 + 姓名」（例如 浙江省嘉兴市... 15181168130 杨兵）
        if (!recipient.length && after.length >= 2 && after.length <= 6 &&
            ![WXPointsStore shippingProvinceFromAddress:after].length &&
            [WXPointsStore shippingProvinceFromAddress:before].length) {
            recipient = after;
            if (!address.length) address = [before stringByReplacingOccurrencesOfString:@"\n" withString:@""];
        } else {
            if (!recipient.length) {
                recipient = WXShippingMatch(before, @"([\\p{L}·]{2,12})[\\s，,；;]*$");
                if (recipient.length && [WXPointsStore shippingProvinceFromAddress:recipient].length) recipient = @"";
            }
            if (!address.length) {
                address = [WXPointsStore shippingProvinceFromAddress:after].length ? after :
                    ([WXPointsStore shippingProvinceFromAddress:before].length ? before : after);
                address = [address stringByReplacingOccurrencesOfString:@"\n" withString:@""];
            }
        }
    }
    if (!address.length) {
        for (NSString *line in [clean componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if (![WXPointsStore shippingProvinceFromAddress:line].length) continue;
            address = [line stringByTrimmingCharactersInSet:trimSet];
            break;
        }
    }
    return @{@"recipient":recipient ?: @"", @"phone":phone ?: @"", @"address":address ?: @"",
        @"province":[WXPointsStore shippingProvinceFromAddress:address] ?: @""};
}

@interface WXShippingImportVC : UIViewController <UITextViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UITextView *source;
@property (nonatomic, strong) NSArray<UITextField *> *fields;
@property (nonatomic, strong) UILabel *hint;
@property (nonatomic, copy) NSDictionary *initialValues;
@property (nonatomic, copy) BOOL (^onSave)(NSDictionary *);
@end

@implementation WXShippingImportVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.initialValues.count ? @"编辑收货人" : @"填写收货人";
    UIColor *brand = WXUIAccent();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.navigationItem.rightBarButtonItem.enabled = NO;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    CGFloat inset = WXUIAdaptivePageInset(CGRectGetWidth(UIScreen.mainScreen.bounds));
    NSLayoutYAxisAnchor *bottom = self.view.safeAreaLayoutGuide.bottomAnchor;
    if (@available(iOS 15.0, *)) bottom = self.view.keyboardLayoutGuide.topAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:bottom],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:inset],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-inset],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-2 * inset]
    ]];

    UIView *pasteCard = [UIView new];
    WXUIStyleCard(pasteCard, nil);
    [stack addArrangedSubview:pasteCard];

    self.source = [UITextView new];
    self.source.translatesAutoresizingMaskIntoConstraints = NO;
    self.source.accessibilityIdentifier = @"shipping-paste-source";
    self.source.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.source.adjustsFontForContentSizeCategory = YES;
    self.source.backgroundColor = WXUISecondarySurface();
    self.source.layer.cornerCurve = kCACornerCurveContinuous;
    self.source.layer.cornerRadius = 14;
    self.source.textContainerInset = UIEdgeInsetsMake(10, 12, 10, 12);
    self.source.delegate = self;
    [pasteCard addSubview:self.source];

    self.hint = [UILabel new];
    self.hint.translatesAutoresizingMaskIntoConstraints = NO;
    self.hint.numberOfLines = 0;
    self.hint.font = WXUIFont(13.0, UIFontWeightRegular);
    self.hint.adjustsFontForContentSizeCategory = YES;
    self.hint.textColor = UIColor.secondaryLabelColor;
    self.hint.text = @"粘贴完整收货信息，自动拆出姓名、手机号、省市和地址";

    UIButton *pasteClipBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [pasteClipBtn setTitle:@"粘贴剪贴板" forState:UIControlStateNormal];
    pasteClipBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
    pasteClipBtn.tintColor = brand;
    [pasteClipBtn.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    [pasteClipBtn addTarget:self action:@selector(pasteFromClipboard) forControlEvents:UIControlEventTouchUpInside];

    UIButton *clearBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [clearBtn setTitle:@"清空" forState:UIControlStateNormal];
    clearBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightMedium);
    clearBtn.tintColor = UIColor.secondaryLabelColor;
    [clearBtn.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    [clearBtn addTarget:self action:@selector(clearPasteSource) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *pasteTools = [[UIStackView alloc] initWithArrangedSubviews:@[self.hint, pasteClipBtn, clearBtn]];
    pasteTools.translatesAutoresizingMaskIntoConstraints = NO;
    pasteTools.axis = UILayoutConstraintAxisHorizontal;
    pasteTools.alignment = UIStackViewAlignmentCenter;
    pasteTools.spacing = 10;
    [self.hint setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [pasteClipBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [clearBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [pasteCard addSubview:pasteTools];

    [NSLayoutConstraint activateConstraints:@[
        [self.source.topAnchor constraintEqualToAnchor:pasteCard.topAnchor constant:14],
        [self.source.leadingAnchor constraintEqualToAnchor:pasteCard.leadingAnchor constant:14],
        [self.source.trailingAnchor constraintEqualToAnchor:pasteCard.trailingAnchor constant:-14],
        [self.source.heightAnchor constraintEqualToConstant:92],
        [pasteTools.topAnchor constraintEqualToAnchor:self.source.bottomAnchor constant:6],
        [pasteTools.leadingAnchor constraintEqualToAnchor:pasteCard.leadingAnchor constant:16],
        [pasteTools.trailingAnchor constraintEqualToAnchor:pasteCard.trailingAnchor constant:-14],
        [pasteTools.bottomAnchor constraintEqualToAnchor:pasteCard.bottomAnchor constant:-6],
    ]];

    UIView *formCard = [UIView new];
    WXUIStyleCard(formCard, nil);
    UIStackView *formRows = [UIStackView new];
    formRows.translatesAutoresizingMaskIntoConstraints = NO;
    formRows.axis = UILayoutConstraintAxisVertical;
    [formCard addSubview:formRows];
    [NSLayoutConstraint activateConstraints:@[
        [formRows.topAnchor constraintEqualToAnchor:formCard.topAnchor constant:6],
        [formRows.bottomAnchor constraintEqualToAnchor:formCard.bottomAnchor constant:-6],
        [formRows.leadingAnchor constraintEqualToAnchor:formCard.leadingAnchor constant:16],
        [formRows.trailingAnchor constraintEqualToAnchor:formCard.trailingAnchor constant:-16],
    ]];
    [stack addArrangedSubview:formCard];

    NSArray *names = @[@"姓名", @"手机号", @"地区", @"详细地址"];
    NSArray *placeholders = @[@"收件人姓名", @"11 位手机号", @"省份（自动识别，选填）", @"省市区街道门牌号"];
    NSMutableArray *fields = [NSMutableArray array];
    for (NSUInteger i = 0; i < names.count; i++) {
        UIView *row = [UIView new];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.text = names[i];
        label.font = WXUIFont(15.0, UIFontWeightSemibold);
        label.adjustsFontForContentSizeCategory = YES;
        label.textColor = UIColor.secondaryLabelColor;
        UITextField *field = [UITextField new];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.borderStyle = UITextBorderStyleNone;
        field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        field.adjustsFontForContentSizeCategory = YES;
        field.placeholder = placeholders[i];
        field.accessibilityLabel = names[i];
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.delegate = self;
        [row addSubview:label];
        [row addSubview:field];
        [NSLayoutConstraint activateConstraints:@[
            [row.heightAnchor constraintGreaterThanOrEqualToConstant:50],
            [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [label.widthAnchor constraintEqualToConstant:72],
            [field.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:10],
            [field.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [field.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
            [field.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-8],
        ]];
        [formRows addArrangedSubview:row];
        if (i + 1 < names.count) {
            UIView *sep = [UIView new];
            sep.backgroundColor = WXUISeparator();
            [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;
            [formRows addArrangedSubview:sep];
        }
        [fields addObject:field];
    }
    self.fields = [fields copy];
    self.fields[1].keyboardType = UIKeyboardTypePhonePad;
    [self.fields[3] addTarget:self action:@selector(addressFieldDidChange) forControlEvents:UIControlEventEditingChanged];

    UIButton *doneBtn = WXUIAction(@"完成保存", @"checkmark", YES);
    [doneBtn addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:doneBtn];

    if (self.initialValues.count) {
        self.fields[0].text = self.initialValues[@"recipient"] ?: @"";
        self.fields[1].text = self.initialValues[@"phone"] ?: @"";
        self.fields[2].text = self.initialValues[@"province"] ?: @"";
        self.fields[3].text = self.initialValues[@"address"] ?: @"";
        self.navigationItem.rightBarButtonItem.enabled = [[self.initialValues[@"address"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] > 0;
        self.hint.text = @"可直接修改下方字段，或粘贴新地址重新识别";
    }
}
- (void)pasteFromClipboard {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    if (!clip.length) { self.hint.text = @"剪贴板为空，请先复制客户地址"; return; }
    self.source.text = clip;
    [self textViewDidChange:self.source];
}
- (void)clearPasteSource {
    self.source.text = @"";
    [self textViewDidChange:self.source];
}
- (void)addressFieldDidChange {
    NSString *address = [self.fields[3].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.navigationItem.rightBarButtonItem.enabled = address.length > 0;
}
- (void)textViewDidChange:(UITextView *)textView {
    NSDictionary *parsed = textView.text.length <= 3000 ? WXShippingFromText(textView.text ?: @"") : @{};
    BOOL recognized = [parsed[@"address"] length] > 0 && ([parsed[@"phone"] length] || [parsed[@"province"] length]);
    if (recognized) {
        self.fields[0].text = parsed[@"recipient"] ?: @"";
        self.fields[1].text = parsed[@"phone"] ?: @"";
        self.fields[2].text = parsed[@"province"] ?: @"";
        self.fields[3].text = parsed[@"address"] ?: @"";
    }
    NSString *address = [self.fields[3].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.navigationItem.rightBarButtonItem.enabled = recognized || address.length > 0;
    if (!textView.text.length) {
        self.hint.text = @"粘贴完整收货信息，自动拆出姓名、手机号、省市和地址";
    } else {
        self.hint.text = recognized
            ? @"已自动拆解，请核对后点保存"
            : (address.length > 0 ? @"未识别到新地址，已保留当前字段" : @"未识别到有效地址，请粘贴完整收货信息");
    }
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}
- (void)save {
    NSString *address = [self.fields[3].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!address.length) {
        self.hint.text = @"请填写详细地址";
        [self.fields[3] becomeFirstResponder];
        return;
    }
    NSString *province = [WXPointsStore shippingProvinceFromAddress:self.fields[2].text];
    if (!province.length) province = [WXPointsStore shippingProvinceFromAddress:address];
    NSString *city = [WXPointsStore cityFromAddress:address] ?: @"";
    NSDictionary *data = @{@"recipient":self.fields[0].text ?: @"", @"phone":self.fields[1].text ?: @"",
        @"address":address, @"province":province, @"city":city};
    if (self.onSave(data)) [self.navigationController popViewControllerAnimated:YES];
    else self.hint.text = @"收货信息未保存，请重试。";
}
@end

@interface WXReferralHistoryVC : UITableViewController
@property (nonatomic, copy) NSArray<WXPointsRecord *> *records;
- (instancetype)initWithWxid:(NSString *)wxid;
@end

@implementation WXReferralHistoryVC
- (instancetype)initWithWxid:(NSString *)wxid {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        self.title = @"推荐伙伴";
        self.records = [[[WXPointsStore sharedStore] recordsForWxid:wxid limit:500] filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(WXPointsRecord *record, NSDictionary *bindings) {
                return record.referralCount > 0;
            }]];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62.0;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.records.count ? [NSString stringWithFormat:@"推荐奖励流水 · %lu 笔", (unsigned long)self.records.count] : nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, self.records.count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (!self.records.count) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        WXUIStyleCell(empty);
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        empty.textLabel.text = @"暂无推荐记录";
        empty.detailTextLabel.text = @"当该客户推荐新客户且记账完成后会显示在这里";
        empty.imageView.image = WXUIIconBadge(@"person.2", WXUINeutralColor());
        return empty;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"referral-bill"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"referral-bill"];
        cell.backgroundColor = WXUISurface();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    WXPointsRecord *record = self.records[(NSUInteger)path.row];
    cell.imageView.image = WXUIIconBadge(@"person.2.fill", record.reversed ? WXUINeutralColor() : WXUIHonor());
    NSMutableAttributedString *left = [[NSMutableAttributedString alloc] initWithString:
        [NSString stringWithFormat:@"推荐 %lu 人%@", (unsigned long)record.referralCount, record.reversed ? @"（已撤销）" : @""]
        attributes:@{NSFontAttributeName: WXUIFont(15.0, UIFontWeightSemibold),
                     NSForegroundColorAttributeName: record.reversed ? UIColor.tertiaryLabelColor : UIColor.labelColor}];
    [left appendAttributedString:[[NSAttributedString alloc] initWithString:
        [NSString stringWithFormat:@"\n%@ · 每人 %lu 分", record.date ?: @"", (unsigned long)record.referralRate]
        attributes:@{NSFontAttributeName: WXUIFont(12.0, UIFontWeightRegular),
                     NSForegroundColorAttributeName: UIColor.secondaryLabelColor}]];
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.attributedText = left;
    cell.detailTextLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.5 weight:UIFontWeightBold];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"+%ld 分", (long)record.delta];
    cell.detailTextLabel.textColor = record.reversed ? UIColor.tertiaryLabelColor : WXUIAccent();
    return cell;
}
@end

static UIColor *WXCustomerBrandColor(void) {
    return WXUIAccent();
}

static UIImage *WXCustomerRowIcon(NSString *symbol, UIColor *tint) {
    return WXUIIconBadge(symbol, tint);
}

@interface WXCustomerFreightVC : UITableViewController
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, copy) NSString *customerName;
@property (nonatomic, copy) void (^adjustment)(NSString *kind, UIViewController *presenter);
@property (nonatomic, copy) NSArray<NSDictionary *> *entries;
@property (nonatomic, copy) NSArray<NSDictionary *> *visibleEntries;
@property (nonatomic, assign) NSInteger filterIndex;
@end

@implementation WXCustomerFreightVC
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    WXUIFitTableHeader(self.tableView);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"运费补贴账户";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSDictionary *account = [WXFreightStore.shared summaryForCustomer:self.customer at:NSDate.date];
    self.entries = [[account[@"ledger"] reverseObjectEnumerator] allObjects];
    NSInteger balCents = [account[@"balance"] integerValue];

    UILabel *custLbl = WXUILabel(self.customerName ?: @"客户", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    UIView *expPill = WXUIStatusPill([WXFreightStore expirationSummaryForAccount:account], nil,
        balCents > 0 ? WXUIAccent() : UIColor.secondaryLabelColor,
        balCents > 0 ? WXUIAccentSurface() : WXUISecondarySurface(), NULL, NULL);
    UIView *sp = [UIView new];
    [sp setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *topMeta = WXUIStack(@[custLbl, sp, expPill], UILayoutConstraintAxisHorizontal, 8.0);
    topMeta.alignment = UIStackViewAlignmentCenter;

    WXUIBentoMetricView *balanceMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"可用运费补贴余额" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [balanceMetric setValue:(account.count ? [WXFreightStore amountFromCents:balCents] : @"—")
                       unit:(account.count ? @"元" : @"") accentColor:(balCents > 0 ? WXUIAccent() : UIColor.labelColor) fontSize:30.0];

    UIView *sep = [UIView new];
    sep.backgroundColor = WXUISeparator();
    [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;

    WXUIBentoMetricView *grantedMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计获得" symbol:@"plus.circle.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *usedMetric    = [[WXUIBentoMetricView alloc] initWithTitle:@"累计使用" symbol:@"minus.circle.fill" tint:WXUIBlueColor()];
    WXUIBentoMetricView *expiredMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计过期" symbol:@"hourglass" tint:WXUIHonor()];
    [grantedMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"granted"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.0];
    [usedMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"used"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.0];
    [expiredMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"expired"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.0];
    WXUIBentoGridCard *statsCard = [[WXUIBentoGridCard alloc] initWithMetrics:@[grantedMetric, usedMetric, expiredMetric] title:nil];
    statsCard.embedded = YES;

    UIView *unifiedHero = WXUICardWithContent(WXUIStack(@[topMeta, balanceMetric, sep, statsCard],
        UILayoutConstraintAxisVertical, 10.0), nil, 16.0);

    BOOL large = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    UILayoutConstraintAxis axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    UIButton *grant = WXUIAction(@"增加补贴", @"plus", YES);
    UIButton *debit = WXUIAction(@"扣除补贴", @"minus", NO);
    UIButton *restore = WXUIAction(@"退回补贴", @"arrow.uturn.backward", NO);
    grant.accessibilityIdentifier = @"freight-account-grant";
    debit.accessibilityIdentifier = @"freight-account-debit";
    restore.accessibilityIdentifier = @"freight-account-restore";
    [grant addTarget:self action:@selector(grant) forControlEvents:UIControlEventTouchUpInside];
    [debit addTarget:self action:@selector(debit) forControlEvents:UIControlEventTouchUpInside];
    [restore addTarget:self action:@selector(restore) forControlEvents:UIControlEventTouchUpInside];
    grant.enabled = debit.enabled = restore.enabled = account.count > 0;
    UIStackView *operations = WXUIStack(@[grant, debit, restore], axis, 8);
    operations.distribution = large ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;

    UISegmentedControl *filter = [WXMemberUI styledSegmentedControlWithItems:@[@"全部", @"获得", @"使用", @"过期"]];
    filter.selectedSegmentIndex = self.filterIndex;
    filter.accessibilityIdentifier = @"freight-ledger-filter";
    [filter addTarget:self action:@selector(filterEntries:) forControlEvents:UIControlEventValueChanged];
    WXUISetTableHeader(self.tableView, WXUIStack(@[unifiedHero, operations, WXUISectionHeader(@"运费补贴流水"), filter],
        UILayoutConstraintAxisVertical, 12));
    [self filterEntries:filter];
}

- (void)grant { if (self.adjustment) self.adjustment(@"grant", self); }
- (void)debit { if (self.adjustment) self.adjustment(@"debit", self); }
- (void)restore { if (self.adjustment) self.adjustment(@"restore", self); }

- (void)filterEntries:(UISegmentedControl *)filter {
    NSArray *groups = @[@[@"grant", @"restore", @"debit", @"expire"], @[@"grant", @"restore"], @[@"debit"], @[@"expire"]];
    self.filterIndex = MAX(0, filter.selectedSegmentIndex);
    NSArray *kinds = groups[self.filterIndex];
    self.visibleEntries = [self.entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
        ^BOOL(NSDictionary *entry, NSDictionary *bindings) { return [kinds containsObject:entry[@"kind"]]; }]];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, self.visibleEntries.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"FreightEntry"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"FreightEntry"];
    cell.backgroundColor = WXUISurface();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSDictionary *entry = self.visibleEntries.count ? self.visibleEntries[indexPath.row] : nil;
    if (!entry) {
        cell.imageView.image = WXUIIconBadge(@"tray", WXUINeutralColor());
        cell.textLabel.text = @"暂无流水";
        cell.textLabel.font = WXUIFont(15.0, UIFontWeightMedium);
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.detailTextLabel.text = nil;
        return cell;
    }
    NSString *kind = entry[@"kind"] ?: @"";
    NSDictionary *names = @{@"grant":@"发放补贴", @"restore":@"退回补贴", @"debit":@"扣除补贴", @"expire":@"补贴到期"};
    NSDictionary *icons = @{@"grant":@"plus.circle.fill", @"restore":@"arrow.uturn.backward.circle.fill", @"debit":@"minus.circle.fill", @"expire":@"hourglass"};
    BOOL credit = [kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"];
    UIColor *tint = [kind isEqualToString:@"expire"] ? WXUIHonor() : (credit ? WXUIAccent() : WXUIDangerColor());
    NSString *amt = [WXFreightStore amountFromCents:[entry[@"cents"] integerValue]];
    NSString *after = [WXFreightStore amountFromCents:[entry[@"after"] integerValue]];
    NSString *note = [entry[@"note"] isKindOfClass:NSString.class] ? entry[@"note"] : @"";
    NSString *title = [NSString stringWithFormat:@"%@ %@¥%@", names[kind] ?: @"运费操作", credit ? @"+" : @"−", amt];
    NSString *sub = note.length
        ? [NSString stringWithFormat:@"%@ · %@", [WXRepCommon formatDate:entry[@"date"]], note]
        : [WXRepCommon formatDate:entry[@"date"]];
    NSMutableAttributedString *left = [[NSMutableAttributedString alloc] initWithString:title
        attributes:@{NSFontAttributeName: WXUIFont(15.0, UIFontWeightSemibold), NSForegroundColorAttributeName: UIColor.labelColor}];
    [left appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:(sub ?: @"")]
        attributes:@{NSFontAttributeName: WXUIFont(12.0, UIFontWeightRegular), NSForegroundColorAttributeName: UIColor.secondaryLabelColor}]];
    cell.imageView.image = WXUIIconBadge(icons[kind] ?: @"tray", tint);
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.attributedText = left;
    cell.detailTextLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightMedium];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"余 ¥%@", after];
    return cell;
}
@end

@interface WXCustomerRecordsVC : UITableViewController
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, assign) BOOL purchases;
@property (nonatomic, copy) NSArray<NSArray<WXPointsRecord *> *> *groups;
@property (nonatomic, copy) NSArray<NSString *> *months;
@end

@implementation WXCustomerRecordsVC
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    WXUIFitTableHeader(self.tableView);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.purchases ? @"采购记录" : @"积分账户";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSString *caption = self.purchases ? @"累计采购" : @"可用积分";
    NSInteger signedPoints = [store pointsForWxid:self.customer];
    NSString *numStr = self.purchases ? [NSNumberFormatter localizedStringFromNumber:@([store metersForWxid:self.customer]) numberStyle:NSNumberFormatterDecimalStyle]
        : [NSNumberFormatter localizedStringFromNumber:@(MAX(0,signedPoints)) numberStyle:NSNumberFormatterDecimalStyle];
    UILabel *debt = WXUILabel(WXOrderPointsDebtText(signedPoints), UIFontTextStyleFootnote, WXUIDangerColor());
    debt.hidden = self.purchases || signedPoints >= 0;
    WXUIBentoMetricView *heroMetric = [[WXUIBentoMetricView alloc] initWithTitle:caption
        symbol:(self.purchases ? @"shippingbox.fill" : @"star.fill") tint:(self.purchases ? WXUIAccent() : WXUIHonor())];
    [heroMetric setValue:numStr unit:(self.purchases ? @"米" : @"分") accentColor:UIColor.labelColor fontSize:30.0];
    WXUISetTableHeader(self.tableView, WXUICardWithContent(WXUIStack(@[
        WXUILabel([store aliasForWxid:self.customer], UIFontTextStyleFootnote, UIColor.secondaryLabelColor),
        heroMetric, debt
    ], UILayoutConstraintAxisVertical, 8), nil, 16));

    NSDateFormatter *monthFmt = [NSDateFormatter new];
    monthFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    monthFmt.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    monthFmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    monthFmt.dateFormat = @"yyyy-MM";

    NSMutableArray *months = [NSMutableArray array];
    NSMutableArray *groups = [NSMutableArray array];
    NSArray *records = [store recordsForWxid:self.customer limit:500];
    for (WXPointsRecord *record in records) {
        if (self.purchases ? record.meters == 0 : record.delta == 0) continue;
        NSString *month = nil;
        if (record.stamp > 0) {
            month = [monthFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:record.stamp]];
        }
        if (!month.length) {
            month = record.date.length >= 7 ? [record.date substringToIndex:7] : @"日期未登记";
        }
        NSUInteger index = [months indexOfObject:month];
        if (index == NSNotFound) {
            index = months.count;
            [months addObject:month];
            [groups addObject:[NSMutableArray array]];
        }
        [groups[index] addObject:record];
    }
    self.months = months;
    self.groups = groups;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MAX(1, self.groups.count); }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.groups.count ? self.groups[section].count : 1;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.months.count) return nil;
    NSArray<WXPointsRecord *> *recs = self.groups[section];
    NSInteger netSum = 0;
    for (WXPointsRecord *r in recs) {
        if (!r.reversed) netSum += (self.purchases ? r.meters : r.delta);
    }
    return [NSString stringWithFormat:@"%@ · %lu 笔 · 净 %+ld %@",
        self.months[section], (unsigned long)recs.count, (long)netSum, self.purchases ? @"米" : @"分"];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AccountRecord"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"AccountRecord"];
    cell.backgroundColor = WXUISurface();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    WXPointsRecord *record = self.groups.count ? self.groups[indexPath.section][indexPath.row] : nil;
    if (!record) {
        cell.textLabel.text = @"暂无记录";
        cell.textLabel.font = WXUIFont(15.0, UIFontWeightMedium);
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.detailTextLabel.text = nil;
        cell.imageView.image = WXUIIconBadge(@"tray", WXUINeutralColor());
        return cell;
    }
    NSString *kind = record.meters > 0 ? @"采购下单" : (record.meters < 0 ? @"退货" :
        ([record.kind isEqualToString:WXMemberRedemptionKind] ? @"礼品兑换" : (record.referralCount > 0 ? @"推荐奖励" : @"积分调整")));
    NSInteger change = self.purchases ? record.meters : record.delta;
    UIColor *tint = record.reversed ? WXUINeutralColor()
        : (change < 0 ? WXUIDangerColor() : (self.purchases ? WXUIAccent() : WXUIHonor()));
    NSString *title = record.note.length ? [NSString stringWithFormat:@"%@ · %@", kind, record.note] : kind;
    if (record.reversed) title = [title stringByAppendingString:@"（已撤销）"];
    NSString *dateTxt = record.date ?: @"";
    if (record.stamp > 0) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        df.dateFormat = @"MM-dd HH:mm";
        dateTxt = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:record.stamp]] ?: dateTxt;
    }
    NSMutableAttributedString *left = [[NSMutableAttributedString alloc] initWithString:title
        attributes:@{NSFontAttributeName: WXUIFont(14.5, UIFontWeightSemibold),
                     NSForegroundColorAttributeName: record.reversed ? UIColor.tertiaryLabelColor : UIColor.labelColor}];
    [left appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:dateTxt]
        attributes:@{NSFontAttributeName: WXUIFont(12.0, UIFontWeightRegular),
                     NSForegroundColorAttributeName: UIColor.secondaryLabelColor}]];
    cell.imageView.image = WXUIIconBadge(self.purchases ? (change < 0 ? @"arrow.uturn.backward" : @"shippingbox.fill")
                                                        : (change < 0 ? @"minus.circle.fill" : @"star.fill"), tint);
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.attributedText = left;
    cell.detailTextLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.5 weight:UIFontWeightBold];
    cell.detailTextLabel.textColor = tint;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%+ld %@", (long)change, self.purchases ? @"米" : @"分"];
    return cell;
}
@end


#pragma mark - 客户详情 4 大板块定制 Cell（苹果原生 + 微信清爽排版）

/// 1. 通用左右对齐键值行（支持右侧数值文本 或 状态/折叠胶囊）
@interface WXCustomerKVCell : UITableViewCell
@property (nonatomic, strong) UIView *iconHolder;
@property (nonatomic, strong) UILabel *titleLbl;
@property (nonatomic, strong) UILabel *valueLbl;
@property (nonatomic, strong) UIView *pillView;
@property (nonatomic, strong) UILabel *pillLbl;
@property (nonatomic, strong) UIImageView *chevronView;
- (void)configureIcon:(NSString *)symbol tint:(UIColor *)tint title:(NSString *)title
                value:(NSString *)value valueColor:(UIColor *)valueColor
                 pill:(NSString *)pillText pillColor:(UIColor *)pillColor
            monospaced:(BOOL)monospaced showChevron:(BOOL)showChevron;
@end

@implementation WXCustomerKVCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        _iconHolder = [UIView new];
        _iconHolder.translatesAutoresizingMaskIntoConstraints = NO;
        [_iconHolder.widthAnchor constraintEqualToConstant:32.0].active = YES;
        [_iconHolder.heightAnchor constraintEqualToConstant:32.0].active = YES;

        _titleLbl = [UILabel new];
        _titleLbl.font = WXUIFont(15.5, UIFontWeightMedium);
        _titleLbl.textColor = UIColor.labelColor;
        _titleLbl.numberOfLines = 1;
        [_titleLbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_titleLbl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        [spacer setContentCompressionResistancePriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        _valueLbl = [UILabel new];
        _valueLbl.font = WXUIFont(14.5, UIFontWeightRegular);
        _valueLbl.textColor = UIColor.secondaryLabelColor;
        _valueLbl.textAlignment = NSTextAlignmentRight;
        _valueLbl.numberOfLines = 1;
        _valueLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [_valueLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];

        UILabel *pLbl = nil;
        _pillView = WXUIStatusPill(@"", nil, WXUIAccent(), WXUIAccentSurface(), &pLbl, NULL);
        _pillLbl = pLbl;
        _pillView.hidden = YES;

        _chevronView = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 12.0, UIImageSymbolWeightSemibold)];
        _chevronView.tintColor = UIColor.tertiaryLabelColor;
        _chevronView.contentMode = UIViewContentModeScaleAspectFit;
        [_chevronView.widthAnchor constraintEqualToConstant:9.0].active = YES;

        UIStackView *row = WXUIStack(@[_iconHolder, _titleLbl, spacer, _valueLbl, _pillView, _chevronView],
                                     UILayoutConstraintAxisHorizontal, 10.0);
        row.alignment = UIStackViewAlignmentCenter;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [row.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
            [row.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10.0],
            [row.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10.0],
            [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
        ]];
    }
    return self;
}

- (void)configureIcon:(NSString *)symbol tint:(UIColor *)tint title:(NSString *)title
                value:(NSString *)value valueColor:(UIColor *)valueColor
                 pill:(NSString *)pillText pillColor:(UIColor *)pillColor
            monospaced:(BOOL)monospaced showChevron:(BOOL)showChevron {
    for (UIView *v in [self.iconHolder.subviews copy]) [v removeFromSuperview];
    UIView *badge = WXUIIconBadgeView(symbol ?: @"circle", tint ?: WXUIAccent(), 32.0);
    [self.iconHolder addSubview:badge];
    [NSLayoutConstraint activateConstraints:@[
        [badge.centerXAnchor constraintEqualToAnchor:self.iconHolder.centerXAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:self.iconHolder.centerYAnchor],
    ]];
    self.titleLbl.text = title ?: @"";
    if (pillText.length) {
        self.pillView.hidden = NO;
        self.valueLbl.hidden = YES;
        UIColor *pc = pillColor ?: WXUIAccent();
        self.pillLbl.text = pillText;
        self.pillLbl.textColor = pc;
        self.pillView.backgroundColor = [pc colorWithAlphaComponent:0.12];
    } else {
        self.pillView.hidden = YES;
        self.valueLbl.hidden = (value.length == 0);
        self.valueLbl.text = value ?: @"";
        self.valueLbl.textColor = valueColor ?: UIColor.secondaryLabelColor;
        self.valueLbl.font = monospaced
            ? [UIFont monospacedDigitSystemFontOfSize:14.5 weight:UIFontWeightSemibold]
            : WXUIFont(14.5, UIFontWeightRegular);
    }
    self.chevronView.hidden = !showChevron;
    self.accessoryType = UITableViewCellAccessoryNone;
    self.selectionStyle = showChevron ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
}
@end

/// 2. 收货信息卡片行（上行收货人+手机号+编辑胶囊，下行完整地址；空态绿底轻引导）
@interface WXCustomerShippingCell : UITableViewCell
@property (nonatomic, strong) UIView *filledContainer;
@property (nonatomic, strong) UILabel *contactLbl;
@property (nonatomic, strong) UILabel *addressLbl;
@property (nonatomic, strong) UIView *emptyPromptBox;
@property (nonatomic, copy) void (^onCopyShipping)(void);
- (void)configureContact:(NSString *)contact address:(NSString *)address;
@end

@implementation WXCustomerShippingCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.accessoryType = UITableViewCellAccessoryNone;

        UIView *icon = WXUIIconBadgeView(@"mappin.and.ellipse", WXUIAccent(), 32.0);
        _contactLbl = WXUILabel(@"", UIFontTextStyleSubheadline, UIColor.labelColor);
        _contactLbl.font = WXUIFont(15.0, UIFontWeightSemibold);
        _contactLbl.numberOfLines = 1;
        _contactLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [_contactLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UIButton *copyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [copyBtn setTitle:@"复制" forState:UIControlStateNormal];
        [copyBtn setTitleColor:WXUIAccent() forState:UIControlStateNormal];
        copyBtn.titleLabel.font = WXUIFont(12.0, UIFontWeightSemibold);
        copyBtn.backgroundColor = WXUIAccentSurface();
        copyBtn.layer.cornerCurve = kCACornerCurveContinuous;
        copyBtn.layer.cornerRadius = 11.0;
        copyBtn.contentEdgeInsets = UIEdgeInsetsMake(4.5, 10.0, 4.5, 10.0);
        [copyBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [copyBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [copyBtn addTarget:self action:@selector(copyShippingTapped) forControlEvents:UIControlEventTouchUpInside];

        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *topRow = WXUIStack(@[_contactLbl, spacer, copyBtn], UILayoutConstraintAxisHorizontal, 8.0);
        topRow.alignment = UIStackViewAlignmentCenter;

        _addressLbl = WXUILabel(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
        _addressLbl.font = WXUIFont(13.0, UIFontWeightRegular);
        _addressLbl.numberOfLines = 3;

        UIStackView *textCol = WXUIStack(@[topRow, _addressLbl], UILayoutConstraintAxisVertical, 4.0);
        UIStackView *filledRow = WXUIStack(@[icon, textCol], UILayoutConstraintAxisHorizontal, 11.0);
        filledRow.alignment = UIStackViewAlignmentTop;
        _filledContainer = filledRow;

        UIImageView *plusIcon = [[UIImageView alloc] initWithImage:WXUISymbol(@"doc.on.clipboard", 15.0, UIImageSymbolWeightMedium)];
        plusIcon.tintColor = WXUIAccent();
        UILabel *emptyLbl = WXUILabel(@"粘贴或录入收货信息", UIFontTextStyleSubheadline, WXUIAccent());
        emptyLbl.font = WXUIFont(14.5, UIFontWeightSemibold);
        UIStackView *emptyRow = WXUIStack(@[plusIcon, emptyLbl], UILayoutConstraintAxisHorizontal, 6.0);
        emptyRow.alignment = UIStackViewAlignmentCenter;
        _emptyPromptBox = [UIView new];
        _emptyPromptBox.backgroundColor = WXUIAccentSurface();
        _emptyPromptBox.layer.cornerCurve = kCACornerCurveContinuous;
        _emptyPromptBox.layer.cornerRadius = 12.0;
        emptyRow.translatesAutoresizingMaskIntoConstraints = NO;
        [_emptyPromptBox addSubview:emptyRow];
        [NSLayoutConstraint activateConstraints:@[
            [emptyRow.centerXAnchor constraintEqualToAnchor:_emptyPromptBox.centerXAnchor],
            [emptyRow.topAnchor constraintEqualToAnchor:_emptyPromptBox.topAnchor constant:11.0],
            [emptyRow.bottomAnchor constraintEqualToAnchor:_emptyPromptBox.bottomAnchor constant:-11.0],
        ]];

        UIStackView *outer = WXUIStack(@[_filledContainer, _emptyPromptBox], UILayoutConstraintAxisVertical, 0.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:outer];
        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [outer.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
            [outer.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11.0],
            [outer.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11.0],
        ]];
    }
    return self;
}

- (void)configureContact:(NSString *)contact address:(NSString *)address {
    BOOL hasInfo = (address.length > 0 || contact.length > 0);
    self.filledContainer.hidden = !hasInfo;
    self.emptyPromptBox.hidden = hasInfo;
    if (hasInfo) {
        self.contactLbl.text = contact.length ? contact : @"收货地址";
        self.addressLbl.text = address.length ? address : @"未填写详细地址";
        self.addressLbl.hidden = (address.length == 0);
    }
}
- (void)copyShippingTapped {
    if (self.onCopyShipping) self.onCopyShipping();
}
@end

/// 3. 常拿面料 / 偏好标签胶囊行
@interface WXCustomerTagsCell : UITableViewCell
@property (nonatomic, strong) UIStackView *chipsRow;
@property (nonatomic, strong) UIScrollView *chipsScroll;
@property (nonatomic, strong) UILabel *emptyLbl;
- (void)configureTagsText:(NSString *)tagsText;
@end

@implementation WXCustomerTagsCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.accessoryType = UITableViewCellAccessoryNone;

        UIView *icon = WXUIIconBadgeView(@"tag.fill", WXUIWarningColor(), 32.0);
        UILabel *titleLbl = WXUILabel(@"常拿面料 / 偏好", UIFontTextStyleBody, UIColor.labelColor);
        titleLbl.font = WXUIFont(15.5, UIFontWeightMedium);
        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *editLbl = WXUILabel(@"编辑", UIFontTextStyleFootnote, WXUIAccent());
        editLbl.font = WXUIFont(13.0, UIFontWeightSemibold);
        UIImageView *chev = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 12.0, UIImageSymbolWeightSemibold)];
        chev.tintColor = UIColor.tertiaryLabelColor;
        [chev.widthAnchor constraintEqualToConstant:9.0].active = YES;

        UIStackView *head = WXUIStack(@[icon, titleLbl, spacer, editLbl, chev], UILayoutConstraintAxisHorizontal, 8.0);
        head.alignment = UIStackViewAlignmentCenter;

        _chipsScroll = [UIScrollView new];
        _chipsScroll.showsHorizontalScrollIndicator = NO;
        _chipsScroll.userInteractionEnabled = NO; // 让整行点击顺畅触发 didSelectRow
        _chipsRow = WXUIStack(@[], UILayoutConstraintAxisHorizontal, 6.0);
        _chipsRow.translatesAutoresizingMaskIntoConstraints = NO;
        [_chipsScroll addSubview:_chipsRow];
        [NSLayoutConstraint activateConstraints:@[
            [_chipsRow.leadingAnchor constraintEqualToAnchor:_chipsScroll.contentLayoutGuide.leadingAnchor],
            [_chipsRow.trailingAnchor constraintEqualToAnchor:_chipsScroll.contentLayoutGuide.trailingAnchor],
            [_chipsRow.topAnchor constraintEqualToAnchor:_chipsScroll.contentLayoutGuide.topAnchor],
            [_chipsRow.bottomAnchor constraintEqualToAnchor:_chipsScroll.contentLayoutGuide.bottomAnchor],
            [_chipsRow.heightAnchor constraintEqualToAnchor:_chipsScroll.frameLayoutGuide.heightAnchor],
            [_chipsScroll.heightAnchor constraintEqualToConstant:28.0],
        ]];

        _emptyLbl = WXUILabel(@"点击记录常拿品名或偏好，自动带入跟进话术", UIFontTextStyleFootnote, UIColor.tertiaryLabelColor);
        _emptyLbl.font = WXUIFont(12.5, UIFontWeightRegular);

        UIStackView *outer = WXUIStack(@[head, _chipsScroll, _emptyLbl], UILayoutConstraintAxisVertical, 8.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:outer];
        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [outer.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
            [outer.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11.0],
            [outer.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11.0],
        ]];
    }
    return self;
}

- (void)configureTagsText:(NSString *)tagsText {
    for (UIView *v in [self.chipsRow.arrangedSubviews copy]) {
        [self.chipsRow removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@" ,，、/|；;\n\t"];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *raw in [(tagsText ?: @"") componentsSeparatedByCharactersInSet:seps]) {
        NSString *t = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [parts addObject:t];
    }
    self.chipsScroll.hidden = (parts.count == 0);
    self.emptyLbl.hidden = (parts.count > 0);
    for (NSString *tag in parts) {
        UIView *chip = WXUIStatusPill(tag, nil, WXUIAccent(), WXUIAccentSurface(), NULL, NULL);
        [self.chipsRow addArrangedSubview:chip];
    }
}
@end

/// 4. 微信账单式流水明细行（左：语义微图标+类型备注+时间来源；右：等宽大数字+已撤销标）
@interface WXCustomerLedgerEntryCell : UITableViewCell
@property (nonatomic, strong) UIView *iconHolder;
@property (nonatomic, strong) UILabel *titleLbl;
@property (nonatomic, strong) UILabel *metaLbl;
@property (nonatomic, strong) UILabel *primaryAmtLbl;
@property (nonatomic, strong) UILabel *secondaryAmtLbl;
@property (nonatomic, strong) UIView *revPill;
- (void)configureRecord:(WXPointsRecord *)record;
@end

@implementation WXCustomerLedgerEntryCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.accessoryType = UITableViewCellAccessoryNone;

        _iconHolder = [UIView new];
        _iconHolder.translatesAutoresizingMaskIntoConstraints = NO;
        [_iconHolder.widthAnchor constraintEqualToConstant:30.0].active = YES;
        [_iconHolder.heightAnchor constraintEqualToConstant:30.0].active = YES;

        _titleLbl = WXUILabel(@"", UIFontTextStyleSubheadline, UIColor.labelColor);
        _titleLbl.font = WXUIFont(14.5, UIFontWeightSemibold);
        _titleLbl.numberOfLines = 1;
        _titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        _metaLbl = WXUILabel(@"", UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
        _metaLbl.font = WXUIFont(12.0, UIFontWeightRegular);
        _metaLbl.numberOfLines = 1;
        _metaLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        UIStackView *leftCol = WXUIStack(@[_titleLbl, _metaLbl], UILayoutConstraintAxisVertical, 2.5);
        [leftCol setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [leftCol setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        _primaryAmtLbl = [UILabel new];
        _primaryAmtLbl.font = [UIFont monospacedDigitSystemFontOfSize:15.5 weight:UIFontWeightBold];
        _primaryAmtLbl.textAlignment = NSTextAlignmentRight;
        _primaryAmtLbl.numberOfLines = 1;

        _secondaryAmtLbl = [UILabel new];
        _secondaryAmtLbl.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightMedium];
        _secondaryAmtLbl.textColor = UIColor.secondaryLabelColor;
        _secondaryAmtLbl.textAlignment = NSTextAlignmentRight;
        _secondaryAmtLbl.numberOfLines = 1;

        _revPill = WXUIStatusPill(@"已撤销", nil, UIColor.secondaryLabelColor, WXUISecondarySurface(), NULL, NULL);
        _revPill.hidden = YES;

        UIStackView *rightCol = WXUIStack(@[_primaryAmtLbl, _secondaryAmtLbl, _revPill], UILayoutConstraintAxisVertical, 2.0);
        rightCol.alignment = UIStackViewAlignmentTrailing;
        [rightCol setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [rightCol setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *row = WXUIStack(@[_iconHolder, leftCol, rightCol], UILayoutConstraintAxisHorizontal, 10.0);
        row.alignment = UIStackViewAlignmentCenter;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [row.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
            [row.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10.0],
            [row.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10.0],
        ]];
    }
    return self;
}

- (void)configureRecord:(WXPointsRecord *)record {
    NSString *kind = @"积分调整";
    NSString *sym = @"slider.horizontal.3";
    UIColor *tint = WXUINeutralColor();
    if (record.fromCloud) {
        if ([record.kind isEqualToString:WXMemberRedemptionKind]) { kind = @"商城兑换"; sym = @"gift.fill"; tint = WXUIBlueColor(); }
        else if ([record.kind isEqualToString:@"reward"]) { kind = @"月榜奖励"; sym = @"crown.fill"; tint = WXUIHonor(); }
        else if ([record.kind isEqualToString:@"honor"]) { kind = @"荣誉奖励"; sym = @"medal.fill"; tint = WXUIHonor(); }
        else if ([record.kind isEqualToString:@"admin"]) { kind = @"后台调账"; sym = @"icloud.and.arrow.down.fill"; tint = WXUIBlueColor(); }
        else { kind = @"云端同步"; sym = @"icloud.and.arrow.down.fill"; tint = WXUIBlueColor(); }
    } else if (record.referralCount > 0) {
        kind = [NSString stringWithFormat:@"推荐 %lu 人", (unsigned long)record.referralCount];
        sym = @"person.2.fill"; tint = WXUIHonor();
    } else if ([record.kind isEqualToString:WXMemberRedemptionKind]) {
        kind = @"礼品兑换"; sym = @"gift.fill"; tint = WXUIBlueColor();
    } else if (record.meters < 0) {
        kind = @"退货"; sym = @"arrow.uturn.backward"; tint = WXUIDangerColor();
    } else if (record.meters > 0) {
        kind = @"采购下单"; sym = @"shippingbox.fill"; tint = WXUIAccent();
    } else if (record.delta > 0) {
        kind = @"增加积分"; sym = @"plus.circle.fill"; tint = WXUIAccent();
    } else if (record.delta < 0) {
        kind = @"扣减积分"; sym = @"minus.circle.fill"; tint = WXUIDangerColor();
    }

    if (record.reversed) tint = WXUINeutralColor();
    for (UIView *v in [self.iconHolder.subviews copy]) [v removeFromSuperview];
    UIView *badge = WXUIIconBadgeView(sym, tint, 30.0);
    [self.iconHolder addSubview:badge];
    [NSLayoutConstraint activateConstraints:@[
        [badge.centerXAnchor constraintEqualToAnchor:self.iconHolder.centerXAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:self.iconHolder.centerYAnchor],
    ]];

    NSString *title = record.note.length ? [NSString stringWithFormat:@"%@ · %@", kind, record.note] : kind;
    self.titleLbl.text = title;
    self.titleLbl.textColor = record.reversed ? UIColor.tertiaryLabelColor : UIColor.labelColor;

    NSString *shortDate = record.date ?: @"";
    if (record.stamp > 0) {
        static NSDateFormatter *leFmt;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            leFmt = [NSDateFormatter new];
            leFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            leFmt.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
            leFmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
            leFmt.dateFormat = @"MM-dd HH:mm";
        });
        shortDate = [leFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:record.stamp]] ?: shortDate;
    } else if (shortDate.length >= 16) {
        shortDate = [shortDate substringWithRange:NSMakeRange(5, 11)];
    }
    NSMutableArray *metas = [NSMutableArray array];
    if (shortDate.length) [metas addObject:shortDate];
    if (record.fromCloud) [metas addObject:(record.cloudRep.length ? [NSString stringWithFormat:@"云端(%@)", record.cloudRep] : @"云端")];
    else if (!record.reversed && record.recordID.length) [metas addObject:@"点按可撤销"];
    self.metaLbl.text = [metas componentsJoinedByString:@" · "];

    if (record.meters != 0) {
        self.primaryAmtLbl.text = [NSString stringWithFormat:@"%+ld 米", (long)record.meters];
        self.secondaryAmtLbl.text = [NSString stringWithFormat:@"%+ld 分", (long)record.delta];
        self.secondaryAmtLbl.hidden = NO;
    } else {
        self.primaryAmtLbl.text = [NSString stringWithFormat:@"%+ld 分", (long)record.delta];
        self.secondaryAmtLbl.hidden = YES;
    }
    self.primaryAmtLbl.textColor = record.reversed
        ? UIColor.tertiaryLabelColor
        : ((record.meters > 0 || (record.meters == 0 && record.delta > 0)) ? WXUIAccent()
           : ((record.meters < 0 || record.delta < 0) ? WXUIDangerColor() : UIColor.labelColor));
    self.revPill.hidden = !record.reversed;
    self.selectionStyle = (!record.reversed && !record.fromCloud && record.recordID.length)
        ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
}
@end

/// 5. 跟进历史轻时间轴行
@interface WXCustomerTimelineCell : UITableViewCell
@property (nonatomic, strong) UIView *topLine;
@property (nonatomic, strong) UIView *bottomLine;
@property (nonatomic, strong) UIView *dotView;
@property (nonatomic, strong) UIView *resultPill;
@property (nonatomic, strong) UILabel *resultLbl;
@property (nonatomic, strong) UILabel *dateLbl;
@property (nonatomic, strong) UILabel *noteLbl;
- (void)configureResult:(NSString *)result stamp:(NSString *)stamp note:(NSString *)note
                isFirst:(BOOL)isFirst isLast:(BOOL)isLast isEmpty:(BOOL)isEmpty;
@end

@implementation WXCustomerTimelineCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.accessoryType = UITableViewCellAccessoryNone;

        UIView *rail = [UIView new];
        rail.translatesAutoresizingMaskIntoConstraints = NO;
        [rail.widthAnchor constraintEqualToConstant:16.0].active = YES;

        _topLine = [UIView new];
        _topLine.translatesAutoresizingMaskIntoConstraints = NO;
        _topLine.backgroundColor = WXUISeparator();
        _bottomLine = [UIView new];
        _bottomLine.translatesAutoresizingMaskIntoConstraints = NO;
        _bottomLine.backgroundColor = WXUISeparator();

        _dotView = [UIView new];
        _dotView.translatesAutoresizingMaskIntoConstraints = NO;
        _dotView.layer.cornerRadius = 4.5;
        [rail addSubview:_topLine];
        [rail addSubview:_bottomLine];
        [rail addSubview:_dotView];

        UILabel *rLbl = nil;
        _resultPill = WXUIStatusPill(@"已跟进", nil, WXUIAccent(), WXUIAccentSurface(), &rLbl, NULL);
        _resultLbl = rLbl;
        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        _dateLbl = WXUILabel(@"", UIFontTextStyleCaption1, UIColor.tertiaryLabelColor);
        _dateLbl.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightRegular];
        _dateLbl.numberOfLines = 1;

        UIStackView *topRow = WXUIStack(@[_resultPill, spacer, _dateLbl], UILayoutConstraintAxisHorizontal, 8.0);
        topRow.alignment = UIStackViewAlignmentCenter;

        _noteLbl = WXUILabel(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
        _noteLbl.font = WXUIFont(13.5, UIFontWeightRegular);
        _noteLbl.numberOfLines = 3;

        UIStackView *contentCol = WXUIStack(@[topRow, _noteLbl], UILayoutConstraintAxisVertical, 6.0);
        contentCol.translatesAutoresizingMaskIntoConstraints = NO;

        [self.contentView addSubview:rail];
        [self.contentView addSubview:contentCol];
        [NSLayoutConstraint activateConstraints:@[
            [rail.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [rail.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
            [rail.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],

            [_dotView.centerXAnchor constraintEqualToAnchor:rail.centerXAnchor],
            [_dotView.topAnchor constraintEqualToAnchor:rail.topAnchor constant:18.0],
            [_dotView.widthAnchor constraintEqualToConstant:9.0],
            [_dotView.heightAnchor constraintEqualToConstant:9.0],

            [_topLine.centerXAnchor constraintEqualToAnchor:rail.centerXAnchor],
            [_topLine.widthAnchor constraintEqualToConstant:1.5],
            [_topLine.topAnchor constraintEqualToAnchor:rail.topAnchor],
            [_topLine.bottomAnchor constraintEqualToAnchor:_dotView.topAnchor constant:-3.0],

            [_bottomLine.centerXAnchor constraintEqualToAnchor:rail.centerXAnchor],
            [_bottomLine.widthAnchor constraintEqualToConstant:1.5],
            [_bottomLine.topAnchor constraintEqualToAnchor:_dotView.bottomAnchor constant:3.0],
            [_bottomLine.bottomAnchor constraintEqualToAnchor:rail.bottomAnchor],

            [contentCol.leadingAnchor constraintEqualToAnchor:rail.trailingAnchor constant:10.0],
            [contentCol.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
            [contentCol.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11.0],
            [contentCol.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11.0],
        ]];
    }
    return self;
}

- (void)configureResult:(NSString *)result stamp:(NSString *)stamp note:(NSString *)note
                isFirst:(BOOL)isFirst isLast:(BOOL)isLast isEmpty:(BOOL)isEmpty {
    if (isEmpty) {
        self.topLine.hidden = YES;
        self.bottomLine.hidden = YES;
        self.dotView.backgroundColor = WXUISeparator();
        self.resultLbl.text = @"暂无跟进";
        self.resultLbl.textColor = UIColor.secondaryLabelColor;
        self.resultPill.backgroundColor = WXUISecondarySurface();
        self.dateLbl.text = @"";
        self.noteLbl.text = @"联系客户后，在「写跟进」里记录结果会自动归档到这里";
        self.noteLbl.hidden = NO;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        return;
    }
    self.topLine.hidden = isFirst;
    self.bottomLine.hidden = isLast;
    UIColor *accent = isFirst ? WXUIAccent() : UIColor.secondaryLabelColor;
    self.dotView.backgroundColor = isFirst ? WXUIAccent() : UIColor.tertiaryLabelColor;
    self.resultLbl.text = result.length ? result : @"已跟进";
    self.resultLbl.textColor = accent;
    self.resultPill.backgroundColor = isFirst ? WXUIAccentSurface() : WXUISecondarySurface();
    NSString *shortStamp = stamp ?: @"";
    if (shortStamp.length >= 16) shortStamp = [shortStamp substringWithRange:NSMakeRange(5, 11)];
    self.dateLbl.text = shortStamp;
    self.noteLbl.text = note.length ? note : @"无备注 · 点按可补充或修改";
    self.noteLbl.textColor = note.length ? UIColor.labelColor : UIColor.tertiaryLabelColor;
    self.noteLbl.hidden = NO;
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
}
@end

/// 6. 运费补贴迷你账户汇总卡（可用余额 + 有效期胶囊 + 3 列累计汇总条）
@interface WXCustomerFreightSummaryCell : UITableViewCell
@property (nonatomic, strong) UILabel *balanceLbl;
@property (nonatomic, strong) UIView *expiryPill;
@property (nonatomic, strong) UILabel *expiryLbl;
@property (nonatomic, strong) UILabel *grantedLbl;
@property (nonatomic, strong) UILabel *usedLbl;
@property (nonatomic, strong) UILabel *expiredLbl;
- (void)configureAccount:(NSDictionary *)account;
@end

@implementation WXCustomerFreightSummaryCell
static UIView *WXFreightMiniCol(NSString *cap, UILabel **outVal) {
    UILabel *c = [UILabel new];
    c.text = cap;
    c.font = WXUIFont(11.0, UIFontWeightMedium);
    c.textColor = UIColor.secondaryLabelColor;
    c.textAlignment = NSTextAlignmentCenter;

    UILabel *v = [UILabel new];
    v.font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightSemibold];
    v.textColor = UIColor.labelColor;
    v.textAlignment = NSTextAlignmentCenter;
    v.numberOfLines = 1;
    v.adjustsFontSizeToFitWidth = YES;
    v.minimumScaleFactor = 0.72;
    if (outVal) *outVal = v;
    return WXUIStack(@[c, v], UILayoutConstraintAxisVertical, 2.5);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.accessoryType = UITableViewCellAccessoryNone;

        UILabel *cap = WXUILabel(@"可用补贴余额", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
        cap.font = WXUIFont(13.0, UIFontWeightMedium);
        UILabel *eLbl = nil;
        _expiryPill = WXUIStatusPill(@"暂无可用补贴", nil, UIColor.secondaryLabelColor, WXUISecondarySurface(), &eLbl, NULL);
        _expiryLbl = eLbl;
        UIStackView *leftCol = WXUIStack(@[cap, _expiryPill], UILayoutConstraintAxisVertical, 5.0);
        leftCol.alignment = UIStackViewAlignmentLeading;

        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        _balanceLbl = [UILabel new];
        _balanceLbl.font = [UIFont monospacedDigitSystemFontOfSize:24.0 weight:UIFontWeightBold];
        _balanceLbl.textColor = WXUIAccent();
        _balanceLbl.textAlignment = NSTextAlignmentRight;
        _balanceLbl.numberOfLines = 1;
        _balanceLbl.adjustsFontSizeToFitWidth = YES;
        _balanceLbl.minimumScaleFactor = 0.72;

        UIStackView *topRow = WXUIStack(@[leftCol, spacer, _balanceLbl], UILayoutConstraintAxisHorizontal, 8.0);
        topRow.alignment = UIStackViewAlignmentCenter;

        UILabel *g = nil, *u = nil, *e = nil;
        UIStackView *stripRow = WXUIStack(@[
            WXFreightMiniCol(@"累计发放", &g),
            WXFreightMiniCol(@"已使用", &u),
            WXFreightMiniCol(@"已过期", &e)
        ], UILayoutConstraintAxisHorizontal, 6.0);
        stripRow.distribution = UIStackViewDistributionFillEqually;
        _grantedLbl = g; _usedLbl = u; _expiredLbl = e;

        UIView *strip = [UIView new];
        strip.backgroundColor = WXUISecondarySurface();
        strip.layer.cornerCurve = kCACornerCurveContinuous;
        strip.layer.cornerRadius = 12.0;
        stripRow.translatesAutoresizingMaskIntoConstraints = NO;
        [strip addSubview:stripRow];
        [NSLayoutConstraint activateConstraints:@[
            [stripRow.leadingAnchor constraintEqualToAnchor:strip.leadingAnchor constant:8.0],
            [stripRow.trailingAnchor constraintEqualToAnchor:strip.trailingAnchor constant:-8.0],
            [stripRow.topAnchor constraintEqualToAnchor:strip.topAnchor constant:8.0],
            [stripRow.bottomAnchor constraintEqualToAnchor:strip.bottomAnchor constant:-8.0],
        ]];

        UIStackView *outer = WXUIStack(@[topRow, strip], UILayoutConstraintAxisVertical, 12.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:outer];
        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [outer.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
            [outer.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13.0],
            [outer.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13.0],
        ]];
    }
    return self;
}

- (void)configureAccount:(NSDictionary *)account {
    if (!account.count) {
        self.balanceLbl.text = @"—";
        self.balanceLbl.textColor = UIColor.secondaryLabelColor;
        self.expiryLbl.text = @"暂无法读取";
        self.grantedLbl.text = @"—";
        self.usedLbl.text = @"—";
        self.expiredLbl.text = @"—";
        self.accessibilityLabel = @"暂时无法读取运费账户";
        return;
    }
    NSInteger balCents = [account[@"balance"] integerValue];
    NSString *balYuan = [WXFreightStore amountFromCents:balCents];
    self.balanceLbl.text = [@"¥" stringByAppendingString:balYuan];
    self.balanceLbl.textColor = balCents > 0 ? WXUIAccent() : UIColor.labelColor;
    NSString *expStr = [WXFreightStore expirationSummaryForAccount:account];
    self.expiryLbl.text = expStr;
    BOOL hasBal = balCents > 0;
    self.expiryLbl.textColor = hasBal ? WXUIAccent() : UIColor.secondaryLabelColor;
    self.expiryPill.backgroundColor = hasBal ? WXUIAccentSurface() : WXUISecondarySurface();
    self.grantedLbl.text = [@"¥" stringByAppendingString:[WXFreightStore amountFromCents:[account[@"granted"] integerValue]]];
    self.usedLbl.text    = [@"¥" stringByAppendingString:[WXFreightStore amountFromCents:[account[@"used"] integerValue]]];
    self.expiredLbl.text = [@"¥" stringByAppendingString:[WXFreightStore amountFromCents:[account[@"expired"] integerValue]]];
    self.accessibilityLabel = [NSString stringWithFormat:@"运费补贴余额 %@ 元", balYuan];
}
@end

/// 7. 运费快捷操作行（左：账户明细与流水；右：发放 / 扣除 快捷胶囊按钮）
@interface WXCustomerFreightActionCell : UITableViewCell
@property (nonatomic, copy) void (^onQuickGrant)(void);
@property (nonatomic, copy) void (^onQuickDebit)(void);
@end

@implementation WXCustomerFreightActionCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        self.accessoryType = UITableViewCellAccessoryNone;

        UIView *icon = WXUIIconBadgeView(@"truck.box.fill", WXUIAccent(), 32.0);
        UILabel *title = WXUILabel(@"账户与流水", UIFontTextStyleBody, UIColor.labelColor);
        title.font = WXUIFont(15.0, UIFontWeightMedium);
        UIView *spacer = [UIView new];
        [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        UIButton *grantBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [grantBtn setTitle:@"发放" forState:UIControlStateNormal];
        [grantBtn setTitleColor:WXUIAccent() forState:UIControlStateNormal];
        grantBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
        grantBtn.backgroundColor = WXUIAccentSurface();
        grantBtn.layer.cornerCurve = kCACornerCurveContinuous;
        grantBtn.layer.cornerRadius = 14.0;
        grantBtn.contentEdgeInsets = UIEdgeInsetsMake(6, 12, 6, 12);
        [grantBtn addTarget:self action:@selector(tapGrant) forControlEvents:UIControlEventTouchUpInside];

        UIButton *debitBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [debitBtn setTitle:@"扣除" forState:UIControlStateNormal];
        [debitBtn setTitleColor:WXUIWarningColor() forState:UIControlStateNormal];
        debitBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
        debitBtn.backgroundColor = [WXUIWarningColor() colorWithAlphaComponent:0.13];
        debitBtn.layer.cornerCurve = kCACornerCurveContinuous;
        debitBtn.layer.cornerRadius = 14.0;
        debitBtn.contentEdgeInsets = UIEdgeInsetsMake(6, 12, 6, 12);
        [debitBtn addTarget:self action:@selector(tapDebit) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *chev = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 12.0, UIImageSymbolWeightSemibold)];
        chev.tintColor = UIColor.tertiaryLabelColor;
        [chev.widthAnchor constraintEqualToConstant:9.0].active = YES;

        UIStackView *row = WXUIStack(@[icon, title, spacer, grantBtn, debitBtn, chev], UILayoutConstraintAxisHorizontal, 8.0);
        row.alignment = UIStackViewAlignmentCenter;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [row.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14.0],
            [row.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:9.0],
            [row.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-9.0],
            [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
        ]];
    }
    return self;
}
- (void)tapGrant { if (self.onQuickGrant) self.onQuickGrant(); }
- (void)tapDebit { if (self.onQuickDebit) self.onQuickDebit(); }
@end


/// 合并目标客户搜索选择器（解决客户数多时系统 ActionSheet 过长的问题）
@interface WXMergeTargetPickerVC : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) NSString *sourceWxid;
@property (nonatomic, copy) NSArray<NSString *> *allTargets;
@property (nonatomic, copy) NSArray<NSString *> *filteredTargets;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, copy) void (^onSelectTarget)(NSString *targetWxid);
@end

@implementation WXMergeTargetPickerVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"选择合并目标客户";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 58.0;
    self.filteredTargets = self.allTargets ?: @[];
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索客户名、手机号或识别码";
    self.searchController.searchBar.tintColor = WXUIAccent();
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (!q.length) {
        self.filteredTargets = self.allTargets ?: @[];
        [self.tableView reloadData];
        return;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSMutableArray *res = [NSMutableArray array];
    for (NSString *w in self.allTargets) {
        NSString *alias = [store aliasForWxid:w] ?: @"";
        NSString *phone = [store shippingForWxid:w][@"phone"] ?: @"";
        if ([alias localizedCaseInsensitiveContainsString:q] ||
            [w localizedCaseInsensitiveContainsString:q] ||
            [phone localizedCaseInsensitiveContainsString:q]) {
            [res addObject:w];
        }
    }
    self.filteredTargets = res;
    [self.tableView reloadData];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"源客户的积分、米数、流水、标签和运费余额将全部并入所选目标客户，合并前自动备份。";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredTargets.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"merge-target"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"merge-target"];
    WXUIStyleCell(cell);
    NSString *w = self.filteredTargets[(NSUInteger)indexPath.row];
    WXPointsStore *store = [WXPointsStore sharedStore];
    cell.textLabel.text = [store aliasForWxid:w] ?: w;
    cell.textLabel.font = WXUIFont(15.5, UIFontWeightSemibold);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"累计 %ld 米 · %ld 积分",
        (long)[store metersForWxid:w], (long)[store pointsForWxid:w]];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *target = self.filteredTargets[(NSUInteger)indexPath.row];
    void (^cb)(NSString *) = self.onSelectTarget;
    [self.navigationController popViewControllerAnimated:YES];
    if (cb) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            cb(target);
        });
    }
}
@end

@interface WXMemberCustomerVC ()
@property (nonatomic, copy) NSString *wxid;
@property (nonatomic, copy) NSArray<NSArray<NSArray<NSString *> *> *> *sections;
@property (nonatomic, copy) NSDictionary *cachedFreightAccount;
@property (nonatomic, copy) NSArray<WXPointsRecord *> *cachedLedgerRecords;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *cachedShippingInfo;
@property (nonatomic, copy) NSString *cachedTagsText;
@property (nonatomic, assign) BOOL hasAppeared;
@property (nonatomic, assign) BOOL ledgerExpanded;
@property (nonatomic, weak) UILabel *monthRankLabel;
@property (nonatomic, weak) WXUIBentoMetricView *monthMetricView;
@property (nonatomic, weak) UILabel *monthMetersLabel;
@property (nonatomic, weak) UILabel *monthMetersTitleLabel;
@property (nonatomic, assign) NSInteger localMonthMeters;
@property (nonatomic, copy) NSString *rankRequestWxid;
@property (nonatomic, strong) NSTimer *monthRankTimer;
@property (nonatomic, assign) CGFloat fittedHeaderWidth;
@property (nonatomic, assign) BOOL reloadQueued;
@end

@implementation WXMemberCustomerVC

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width > 0 && fabs(width - self.fittedHeaderWidth) > 0.5) {
        self.fittedHeaderWidth = width;
        WXUIFitTableHeader(self.tableView);
    }
}

- (instancetype)initWithWxid:(NSString *)wxid {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) _wxid = [wxid copy];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.rightBarButtonItem = [WXUIGlassButton barButtonItemWithSymbol:@"ellipsis"
        title:@"客户操作" accessibilityIdentifier:@"customer-more-actions" target:self action:@selector(showCustomerMoreMenu)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 58, 0, 16);
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 16;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXRepFollowChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:@"WXMemberLevelsDidChange" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXPointsDidPullCloudNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXFreightDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WeChatPointsDataFileDidUpdateNotification object:nil];
    [self reloadCustomer];
}

- (void)showCustomerMoreMenu {
    NSString *alias = [WXPointsStore.sharedStore aliasForWxid:self.wxid] ?: @"客户";
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:alias
        message:@"客户档案管理与高危操作" preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"修改备注名" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf editCustomerAlias];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制识别码（wxid）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = weakSelf.wxid ?: @"";
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"合并到其他客户…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf pickMergeTargetCustomer];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"删除该客户…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf confirmDeleteCurrentCustomer];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)editCustomerAlias {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *cur = [store aliasForWxid:self.wxid] ?: @"";
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"修改客户备注名"
        message:@"留空保存将恢复为微信默认称呼。" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = cur;
        tf.placeholder = @"输入备注名";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *val = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        [store setAlias:val forWxid:weakSelf.wxid];
        [weakSelf reloadCustomer];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickMergeTargetCustomer {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSArray<NSString *> *all = [store allWxidsSortedByPoints] ?: @[];
    NSMutableArray<NSString *> *targets = [NSMutableArray array];
    for (NSString *w in all) if (![w isEqualToString:self.wxid]) [targets addObject:w];
    if (!targets.count) {
        UIAlertController *tip = [WXMemberUI alertControllerWithTitle:@"无法合并" message:@"当前没有其他可合并的客户。" preferredStyle:UIAlertControllerStyleAlert];
        [tip addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:tip animated:YES completion:nil];
        return;
    }
    WXMergeTargetPickerVC *picker = [[WXMergeTargetPickerVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    picker.sourceWxid = self.wxid;
    picker.allTargets = targets;
    __weak typeof(self) weakSelf = self;
    picker.onSelectTarget = ^(NSString *targetWxid) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !targetWxid.length) return;
        NSString *srcName = [store aliasForWxid:self.wxid] ?: self.wxid;
        NSString *dstName = [store aliasForWxid:targetWxid] ?: targetWxid;
        WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:@"确认合并客户"
            message:[NSString stringWithFormat:@"源客户：%@\n目标客户：%@\n说明：合并后源客户将被删除，积分、米数、流水与运费余额全部归入目标客户。", srcName, dstName]
            confirmTitle:@"确认合并"
            cancelTitle:@"取消"
            destructive:YES
            onConfirm:^{
                void (^doMerge)(void) = ^{
                    if ([store mergeWxid:self.wxid intoWxid:targetWxid]) {
                        self.wxid = targetWxid;
                        [self reloadCustomer];
                        [WXMemberUI showToast:@"本机客户和运费余额已合并，请查看商城同步状态"];
                    } else {
                        [WXMemberUI showToast:@"合并未完成，请检查本机账本和存储状态"];
                    }
                };
                if ([WXAppLock shared].isPasswordSet) {
                    [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL ok) {
                        if (ok) dispatch_async(dispatch_get_main_queue(), doMerge);
                    }];
                } else doMerge();
            }];
        [self presentViewController:confirm animated:YES completion:nil];
    };
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)confirmDeleteCurrentCustomer {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *name = [store aliasForWxid:self.wxid] ?: self.wxid;
    NSString *msg = [NSString stringWithFormat:@"客户：%@\n累计采购：%ld 米\n当前积分：%ld 分\n说明：删除前会自动备份，可在备份管理中恢复。",
        name, (long)[store metersForWxid:self.wxid], (long)[store pointsForWxid:self.wxid]];
    __weak typeof(self) weakSelf = self;
    WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:@"删除该客户？"
        message:msg
        confirmTitle:@"确认删除"
        cancelTitle:@"取消"
        destructive:YES
        onConfirm:^{
            void (^doDelete)(void) = ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                if ([store deleteWxid:self.wxid]) {
                    [WXMemberUI showToast:@"客户已删除（已自动备份）"];
                    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
                        [self.navigationController popViewControllerAnimated:YES];
                    } else if (self.navigationController && self.navigationController.presentingViewController) {
                        [self.navigationController dismissViewControllerAnimated:YES completion:nil];
                    } else if (self.presentingViewController) {
                        [self dismissViewControllerAnimated:YES completion:nil];
                    }
                }
            };
            if ([WXAppLock shared].isPasswordSet) {
                [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL ok) {
                    if (ok) dispatch_async(dispatch_get_main_queue(), doDelete);
                }];
            } else doDelete();
        }];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.hasAppeared) [self reloadCustomer];
    self.hasAppeared = YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:20.0 completion:nil];
    [self.monthRankTimer invalidate];
    self.monthRankTimer = [NSTimer scheduledTimerWithTimeInterval:20.0 repeats:YES block:^(NSTimer *timer) {
        [weakSelf refreshCloudMonthRank];
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.monthRankTimer invalidate];
    self.monthRankTimer = nil;
}

- (void)dealloc {
    [_monthRankTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)refreshCloudMonthRank {
    WXSyncService *sync = [WXSyncService sharedService];
    if (![sync hasRepKey] || !self.wxid.length) return;
    NSString *wxid = [self.wxid copy];
    if ([self.rankRequestWxid isEqualToString:wxid]) return;
    self.rankRequestWxid = wxid;

    __weak typeof(self) weakSelf = self;
    [sync fetchCustomerMonthRankForWxid:wxid completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || ![self.rankRequestWxid isEqualToString:wxid]) return;
        self.rankRequestWxid = nil;
        if (![self.wxid isEqualToString:wxid]) return;

        NSNumber *rank = result[@"rank"];
        NSNumber *meters = result[@"month_meters"];
        if (error || ![rank isKindOfClass:[NSNumber class]] || ![meters isKindOfClass:[NSNumber class]]) {
            self.monthRankLabel.text = @"商城月榜暂不可用";
            NSString *localVal = [NSNumberFormatter localizedStringFromNumber:@(self.localMonthMeters) numberStyle:NSNumberFormatterDecimalStyle] ?: @"0";
            if (self.monthMetricView) {
                self.monthMetricView.titleLabel.text = @"本月净采购";
                [self.monthMetricView setValue:localVal unit:@"米" accentColor:UIColor.labelColor fontSize:20.0];
            } else {
                self.monthMetersLabel.attributedText = [WXMemberUI attributedMetricValue:localVal unit:@"米" baseSize:20.0 textColor:UIColor.labelColor unitColor:UIColor.secondaryLabelColor];
                self.monthMetersTitleLabel.text = @"本月净采购";
            }
            return;
        }

        self.monthRankLabel.text = rank.integerValue > 0
            ? [NSString stringWithFormat:@"月榜第 %ld 名", (long)rank.integerValue]
            : @"本月未上榜";
        NSString *cloudVal = [NSNumberFormatter localizedStringFromNumber:meters numberStyle:NSNumberFormatterDecimalStyle] ?: @"0";
        if (self.monthMetricView) {
            self.monthMetricView.titleLabel.text = @"云端本月净采";
            [self.monthMetricView setValue:cloudVal unit:@"米" accentColor:UIColor.labelColor fontSize:20.0];
        } else {
            self.monthMetersLabel.attributedText = [WXMemberUI attributedMetricValue:cloudVal unit:@"米" baseSize:20.0 textColor:UIColor.labelColor unitColor:UIColor.secondaryLabelColor];
            self.monthMetersTitleLabel.text = @"云端本月净采";
        }
    }];
}

- (UIButton *)quickActionButtonWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    WXUIStyleCard(btn, nil);
    btn.layer.cornerRadius = 16.0;
    btn.tintColor = tint ?: WXUIAccent();
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn.heightAnchor constraintGreaterThanOrEqualToConstant:68].active = YES;

    UIView *iv = WXUIIconBadgeView(symbol, tint ?: WXUIAccent(), 34.0);

    UILabel *lb = [UILabel new];
    lb.text = title;
    lb.font = WXUIFont(12.5, UIFontWeightSemibold);
    lb.adjustsFontForContentSizeCategory = YES;
    lb.numberOfLines = 2;
    lb.lineBreakMode = NSLineBreakByWordWrapping;
    lb.textColor = [UIColor labelColor];
    lb.textAlignment = NSTextAlignmentCenter;
    lb.userInteractionEnabled = NO;

    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[iv, lb]];
    col.axis = UILayoutConstraintAxisVertical;
    col.alignment = UIStackViewAlignmentCenter;
    col.spacing = 6;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    col.userInteractionEnabled = NO;
    [btn addSubview:col];
    [NSLayoutConstraint activateConstraints:@[
        [col.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
        [col.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [col.leadingAnchor constraintGreaterThanOrEqualToAnchor:btn.leadingAnchor constant:6],
        [col.trailingAnchor constraintLessThanOrEqualToAnchor:btn.trailingAnchor constant:-6],
        [col.topAnchor constraintGreaterThanOrEqualToAnchor:btn.topAnchor constant:10],
        [col.bottomAnchor constraintLessThanOrEqualToAnchor:btn.bottomAnchor constant:-10],
    ]];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)updateHeaderWithLevel:(NSString *)level points:(NSInteger)points meters:(NSInteger)meters
                  redemptions:(NSUInteger)redemptions referrals:(NSUInteger)referrals
                     customer:(WXRepCustomer *)repCustomer freight:(NSDictionary *)freight {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0) width = CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat inset = WXUIAdaptivePageInset(width);
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 1)];

    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *customerName = [store aliasForWxid:self.wxid] ?: @"会员客户";
    NSString *prov = [store provinceForWxid:self.wxid] ?: @"";
    NSString *city = [store cityForWxid:self.wxid] ?: @"";
    NSString *region = (prov.length && city.length) ? [NSString stringWithFormat:@"%@ · %@", prov, city] : (prov.length ? prov : city);

    NSArray<WXPointsRecord *> *allRecs = [store recordsForWxid:self.wxid limit:500];
    NSInteger orderCount = 0;
    NSInteger orderMetersSum = 0;
    for (WXPointsRecord *rec in allRecs) {
        if (rec.reversed) continue;
        if (rec.meters > 0) {
            orderCount++;
            orderMetersSum += rec.meters;
        }
    }
    NSDictionary<NSString *, NSNumber *> *mBreak = [store monthlyMeterBreakdownForDate:[NSDate date]][self.wxid];
    NSInteger monthPurchase = [mBreak[@"purchase"] integerValue];
    NSInteger monthReturn = [mBreak[@"return"] integerValue];
    NSInteger monthMeters = [mBreak[@"net"] integerValue];
    NSInteger avgOrder = orderCount > 0 ? (NSInteger)llround((double)orderMetersSum / (double)orderCount) : 0;
    self.localMonthMeters = monthMeters;
    NSString *rankText = [[WXSyncService sharedService] hasRepKey] ? @"正在查月榜" : @"月榜未连接";

    // 1. 客户身份摘要卡片（03 顶部：头像徽章 + 客户名 + 等级胶囊 + 地区 + 云端月榜 + 升级进度）
    UILabel *avatarLabel = [UILabel new];
    avatarLabel.translatesAutoresizingMaskIntoConstraints = NO;
    avatarLabel.text = WXUIFirstCharacter(customerName, @"会");
    avatarLabel.font = WXUIFont(20.0, UIFontWeightBold);
    avatarLabel.textColor = WXUIAccent();
    avatarLabel.backgroundColor = WXUIAccentSurface();
    avatarLabel.textAlignment = NSTextAlignmentCenter;
    avatarLabel.layer.cornerRadius = 24.0;
    avatarLabel.clipsToBounds = YES;
    [avatarLabel.widthAnchor constraintEqualToConstant:48.0].active = YES;
    [avatarLabel.heightAnchor constraintEqualToConstant:48.0].active = YES;

    UILabel *nameHeading = WXUILabel(customerName, UIFontTextStyleTitle3, UIColor.labelColor);
    nameHeading.font = WXUIFont(20.0, UIFontWeightBold);

    UIView *tierPill = WXUIStatusPill(level ?: @"普通会员", nil, WXUIHonor(), [WXUIHonor() colorWithAlphaComponent:0.14], NULL, NULL);
    UILabel *rankLbl = nil;
    UIView *rankPill = WXUIStatusPill(rankText, nil, WXUIAccent(), WXUIAccentSurface(), &rankLbl, NULL);
    rankLbl.accessibilityIdentifier = @"customer-cloud-month-rank";
    self.monthRankLabel = rankLbl;

    UILabel *regionLbl = WXUILabel(region.length ? region : [NSString stringWithFormat:@"兑换 %lu 次 · 推荐 %lu 人",
        (unsigned long)redemptions, (unsigned long)referrals], UIFontTextStyleFootnote, UIColor.secondaryLabelColor);

    BOOL largeText = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    UIStackView *pillsRow = WXUIStack(@[tierPill, rankPill],
        largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal, 8.0);
    pillsRow.alignment = largeText ? UIStackViewAlignmentLeading : UIStackViewAlignmentCenter;

    UIStackView *idDetails = WXUIStack(@[nameHeading, regionLbl, pillsRow], UILayoutConstraintAxisVertical, 6.0);
    idDetails.alignment = UIStackViewAlignmentLeading;
    [idDetails setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *quickRecordBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [quickRecordBtn setTitle:@"记一笔" forState:UIControlStateNormal];
    [quickRecordBtn setImage:WXUISymbol(@"plus.circle.fill", 13.5, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
    quickRecordBtn.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 4);
    quickRecordBtn.tintColor = UIColor.whiteColor;
    [quickRecordBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    quickRecordBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
    quickRecordBtn.backgroundColor = WXUIDeepGreen();
    quickRecordBtn.layer.cornerCurve = kCACornerCurveContinuous;
    quickRecordBtn.layer.cornerRadius = 15.0;
    quickRecordBtn.contentEdgeInsets = UIEdgeInsetsMake(7, 11, 7, 11);
    [quickRecordBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [quickRecordBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [quickRecordBtn addTarget:self action:@selector(openQuickRecordDrawer) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *identityTop = WXUIStack(@[avatarLabel, idDetails, quickRecordBtn], UILayoutConstraintAxisHorizontal, 12.0);
    identityTop.alignment = UIStackViewAlignmentCenter;

    WXSettings *cfg = [WXSettings shared];
    NSDictionary *curLv = [cfg levelForMeters:meters];
    NSDictionary *nextLv = [cfg nextLevelForMeters:meters];
    float progress = 1.0f;
    NSString *progressText = @"已达最高会员等级";
    if (nextLv) {
        NSInteger curMin = [curLv[@"min"] integerValue];
        NSInteger nextMin = [nextLv[@"min"] integerValue];
        NSInteger span = MAX(1, nextMin - curMin);
        NSInteger gap = MAX(0, nextMin - meters);
        progress = (float)MIN(1.0, MAX(0.0, (double)(meters - curMin) / (double)span));
        progressText = [NSString stringWithFormat:@"还差 %ld 米升至「%@」", (long)gap, nextLv[@"name"] ?: @"下一等级"];
    }
    NSString *benefitText = [curLv[@"benefit"] isKindOfClass:[NSString class]] ? curLv[@"benefit"] : @"";
    UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    bar.progress = progress;
    bar.progressTintColor = WXUIAccent();
    bar.trackTintColor = WXUISecondarySurface();
    bar.layer.cornerRadius = 3;
    bar.clipsToBounds = YES;
    [bar.heightAnchor constraintEqualToConstant:6].active = YES;

    UILabel *progLabel = WXUILabel(progressText, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    progLabel.numberOfLines = largeText ? 0 : 1;
    progLabel.adjustsFontSizeToFitWidth = !largeText;
    progLabel.minimumScaleFactor = 0.78;
    progLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [progLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [progLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *benLabel = WXUILabel(benefitText, UIFontTextStyleCaption1, WXUIAccent());
    benLabel.numberOfLines = largeText ? 0 : 1;
    benLabel.adjustsFontSizeToFitWidth = !largeText;
    benLabel.minimumScaleFactor = 0.80;
    benLabel.textAlignment = largeText ? NSTextAlignmentLeft : NSTextAlignmentRight;
    [benLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [benLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *progFoot = WXUIStack(benefitText.length ? @[progLabel, benLabel] : @[progLabel],
        largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal, 8.0);
    UIStackView *progBox = WXUIStack(@[bar, progFoot], UILayoutConstraintAxisVertical, 6.0);

    UIView *identityCard = WXUICardWithContent(WXUIStack(@[identityTop, progBox], UILayoutConstraintAxisVertical, 14.0), nil, 16.0);

    // 2. 核心账户 3 列等权 Bento 卡（当前积分 / 累计采购 / 运费余额 + 有效期限）
    WXUIBentoMetricView *pointsMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"当前积分" symbol:@"star.fill" tint:WXUIHonor()];
    WXUIBentoMetricView *metersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *freightMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"运费余额" symbol:@"truck.box.fill" tint:WXUIBlueColor()];
    NSNumberFormatter *decFmt = [NSNumberFormatter new];
    decFmt.numberStyle = NSNumberFormatterDecimalStyle;
    [pointsMetric setValue:[decFmt stringFromNumber:@(MAX(0,points))] ?: @"0" unit:@"分" accentColor:UIColor.labelColor fontSize:22.0];
    [metersMetric setValue:[decFmt stringFromNumber:@(meters)] ?: @"0" unit:@"米" accentColor:UIColor.labelColor fontSize:22.0];
    if (freight.count) {
        [freightMetric setValue:[WXFreightStore amountFromCents:[freight[@"balance"] integerValue]]
                           unit:@"元" accentColor:UIColor.labelColor fontSize:22.0];
    } else {
        [freightMetric setValue:@"暂不可读" unit:@"" accentColor:UIColor.secondaryLabelColor fontSize:16.0];
    }
    freightMetric.valueLabel.accessibilityIdentifier = @"customer-header-freight-balance";

    WXUIBentoGridCard *coreBentoCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[pointsMetric, metersMetric, freightMetric] title:nil];
    UILabel *freightExpiry = WXUILabel([@"有效期限：" stringByAppendingString:
        [WXFreightStore expirationSummaryForAccount:freight]], UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    freightExpiry.accessibilityIdentifier = @"customer-header-freight-expiry";
    if (points < 0) {
        UILabel *debt = WXUILabel(WXOrderPointsDebtText(points), UIFontTextStyleCaption1, WXUIDangerColor());
        [coreBentoCard setFooterView:WXUIStack(@[debt,freightExpiry], UILayoutConstraintAxisVertical, 3)];
    } else [coreBentoCard setFooterView:freightExpiry];

    // 3. 本月与节奏 3 列等权 Bento 卡（短单位保大字对齐，明细放页脚）
    WXUIBentoMetricView *monthMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"本月净采购" symbol:@"calendar" tint:WXUIAccent()];
    [monthMetric setValue:[decFmt stringFromNumber:@(monthMeters)] ?: @"0" unit:@"米" accentColor:UIColor.labelColor fontSize:20.0];
    self.monthMetricView = monthMetric;
    self.monthMetersLabel = monthMetric.valueLabel;
    self.monthMetersTitleLabel = monthMetric.titleLabel;

    WXUIBentoMetricView *ordersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"采购单数" symbol:@"list.bullet.rectangle" tint:WXUIBlueColor()];
    if (orderCount > 0) {
        [ordersMetric setValue:[NSString stringWithFormat:@"%ld", (long)orderCount]
                          unit:@"单" accentColor:UIColor.labelColor fontSize:20.0];
    } else {
        [ordersMetric setValue:@"暂无" unit:@"" accentColor:UIColor.secondaryLabelColor fontSize:18.0];
    }

    WXUIBentoMetricView *lastMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"距上次采购" symbol:@"clock" tint:WXUIWarningColor()];
    if (repCustomer && repCustomer.lastPurchase) {
        NSString *dayNum = repCustomer.daysSince == 0 ? @"今天" : [NSString stringWithFormat:@"%ld", (long)repCustomer.daysSince];
        NSString *dayUnit = repCustomer.daysSince == 0 ? @"" : @"天前";
        [lastMetric setValue:dayNum unit:dayUnit accentColor:UIColor.labelColor fontSize:20.0];
    } else {
        [lastMetric setValue:@"暂无" unit:@"" accentColor:UIColor.secondaryLabelColor fontSize:18.0];
    }

    WXUIBentoGridCard *rhythmCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[monthMetric, ordersMetric, lastMetric] title:nil];
    NSMutableArray<NSString *> *rhythmNotes = [NSMutableArray array];
    if (monthPurchase > 0 || monthReturn > 0) {
        [rhythmNotes addObject:[NSString stringWithFormat:@"本月采 %ld 米 · 退 %ld 米", (long)monthPurchase, (long)monthReturn]];
    }
    if (avgOrder > 0) {
        [rhythmNotes addObject:[NSString stringWithFormat:@"均单 %ld 米", (long)avgOrder]];
    }
    if (repCustomer && repCustomer.cycleTrusted) {
        [rhythmNotes addObject:[NSString stringWithFormat:@"复购周期约 %.0f 天", repCustomer.avgCycleDays]];
    }
    if (rhythmNotes.count > 0) {
        [rhythmCard setFooterView:WXUILabel([rhythmNotes componentsJoinedByString:@" · "], UIFontTextStyleCaption1, UIColor.secondaryLabelColor)];
    }

    // 4. 常用操作 2x2 / 4x1 自适应动作区（4 色语义区分）
    UIButton *b1 = [self quickActionButtonWithTitle:@"写跟进" symbol:@"calendar.badge.clock" tint:WXUIWarningColor() action:@selector(quickFollowUp)];
    UIButton *b2 = [self quickActionButtonWithTitle:@"发专链" symbol:@"link" tint:WXUIAccent() action:@selector(quickMemberLink)];
    UIButton *b3 = [self quickActionButtonWithTitle:@"复制账单" symbol:@"doc.on.doc" tint:WXUIBlueColor() action:@selector(quickCopySummary)];
    UIButton *b4 = [self quickActionButtonWithTitle:@"补认领码" symbol:@"key.fill" tint:WXUIHonor() action:@selector(quickResendClaim)];
    UIView *quickBar;
    if (largeText || width < 360.0) {
        UIStackView *r1 = WXUIStack(@[b1, b2], UILayoutConstraintAxisHorizontal, 10.0);
        r1.distribution = UIStackViewDistributionFillEqually;
        UIStackView *r2 = WXUIStack(@[b3, b4], UILayoutConstraintAxisHorizontal, 10.0);
        r2.distribution = UIStackViewDistributionFillEqually;
        quickBar = WXUIStack(@[r1, r2], UILayoutConstraintAxisVertical, 10.0);
    } else {
        UIStackView *row = WXUIStack(@[b1, b2, b3, b4], UILayoutConstraintAxisHorizontal, 10.0);
        row.distribution = UIStackViewDistributionFillEqually;
        quickBar = row;
    }

    UIStackView *headerStack = WXUIStack(@[identityCard, coreBentoCard, rhythmCard, WXUISectionHeader(@"常用操作"), quickBar],
        UILayoutConstraintAxisVertical, WXUISpacing);
    [headerStack setCustomSpacing:20.0 afterView:rhythmCard];
    headerStack.translatesAutoresizingMaskIntoConstraints = NO;
    [wrapper addSubview:headerStack];

    [NSLayoutConstraint activateConstraints:@[
        [headerStack.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:inset],
        [headerStack.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-inset],
        [headerStack.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:12],
        [headerStack.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-10],
    ]];
    CGRect frame = wrapper.frame;
    CGSize fit = [wrapper systemLayoutSizeFittingSize:CGSizeMake(CGRectGetWidth(frame), UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    frame.size.height = MAX(frame.size.height, ceil(fit.height));
    wrapper.frame = frame;
    self.tableView.tableHeaderView = wrapper;
    self.fittedHeaderWidth = CGRectGetWidth(frame);
}

- (void)openQuickRecordDrawer {
    if (!self.wxid.length) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WXOpenQuickDrawerForWxidNotification"
                                                        object:self
                                                      userInfo:@{@"wxid": self.wxid}];
}

- (void)quickFollowUp {
    if (!self.wxid.length) return;
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *wxid = [store resolvedWxidForWxid:self.wxid];
    WXRepCustomer *customer = [WXRepurchaseEngine customerForWxid:wxid];
    if (!customer && wxid.length) {
        [store flush];
        [WXRepCommon invalidateMainDataCache];
        [WXRepurchaseEngine invalidate];
        customer = [WXRepurchaseEngine customerForWxid:wxid];
    }
    if (!customer && wxid.length) {
        customer = [WXRepCustomer new];
        customer.wxid = wxid;
        customer.name = [store aliasForWxid:wxid];
        customer.state = WXRepStateActive;
        customer.points = [store pointsForWxid:wxid];
        customer.meters = [store metersForWxid:wxid];
    }
    UIViewController *presenter = self.navigationController ?: self;
    if (![WXRepurchaseRouter openComposerForCustomer:customer from:presenter] && !presenter.presentedViewController)
        [self shippingAlert:@"无法打开客户跟进" message:@"请返回客户列表后重试。"];
}
- (void)quickMemberLink {
    if (!self.wxid.length) return;
    [WXUIHelper presentMemberLinkPopupForWxid:self.wxid fromViewController:self];
}
- (void)quickCopySummary {
    if (!self.wxid.length) return;
    NSString *reply = [[WXPointsStore sharedStore] customerQueryReplyForWxid:self.wxid];
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"客户积分查询"
        message:reply preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制查询结果" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *copy) {
        [UIPasteboard generalPasteboard].string = reply;
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)quickResendClaim {
    if (!self.wxid.length) return;
    [WXUIHelper presentClaimCodePopupForWxid:self.wxid regenerate:YES fromViewController:self];
}

- (void)followUpDidChange:(NSNotification *)notification {
    if (self.reloadQueued) return;
    self.reloadQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.reloadQueued = NO;
        if (self.viewIfLoaded.window && self.navigationController.topViewController == self) [self reloadCustomer];
    });
}

- (void)reloadCustomer {
    WXPointsStore *store = [WXPointsStore sharedStore];
    self.wxid = [store resolvedWxidForWxid:self.wxid];
    WXRepCustomer *customer = [WXRepurchaseEngine customerForWxid:self.wxid];
    self.title = [store aliasForWxid:self.wxid];

    NSInteger meters = [store metersForWxid:self.wxid], points = [store pointsForWxid:self.wxid];
    NSString *level = [[WXSettings shared] levelForMeters:meters][@"name"] ?: @"未分级";
    NSUInteger redemptions = [store redemptionCountForWxid:self.wxid];
    NSUInteger referrals = [store referralCountForWxid:self.wxid];
    NSDictionary *freight = [[WXFreightStore shared] summaryForCustomer:self.wxid at:NSDate.date];
    self.cachedFreightAccount = freight;
    [self updateHeaderWithLevel:level points:points meters:meters redemptions:redemptions referrals:referrals customer:customer freight:freight];

    // 会员账本与流水：权限 + 推荐 + 默认折叠的「客户积分流水」入口（点击展开/收起）
    NSMutableArray *ledger = [NSMutableArray array];
    [ledger addObject:@[@"customer-query-permission", @"客户查询权限",
        [store queryAllowedForWxid:self.wxid] ? @"已授权 · 客户可查询自己的积分和等级" : @"未授权 · 点此设置"]];
    [ledger addObject:@[@"customer-referrals", @"推荐伙伴",
        [NSString stringWithFormat:@"累计 %lu 人 · 查看推荐流水", (unsigned long)referrals]]];
    [ledger addObject:@[@"customer-purchases", @"采购记录", [NSString stringWithFormat:@"累计 %ld 米", (long)meters]]];
    [ledger addObject:@[@"customer-points", @"积分账户", points < 0 ? [NSString stringWithFormat:@"可用 0 分 · %@", WXOrderPointsDebtText(points)] :
        [NSString stringWithFormat:@"可用 %ld 分", (long)points]]];

    NSArray<WXPointsRecord *> *records = [store recordsForWxid:self.wxid limit:50];
    self.cachedLedgerRecords = records;
    if (records.count > 0) {
        WXPointsRecord *firstRec = records.firstObject;
        NSString *latestBrief = firstRec.meters != 0
            ? [NSString stringWithFormat:@"最近：%@ %+ld米 / %+ld分", firstRec.date ?: @"", (long)firstRec.meters, (long)firstRec.delta]
            : [NSString stringWithFormat:@"最近：%@ %+ld分", firstRec.date ?: @"", (long)firstRec.delta];
        [ledger addObject:@[@"customer-toggle-ledger",
            self.ledgerExpanded
                ? [NSString stringWithFormat:@"客户积分流水（共 %lu 笔 · 点此收起）", (unsigned long)records.count]
                : [NSString stringWithFormat:@"客户积分流水（共 %lu 笔）", (unsigned long)records.count],
            self.ledgerExpanded
                ? @"点击收起折叠全部明细"
                : [NSString stringWithFormat:@"%@ · 点击展开明细", latestBrief]]];
        if (self.ledgerExpanded) {
            for (WXPointsRecord *record in records) {
                NSString *kind = [record.kind isEqualToString:WXMemberRedemptionKind] ? @"兑换"
                    : (record.meters < 0 ? @"退货" : (record.meters > 0 ? @"采购" : @"积分调整"));
                if (record.fromCloud) {
                    if ([record.kind isEqualToString:WXMemberRedemptionKind]) kind = @"商城兑换";
                    else if ([record.kind isEqualToString:@"reward"]) kind = @"月榜奖励";
                    else if ([record.kind isEqualToString:@"honor"]) kind = @"荣誉奖励";
                    else if ([record.kind isEqualToString:@"admin"]) kind = @"后台调账";
                    else kind = @"云端同步";
                }
                NSString *change = record.meters == 0 ? [NSString stringWithFormat:@"%@ · %+ld 积分", kind, (long)record.delta]
                    : [NSString stringWithFormat:@"%@ · %+ld 米 · %+ld 积分", kind, (long)record.meters, (long)record.delta];
                NSString *detail = record.note.length ? [NSString stringWithFormat:@"%@ · %@", record.date ?: @"", record.note] : record.date;
                if (record.fromCloud && record.cloudRep.length) {
                    detail = [NSString stringWithFormat:@"%@ · 云端(%@)", detail ?: @"", record.cloudRep];
                }
                if (record.referralCount) change = [NSString stringWithFormat:@"推荐 %lu 人 · %+ld 积分",
                    (unsigned long)record.referralCount, (long)record.delta];
                if (record.reversed) change = [change stringByAppendingString:@" · 已撤销"];
                NSString *action = record.recordID.length && !record.reversed && !record.fromCloud
                    ? [@"reverse:" stringByAppendingString:record.recordID] : @"";
                [ledger addObject:@[action, change, detail ?: @""]];
            }
        }
    } else {
        [ledger addObject:@[@"", @"客户积分流水（暂无）", @"客户产生采购或积分调整后会显示在这里"]];
    }

    NSMutableArray *history = [NSMutableArray array];
    for (NSDictionary *record in [WXRepCommon followHistory]) {
        if (![record[@"wxid"] isEqualToString:self.wxid]) continue;
        NSString *note = [record[@"note"] isKindOfClass:[NSString class]] ? record[@"note"] : @"";
        NSString *result = record[@"result"] ?: @"已跟进";
        NSString *stamp = record[@"stamp"] ?: @"";
        NSString *editAction = [@"edit-history:" stringByAppendingString:stamp];
        [history addObject:@[editAction, result, stamp, note]];
        if (history.count == 10) break;
    }
    if (!history.count) [history addObject:@[@"", @"暂无跟进记录", @"联系客户后，在话术页标记已跟进"]];
    NSDictionary *shipping = [store shippingForWxid:self.wxid];
    self.cachedShippingInfo = shipping;
    NSString *address = shipping[@"address"] ?: @"";
    NSString *contact = [@[shipping[@"recipient"] ?: @"", shipping[@"phone"] ?: @""] componentsJoinedByString:@" "];
    contact = [contact stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *shippingDetail = address.length
        ? (contact.length ? [NSString stringWithFormat:@"%@\n%@", contact, address] : address)
        : @"点击填写或粘贴智能识别";
    NSString *tags = [WXRepCommon customerTagsForWxid:self.wxid];
    self.cachedTagsText = tags;
    NSArray *delivery = @[
        @[@"customer-shipping-express", @"快递", [shipping[@"express"] length] ? shipping[@"express"] :
            ([shipping[@"method"] isEqualToString:@"快递"] ? @"原发货方式 · 请填写快递名称" : @"填写快递名称")],
        @[@"customer-shipping-logistics", @"物流", [shipping[@"logistics"] length] ? shipping[@"logistics"] :
            ([shipping[@"method"] isEqualToString:@"物流"] ? @"原发货方式 · 请填写物流名称" : @"填写物流名称")],
        @[@"customer-shipping-address", @"收货信息", shippingDetail],
        @[@"customer-tags", @"常拿面料 / 偏好标签",
            tags.length ? tags : @"点击记录常拿品名或偏好（自动带入 AI 提示词）"]
    ];
    self.sections = @[delivery, ledger, history, [self freightRowsForAccount:freight],
        @[@[@"customer-sales-orders", @"查看历史订单", @""]]];
    [self.tableView reloadData];
    [self refreshCloudMonthRank];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.sections[section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"收货与偏好", @"会员账本与流水", @"跟进历史", @"运费补贴账户", @"历史订单"][section];
}

- (NSArray *)freightRowsForAccount:(NSDictionary *)account {
    if (!account.count) return @[@[@"", @"暂时无法读取运费账户", @"返回后重新打开可重试"]];
    NSString *(^yuan)(NSString *) = ^NSString *(NSString *key) {
        return [WXFreightStore amountFromCents:[account[key] integerValue]];
    };
    NSString *balance = [NSString stringWithFormat:@"%@ 元", yuan(@"balance")];
    NSString *totals = [NSString stringWithFormat:@"累计获得 %@ 元 · 使用 %@ 元 · 过期 %@ 元",
        yuan(@"granted"), yuan(@"used"), yuan(@"expired")];
    totals = [totals stringByAppendingFormat:@"\n有效期限：%@", [WXFreightStore expirationSummaryForAccount:account]];
    return @[
        @[@"", [@"运费补贴余额 " stringByAppendingString:balance], totals],
        @[@"freight-account", @"查看运费账户", @"发放、扣除、退回补贴与流水"]
    ];
}

- (void)openFreightAccount {
    WXCustomerFreightVC *account = [[WXCustomerFreightVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    account.customer = self.wxid;
    account.customerName = [WXPointsStore.sharedStore aliasForWxid:self.wxid];
    __weak typeof(self) weakSelf = self;
    account.adjustment = ^(NSString *kind, UIViewController *presenter) {
        [weakSelf showFreightAdjustment:kind from:presenter];
    };
    [self.navigationController pushViewController:account animated:YES];
}

- (void)showFreightAdjustment:(NSString *)kind from:(UIViewController *)presenter {
    if ([WXSettings shared].testMode) {
        UIAlertController *notice = [WXMemberUI alertControllerWithTitle:@"当前为测试模式"
            message:@"本机运费账户没有写入。" preferredStyle:UIAlertControllerStyleAlert];
        [notice addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:notice animated:YES completion:nil];
        return;
    }
    NSDictionary *titles = @{@"grant":@"增加运费补贴", @"debit":@"扣除运费补贴", @"restore":@"退回补贴"};
    NSString *customer = [self.wxid copy];
    NSDictionary *account = [WXFreightStore.shared summaryForCustomer:customer at:NSDate.date];
    NSDate *until = [WXFreightStore defaultExpirationFromDate:NSDate.date];
    WXFreightFormVC *form = [WXFreightFormVC new];
    form.title = titles[kind];
    form.scopeText = [WXPointsStore.sharedStore aliasForWxid:customer];
    form.balanceText = [NSString stringWithFormat:@"当前余额 ¥%@", [WXFreightStore amountFromCents:[account[@"balance"] integerValue]]];
    form.expiryText = [kind isEqualToString:@"debit"] ? @"优先使用即将到期的补贴" : [WXFreightStore labelForExpiration:until];
    form.actionTitle = @"确认记账";
    NSString *operation = NSUUID.UUID.UUIDString;
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakPresenter = presenter;
    form.submit = ^(WXFreightFormVC *page, NSInteger cents, NSString *note) {
        typeof(self) self = weakSelf;
        if (!self || ![customer isEqual:self.wxid] || [WXSettings shared].testMode ||
            ![[WXPointsStore.sharedStore resolvedWxidForWxid:customer] isEqualToString:customer]) {
            [page showMessage:@"未入账" detail:@"客户档案或记账模式已变化，请返回后重试。"];
            return;
        }
        NSDate *now = NSDate.date;
        NSDictionary *result = [[WXFreightStore shared] apply:kind cents:cents customer:customer expiresAt:until
            source:@"manual" note:note operation:operation batch:nil at:now];
        if (!result[@"error"]) {
            NSString *draft = [[WXSettings shared] freightNoticeForEntry:result[@"entry"] customer:customer];
            UIViewController *origin = weakPresenter;
            [page.navigationController popViewControllerAnimated:NO];
            if (draft.length) dispatch_async(dispatch_get_main_queue(), ^{
                [origin presentViewController:[WXUIHelper copyAlertWithTitle:@"运费通知草稿" message:draft
                    copyText:draft copyButtonTitle:@"复制通知"] animated:YES completion:nil];
            });
            return;
        }
        [page showMessage:@"运费补贴操作未完成" detail:result[@"error"]];
    };
    [presenter.navigationController pushViewController:form animated:YES];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray<NSString *> *row = self.sections[indexPath.section][indexPath.row];
    NSString *action = row[0] ?: @"";
    WXPointsStore *store = [WXPointsStore sharedStore];

    // Section 0: 收货与偏好
    if (indexPath.section == 0) {
        if ([action isEqualToString:@"customer-shipping-express"] || [action isEqualToString:@"customer-shipping-logistics"]) {
            WXCustomerKVCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerKV"];
            if (!cell) cell = [[WXCustomerKVCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerKV"];
            BOOL isExpress = [action isEqualToString:@"customer-shipping-express"];
            NSString *val = self.cachedShippingInfo[isExpress ? @"express" : @"logistics"] ?: @"";
            [cell configureIcon:(isExpress ? @"shippingbox.fill" : @"box.truck.fill")
                           tint:WXUIWarningColor()
                          title:(isExpress ? @"常用快递" : @"常用物流")
                          value:(val.length ? val : @"未填写")
                     valueColor:(val.length ? UIColor.labelColor : UIColor.tertiaryLabelColor)
                           pill:nil pillColor:nil monospaced:NO showChevron:YES];
            cell.accessibilityIdentifier = action;
            return cell;
        }
        if ([action isEqualToString:@"customer-shipping-address"]) {
            WXCustomerShippingCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerShipping"];
            if (!cell) cell = [[WXCustomerShippingCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerShipping"];
            NSString *rec = self.cachedShippingInfo[@"recipient"] ?: @"";
            NSString *phone = self.cachedShippingInfo[@"phone"] ?: @"";
            NSString *contact = (rec.length && phone.length) ? [NSString stringWithFormat:@"%@ · %@", rec, phone] : (rec.length ? rec : phone);
            NSString *addr = self.cachedShippingInfo[@"address"] ?: @"";
            [cell configureContact:contact address:addr];
            cell.onCopyShipping = ^{
                NSMutableArray *parts = [NSMutableArray array];
                if (rec.length) [parts addObject:rec];
                if (phone.length) [parts addObject:phone];
                if (addr.length) [parts addObject:addr];
                NSString *payload = [parts componentsJoinedByString:@" "];
                if (payload.length) {
                    [UIPasteboard generalPasteboard].string = payload;
                    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
                    [WXMemberUI showToast:@"已复制收货人、电话与地址"];
                }
            };
            cell.accessibilityIdentifier = action;
            return cell;
        }
        if ([action isEqualToString:@"customer-tags"]) {
            WXCustomerTagsCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerTags"];
            if (!cell) cell = [[WXCustomerTagsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerTags"];
            [cell configureTagsText:self.cachedTagsText];
            cell.accessibilityIdentifier = action;
            return cell;
        }
    }

    // Section 1: 会员账本与流水
    if (indexPath.section == 1) {
        if ([action isEqualToString:@"customer-query-permission"]) {
            WXCustomerKVCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerKV"];
            if (!cell) cell = [[WXCustomerKVCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerKV"];
            BOOL allowed = [store queryAllowedForWxid:self.wxid];
            [cell configureIcon:@"checkmark.shield.fill"
                           tint:WXUIBlueColor()
                          title:@"客户查询权限"
                          value:nil valueColor:nil
                           pill:(allowed ? @"已开启" : @"未开启")
                      pillColor:(allowed ? WXUIAccent() : WXUINeutralColor())
                     monospaced:NO showChevron:YES];
            cell.accessibilityIdentifier = action;
            return cell;
        }
        if ([action isEqualToString:@"customer-referrals"] ||
            [action isEqualToString:@"customer-purchases"] ||
            [action isEqualToString:@"customer-points"]) {
            WXCustomerKVCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerKV"];
            if (!cell) cell = [[WXCustomerKVCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerKV"];
            NSNumberFormatter *fmt = [NSNumberFormatter new];
            fmt.numberStyle = NSNumberFormatterDecimalStyle;
            if ([action isEqualToString:@"customer-referrals"]) {
                NSUInteger rCnt = [store referralCountForWxid:self.wxid];
                [cell configureIcon:@"person.2.fill" tint:WXUIHonor() title:@"推荐伙伴"
                              value:[NSString stringWithFormat:@"%lu 人", (unsigned long)rCnt]
                         valueColor:UIColor.labelColor pill:nil pillColor:nil monospaced:YES showChevron:YES];
            } else if ([action isEqualToString:@"customer-purchases"]) {
                NSInteger m = [store metersForWxid:self.wxid];
                [cell configureIcon:@"shippingbox.fill" tint:WXUIAccent() title:@"采购记录"
                              value:[NSString stringWithFormat:@"%@ 米", [fmt stringFromNumber:@(m)] ?: @"0"]
                         valueColor:UIColor.labelColor pill:nil pillColor:nil monospaced:YES showChevron:YES];
            } else {
                NSInteger p = [store pointsForWxid:self.wxid];
                [cell configureIcon:@"star.fill" tint:WXUIHonor() title:@"积分账户"
                              value:[NSString stringWithFormat:@"%@ 分", [fmt stringFromNumber:@(p)] ?: @"0"]
                         valueColor:UIColor.labelColor pill:nil pillColor:nil monospaced:YES showChevron:YES];
            }
            cell.accessibilityIdentifier = action;
            return cell;
        }
        if ([action isEqualToString:@"customer-toggle-ledger"] || (indexPath.row == 4 && !self.cachedLedgerRecords.count)) {
            WXCustomerKVCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerKV"];
            if (!cell) cell = [[WXCustomerKVCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerKV"];
            NSUInteger cnt = self.cachedLedgerRecords.count;
            if (cnt > 0) {
                NSString *pill = self.ledgerExpanded ? @"收起 ▴" : [NSString stringWithFormat:@"共 %lu 笔 ▾", (unsigned long)cnt];
                [cell configureIcon:@"list.bullet.rectangle.portrait.fill" tint:WXUIAccent() title:@"积分与采购流水"
                              value:nil valueColor:nil pill:pill pillColor:WXUIAccent()
                         monospaced:NO showChevron:NO];
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            } else {
                [cell configureIcon:@"list.bullet.rectangle.portrait.fill" tint:WXUINeutralColor() title:@"积分与采购流水"
                              value:@"暂无明细" valueColor:UIColor.tertiaryLabelColor pill:nil pillColor:nil
                         monospaced:NO showChevron:NO];
            }
            cell.accessibilityIdentifier = action.length ? action : nil;
            return cell;
        }
        // 展开的逐笔账单流水（indexPath.row >= 5）
        NSInteger recIdx = indexPath.row - 5;
        if (recIdx >= 0 && (NSUInteger)recIdx < self.cachedLedgerRecords.count) {
            WXCustomerLedgerEntryCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerLedgerEntry"];
            if (!cell) cell = [[WXCustomerLedgerEntryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerLedgerEntry"];
            [cell configureRecord:self.cachedLedgerRecords[(NSUInteger)recIdx]];
            cell.accessibilityIdentifier = action.length ? action : nil;
            return cell;
        }
    }

    // Section 2: 跟进历史（轻时间轴）
    if (indexPath.section == 2) {
        WXCustomerTimelineCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerTimeline"];
        if (!cell) cell = [[WXCustomerTimelineCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerTimeline"];
        BOOL isEmpty = (action.length == 0);
        NSUInteger total = self.sections[2].count;
        NSString *res = row.count > 1 ? row[1] : @"";
        NSString *stamp = row.count > 2 ? row[2] : @"";
        NSString *note = row.count > 3 ? row[3] : @"";
        [cell configureResult:res stamp:stamp note:note
                      isFirst:(indexPath.row == 0)
                       isLast:((NSUInteger)indexPath.row + 1 == total)
                      isEmpty:isEmpty];
        cell.accessibilityIdentifier = action.length ? action : nil;
        return cell;
    }

    // Section 3: 运费补贴账户
    if (indexPath.section == 3) {
        if (indexPath.row == 0) {
            WXCustomerFreightSummaryCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerFreightSummary"];
            if (!cell) cell = [[WXCustomerFreightSummaryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerFreightSummary"];
            [cell configureAccount:self.cachedFreightAccount];
            return cell;
        }
        if ([action isEqualToString:@"freight-account"]) {
            WXCustomerFreightActionCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerFreightAction"];
            if (!cell) cell = [[WXCustomerFreightActionCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerFreightAction"];
            __weak typeof(self) weakSelf = self;
            cell.onQuickGrant = ^{ [weakSelf showFreightAdjustment:@"grant" from:weakSelf]; };
            cell.onQuickDebit = ^{ [weakSelf showFreightAdjustment:@"debit" from:weakSelf]; };
            cell.accessibilityIdentifier = action;
            return cell;
        }
    }

    // Fallback
    WXCustomerKVCell *fallback = [tableView dequeueReusableCellWithIdentifier:@"CustomerKV"];
    if (!fallback) fallback = [[WXCustomerKVCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerKV"];
    [fallback configureIcon:@"circle" tint:WXUINeutralColor() title:(row.count > 1 ? row[1] : @"")
                      value:(row.count > 2 ? row[2] : @"") valueColor:UIColor.secondaryLabelColor
                       pill:nil pillColor:nil monospaced:NO showChevron:(action.length > 0)];
    fallback.accessibilityIdentifier = action.length ? action : nil;
    return fallback;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) {
        [self reloadCustomer];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *action = self.sections[indexPath.section][indexPath.row][0];
    if ([action isEqualToString:@"customer-sales-orders"]) {
        [self.navigationController pushViewController:[WXOrderSheetVCs historyForCustomer:self.wxid] animated:YES];
        return;
    }
    if ([action isEqualToString:@"freight-account"]) {
        [self openFreightAccount];
        return;
    }
    if ([action isEqualToString:@"customer-purchases"] || [action isEqualToString:@"customer-points"]) {
        WXCustomerRecordsVC *page = [[WXCustomerRecordsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
        page.customer = self.wxid;
        page.purchases = [action isEqualToString:@"customer-purchases"];
        [self.navigationController pushViewController:page animated:YES];
        return;
    }
    if ([action isEqualToString:@"customer-toggle-ledger"]) {
        self.ledgerExpanded = !self.ledgerExpanded;
        [self reloadCustomer];
        return;
    }
    if ([action isEqualToString:@"customer-tags"]) {
        NSString *cur = [WXRepCommon customerTagsForWxid:self.wxid];
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"常拿面料 / 偏好标签"
            message:@"用空格或顿号分隔（如：雪纺 窗帘纱 现货急单），会自动写入 AI 提示词让话术更精准。"
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = cur;
            tf.placeholder = @"例如：雪纺 跑量常规 爱看新款";
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXRepCommon setCustomerTags:(ac.textFields.firstObject.text ?: @"") forWxid:self.wxid];
            [self reloadCustomer];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if ([action hasPrefix:@"edit-history:"]) {
        NSString *stamp = [action substringFromIndex:@"edit-history:".length];
        NSArray<NSString *> *row = self.sections[indexPath.section][indexPath.row];
        NSString *curResult = row.count > 1 ? row[1] : @"";
        NSString *curNote = row.count > 3 ? row[3] : @"";
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"编辑跟进记录"
            message:stamp preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"跟进结果（如：已跟进 / 等客户回复）";
            tf.text = curResult;
        }];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"备注说明";
            tf.text = curNote;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"删除记录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            if ([WXRepCommon deleteFollowHistoryMatchingWxid:self.wxid stamp:stamp]) {
                [WXRepurchaseEngine invalidate];
                [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
                [self reloadCustomer];
            }
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"保存修改" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *res = [ac.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!res.length) res = @"已跟进";
            NSString *nt = ac.textFields[1].text ?: @"";
            if ([WXRepCommon updateFollowHistoryMatchingWxid:self.wxid stamp:stamp result:res note:nt]) {
                [WXRepurchaseEngine invalidate];
                [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
                [self reloadCustomer];
            }
        }]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if ([action isEqualToString:@"customer-referrals"]) {
        UITableViewController *controller = [[WXReferralHistoryVC alloc] initWithWxid:self.wxid];
        [self.navigationController pushViewController:controller animated:YES];
        return;
    }
    if ([action hasPrefix:@"reverse:"]) {
        NSString *recordID = [action substringFromIndex:8];
        NSString *summary = self.sections[indexPath.section][indexPath.row][1];
        WXUIConfirmModalVC *alert = [WXUIConfirmModalVC confirmWithTitle:@"撤销这笔流水？"
            message:[NSString stringWithFormat:@"%@\n确认后将自动回退对应积分、米数、兑换/推荐统计并标记为已撤销。", summary]
            confirmTitle:@"撤销记账"
            cancelTitle:@"取消"
            destructive:YES
            onConfirm:^{
                void (^reverse)(void) = ^{
                    NSError *error = nil;
                    if ([[WXPointsStore sharedStore] reverseRecord:recordID forWxid:self.wxid error:&error]) [self reloadCustomer];
                    else {
                        UIAlertController *failure = [WXMemberUI alertControllerWithTitle:@"未能撤销"
                            message:error.localizedDescription ?: @"请刷新账本后再试。" preferredStyle:UIAlertControllerStyleAlert];
                        [failure addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                        dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:failure animated:YES completion:nil]; });
                    }
                };
                if ([[WXSettings shared] isActionProtected:@"undo"]) {
                    [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL ok) { if (ok) dispatch_async(dispatch_get_main_queue(), reverse); }];
                } else reverse();
            }];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if ([action isEqualToString:@"customer-resend-claim"]) {
        // M10：重新生成并显示认领码（与首次流程同一弹窗），补发的码同样推给后端。
        [WXUIHelper presentClaimCodePopupForWxid:self.wxid regenerate:YES fromViewController:self];
        return;
    }
    if ([action isEqualToString:@"customer-member-link"]) {
        // #会员专链入口：与在客户微信里发 #会员 同一弹窗。
        [WXUIHelper presentMemberLinkPopupForWxid:self.wxid fromViewController:self];
        return;
    }
    if ([action isEqualToString:@"customer-query-permission"]) {
        [self editQueryPermission];
        return;
    }
    if ([action isEqualToString:@"customer-shipping-express"]) { [self editShippingProvider:@"express" title:@"快递"]; return; }
    if ([action isEqualToString:@"customer-shipping-logistics"]) { [self editShippingProvider:@"logistics" title:@"物流"]; return; }
    if ([action isEqualToString:@"customer-shipping-address"]) { [self editShippingAddress]; return; }
    if ([action isEqualToString:@"customer-shipping-import"]) { [self openShippingImport]; return; }
    if ([action isEqualToString:@"customer-copy-summary"]) {
        NSString *reply = [[WXPointsStore sharedStore] customerQueryReplyForWxid:self.wxid];
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"客户积分查询"
            message:reply preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"复制查询结果" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *copy) {
            [UIPasteboard generalPasteboard].string = reply;
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (!self.wxid.length) return;
    if ([action isEqualToString:@"customer-composer"]) {
        WXPointsStore *store = [WXPointsStore sharedStore];
        NSString *wxid = [store resolvedWxidForWxid:self.wxid];
        WXRepCustomer *customer = [WXRepurchaseEngine customerForWxid:wxid];
        if (!customer && wxid.length) {
            [store flush];
            [WXRepCommon invalidateMainDataCache];
            [WXRepurchaseEngine invalidate];
            customer = [WXRepurchaseEngine customerForWxid:wxid];
        }
        if (!customer && wxid.length) {
            customer = [WXRepCustomer new];
            customer.wxid = wxid;
            customer.name = [store aliasForWxid:wxid];
            customer.state = WXRepStateActive;
            customer.points = [store pointsForWxid:wxid];
            customer.meters = [store metersForWxid:wxid];
            customer.scheduledFollowUp = [WXRepCommon dateFromDayKey:[WXRepCommon scheduledFollowUpDayForWxid:wxid]];
        }
        UIViewController *presenter = self.navigationController ?: self;
        if (![WXRepurchaseRouter openComposerForCustomer:customer from:presenter] && !presenter.presentedViewController)
            [self shippingAlert:@"无法打开客户跟进" message:@"请返回客户列表后重试。"];
    } else if ([action isEqualToString:@"customer-schedule"]) {
        [self showScheduleOptions];
    }
}

- (void)editQueryPermission {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *customer = [store resolvedWxidForWxid:self.wxid];
    if (!customer.length || [customer hasPrefix:@"__"]) return;
    BOOL allowed = [store queryAllowedForWxid:customer];
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"客户查询权限"
        message:@"授权后，此客户发送 #查询 可查询自己的积分和会员等级。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:allowed ? @"取消授权" : @"开启授权"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [store setQueryAllowed:!allowed forWxid:customer];
        [self reloadCustomer];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)shippingAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)saveShippingFields:(NSDictionary *)fields {
    if ([[WXPointsStore sharedStore] updateShipping:fields forWxid:self.wxid]) [self reloadCustomer];
    else [self shippingAlert:@"收货信息未保存" message:@"请稍后重试。"];
}

- (void)editShippingProvider:(NSString *)key title:(NSString *)title {
    NSDictionary *current = [[WXPointsStore sharedStore] shippingForWxid:self.wxid];
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:[@"填写" stringByAppendingString:title]
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = [title stringByAppendingString:@"名称"];
        field.text = current[key];
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self saveShippingFields:@{key:alert.textFields.firstObject.text ?: @""}];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openShippingImport {
    WXShippingImportVC *form = [WXShippingImportVC new];
    NSString *customerID = self.wxid;
    form.onSave = ^BOOL(NSDictionary *fields) {
        return [[WXPointsStore sharedStore] updateShipping:fields forWxid:customerID];
    };
    [self.navigationController pushViewController:form animated:YES];
}

- (void)editShippingAddress {
    NSDictionary *current = [[WXPointsStore sharedStore] shippingForWxid:self.wxid];
    WXShippingImportVC *form = [WXShippingImportVC new];
    form.initialValues = current;
    NSString *customerID = self.wxid;
    form.onSave = ^BOOL(NSDictionary *fields) {
        return [[WXPointsStore sharedStore] updateShipping:fields forWxid:customerID];
    };
    [self.navigationController pushViewController:form animated:YES];
}

- (void)showScheduleOptions {
    UIAlertController *options = [WXMemberUI alertControllerWithTitle:@"安排下一次跟进"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    NSArray *titles = @[@"明天", @"三天后", @"一周后"];
    NSArray *offsets = @[@1, @3, @7];
    for (NSUInteger index = 0; index < titles.count; index++) {
        NSInteger days = [offsets[index] integerValue];
        [options addAction:[UIAlertAction actionWithTitle:titles[index] style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [self scheduleAfterDays:days]; }]];
    }
    [options addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:options animated:YES completion:nil];
}

- (void)scheduleAfterDays:(NSInteger)days {
    NSCalendar *cal = [WXRepCommon businessCalendar];
    NSDate *date = [cal dateByAddingUnit:NSCalendarUnitDay value:days toDate:[NSDate date] options:0];
    NSString *wxid = [[WXPointsStore sharedStore] resolvedWxidForWxid:self.wxid];
    if ([WXRepCommon scheduleFollowUpForWxid:wxid on:date]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        return;
    }
    UIAlertController *error = [WXMemberUI alertControllerWithTitle:@"跟进日期未保存"
        message:@"请稍后重试。" preferredStyle:UIAlertControllerStyleAlert];
    [error addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:error animated:YES completion:nil];
}
@end
