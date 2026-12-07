#import "WXMemberCustomerVC.h"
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
    NSString *recipient = WXShippingMatch(text, @"(?:收货人|收件人|姓名)[：:\\s]*([^\\s，,；;]+)");
    NSString *phone = WXShippingMatch(text, @"(?<![0-9])(1[3-9][0-9]{9})(?![0-9])");
    NSString *address = WXShippingMatch(text, @"(?:收货地址|收件地址|详细地址|地址)[：:\\s]*(.+)");
    if (phone.length && (!recipient.length || !address.length)) {
        NSRange number = [text rangeOfString:phone];
        if (!recipient.length) recipient = WXShippingMatch([text substringToIndex:number.location],
            @"([\\p{L}·]{2,12})[\\s，,；;]*$");
        if (!address.length) address = [[text substringFromIndex:NSMaxRange(number)] stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \r\n\t，,；;"]];
    }
    if (!address.length) {
        for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if (![WXPointsStore shippingProvinceFromAddress:line].length) continue;
            address = line;
            break;
        }
    }
    return @{@"recipient":recipient, @"phone":phone, @"address":address,
        @"province":[WXPointsStore shippingProvinceFromAddress:address]};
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
    self.title = @"粘贴收货信息";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    NSLayoutYAxisAnchor *bottom = self.view.safeAreaLayoutGuide.bottomAnchor;
    if (@available(iOS 15.0, *)) bottom = self.view.keyboardLayoutGuide.topAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:bottom],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    self.hint = [UILabel new];
    self.hint.numberOfLines = 0;
    self.hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.hint.textColor = UIColor.secondaryLabelColor;
    self.hint.text = @"长按下方输入框，粘贴客户发来的收货信息。";
    [stack addArrangedSubview:self.hint];
    self.source = [UITextView new];
    self.source.accessibilityIdentifier = @"shipping-paste-source";
    self.source.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.source.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.source.layer.cornerRadius = 10;
    self.source.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    self.source.delegate = self;
    [stack addArrangedSubview:self.source];
    [self.source.heightAnchor constraintEqualToConstant:120].active = YES;
    NSMutableArray *fields = [NSMutableArray array];
    for (NSString *name in @[@"收货人", @"手机号", @"详细地址", @"省份（选填）"]) {
        UILabel *label = [UILabel new];
        label.text = name;
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        [stack addArrangedSubview:label];
        UITextField *field = [UITextField new];
        field.borderStyle = UITextBorderStyleRoundedRect;
        field.accessibilityLabel = name;
        field.delegate = self;
        [stack addArrangedSubview:field];
        [field.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        [fields addObject:field];
    }
    self.fields = [fields copy];
    self.fields[1].keyboardType = UIKeyboardTypePhonePad;
    [self.fields[2] addTarget:self action:@selector(addressFieldDidChange) forControlEvents:UIControlEventEditingChanged];
    if (self.initialValues.count) {
        self.title = @"编辑收货信息";
        NSArray *keys = @[@"recipient", @"phone", @"address", @"province"];
        for (NSUInteger i = 0; i < keys.count; i++) {
            self.fields[i].text = self.initialValues[keys[i]] ?: @"";
        }
        self.navigationItem.rightBarButtonItem.enabled = [[self.initialValues[@"address"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] > 0;
        self.hint.text = @"可直接修改下方字段，或粘贴新文本重新识别。";
    }
}
- (void)addressFieldDidChange {
    NSString *address = [self.fields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.navigationItem.rightBarButtonItem.enabled = address.length > 0;
}
- (void)textViewDidChange:(UITextView *)textView {
    NSDictionary *parsed = textView.text.length <= 3000 ? WXShippingFromText(textView.text ?: @"") : @{};
    BOOL recognized = [parsed[@"address"] length] > 0 && ([parsed[@"phone"] length] || [parsed[@"province"] length]);
    NSArray *keys = @[@"recipient", @"phone", @"address", @"province"];
    if (recognized) {
        for (NSUInteger i = 0; i < keys.count; i++) self.fields[i].text = parsed[keys[i]];
    }
    NSString *address = [self.fields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.navigationItem.rightBarButtonItem.enabled = recognized || address.length > 0;
    if (!textView.text.length) {
        self.hint.text = self.initialValues.count
            ? @"可直接修改下方字段，或粘贴新文本重新识别。"
            : @"长按下方输入框，粘贴客户发来的收货信息。";
    } else {
        self.hint.text = recognized
            ? @"请核对识别结果，确认后保存。"
            : (address.length > 0 ? @"未识别到有效地址，已保留当前字段，可直接修改或粘贴完整信息。" : @"未识别到有效地址，请粘贴完整的收货信息。");
    }
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}
- (void)save {
    NSString *address = [self.fields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!address.length) {
        self.hint.text = @"请填写详细地址。";
        [self.fields[2] becomeFirstResponder];
        return;
    }
    NSString *province = [WXPointsStore shippingProvinceFromAddress:self.fields[3].text];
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
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.records.count ? @"推荐奖励流水" : @"暂无推荐记录";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.records.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"referral"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"referral"];
    WXPointsRecord *record = self.records[path.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%lu 人 · %ld 积分%@",
        (unsigned long)record.referralCount, (long)record.delta, record.reversed ? @" · 已撤销" : @""];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · 每人 %lu 积分",
        record.date, (unsigned long)record.referralRate];
    cell.textLabel.numberOfLines = cell.detailTextLabel.numberOfLines = 0;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}
@end

static UIColor *WXCustomerBrandColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.35 green:0.76 blue:0.66 alpha:1.0]
            : [UIColor colorWithRed:0.08 green:0.35 blue:0.28 alpha:1.0];
    }];
}

static UIImage *WXCustomerRowIcon(NSString *symbol, UIColor *tint) {
    if (!symbol.length) return nil;
    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [tint getRed:&r green:&g blue:&b alpha:&a];
    NSString *key = [NSString stringWithFormat:@"%@:%.2f:%.2f:%.2f", symbol, r, g, b];
    UIImage *cached = cache[key];
    if (cached) return cached;
    CGSize sz = CGSizeMake(28, 28);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[tint colorWithAlphaComponent:0.13] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:8] fill];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
        UIImage *sym = [[UIImage systemImageNamed:symbol withConfiguration:cfg] imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (sym) {
            CGSize s = sym.size;
            [sym drawInRect:CGRectMake((sz.width - s.width) / 2.0, (sz.height - s.height) / 2.0, s.width, s.height)];
        }
    }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (img) cache[key] = img;
    return img;
}

@interface WXMemberCustomerVC ()
@property (nonatomic, copy) NSString *wxid;
@property (nonatomic, copy) NSArray<NSArray<NSArray<NSString *> *> *> *sections;
@property (nonatomic, assign) BOOL hasAppeared;
@end

@implementation WXMemberCustomerVC

- (instancetype)initWithWxid:(NSString *)wxid {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) _wxid = [wxid copy];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 12;
    self.navigationController.navigationBar.tintColor = WXCustomerBrandColor();
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXRepFollowChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:@"WXMemberLevelsDidChange" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(followUpDidChange:)
        name:WXPointsDidPullCloudNotification object:nil];
    [self reloadCustomer];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.hasAppeared) [self reloadCustomer];
    self.hasAppeared = YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:20.0 completion:^(NSDictionary *result, NSError *error) {
        if ([result[@"applied"] unsignedIntegerValue] > 0) [weakSelf reloadCustomer];
    }];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIStackView *)headerMetricWithValue:(NSString *)value title:(NSString *)title {
    UILabel *val = [UILabel new];
    val.text = value;
    val.font = [UIFont monospacedDigitSystemFontOfSize:21 weight:UIFontWeightBold];
    val.textColor = [UIColor whiteColor];
    UILabel *cap = [UILabel new];
    cap.text = title;
    cap.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    cap.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.75];
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[val, cap]];
    col.axis = UILayoutConstraintAxisVertical;
    col.spacing = 2;
    return col;
}

- (UIButton *)quickActionButtonWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    btn.layer.cornerRadius = 13;
    btn.tintColor = tint;
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn.heightAnchor constraintEqualToConstant:62].active = YES;

    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol withConfiguration:cfg]];
    iv.tintColor = tint;
    iv.contentMode = UIViewContentModeCenter;
    iv.userInteractionEnabled = NO;

    UILabel *lb = [UILabel new];
    lb.text = title;
    lb.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    lb.textColor = [UIColor labelColor];
    lb.textAlignment = NSTextAlignmentCenter;
    lb.userInteractionEnabled = NO;

    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[iv, lb]];
    col.axis = UILayoutConstraintAxisVertical;
    col.alignment = UIStackViewAlignmentCenter;
    col.spacing = 5;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    col.userInteractionEnabled = NO;
    [btn addSubview:col];
    [NSLayoutConstraint activateConstraints:@[
        [col.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
        [col.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
    ]];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)updateHeaderWithLevel:(NSString *)level points:(NSInteger)points meters:(NSInteger)meters
                  redemptions:(NSUInteger)redemptions referrals:(NSUInteger)referrals {
    CGFloat width = MAX(300, self.tableView.bounds.size.width);
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 286)];
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithRed:0.08 green:0.35 blue:0.28 alpha:1.0];
    card.layer.cornerRadius = 18;
    [wrapper addSubview:card];

    UIView *badgeBox = [UIView new];
    badgeBox.translatesAutoresizingMaskIntoConstraints = NO;
    badgeBox.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18];
    badgeBox.layer.cornerRadius = 11;
    UILabel *badge = [UILabel new];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.text = level ?: @"普通会员";
    badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    badge.textColor = [UIColor whiteColor];
    [badgeBox addSubview:badge];
    [NSLayoutConstraint activateConstraints:@[
        [badge.leadingAnchor constraintEqualToAnchor:badgeBox.leadingAnchor constant:10],
        [badge.trailingAnchor constraintEqualToAnchor:badgeBox.trailingAnchor constant:-10],
        [badge.topAnchor constraintEqualToAnchor:badgeBox.topAnchor constant:4],
        [badge.bottomAnchor constraintEqualToAnchor:badgeBox.bottomAnchor constant:-4],
    ]];

    UILabel *sub = [UILabel new];
    sub.text = @"会员概览";
    sub.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    sub.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.75];

    UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[badgeBox, [UIView new], sub]];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.alignment = UIStackViewAlignmentCenter;

    UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self headerMetricWithValue:[NSString stringWithFormat:@"%ld", (long)points] title:@"当前积分"],
        [self headerMetricWithValue:[NSString stringWithFormat:@"%ld 米", (long)meters] title:@"累计采购"]
    ]];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 12;

    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self headerMetricWithValue:[NSString stringWithFormat:@"%lu 人", (unsigned long)referrals] title:@"推荐伙伴"],
        [self headerMetricWithValue:[NSString stringWithFormat:@"%lu 次", (unsigned long)redemptions] title:@"已兑换"]
    ]];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 12;

    // 升级进度条
    WXSettings *cfg = [WXSettings shared];
    NSDictionary *curLv = [cfg levelForMeters:meters];
    NSDictionary *nextLv = [cfg nextLevelForMeters:meters];
    float progress = 1.0f;
    NSString *progressText = @"已达最高会员等级";
    if (nextLv) {
        NSInteger curMin = [curLv[@"minMeters"] integerValue];
        NSInteger nextMin = [nextLv[@"minMeters"] integerValue];
        NSInteger span = MAX(1, nextMin - curMin);
        NSInteger gap = MAX(0, nextMin - meters);
        progress = (float)MIN(1.0, MAX(0.0, (double)(meters - curMin) / (double)span));
        progressText = [NSString stringWithFormat:@"%@还差 %ld 米升至「%@」",
                        (gap <= 300 && gap > 0) ? @"🔥 " : @"", (long)gap, nextLv[@"name"] ?: @"下一等级"];
    }
    UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    bar.progress = progress;
    bar.progressTintColor = [UIColor colorWithRed:0.45 green:0.92 blue:0.72 alpha:1.0];
    bar.trackTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.20];
    bar.layer.cornerRadius = 3;
    bar.clipsToBounds = YES;
    [bar.heightAnchor constraintEqualToConstant:6].active = YES;

    UILabel *progLabel = [UILabel new];
    progLabel.text = progressText;
    progLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    progLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.86];

    UIStackView *progBox = [[UIStackView alloc] initWithArrangedSubviews:@[bar, progLabel]];
    progBox.axis = UILayoutConstraintAxisVertical;
    progBox.spacing = 5;

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, row1, row2, progBox]];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 12;
    [card addSubview:content];

    // 第一屏 4 枚圆角快捷操作钮
    UIStackView *quickBar = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self quickActionButtonWithTitle:@"写跟进" symbol:@"sparkles" tint:WXCustomerBrandColor() action:@selector(quickFollowUp)],
        [self quickActionButtonWithTitle:@"发专链" symbol:@"link" tint:[UIColor systemTealColor] action:@selector(quickMemberLink)],
        [self quickActionButtonWithTitle:@"复制账单" symbol:@"doc.on.doc" tint:[UIColor systemBlueColor] action:@selector(quickCopySummary)],
        [self quickActionButtonWithTitle:@"补认领码" symbol:@"key.fill" tint:[UIColor systemOrangeColor] action:@selector(quickResendClaim)]
    ]];
    quickBar.translatesAutoresizingMaskIntoConstraints = NO;
    quickBar.axis = UILayoutConstraintAxisHorizontal;
    quickBar.distribution = UIStackViewDistributionFillEqually;
    quickBar.spacing = 10;
    [wrapper addSubview:quickBar];

    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:20],
        [card.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-20],
        [card.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:12],
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [quickBar.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:20],
        [quickBar.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-20],
        [quickBar.topAnchor constraintEqualToAnchor:card.bottomAnchor constant:12],
        [quickBar.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-6],
    ]];
    self.tableView.tableHeaderView = wrapper;
}

- (void)quickFollowUp {
    [self tableView:self.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
}
- (void)quickMemberLink {
    if (!self.wxid.length) return;
    [WXUIHelper presentMemberLinkPopupForWxid:self.wxid fromViewController:self];
}
- (void)quickCopySummary {
    [self tableView:self.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:2]];
}
- (void)quickResendClaim {
    if (!self.wxid.length) return;
    [WXUIHelper presentClaimCodePopupForWxid:self.wxid regenerate:YES fromViewController:self];
}

- (void)followUpDidChange:(NSNotification *)notification {
    if (self.viewIfLoaded.window && self.navigationController.topViewController == self) [self reloadCustomer];
}

- (void)reloadCustomer {
    WXPointsStore *store = [WXPointsStore sharedStore];
    self.wxid = [store resolvedWxidForWxid:self.wxid];
    WXRepCustomer *customer = [WXRepurchaseEngine customerForWxid:self.wxid];
    self.title = [store aliasForWxid:self.wxid];

    NSString *status = customer ? [WXRepCommon stateTitle:customer.state] : @"等待账本更新";
    if ([WXRepCommon isFollowedToday:self.wxid]) status = @"今日已跟进";
    NSString *schedule = [WXRepCommon scheduledFollowUpDayForWxid:self.wxid];
    NSString *next = schedule.length ? [WXRepCommon formatDate:[WXRepCommon dateFromDayKey:schedule]] : @"选一个日期回到跟进名单";
    NSMutableArray *followUp = [NSMutableArray arrayWithArray:@[
        @[@"customer-composer", @"客户跟进", [NSString stringWithFormat:@"%@ · %@", status,
            [WXRepCommon latestFollowUpForWxid:self.wxid][@"result"] ?: @"查看草稿或更新结果"]],
        @[@"customer-schedule", @"安排下一次跟进", next]
    ]];
    NSString *cycle = customer.cycleTrusted ? [NSString stringWithFormat:@"参考周期 %.0f 天", customer.avgCycleDays] : @"采购周期观察中";
    if (customer.lastPurchase) {
        [followUp addObject:@[@"", @"上次采购", [NSString stringWithFormat:@"%@ · %@",
                            [WXRepCommon formatDate:customer.lastPurchase], cycle]]];
    }

    NSInteger meters = [store metersForWxid:self.wxid], points = [store pointsForWxid:self.wxid];
    NSString *level = [[WXSettings shared] levelForMeters:meters][@"name"] ?: @"未分级";
    NSUInteger redemptions = [store redemptionCountForWxid:self.wxid];
    NSUInteger referrals = [store referralCountForWxid:self.wxid];
    [self updateHeaderWithLevel:level points:points meters:meters redemptions:redemptions referrals:referrals];
    NSString *copySubtitle = referrals > 0
        ? [NSString stringWithFormat:@"%@ · 积分 %ld · 采购 %ld 米 · 已兑换 %lu 次 · 推荐 %lu 人",
           level, (long)points, (long)meters, (unsigned long)redemptions, (unsigned long)referrals]
        : [NSString stringWithFormat:@"%@ · 积分 %ld · 采购 %ld 米 · 已兑换 %lu 次",
           level, (long)points, (long)meters, (unsigned long)redemptions];
    NSMutableArray *ledger = [NSMutableArray arrayWithObject:@[@"customer-copy-summary", @"复制积分概览（发给客户）",
        copySubtitle]];
    [ledger addObject:@[@"customer-resend-claim", @"补发认领码", @"重新生成认领码并显示，老客户重发也走这里"]];
    [ledger addObject:@[@"customer-member-link", @"会员专链", @"显示该客户的专属链接，复制发给客户"]];
    [ledger addObject:@[@"customer-query-permission", @"客户查询权限",
        [store queryAllowedForWxid:self.wxid] ? @"已授权 · 客户可查询自己的积分和等级" : @"未授权 · 点此设置"]];
    [ledger addObject:@[@"customer-referrals", @"推荐伙伴",
        [NSString stringWithFormat:@"累计 %lu 人 · 查看推荐流水", (unsigned long)[store referralCountForWxid:self.wxid]]]];
    NSArray<WXPointsRecord *> *records = [store recordsForWxid:self.wxid limit:20];
    for (WXPointsRecord *record in records) {
        NSString *kind = [record.kind isEqualToString:WXMemberRedemptionKind] ? @"兑换"
            : (record.meters < 0 ? @"退货" : (record.meters > 0 ? @"采购" : @"积分调整"));
        if (record.fromCloud) {
            if ([record.kind isEqualToString:WXMemberRedemptionKind]) kind = @"商城兑换";
            else if ([record.kind isEqualToString:@"reward"]) kind = @"周榜奖励";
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
    if (!records.count) [ledger addObject:@[@"", @"暂无交易流水", @"客户产生采购或积分调整后会显示在这里"]];

    NSMutableArray *history = [NSMutableArray array];
    for (NSDictionary *record in [WXRepCommon followHistory]) {
        if (![record[@"wxid"] isEqualToString:self.wxid]) continue;
        NSString *note = [record[@"note"] isKindOfClass:[NSString class]] ? record[@"note"] : @"";
        NSString *result = record[@"result"] ?: @"已跟进";
        NSString *stamp = record[@"stamp"] ?: @"";
        [history addObject:@[@"", result, note.length ? [NSString stringWithFormat:@"%@ · %@", stamp, note] : stamp]];
        if (history.count == 5) break;
    }
    if (!history.count) [history addObject:@[@"", @"暂无跟进记录", @"联系客户后，在话术页标记已跟进"]];
    NSDictionary *shipping = [store shippingForWxid:self.wxid];
    NSString *address = shipping[@"address"] ?: @"";
    NSString *contact = [@[shipping[@"recipient"] ?: @"", shipping[@"phone"] ?: @""] componentsJoinedByString:@" "];
    contact = [contact stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *shippingDetail = address.length
        ? (contact.length ? [NSString stringWithFormat:@"%@\n%@", contact, address] : address) : @"填写或从剪贴板导入";
    NSArray *delivery = @[
        @[@"customer-shipping-express", @"快递", [shipping[@"express"] length] ? shipping[@"express"] :
            ([shipping[@"method"] isEqualToString:@"快递"] ? @"原发货方式 · 请填写快递名称" : @"填写快递名称")],
        @[@"customer-shipping-logistics", @"物流", [shipping[@"logistics"] length] ? shipping[@"logistics"] :
            ([shipping[@"method"] isEqualToString:@"物流"] ? @"原发货方式 · 请填写物流名称" : @"填写物流名称")],
        @[@"customer-shipping-address", @"收货信息", shippingDetail],
        @[@"customer-shipping-import", @"粘贴导入收货信息", @"自动识别收货人、手机号和省份，确认后保存"]
    ];
    self.sections = @[delivery, followUp, ledger, history];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.sections[section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"收货与发货", @"复购跟进", @"会员账本 · 最近 20 笔", @"跟进历史 · 最近 5 次"][section];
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
    else if ([row[0] isEqualToString:@"customer-query-permission"]) { sym = @"checkmark.shield"; icColor = [UIColor systemIndigoColor]; }
    else if ([row[0] isEqualToString:@"customer-referrals"]) { sym = @"person.2.fill"; icColor = [UIColor systemPurpleColor]; }
    else if ([row[0] hasPrefix:@"reverse:"]) {
        if ([row[1] hasPrefix:@"采购"]) { titleColor = [UIColor systemGreenColor]; sym = @"arrow.down.left.circle.fill"; icColor = [UIColor systemGreenColor]; }
        else if ([row[1] hasPrefix:@"退货"]) { titleColor = [UIColor systemRedColor]; sym = @"arrow.uturn.backward.circle.fill"; icColor = [UIColor systemRedColor]; }
        else if ([row[1] hasPrefix:@"兑换"]) { titleColor = [UIColor systemBlueColor]; sym = @"gift.circle.fill"; icColor = [UIColor systemBlueColor]; }
        else if ([row[1] hasPrefix:@"推荐"]) { titleColor = [UIColor systemOrangeColor]; sym = @"person.2.circle.fill"; icColor = [UIColor systemOrangeColor]; }
        else { sym = @"slider.horizontal.3"; icColor = [UIColor systemGrayColor]; }
    } else if ([row[1] hasPrefix:@"商城兑换"] || [row[1] hasPrefix:@"周榜奖励"] ||
               [row[1] hasPrefix:@"荣誉奖励"] || [row[1] hasPrefix:@"后台调账"] ||
               [row[1] hasPrefix:@"云端同步"]) {
        BOOL isRedeem = [row[1] hasPrefix:@"商城兑换"];
        titleColor = isRedeem ? [UIColor systemBlueColor] : [UIColor systemTealColor];
        sym = isRedeem ? @"gift.fill" : @"icloud.and.arrow.down.fill";
        icColor = titleColor;
    } else if (indexPath.section == 3) {
        sym = @"clock.arrow.circlepath"; icColor = [UIColor systemGrayColor];
    } else if ([row[1] isEqualToString:@"上次采购"]) {
        sym = @"bag.fill"; icColor = WXCustomerBrandColor();
    }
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

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *action = self.sections[indexPath.section][indexPath.row][0];
    if ([action isEqualToString:@"customer-referrals"]) {
        UITableViewController *controller = [[WXReferralHistoryVC alloc] initWithWxid:self.wxid];
        [self.navigationController pushViewController:controller animated:YES];
        return;
    }
    if ([action hasPrefix:@"reverse:"]) {
        NSString *recordID = [action substringFromIndex:8];
        NSString *summary = self.sections[indexPath.section][indexPath.row][1];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"撤销这笔流水？"
            message:[NSString stringWithFormat:@"%@\n\n确认后将自动回退对应积分、米数、兑换/推荐统计并标记为已撤销。", summary]
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"撤销记账" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            void (^reverse)(void) = ^{
                NSError *error = nil;
                if ([[WXPointsStore sharedStore] reverseRecord:recordID forWxid:self.wxid error:&error]) [self reloadCustomer];
                else {
                    UIAlertController *failure = [UIAlertController alertControllerWithTitle:@"未能撤销"
                        message:error.localizedDescription ?: @"请刷新账本后再试。" preferredStyle:UIAlertControllerStyleAlert];
                    [failure addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                    dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:failure animated:YES completion:nil]; });
                }
            };
            if ([[WXSettings shared] isActionProtected:@"undo"]) {
                [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) { if (ok) dispatch_async(dispatch_get_main_queue(), reverse); }];
            } else reverse();
        }]];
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
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"客户积分查询"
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"客户查询权限"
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)saveShippingFields:(NSDictionary *)fields {
    if ([[WXPointsStore sharedStore] updateShipping:fields forWxid:self.wxid]) [self reloadCustomer];
    else [self shippingAlert:@"收货信息未保存" message:@"请稍后重试。"];
}

- (void)editShippingProvider:(NSString *)key title:(NSString *)title {
    NSDictionary *current = [[WXPointsStore sharedStore] shippingForWxid:self.wxid];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[@"填写" stringByAppendingString:title]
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
    UIAlertController *options = [UIAlertController alertControllerWithTitle:@"安排下一次跟进"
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
    UIAlertController *error = [UIAlertController alertControllerWithTitle:@"跟进日期未保存"
        message:@"请稍后重试。" preferredStyle:UIAlertControllerStyleAlert];
    [error addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:error animated:YES completion:nil];
}
@end
