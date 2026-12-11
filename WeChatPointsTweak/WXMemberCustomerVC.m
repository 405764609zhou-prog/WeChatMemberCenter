#import "WXMemberUI.h"
#import "WXMemberCustomerVC.h"
#import "WXFreightStore.h"
#import "WXFreightFormVC.h"
#import "WXAppLock.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSyncService.h"
#import "WXMemberCommand.h"
#import "WXUIHelper.h"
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
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.records.count ? @"推荐奖励流水" : @"暂无推荐记录";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, self.records.count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"referral"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"referral"];
    WXUIStyleCell(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!self.records.count) {
        cell.textLabel.text = @"暂无推荐记录";
        cell.detailTextLabel.text = @"当该客户推荐新客户且记账完成后会显示在这里";
        cell.imageView.image = WXUIIconBadge(@"person.2", WXUIAccent());
        return cell;
    }
    WXPointsRecord *record = self.records[path.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%lu 人 · %ld 积分%@",
        (unsigned long)record.referralCount, (long)record.delta, record.reversed ? @" · 已撤销" : @""];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · 每人 %lu 积分",
        record.date, (unsigned long)record.referralRate];
    cell.imageView.image = WXUIIconBadge(@"person.2.fill", WXUIAccent());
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
    self.tableView.estimatedRowHeight = 60;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSDictionary *account = [WXFreightStore.shared summaryForCustomer:self.customer at:NSDate.date];
    self.entries = [[account[@"ledger"] reverseObjectEnumerator] allObjects];
    WXUIBentoMetricView *balanceMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"可用运费补贴余额" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [balanceMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"balance"] integerValue]] : @"—")
                       unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor fontSize:30.0];
    UIView *hero = WXUICardWithContent(WXUIStack(@[
        WXUILabel(self.customerName ?: @"客户", UIFontTextStyleFootnote, UIColor.secondaryLabelColor),
        balanceMetric
    ], UILayoutConstraintAxisVertical, 8), nil, 16);
    UIView *expiry = WXUICardWithContent(WXUILabel([WXFreightStore expirationSummaryForAccount:account],
        UIFontTextStyleSubheadline, WXUIHonor()), [WXUIHonor() colorWithAlphaComponent:0.12], 14);
    WXUIBentoMetricView *grantedMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计获得" symbol:@"plus.circle.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *usedMetric    = [[WXUIBentoMetricView alloc] initWithTitle:@"累计使用" symbol:@"minus.circle.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *expiredMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计过期" symbol:@"hourglass" tint:WXUIHonor()];
    [grantedMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"granted"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor];
    [usedMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"used"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor];
    [expiredMetric setValue:(account.count ? [WXFreightStore amountFromCents:[account[@"expired"] integerValue]] : @"—") unit:(account.count ? @"元" : @"") accentColor:UIColor.labelColor];
    WXUIBentoGridCard *statsCard = [[WXUIBentoGridCard alloc] initWithMetrics:@[grantedMetric, usedMetric, expiredMetric] title:nil];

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
    UIStackView *operations = WXUIStack(@[grant, debit], axis, 10);
    operations.distribution = large ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;
    UISegmentedControl *filter = [WXMemberUI styledSegmentedControlWithItems:@[@"全部", @"获得", @"使用", @"过期"]];
    filter.selectedSegmentIndex = self.filterIndex;
    filter.accessibilityIdentifier = @"freight-ledger-filter";
    [filter addTarget:self action:@selector(filterEntries:) forControlEvents:UIControlEventValueChanged];
    WXUISetTableHeader(self.tableView, WXUIStack(@[hero, expiry, statsCard,
        operations, restore, WXUISectionHeader(@"运费补贴流水"), filter],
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
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"FreightEntry"];
    WXUIStyleCell(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSDictionary *entry = self.visibleEntries.count ? self.visibleEntries[indexPath.row] : nil;
    NSString *kind = entry[@"kind"] ?: @"";
    NSDictionary *names = @{@"grant":@"发放补贴", @"restore":@"退回补贴", @"debit":@"扣除补贴", @"expire":@"补贴到期"};
    NSDictionary *icons = @{@"grant":@"plus.circle", @"restore":@"arrow.uturn.backward", @"debit":@"minus.circle", @"expire":@"hourglass"};
    BOOL credit = [kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"];
    cell.textLabel.text = entry ? [NSString stringWithFormat:@"%@  %@¥%@", names[kind] ?: @"运费操作",
        credit ? @"+" : @"−", [WXFreightStore amountFromCents:[entry[@"cents"] integerValue]]] : @"暂无流水";
    cell.imageView.image = WXUIIconBadge(icons[kind] ?: @"tray", [kind isEqualToString:@"expire"] ? WXUIHonor() : WXUIAccent());
    cell.detailTextLabel.text = entry ? [NSString stringWithFormat:@"%@ · 余额 ¥%@%@%@",
        [WXRepCommon formatDate:entry[@"date"]], [WXFreightStore amountFromCents:[entry[@"after"] integerValue]],
        [entry[@"note"] length] ? @"\n" : @"", entry[@"note"] ?: @""] : nil;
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
    self.tableView.estimatedRowHeight = 58;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSString *caption = self.purchases ? @"累计采购" : @"可用积分";
    NSString *numStr = self.purchases ? [NSNumberFormatter localizedStringFromNumber:@([store metersForWxid:self.customer]) numberStyle:NSNumberFormatterDecimalStyle]
        : [NSNumberFormatter localizedStringFromNumber:@([store pointsForWxid:self.customer]) numberStyle:NSNumberFormatterDecimalStyle];
    WXUIBentoMetricView *heroMetric = [[WXUIBentoMetricView alloc] initWithTitle:caption
        symbol:(self.purchases ? @"shippingbox.fill" : @"star.fill") tint:WXUIAccent()];
    [heroMetric setValue:numStr unit:(self.purchases ? @"米" : @"分") accentColor:UIColor.labelColor fontSize:30.0];
    WXUISetTableHeader(self.tableView, WXUICardWithContent(WXUIStack(@[
        WXUILabel([store aliasForWxid:self.customer], UIFontTextStyleFootnote, UIColor.secondaryLabelColor),
        heroMetric
    ], UILayoutConstraintAxisVertical, 8), nil, 16));
    NSMutableArray *months = [NSMutableArray array];
    NSMutableArray *groups = [NSMutableArray array];
    NSArray *records = [store recordsForWxid:self.customer limit:500];
    for (WXPointsRecord *record in records) {
        if (self.purchases ? record.meters == 0 : record.delta == 0) continue;
        NSString *month = record.date.length >= 7 ? [record.date substringToIndex:7] : @"日期未登记";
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
    return [NSString stringWithFormat:@"%@ · %lu 笔", self.months[section], (unsigned long)self.groups[section].count];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AccountRecord"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AccountRecord"];
    WXUIStyleCell(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    WXPointsRecord *record = self.groups.count ? self.groups[indexPath.section][indexPath.row] : nil;
    if (!record) {
        cell.textLabel.text = @"暂无记录";
        cell.detailTextLabel.text = nil;
        cell.imageView.image = WXUIIconBadge(@"tray", nil);
        return cell;
    }
    NSString *kind = record.meters > 0 ? @"采购" : (record.meters < 0 ? @"退货" :
        ([record.kind isEqualToString:WXMemberRedemptionKind] ? @"兑换" : @"积分调整"));
    NSInteger change = self.purchases ? record.meters : record.delta;
    cell.textLabel.text = [NSString stringWithFormat:@"%@  %+ld %@%@", kind, (long)change,
        self.purchases ? @"米" : @"分", record.reversed ? @" · 已撤销" : @""];
    cell.detailTextLabel.text = record.note.length ? [NSString stringWithFormat:@"%@\n%@", record.date ?: @"", record.note] : record.date;
    cell.imageView.image = WXUIIconBadge(self.purchases ? @"shippingbox" : @"cylinder", change < 0 ? WXUIHonor() : WXUIAccent());
    return cell;
}
@end

@interface WXMemberCustomerVC ()
@property (nonatomic, copy) NSString *wxid;
@property (nonatomic, copy) NSArray<NSArray<NSArray<NSString *> *> *> *sections;
@property (nonatomic, assign) BOOL hasAppeared;
@property (nonatomic, assign) BOOL ledgerExpanded;
@property (nonatomic, weak) UILabel *monthRankLabel;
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
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 60, 0, 16);
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 16;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXRepFollowChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:@"WXMemberLevelsDidChange" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXPointsDidPullCloudNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXFreightDidChangeNotification object:nil];
    [self reloadCustomer];
}

- (void)showCustomerMoreMenu {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:[WXPointsStore.sharedStore aliasForWxid:self.wxid] ?: @"客户操作"
        message:@"选择要进行的会员服务或账本操作" preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"写跟进（AI 话术）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf quickFollowUp];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"发送会员专链" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf quickMemberLink];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制账单查询" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf quickCopySummary];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"补发认领码" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf quickResendClaim];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"查看运费补贴账户" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf openFreightAccount];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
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
            self.monthMetersLabel.attributedText = [WXMemberUI attributedMetricValue:
                [NSNumberFormatter localizedStringFromNumber:@(self.localMonthMeters) numberStyle:NSNumberFormatterDecimalStyle]
                unit:@"米" baseSize:20.0 textColor:UIColor.labelColor unitColor:UIColor.secondaryLabelColor];
            self.monthMetersTitleLabel.text = @"本机本月采购";
            return;
        }

        self.monthRankLabel.text = rank.integerValue > 0
            ? [NSString stringWithFormat:@"月榜第 %ld 名", (long)rank.integerValue]
            : @"本月未上榜";
        self.monthMetersLabel.attributedText = [WXMemberUI attributedMetricValue:
            [NSNumberFormatter localizedStringFromNumber:meters numberStyle:NSNumberFormatterDecimalStyle]
            unit:@"米" baseSize:20.0 textColor:UIColor.labelColor unitColor:UIColor.secondaryLabelColor];
        self.monthMetersTitleLabel.text = @"云端本月净拿货";
    }];
}

- (UIButton *)quickActionButtonWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    WXUIStyleCard(btn, nil);
    btn.layer.cornerRadius = 16.0;
    btn.tintColor = tint ?: WXUIAccent();
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn.heightAnchor constraintGreaterThanOrEqualToConstant:68].active = YES;

    UIImageView *iv = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 18, UIImageSymbolWeightSemibold)];
    iv.tintColor = tint ?: WXUIAccent();
    iv.contentMode = UIViewContentModeCenter;
    iv.backgroundColor = [(tint ?: WXUIAccent()) colorWithAlphaComponent:0.12];
    iv.layer.cornerRadius = 10.0;
    [iv.widthAnchor constraintEqualToConstant:34.0].active = YES;
    [iv.heightAnchor constraintEqualToConstant:34.0].active = YES;
    iv.userInteractionEnabled = NO;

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

    NSCalendar *bjCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    bjCal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    NSDateComponents *nowComp = [bjCal components:(NSCalendarUnitYear | NSCalendarUnitMonth) fromDate:[NSDate date]];
    NSString *monthPrefix = [NSString stringWithFormat:@"%04ld-%02ld", (long)nowComp.year, (long)nowComp.month];
    NSArray<WXPointsRecord *> *allRecs = [store recordsForWxid:self.wxid limit:500];
    NSInteger monthMeters = 0;
    NSInteger orderCount = 0;
    NSInteger orderMetersSum = 0;
    for (WXPointsRecord *rec in allRecs) {
        if (rec.reversed) continue;
        if (rec.meters > 0) {
            orderCount++;
            orderMetersSum += rec.meters;
        }
        if (rec.date.length >= 7 && [[rec.date substringToIndex:7] isEqualToString:monthPrefix]) {
            monthMeters += rec.meters;
        }
    }
    if (monthMeters < 0) monthMeters = 0;
    NSInteger avgOrder = orderCount > 0 ? (NSInteger)llround((double)orderMetersSum / (double)orderCount) : 0;
    self.localMonthMeters = monthMeters;
    NSString *rankText = [[WXSyncService sharedService] hasRepKey] ? @"正在查月榜" : @"月榜未连接";

    // 1. 客户身份摘要卡片（03 顶部：头像徽章 + 客户名 + 等级胶囊 + 地区 + 云端月榜 + 升级进度）
    UILabel *avatarLabel = [UILabel new];
    avatarLabel.translatesAutoresizingMaskIntoConstraints = NO;
    avatarLabel.text = customerName.length > 0 ? [customerName substringToIndex:1] : @"会";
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
    UIStackView *identityTop = WXUIStack(@[avatarLabel, idDetails], UILayoutConstraintAxisHorizontal, 14.0);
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
    WXUIBentoMetricView *pointsMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"当前积分" symbol:@"star.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *metersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"累计采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *freightMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"运费余额" symbol:@"truck.box.fill" tint:WXUIAccent()];
    NSNumberFormatter *decFmt = [NSNumberFormatter new];
    decFmt.numberStyle = NSNumberFormatterDecimalStyle;
    [pointsMetric setValue:[decFmt stringFromNumber:@(points)] ?: @"0" unit:@"分" accentColor:UIColor.labelColor fontSize:22.0];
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
    [coreBentoCard setFooterView:freightExpiry];

    // 3. 本月与节奏 3 列等权 Bento 卡
    WXUIBentoMetricView *monthMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"本机本月采购" symbol:@"calendar" tint:WXUIAccent()];
    [monthMetric setValue:[decFmt stringFromNumber:@(monthMeters)] ?: @"0" unit:@"米" accentColor:UIColor.labelColor fontSize:20.0];
    self.monthMetersLabel = monthMetric.valueLabel;
    self.monthMetersTitleLabel = monthMetric.titleLabel;

    WXUIBentoMetricView *ordersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"采购单数" symbol:@"list.bullet.rectangle" tint:WXUIAccent()];
    if (orderCount > 0) {
        [ordersMetric setValue:[NSString stringWithFormat:@"%ld", (long)orderCount]
                          unit:[NSString stringWithFormat:@"单 · 均%ld米", (long)avgOrder]
                   accentColor:UIColor.labelColor fontSize:20.0];
    } else {
        [ordersMetric setValue:@"暂无" unit:@"" accentColor:UIColor.secondaryLabelColor fontSize:18.0];
    }

    WXUIBentoMetricView *lastMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"距上次采购" symbol:@"clock" tint:WXUIAccent()];
    if (repCustomer && repCustomer.lastPurchase) {
        NSString *dayNum = repCustomer.daysSince == 0 ? @"今天" : [NSString stringWithFormat:@"%ld", (long)repCustomer.daysSince];
        NSString *dayUnit = repCustomer.daysSince == 0 ? (repCustomer.cycleTrusted ? [NSString stringWithFormat:@"约%.0f天", repCustomer.avgCycleDays] : @"")
            : (repCustomer.cycleTrusted ? [NSString stringWithFormat:@"天前 · 约%.0f天", repCustomer.avgCycleDays] : @"天前");
        [lastMetric setValue:dayNum unit:dayUnit accentColor:UIColor.labelColor fontSize:20.0];
    } else {
        [lastMetric setValue:@"暂无" unit:@"" accentColor:UIColor.secondaryLabelColor fontSize:18.0];
    }

    WXUIBentoGridCard *rhythmCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[monthMetric, ordersMetric, lastMetric] title:nil];

    // 4. 常用操作 2x2 / 4x1 自适应动作区
    UIButton *b1 = [self quickActionButtonWithTitle:@"写跟进" symbol:@"sparkles" tint:WXUIAccent() action:@selector(quickFollowUp)];
    UIButton *b2 = [self quickActionButtonWithTitle:@"发专链" symbol:@"link" tint:WXUIAccent() action:@selector(quickMemberLink)];
    UIButton *b3 = [self quickActionButtonWithTitle:@"复制账单" symbol:@"doc.on.doc" tint:WXUIAccent() action:@selector(quickCopySummary)];
    UIButton *b4 = [self quickActionButtonWithTitle:@"补认领码" symbol:@"key.fill" tint:WXUIWarningColor() action:@selector(quickResendClaim)];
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
    [self updateHeaderWithLevel:level points:points meters:meters redemptions:redemptions referrals:referrals customer:customer freight:freight];

    // 会员账本与流水：权限 + 推荐 + 默认折叠的「客户积分流水」入口（点击展开/收起）
    NSMutableArray *ledger = [NSMutableArray array];
    [ledger addObject:@[@"customer-query-permission", @"客户查询权限",
        [store queryAllowedForWxid:self.wxid] ? @"已授权 · 客户可查询自己的积分和等级" : @"未授权 · 点此设置"]];
    [ledger addObject:@[@"customer-referrals", @"推荐伙伴",
        [NSString stringWithFormat:@"累计 %lu 人 · 查看推荐流水", (unsigned long)referrals]]];
    [ledger addObject:@[@"customer-purchases", @"采购记录", [NSString stringWithFormat:@"累计 %ld 米", (long)meters]]];
    [ledger addObject:@[@"customer-points", @"积分账户", [NSString stringWithFormat:@"可用 %ld 分", (long)points]]];

    NSArray<WXPointsRecord *> *records = [store recordsForWxid:self.wxid limit:50];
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
        [history addObject:@[editAction, result, note.length ? [NSString stringWithFormat:@"%@ · %@（点击编辑）", stamp, note] : [NSString stringWithFormat:@"%@（点击编辑）", stamp], note]];
        if (history.count == 10) break;
    }
    if (!history.count) [history addObject:@[@"", @"暂无跟进记录", @"联系客户后，在话术页标记已跟进"]];
    NSDictionary *shipping = [store shippingForWxid:self.wxid];
    NSString *address = shipping[@"address"] ?: @"";
    NSString *contact = [@[shipping[@"recipient"] ?: @"", shipping[@"phone"] ?: @""] componentsJoinedByString:@" "];
    contact = [contact stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *shippingDetail = address.length
        ? (contact.length ? [NSString stringWithFormat:@"%@\n%@", contact, address] : address)
        : @"点击填写或粘贴智能识别";
    NSString *tags = [WXRepCommon customerTagsForWxid:self.wxid];
    NSArray *delivery = @[
        @[@"customer-shipping-express", @"快递", [shipping[@"express"] length] ? shipping[@"express"] :
            ([shipping[@"method"] isEqualToString:@"快递"] ? @"原发货方式 · 请填写快递名称" : @"填写快递名称")],
        @[@"customer-shipping-logistics", @"物流", [shipping[@"logistics"] length] ? shipping[@"logistics"] :
            ([shipping[@"method"] isEqualToString:@"物流"] ? @"原发货方式 · 请填写物流名称" : @"填写物流名称")],
        @[@"customer-shipping-address", @"收货信息", shippingDetail],
        @[@"customer-tags", @"常拿面料 / 偏好标签",
            tags.length ? tags : @"点击记录常拿品名或偏好（自动带入 AI 提示词）"]
    ];
    self.sections = @[delivery, ledger, history, [self freightRowsForAccount:freight]];
    [self.tableView reloadData];
    [self refreshCloudMonthRank];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.sections[section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"收货与偏好", @"会员账本与流水", @"跟进历史（点击可编辑）", @"运费补贴账户"][section];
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
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CustomerRecord"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"CustomerRecord"];
    NSArray<NSString *> *row = self.sections[indexPath.section][indexPath.row];
    BOOL shipping = [row[0] hasPrefix:@"customer-shipping-"];
    BOOL enabled = shipping || [row[0] isEqualToString:@"customer-copy-summary"] ||
        (row[0].length && self.wxid.length);
    cell.accessibilityIdentifier = row[0].length ? row[0] : nil;
    cell.textLabel.text = row[1];
    UIColor *titleColor = [UIColor labelColor];
    NSString *sym = @"circle.fill";
    UIColor *icColor = WXCustomerBrandColor();
    if ([row[0] isEqualToString:@"customer-shipping-express"]) { sym = @"shippingbox"; icColor = [UIColor systemOrangeColor]; }
    else if ([row[0] isEqualToString:@"customer-shipping-logistics"]) { sym = @"box.truck"; icColor = [UIColor systemOrangeColor]; }
    else if ([row[0] isEqualToString:@"customer-shipping-address"]) { sym = @"mappin.and.ellipse"; icColor = [UIColor systemTealColor]; }
    else if ([row[0] isEqualToString:@"customer-shipping-import"]) {
        titleColor = WXCustomerBrandColor(); sym = @"doc.on.clipboard"; icColor = WXCustomerBrandColor();
    } else if ([row[0] isEqualToString:@"customer-composer"]) { sym = @"sparkles"; icColor = WXCustomerBrandColor(); }
    else if ([row[0] isEqualToString:@"customer-schedule"]) { sym = @"calendar.badge.clock"; icColor = [UIColor systemBlueColor]; }
    else if ([row[0] isEqualToString:@"customer-copy-summary"]) { sym = @"doc.on.doc"; icColor = [UIColor systemBlueColor]; }
    else if ([row[0] isEqualToString:@"customer-resend-claim"]) { sym = @"key.fill"; icColor = [UIColor systemOrangeColor]; }
    else if ([row[0] isEqualToString:@"customer-member-link"]) { sym = @"link"; icColor = [UIColor systemTealColor]; }
    else if ([row[0] isEqualToString:@"customer-tags"]) { sym = @"tag.fill"; icColor = [UIColor systemOrangeColor]; }
    else if ([row[0] isEqualToString:@"customer-toggle-ledger"]) {
        titleColor = WXCustomerBrandColor();
        sym = self.ledgerExpanded ? @"chevron.up.circle.fill" : @"chevron.down.circle.fill";
        icColor = WXCustomerBrandColor();
    }
    else if ([row[0] isEqualToString:@"customer-query-permission"]) { sym = @"checkmark.shield"; icColor = [UIColor systemIndigoColor]; }
    else if ([row[0] isEqualToString:@"customer-referrals"]) { sym = @"person.2.fill"; icColor = [UIColor systemPurpleColor]; }
    else if ([row[0] isEqualToString:@"customer-purchases"]) { sym = @"shippingbox"; }
    else if ([row[0] isEqualToString:@"customer-points"]) { sym = @"cylinder"; }
    else if ([row[0] hasPrefix:@"reverse:"]) {
        if ([row[1] hasPrefix:@"采购"]) { titleColor = [UIColor systemGreenColor]; sym = @"arrow.down.left.circle.fill"; icColor = [UIColor systemGreenColor]; }
        else if ([row[1] hasPrefix:@"退货"]) { titleColor = [UIColor systemRedColor]; sym = @"arrow.uturn.backward.circle.fill"; icColor = [UIColor systemRedColor]; }
        else if ([row[1] hasPrefix:@"兑换"]) { titleColor = [UIColor systemBlueColor]; sym = @"gift.circle.fill"; icColor = [UIColor systemBlueColor]; }
        else if ([row[1] hasPrefix:@"推荐"]) { titleColor = [UIColor systemOrangeColor]; sym = @"person.2.circle.fill"; icColor = [UIColor systemOrangeColor]; }
        else { sym = @"slider.horizontal.3"; icColor = [UIColor systemGrayColor]; }
    } else if ([row[1] hasPrefix:@"商城兑换"] || [row[1] hasPrefix:@"月榜奖励"] ||
               [row[1] hasPrefix:@"周榜奖励"] || [row[1] hasPrefix:@"荣誉奖励"] ||
               [row[1] hasPrefix:@"后台调账"] || [row[1] hasPrefix:@"云端同步"]) {
        BOOL isRedeem = [row[1] hasPrefix:@"商城兑换"];
        titleColor = isRedeem ? [UIColor systemBlueColor] : [UIColor systemTealColor];
        sym = isRedeem ? @"gift.fill" : @"icloud.and.arrow.down.fill";
        icColor = titleColor;
    } else if ([row[0] isEqualToString:@"freight-account"] || indexPath.section == 3) {
        sym = @"truck.box";
    } else if (indexPath.section == 2) {
        sym = @"clock.arrow.circlepath"; icColor = [UIColor systemGrayColor];
    }
    WXUIStyleCell(cell);
    cell.imageView.image = WXCustomerRowIcon(sym, icColor);
    cell.textLabel.textColor = titleColor;
    cell.textLabel.font = [UIFont preferredFontForTextStyle:enabled ? UIFontTextStyleHeadline : UIFontTextStyleBody];
    cell.detailTextLabel.text = row[2];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    for (UILabel *label in @[cell.textLabel, cell.detailTextLabel]) {
        label.adjustsFontForContentSizeCategory = YES;
        label.numberOfLines = 0;
    }
    cell.accessoryType = enabled ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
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
                    [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) { if (ok) dispatch_async(dispatch_get_main_queue(), reverse); }];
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
