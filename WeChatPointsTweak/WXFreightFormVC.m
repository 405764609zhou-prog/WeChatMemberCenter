#import "WXFreightFormVC.h"
#import "WXFreightStore.h"
#import "WXMemberUI.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXAppLock.h"
#import "WXUIHelper.h"
#import "WXMemberCustomerVC.h"

#pragma mark - WXFreightExpiryVC

@interface WXFreightExpiryVC ()
@property (nonatomic, strong) UIDatePicker *picker;
@end

@implementation WXFreightExpiryVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"自定义到期日期";
    self.picker = [UIDatePicker new];
    self.picker.datePickerMode = UIDatePickerModeDate;
    self.picker.preferredDatePickerStyle = UIDatePickerStyleInline;
    self.picker.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    self.picker.calendar = calendar;
    self.picker.timeZone = calendar.timeZone;
    NSDate *today = [calendar startOfDayForDate:NSDate.date];
    self.picker.minimumDate = today;
    id existing = [NSUserDefaults.standardUserDefaults objectForKey:@"WXFreightDefaultCustomDay"];
    if ([existing isKindOfClass:NSDate.class] && [existing compare:today] != NSOrderedAscending) self.picker.date = existing;
    UIButton *save = WXUIAction(@"保存到期日期", @"checkmark", YES);
    [save addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    UILabel *tip = WXUILabel(@"所选日期当天可用，到期设置用于新发放和手动退回的补贴。",
        UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    WXUIInstallForm(self, WXUIStack(@[WXUICardWithContent(self.picker, nil, 8), tip, save],
        UILayoutConstraintAxisVertical, 12));
}

- (void)save {
    NSDate *now = NSDate.date;
    NSDate *end = [WXFreightStore expirationFromDate:now preset:@"custom" customDay:self.picker.date];
    if (!end || [end compare:now] != NSOrderedDescending) {
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"日期无效"
            message:@"请选择今天或之后的日期。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (self.saveDay) self.saveDay(self.picker.date);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - WXFreightFormVC (单人/通用金额表单，内置快捷金额胶囊)

@interface WXFreightFormVC ()
@property (nonatomic, strong) UITextField *amount;
@property (nonatomic, strong) UITextField *note;
@property (nonatomic, strong) UILabel *estimate;
@end

@implementation WXFreightFormVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    NSMutableArray *intro = [NSMutableArray arrayWithObject:WXUILabel(self.scopeText, UIFontTextStyleHeadline, UIColor.labelColor)];
    if (self.balanceText.length) {
        UILabel *bal = WXUILabel(self.balanceText, UIFontTextStyleTitle2, WXUIAccent());
        bal.font = WXUIMonospacedFont(22.0, UIFontWeightBold);
        [intro addObject:bal];
    }
    UIView *hero = WXUICardWithContent(WXUIStack(intro, UILayoutConstraintAxisVertical, 6), nil, 16);

    self.amount = [self fieldWithLabel:self.batchCount ? @"每位客户操作金额" : @"操作金额"];
    self.amount.accessibilityIdentifier = @"freight-form-amount";
    self.amount.keyboardType = UIKeyboardTypeDecimalPad;
    self.amount.font = WXUIMonospacedFont(24.0, UIFontWeightBold);
    self.amount.placeholder = @"0.00";
    UILabel *yuanPrefix = [UILabel new];
    yuanPrefix.text = @" ¥ ";
    yuanPrefix.font = self.amount.font;
    yuanPrefix.textColor = UIColor.labelColor;
    [yuanPrefix sizeToFit];
    self.amount.leftView = yuanPrefix;
    self.amount.leftViewMode = UITextFieldViewModeAlways;
    self.amount.text = self.initialAmount;
    self.amount.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self.view action:@selector(endEditing:)];
    [self.amount addTarget:self action:@selector(updatePreview) forControlEvents:UIControlEventEditingChanged];

    __weak typeof(self) weakSelf = self;
    NSArray<NSString *> *presetAmounts = @[@"10", @"20", @"50", @"100", @"200"];
    UIView *quickBar = [WXMemberUI quickChipBarWithTitles:@[@"¥10", @"¥20", @"¥50", @"¥100", @"¥200"]
                                                 onSelect:^(NSUInteger index, NSString *title) {
        if (index < presetAmounts.count) {
            weakSelf.amount.text = presetAmounts[index];
            [weakSelf updatePreview];
        }
    }];

    self.note = [self fieldWithLabel:@"操作备注"];
    self.note.placeholder = @"选填";
    self.note.text = self.initialNote;
    NSMutableArray *fieldItems = [NSMutableArray arrayWithObjects:
        [WXMemberUI formInputFieldContainerWithTitle:(self.batchCount ? @"每位客户金额（元）" : @"操作金额（元）")
                                            required:YES field:self.amount],
        quickBar,
        [WXMemberUI formInputFieldContainerWithTitle:@"操作备注" required:NO field:self.note],
        nil];
    if (self.expiryText.length) {
        [fieldItems addObject:[WXMemberUI formInputFieldContainerWithTitle:@"有效期限" required:NO
            field:WXUILabel(self.expiryText, UIFontTextStyleSubheadline, UIColor.secondaryLabelColor)]];
    }
    UIStackView *fields = WXUIStack(fieldItems, UILayoutConstraintAxisVertical, 12);
    UIStackView *content = WXUIStack(@[hero, WXUICardWithContent(fields, nil, 16)], UILayoutConstraintAxisVertical, 12);
    if (self.batchCount) {
        self.estimate = WXUILabel(nil, UIFontTextStyleTitle3, WXUIAccent());
        self.estimate.accessibilityIdentifier = @"freight-batch-estimate";
        UIView *preview = WXUICardWithContent(WXUIStack(@[
            WXUILabel(@"执行预览", UIFontTextStyleHeadline, UIColor.labelColor), self.estimate
        ], UILayoutConstraintAxisVertical, 6), WXUIAccentSurface(), 16);
        [content addArrangedSubview:preview];
    }
    UIButton *button = WXUIAction(self.actionTitle, @"checkmark", YES);
    button.accessibilityIdentifier = @"freight-form-submit";
    [button addTarget:self action:@selector(submitForm) forControlEvents:UIControlEventTouchUpInside];
    [content addArrangedSubview:button];
    WXUIInstallForm(self, content);
    [self updatePreview];
}

- (UITextField *)fieldWithLabel:(NSString *)label {
    UITextField *field = [WXMemberUI styledTextFieldWithPlaceholder:@""];
    field.accessibilityLabel = label;
    return field;
}

- (void)updatePreview {
    NSInteger cents = [WXFreightStore centsFromAmount:self.amount.text];
    BOOL valid = cents > 0 && self.batchCount <= (NSUInteger)(NSIntegerMax / cents);
    NSString *total = valid ? [NSString stringWithFormat:@"预计发放 %@ 元",
        [WXFreightStore amountFromCents:cents * (NSInteger)self.batchCount]] : @"填写金额后计算总额";
    self.estimate.text = [NSString stringWithFormat:@"%lu 位客户\n%@", (unsigned long)self.batchCount, total];
}

- (void)submitForm {
    NSInteger cents = [WXFreightStore centsFromAmount:self.amount.text];
    if (cents <= 0 || self.batchCount > (NSUInteger)(NSIntegerMax / cents)) {
        [self showMessage:@"金额无效" detail:@"请输入大于零的金额，最多两位小数。"];
        return;
    }
    [self.view endEditing:YES];
    if (self.submit) self.submit(self, cents, self.note.text ?: @"");
}

- (void)showMessage:(NSString *)title detail:(NSString *)detail {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

#pragma mark - WXFreightCustomerPickerVC (手动选择客户 / 预览名单，标注本月采购米数与退货米数)

@interface WXFreightCustomerPickerVC : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, assign) BOOL selectionMode; // YES=手动勾选客户, NO=只读预览名单
@property (nonatomic, assign) BOOL isDebitMode;
@property (nonatomic, assign) NSInteger debitCents;
@property (nonatomic, copy) NSArray<NSString *> *allWxids;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *monthlyBreakdown;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *freightBalances;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedSet;
@property (nonatomic, copy) void (^onFinishSelection)(NSSet<NSString *> *selected);
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, copy) NSString *filterLevelName; // nil = 全部等级
@property (nonatomic, copy) NSArray<NSString *> *filteredWxids;
@property (nonatomic, strong) UIStackView *levelFilterRow;
@end

@implementation WXFreightCustomerPickerVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 76.0;
    if (!self.selectedSet) self.selectedSet = [NSMutableSet set];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索客户名、手机号或标签";
    self.searchController.searchBar.tintColor = WXUIAccent();
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    if (self.selectionMode) {
        self.title = [NSString stringWithFormat:@"手动选择客户（已选 %lu）", (unsigned long)self.selectedSet.count];
        UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"确定" style:UIBarButtonItemStyleDone
                                                                target:self action:@selector(confirmSelection)];
        UIBarButtonItem *toggleAll = [[UIBarButtonItem alloc] initWithTitle:@"全选当前" style:UIBarButtonItemStylePlain
                                                                     target:self action:@selector(toggleSelectFiltered)];
        self.navigationItem.rightBarButtonItems = @[done, toggleAll];
    } else {
        self.title = [NSString stringWithFormat:@"预览名单（%lu 人）", (unsigned long)self.allWxids.count];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                                                                  style:UIBarButtonItemStyleDone
                                                                                 target:self
                                                                                 action:@selector(closePreview)];
    }

    [self buildLevelFilterHeader];
    [self applyFilters];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    WXUIFitTableHeader(self.tableView);
}

- (void)buildLevelFilterHeader {
    NSArray<NSDictionary *> *levels = [WXSettings shared].levels ?: @[];
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObject:@"全部"];
    for (NSDictionary *lv in levels) {
        NSString *name = lv[@"name"];
        if (name.length) [titles addObject:name];
    }
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.levelFilterRow = WXUIStack(@[], UILayoutConstraintAxisHorizontal, 8.0);
    self.levelFilterRow.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:self.levelFilterRow];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *t = titles[i];
        BOOL sel = (i == 0 && !self.filterLevelName) || [t isEqualToString:self.filterLevelName];
        UIButton *btn = [WXMemberUI quickChipButtonWithTitle:t selected:sel];
        if (!sel) btn.backgroundColor = WXUISurface();
        btn.tag = (NSInteger)i;
        [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakSelf.filterLevelName = (i == 0) ? nil : t;
            [weakSelf refreshFilterButtons];
            [weakSelf applyFilters];
        }] forControlEvents:UIControlEventTouchUpInside];
        [self.levelFilterRow addArrangedSubview:btn];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.levelFilterRow.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [self.levelFilterRow.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [self.levelFilterRow.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [self.levelFilterRow.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [self.levelFilterRow.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [scroll.heightAnchor constraintEqualToConstant:38.0],
    ]];
    NSString *legendText = self.isDebitMode
        ? @"口径：本月净采购 = 采购 − 退货；余额不足时扣至 ¥0.00，余额为 ¥0.00 自动跳过"
        : @"口径：本月净采购 = 采购 − 退货（> 0 计为当月已开单，≤ 0 计为当月未开单）";
    UILabel *legend = WXUILabel(legendText, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    WXUISetTableHeader(self.tableView, WXUIStack(@[scroll, legend], UILayoutConstraintAxisVertical, 8.0));
}

- (void)refreshFilterButtons {
    for (UIView *v in self.levelFilterRow.arrangedSubviews) {
        if (![v isKindOfClass:UIButton.class]) continue;
        UIButton *b = (UIButton *)v;
        NSString *t = [b titleForState:UIControlStateNormal];
        BOOL sel = (b.tag == 0 && !self.filterLevelName) || [t isEqualToString:self.filterLevelName];
        b.backgroundColor = sel ? WXUIAccentSurface() : WXUISurface();
        [b setTitleColor:(sel ? WXUIAccent() : UIColor.labelColor) forState:UIControlStateNormal];
        b.layer.borderWidth = sel ? 1.0 : 0.0;
        b.layer.borderColor = sel ? [WXUIAccent() colorWithAlphaComponent:0.45].CGColor : nil;
    }
}

- (void)applyFilters {
    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *cfg = [WXSettings shared];
    NSString *q = [[(self.searchController.searchBar.text ?: @"") stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *wxid in self.allWxids) {
        if (self.filterLevelName.length) {
            NSString *lv = [cfg levelForMeters:[store metersForWxid:wxid]][@"name"] ?: @"";
            if (![lv isEqualToString:self.filterLevelName]) continue;
        }
        if (q.length) {
            NSString *alias = [([store aliasForWxid:wxid] ?: @"") lowercaseString];
            NSString *phone = [([store shippingForWxid:wxid][@"phone"] ?: @"") lowercaseString];
            NSString *tags = [[[store tagsForWxid:wxid] componentsJoinedByString:@" "] lowercaseString];
            if (![alias containsString:q] && ![[wxid lowercaseString] containsString:q] &&
                ![phone containsString:q] && ![tags containsString:q]) {
                continue;
            }
        }
        [out addObject:wxid];
    }
    self.filteredWxids = out;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilters];
}

- (void)toggleSelectFiltered {
    if (!self.filteredWxids.count) return;
    BOOL allSelected = YES;
    for (NSString *w in self.filteredWxids) {
        if (![self.selectedSet containsObject:w]) { allSelected = NO; break; }
    }
    if (allSelected) {
        for (NSString *w in self.filteredWxids) [self.selectedSet removeObject:w];
    } else {
        for (NSString *w in self.filteredWxids) [self.selectedSet addObject:w];
    }
    self.title = [NSString stringWithFormat:@"手动选择客户（已选 %lu）", (unsigned long)self.selectedSet.count];
    [self.tableView reloadData];
}

- (void)confirmSelection {
    if (self.onFinishSelection) self.onFinishSelection([self.selectedSet copy]);
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)closePreview {
    if (self.presentingViewController) [self dismissViewControllerAnimated:YES completion:nil];
    else [self.navigationController popViewControllerAnimated:YES];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredWxids.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"freight-pick-card"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"freight-pick-card"];
        cell.backgroundColor = WXUISurface();
        UILabel *nameL = WXUILabel(@"", UIFontTextStyleSubheadline, UIColor.labelColor);
        nameL.tag = 7101;
        nameL.font = WXUIFont(15.5, UIFontWeightSemibold);
        nameL.numberOfLines = 1;
        nameL.lineBreakMode = NSLineBreakByTruncatingTail;
        [nameL setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UILabel *lvL = nil;
        UIView *lvPill = WXUIStatusPill(@"", nil, WXUIHonor(), [WXUIHonor() colorWithAlphaComponent:0.14], &lvL, NULL);
        lvPill.tag = 7102;
        lvL.tag = 7103;

        UIView *sp = [UIView new];
        [sp setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        UILabel *statusL = [UILabel new];
        statusL.tag = 7104;
        statusL.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightSemibold];
        statusL.textAlignment = NSTextAlignmentRight;
        [statusL setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [statusL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *topRow = WXUIStack(@[nameL, lvPill, sp, statusL], UILayoutConstraintAxisHorizontal, 7.0);
        topRow.alignment = UIStackViewAlignmentCenter;

        UILabel *metricsL = [UILabel new];
        metricsL.tag = 7105;
        metricsL.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
        metricsL.textColor = UIColor.secondaryLabelColor;
        metricsL.numberOfLines = 1;
        metricsL.adjustsFontSizeToFitWidth = YES;
        metricsL.minimumScaleFactor = 0.78;

        UIView *strip = [UIView new];
        strip.backgroundColor = WXUISecondarySurface();
        strip.layer.cornerCurve = kCACornerCurveContinuous;
        strip.layer.cornerRadius = 9.0;
        metricsL.translatesAutoresizingMaskIntoConstraints = NO;
        [strip addSubview:metricsL];
        [NSLayoutConstraint activateConstraints:@[
            [metricsL.leadingAnchor constraintEqualToAnchor:strip.leadingAnchor constant:10.0],
            [metricsL.trailingAnchor constraintEqualToAnchor:strip.trailingAnchor constant:-10.0],
            [metricsL.topAnchor constraintEqualToAnchor:strip.topAnchor constant:6.0],
            [metricsL.bottomAnchor constraintEqualToAnchor:strip.bottomAnchor constant:-6.0],
        ]];

        UIStackView *col = WXUIStack(@[topRow, strip], UILayoutConstraintAxisVertical, 7.0);
        col.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:col];
        [NSLayoutConstraint activateConstraints:@[
            [col.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:14.0],
            [col.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-10.0],
            [col.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10.0],
            [col.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10.0],
        ]];
    }
    NSString *wxid = self.filteredWxids[(NSUInteger)indexPath.row];
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *name = [store aliasForWxid:wxid] ?: wxid;
    NSString *lv = [[WXSettings shared] levelForMeters:[store metersForWxid:wxid]][@"name"] ?: @"普通会员";
    NSDictionary *mInfo = self.monthlyBreakdown[wxid];
    NSInteger mBuy = [mInfo[@"purchase"] integerValue];
    NSInteger mRet = [mInfo[@"return"] integerValue];
    NSInteger mNet = [mInfo[@"net"] integerValue];
    NSInteger balCents = [self.freightBalances[wxid] integerValue];

    UILabel *nameL = [cell.contentView viewWithTag:7101];
    UILabel *lvL = [cell.contentView viewWithTag:7103];
    UILabel *statusL = [cell.contentView viewWithTag:7104];
    UILabel *metricsL = [cell.contentView viewWithTag:7105];

    nameL.text = name;
    lvL.text = lv;
    metricsL.text = [NSString stringWithFormat:@"采 %ld 米 · 退 %ld 米 · 净 %ld 米 · 余额 ¥%@",
        (long)mBuy, (long)mRet, (long)mNet, [WXFreightStore amountFromCents:balCents]];

    if (self.isDebitMode && self.debitCents > 0) {
        if (balCents <= 0) {
            statusL.text = @"跳过";
            statusL.textColor = UIColor.tertiaryLabelColor;
        } else if (balCents < self.debitCents) {
            statusL.text = [NSString stringWithFormat:@"-¥%@→0", [WXFreightStore amountFromCents:balCents]];
            statusL.textColor = WXUIWarningColor();
        } else {
            statusL.text = [NSString stringWithFormat:@"-¥%@", [WXFreightStore amountFromCents:self.debitCents]];
            statusL.textColor = WXUIDangerColor();
        }
    } else {
        statusL.text = balCents > 0 ? [NSString stringWithFormat:@"¥%@", [WXFreightStore amountFromCents:balCents]] : @"";
        statusL.textColor = WXUIAccent();
    }

    if (self.selectionMode) {
        BOOL checked = [self.selectedSet containsObject:wxid];
        cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.tintColor = WXUIAccent();
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *wxid = self.filteredWxids[(NSUInteger)indexPath.row];
    if (self.selectionMode) {
        if ([self.selectedSet containsObject:wxid]) [self.selectedSet removeObject:wxid];
        else [self.selectedSet addObject:wxid];
        self.title = [NSString stringWithFormat:@"手动选择客户（已选 %lu）", (unsigned long)self.selectedSet.count];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    } else {
        WXMemberCustomerVC *vc = [[WXMemberCustomerVC alloc] initWithWxid:wxid];
        [self.navigationController pushViewController:vc animated:YES];
    }
}
@end

#pragma mark - WXFreightBatchResultNoticesVC (支持增加与扣除两种批次逐人复制通知)

@interface WXFreightBatchResultNoticesVC : UITableViewController
@property (nonatomic, copy) NSString *batch;
@property (nonatomic, assign) BOOL isDebit;
@property (nonatomic, copy) NSArray<NSString *> *customers;
@end

@implementation WXFreightBatchResultNoticesVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.isDebit ? @"扣减通知草稿" : @"补贴通知草稿";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.customers.count; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"点选客户复制专属通知文案，回到对应微信聊天粘贴发送。";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"freight-res-draft"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"freight-res-draft"];
    cell.textLabel.text = [WXPointsStore.sharedStore aliasForWxid:self.customers[(NSUInteger)path.row]];
    cell.imageView.image = WXUIIconBadge(@"text.bubble.fill", self.isDebit ? WXUIWarningColor() : WXUIAccent());
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    WXUIStyleCell(cell);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    NSString *customer = self.customers[(NSUInteger)path.row];
    NSDictionary *entry = self.isDebit
        ? [[WXFreightStore shared] debitEntryForBatch:self.batch customer:customer]
        : [[WXFreightStore shared] grantEntryForBatch:self.batch customer:customer];
    NSString *draft = [[WXSettings shared] freightNoticeForEntry:entry customer:customer];
    if (!draft.length) return;
    [self presentViewController:[WXUIHelper copyAlertWithTitle:(self.isDebit ? @"运费扣除通知" : @"运费发放通知")
                                                       message:draft
                                                      copyText:draft
                                               copyButtonTitle:@"复制通知"] animated:YES completion:nil];
}
@end

#pragma mark - WXFreightBatchVC (五选一批量发放 / 扣除运费补贴)

typedef NS_ENUM(NSInteger, WXFreightAudienceType) {
    WXFreightAudienceAll = 0,
    WXFreightAudienceOrderedThisMonth = 1,
    WXFreightAudienceNotOrderedThisMonth = 2,
    WXFreightAudienceByLevel = 3,
    WXFreightAudienceManual = 4
};

@interface WXFreightBatchVC ()
@property (nonatomic, strong) UISegmentedControl *modeSegment;   // 0 增加补贴, 1 扣除补贴
@property (nonatomic, assign) WXFreightAudienceType audienceType;
@property (nonatomic, strong) NSArray<UIButton *> *audienceButtons;
@property (nonatomic, strong) UIStackView *levelPickerContainer;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedLevelNames;
@property (nonatomic, strong) NSMutableSet<NSString *> *manualSelectedWxids;
@property (nonatomic, strong) UIButton *manualPickButton;
@property (nonatomic, strong) UIButton *previewListButton;

@property (nonatomic, strong) UITextField *amountField;
@property (nonatomic, strong) UIView *expiryCard;
@property (nonatomic, copy) NSString *expiryPreset; // permanent / 30d / 90d / month / yearEnd / custom
@property (nonatomic, strong) NSDate *customExpiryDay;
@property (nonatomic, strong) UILabel *expiryValueLabel;
@property (nonatomic, strong) NSArray<UIButton *> *expiryButtons;

@property (nonatomic, strong) UITextField *noteField;
@property (nonatomic, strong) UIView *estimateCard;
@property (nonatomic, strong) UILabel *estimateLabel;
@property (nonatomic, strong) UIButton *submitButton;

@property (nonatomic, copy) NSArray<NSString *> *allWxids;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *monthlyBreakdown;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *freightBalances;
@property (nonatomic, assign) BOOL executing;
@property (nonatomic, assign) BOOL hasAppeared;
@end

@implementation WXFreightBatchVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"批量运费补贴";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    self.audienceType = WXFreightAudienceAll;
    self.selectedLevelNames = [NSMutableSet set];
    self.manualSelectedWxids = [NSMutableSet set];

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    self.expiryPreset = [ud stringForKey:@"WXFreightDefaultExpiration"] ?: @"permanent";
    id savedDay = [ud objectForKey:@"WXFreightDefaultCustomDay"];
    if ([savedDay isKindOfClass:NSDate.class]) self.customExpiryDay = savedDay;

    [self reloadDataSnapshot];
    [self buildUI];
    [self refreshAllStates];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.hasAppeared) {
        [self reloadDataSnapshot];
        [self populateLevelPicker];
        [self refreshEstimate];
    }
    self.hasAppeared = YES;
}

- (void)reloadDataSnapshot {
    WXPointsStore *store = [WXPointsStore sharedStore];
    self.allWxids = [store allWxidsSortedByPoints] ?: @[];
    self.monthlyBreakdown = [store monthlyMeterBreakdownForDate:NSDate.date] ?: @{};
    self.freightBalances = [[WXFreightStore shared] balancesAt:NSDate.date] ?: @{};
}

- (BOOL)isDebitMode {
    return self.modeSegment.selectedSegmentIndex == 1;
}

- (NSArray<NSString *> *)resolvedTargetWxids {
    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *cfg = [WXSettings shared];
    switch (self.audienceType) {
        case WXFreightAudienceAll:
            return self.allWxids;
        case WXFreightAudienceOrderedThisMonth: {
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *w in self.allWxids) {
                if ([self.monthlyBreakdown[w][@"net"] integerValue] > 0) [out addObject:w];
            }
            return out;
        }
        case WXFreightAudienceNotOrderedThisMonth: {
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *w in self.allWxids) {
                if ([self.monthlyBreakdown[w][@"net"] integerValue] <= 0) [out addObject:w];
            }
            return out;
        }
        case WXFreightAudienceByLevel: {
            if (!self.selectedLevelNames.count) return @[];
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *w in self.allWxids) {
                NSString *lv = [cfg levelForMeters:[store metersForWxid:w]][@"name"] ?: @"";
                if ([self.selectedLevelNames containsObject:lv]) [out addObject:w];
            }
            return out;
        }
        case WXFreightAudienceManual: {
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *w in self.allWxids) {
                if ([self.manualSelectedWxids containsObject:w]) [out addObject:w];
            }
            return out;
        }
    }
}

- (NSString *)audienceDescription {
    switch (self.audienceType) {
        case WXFreightAudienceAll: return @"所有客户";
        case WXFreightAudienceOrderedThisMonth: return @"当月已开单（本月净采购 > 0）";
        case WXFreightAudienceNotOrderedThisMonth: return @"当月未开单（本月净采购 ≤ 0）";
        case WXFreightAudienceByLevel: {
            if (!self.selectedLevelNames.count) return @"指定会员等级（未选）";
            NSArray *sorted = [self.selectedLevelNames.allObjects sortedArrayUsingSelector:@selector(compare:)];
            return [NSString stringWithFormat:@"指定等级（%@）", [sorted componentsJoinedByString:@"、"]];
        }
        case WXFreightAudienceManual:
            return [NSString stringWithFormat:@"手动选择（已选 %lu 人）", (unsigned long)self.manualSelectedWxids.count];
    }
}

- (NSDate *)resolvedExpirationDateAt:(NSDate *)now {
    if (self.isDebitMode) return nil;
    return [WXFreightStore expirationFromDate:now preset:self.expiryPreset customDay:self.customExpiryDay];
}

- (void)buildUI {
    __weak typeof(self) weakSelf = self;

    // 1. 操作类型切换（增加 / 扣除）
    self.modeSegment = [WXMemberUI styledSegmentedControlWithItems:@[@"增加补贴", @"扣除补贴"]];
    self.modeSegment.selectedSegmentIndex = 0;
    [self.modeSegment addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];

    // 2. 发放对象五选一卡片
    UILabel *audTitle = WXUILabel(@"发放对象", UIFontTextStyleHeadline, UIColor.labelColor);
    audTitle.font = WXUIFont(15.5, UIFontWeightSemibold);
    UILabel *audHint = WXUILabel(@"当月已开单按「本月采购 − 退货 > 0」计算，与工作台口径一致",
                                 UIFontTextStyleCaption1, UIColor.secondaryLabelColor);

    NSArray<NSString *> *audTitles = @[@"所有客户", @"当月已开单", @"当月未开单", @"指定会员等级", @"手动选择客户"];
    NSMutableArray<UIButton *> *audBtns = [NSMutableArray array];
    for (NSUInteger i = 0; i < audTitles.count; i++) {
        UIButton *btn = [WXMemberUI quickChipButtonWithTitle:audTitles[i] selected:(i == 0)];
        btn.tag = (NSInteger)i;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakSelf.audienceType = (WXFreightAudienceType)i;
            [weakSelf refreshAllStates];
            if (i == WXFreightAudienceManual && weakSelf.manualSelectedWxids.count == 0) {
                [weakSelf openManualPicker];
            }
        }] forControlEvents:UIControlEventTouchUpInside];
        [audBtns addObject:btn];
    }
    self.audienceButtons = audBtns;

    UIStackView *audRow1 = WXUIStack(@[audBtns[0], audBtns[1], audBtns[2]], UILayoutConstraintAxisHorizontal, 8.0);
    audRow1.distribution = UIStackViewDistributionFillEqually;
    UIStackView *audRow2 = WXUIStack(@[audBtns[3], audBtns[4]], UILayoutConstraintAxisHorizontal, 8.0);
    audRow2.distribution = UIStackViewDistributionFillEqually;

    // 指定会员等级多选区
    self.levelPickerContainer = WXUIStack(@[], UILayoutConstraintAxisVertical, 8.0);
    self.levelPickerContainer.hidden = YES;
    [self populateLevelPicker];

    // 手动选择客户入口按钮
    self.manualPickButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.manualPickButton.backgroundColor = WXUISecondarySurface();
    self.manualPickButton.layer.cornerCurve = kCACornerCurveContinuous;
    self.manualPickButton.layer.cornerRadius = 12.0;
    self.manualPickButton.titleLabel.font = WXUIFont(14.5, UIFontWeightSemibold);
    [self.manualPickButton setTitleColor:WXUIAccent() forState:UIControlStateNormal];
    self.manualPickButton.contentEdgeInsets = UIEdgeInsetsMake(11, 14, 11, 14);
    [self.manualPickButton addTarget:self action:@selector(openManualPicker) forControlEvents:UIControlEventTouchUpInside];
    self.manualPickButton.hidden = YES;

    // 预览名单按钮（任何模式下都能点开核对每人本月采购/退货米数）
    self.previewListButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.previewListButton.backgroundColor = WXUIAccentSurface();
    self.previewListButton.layer.cornerCurve = kCACornerCurveContinuous;
    self.previewListButton.layer.cornerRadius = 12.0;
    self.previewListButton.titleLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
    [self.previewListButton setTitleColor:WXUIAccent() forState:UIControlStateNormal];
    self.previewListButton.contentEdgeInsets = UIEdgeInsetsMake(10, 14, 10, 14);
    [self.previewListButton addTarget:self action:@selector(openPreviewList) forControlEvents:UIControlEventTouchUpInside];

    UIView *audienceCard = WXUICardWithContent(WXUIStack(@[
        audTitle, audHint, audRow1, audRow2, self.levelPickerContainer, self.manualPickButton, self.previewListButton
    ], UILayoutConstraintAxisVertical, 10.0), nil, 16.0);

    // 3. 金额 + 快捷胶囊卡片
    self.amountField = [WXMemberUI styledTextFieldWithPlaceholder:@"0.00"];
    self.amountField.accessibilityIdentifier = @"freight-form-amount";
    self.amountField.accessibilityLabel = @"每位客户金额";
    self.amountField.keyboardType = UIKeyboardTypeDecimalPad;
    self.amountField.font = WXUIMonospacedFont(26.0, UIFontWeightBold);
    self.amountField.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self.view action:@selector(endEditing:)];
    [self.amountField addTarget:self action:@selector(refreshEstimate) forControlEvents:UIControlEventEditingChanged];

    NSArray<NSString *> *quickVals = @[@"10", @"20", @"50", @"100", @"200"];
    UIView *amountChips = [WXMemberUI quickChipBarWithTitles:@[@"¥10", @"¥20", @"¥50", @"¥100", @"¥200"]
                                                    onSelect:^(NSUInteger index, NSString *title) {
        if (index < quickVals.count) {
            weakSelf.amountField.text = quickVals[index];
            [weakSelf refreshEstimate];
        }
    }];

    self.noteField = [WXMemberUI styledTextFieldWithPlaceholder:@"选填，如：本月老客运费回馈"];
    self.noteField.accessibilityLabel = @"备注";
    NSArray<NSString *> *quickNotes = @[@"本月老客补贴", @"满额运费回馈", @"活动福利", @"错发冲正"];
    UIView *noteChips = [WXMemberUI quickChipBarWithTitles:quickNotes
                                                  onSelect:^(NSUInteger index, NSString *title) {
        weakSelf.noteField.text = title;
    }];

    UIView *amountCard = WXUICardWithContent(WXUIStack(@[
        [WXMemberUI formInputFieldContainerWithTitle:@"每位客户金额（元）" required:YES field:self.amountField],
        amountChips,
        [WXMemberUI formInputFieldContainerWithTitle:@"备注" required:NO field:self.noteField],
        noteChips
    ], UILayoutConstraintAxisVertical, 10.0), nil, 16.0);

    // 4. 有效期卡片（仅增加补贴模式显示）
    UILabel *expTitle = WXUILabel(@"有效期限", UIFontTextStyleHeadline, UIColor.labelColor);
    expTitle.font = WXUIFont(15.0, UIFontWeightSemibold);
    self.expiryValueLabel = WXUILabel(@"", UIFontTextStyleSubheadline, WXUIAccent());
    self.expiryValueLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
    UIStackView *expHead = WXUIStack(@[expTitle, self.expiryValueLabel], UILayoutConstraintAxisHorizontal, 8.0);
    expHead.distribution = UIStackViewDistributionEqualSpacing;

    NSArray<NSString *> *expPresets = @[@"permanent", @"30d", @"90d", @"month", @"yearEnd", @"custom"];
    NSArray<NSString *> *expLabels  = @[@"永久有效", @"30 天", @"90 天", @"本月底", @"本年底", @"自定义"];
    NSMutableArray<UIButton *> *expBtns = [NSMutableArray array];
    for (NSUInteger i = 0; i < expPresets.count; i++) {
        NSString *p = expPresets[i];
        UIButton *btn = [WXMemberUI quickChipButtonWithTitle:expLabels[i] selected:[p isEqualToString:self.expiryPreset]];
        btn.accessibilityIdentifier = p;
        [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            if ([p isEqualToString:@"custom"]) {
                WXFreightExpiryVC *vc = [WXFreightExpiryVC new];
                vc.saveDay = ^(NSDate *day) {
                    weakSelf.customExpiryDay = day;
                    weakSelf.expiryPreset = @"custom";
                    [weakSelf refreshAllStates];
                };
                [weakSelf.navigationController pushViewController:vc animated:YES];
            } else {
                weakSelf.expiryPreset = p;
                [weakSelf refreshAllStates];
            }
        }] forControlEvents:UIControlEventTouchUpInside];
        [expBtns addObject:btn];
    }
    self.expiryButtons = expBtns;
    UIStackView *expRow1 = WXUIStack(@[expBtns[0], expBtns[1], expBtns[2]], UILayoutConstraintAxisHorizontal, 8.0);
    expRow1.distribution = UIStackViewDistributionFillEqually;
    UIStackView *expRow2 = WXUIStack(@[expBtns[3], expBtns[4], expBtns[5]], UILayoutConstraintAxisHorizontal, 8.0);
    expRow2.distribution = UIStackViewDistributionFillEqually;

    self.expiryCard = WXUICardWithContent(WXUIStack(@[expHead, expRow1, expRow2], UILayoutConstraintAxisVertical, 10.0), nil, 16.0);

    // 5. 实时执行预览卡片
    self.estimateLabel = WXUILabel(@"", UIFontTextStyleSubheadline, WXUIAccent());
    self.estimateLabel.font = WXUIMonospacedFont(15.0, UIFontWeightSemibold);
    self.estimateLabel.accessibilityIdentifier = @"freight-batch-estimate";
    self.estimateCard = WXUICardWithContent(WXUIStack(@[
        WXUILabel(@"执行预览", UIFontTextStyleFootnote, UIColor.secondaryLabelColor),
        self.estimateLabel
    ], UILayoutConstraintAxisVertical, 6.0), WXUIAccentSurface(), 16.0);

    // 6. 主提交按钮
    self.submitButton = WXUIAction(@"预览并确认", @"checkmark.shield.fill", YES);
    self.submitButton.accessibilityIdentifier = @"freight-form-submit";
    [self.submitButton addTarget:self action:@selector(previewAndConfirm) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *form = WXUIStack(@[
        self.modeSegment,
        audienceCard,
        amountCard,
        self.expiryCard,
        self.estimateCard,
        self.submitButton
    ], UILayoutConstraintAxisVertical, 12.0);
    WXUIInstallForm(self, form);
}

- (void)populateLevelPicker {
    for (UIView *v in [self.levelPickerContainer.arrangedSubviews copy]) {
        [self.levelPickerContainer removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *cfg = [WXSettings shared];
    NSArray<NSDictionary *> *levels = cfg.levels ?: @[];
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (NSString *w in self.allWxids) {
        NSString *lv = [cfg levelForMeters:[store metersForWxid:w]][@"name"] ?: @"";
        counts[lv] = @([counts[lv] integerValue] + 1);
    }
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *lv in levels) {
        NSString *name = lv[@"name"] ?: @"";
        if (!name.length) continue;
        NSInteger cnt = [counts[name] integerValue];
        BOOL selected = [self.selectedLevelNames containsObject:name];
        UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.backgroundColor = selected ? WXUIAccentSurface() : WXUISecondarySurface();
        row.layer.cornerCurve = kCACornerCurveContinuous;
        row.layer.cornerRadius = 11.0;
        row.contentEdgeInsets = UIEdgeInsetsMake(10, 14, 10, 14);
        NSString *title = [NSString stringWithFormat:@"%@  %@（%ld 人）", selected ? @"✓" : @"○", name, (long)cnt];
        [row setTitle:title forState:UIControlStateNormal];
        [row setTitleColor:(selected ? WXUIAccent() : UIColor.labelColor) forState:UIControlStateNormal];
        row.titleLabel.font = WXUIFont(14.5, selected ? UIFontWeightSemibold : UIFontWeightRegular);
        [row addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            if ([weakSelf.selectedLevelNames containsObject:name]) [weakSelf.selectedLevelNames removeObject:name];
            else [weakSelf.selectedLevelNames addObject:name];
            [weakSelf populateLevelPicker];
            [weakSelf refreshEstimate];
        }] forControlEvents:UIControlEventTouchUpInside];
        [self.levelPickerContainer addArrangedSubview:row];
    }
}

- (void)modeChanged {
    [self refreshAllStates];
}

- (void)refreshAllStates {
    BOOL debit = self.isDebitMode;
    UIColor *activeTint = debit ? WXUIDangerColor() : WXUIAccent();
    UIColor *activeBg = debit ? [WXUIDangerColor() colorWithAlphaComponent:0.11] : WXUIAccentSurface();

    for (UIButton *b in self.audienceButtons) {
        BOOL sel = (b.tag == self.audienceType);
        b.backgroundColor = sel ? activeBg : WXUISecondarySurface();
        [b setTitleColor:(sel ? activeTint : UIColor.labelColor) forState:UIControlStateNormal];
        b.layer.borderWidth = sel ? 1.0 : 0.0;
        b.layer.borderColor = sel ? [activeTint colorWithAlphaComponent:0.45].CGColor : nil;
    }

    self.levelPickerContainer.hidden = (self.audienceType != WXFreightAudienceByLevel);
    self.manualPickButton.hidden = (self.audienceType != WXFreightAudienceManual);
    [self.manualPickButton setTitle:(self.manualSelectedWxids.count > 0
        ? [NSString stringWithFormat:@"已选 %lu 位客户 · 点击修改名单", (unsigned long)self.manualSelectedWxids.count]
        : @"点击选择客户名单") forState:UIControlStateNormal];

    self.expiryCard.hidden = debit;
    NSDate *expDate = [self resolvedExpirationDateAt:NSDate.date];
    self.expiryValueLabel.text = [WXFreightStore labelForExpiration:expDate];
    for (UIButton *b in self.expiryButtons) {
        BOOL sel = [b.accessibilityIdentifier isEqualToString:self.expiryPreset];
        b.backgroundColor = sel ? WXUIAccentSurface() : WXUISecondarySurface();
        [b setTitleColor:(sel ? WXUIAccent() : UIColor.labelColor) forState:UIControlStateNormal];
        b.layer.borderWidth = sel ? 1.0 : 0.0;
        b.layer.borderColor = sel ? [WXUIAccent() colorWithAlphaComponent:0.45].CGColor : nil;
    }

    self.estimateCard.backgroundColor = activeBg;
    self.estimateLabel.textColor = activeTint;
    self.submitButton.backgroundColor = debit ? WXUIDangerColor() : WXUIDeepGreen();
    [self.submitButton setTitle:(debit ? @"预览并确认扣除" : @"预览并确认发放") forState:UIControlStateNormal];

    [self refreshEstimate];
}

- (void)refreshEstimate {
    NSArray<NSString *> *targets = [self resolvedTargetWxids];
    NSInteger cents = [WXFreightStore centsFromAmount:self.amountField.text];
    BOOL debit = self.isDebitMode;

    [self.previewListButton setTitle:[NSString stringWithFormat:@"查看预览名单（%lu 人 · 含本月采购/退货）",
        (unsigned long)targets.count] forState:UIControlStateNormal];
    self.previewListButton.enabled = (targets.count > 0);
    self.previewListButton.alpha = targets.count > 0 ? 1.0 : 0.45;

    if (!targets.count) {
        self.estimateLabel.text = @"当前筛选条件下暂无命中客户";
        return;
    }
    if (cents <= 0) {
        self.estimateLabel.text = [NSString stringWithFormat:@"已命中 %lu 位客户\n填写每位金额后实时计算总额",
            (unsigned long)targets.count];
        return;
    }
    if (!debit) {
        BOOL overflow = targets.count > (NSUInteger)(NSIntegerMax / cents);
        NSString *total = overflow ? @"超出上限" : [WXFreightStore amountFromCents:cents * (NSInteger)targets.count];
        self.estimateLabel.text = [NSString stringWithFormat:@"%lu 位客户 · 每位 ¥%@\n预计发放 %@ 元",
            (unsigned long)targets.count, [WXFreightStore amountFromCents:cents], total];
    } else {
        NSDictionary *p = [[WXFreightStore shared] previewDebitBatchForCustomers:targets cents:cents at:NSDate.date];
        NSUInteger eff = [p[@"effectiveCount"] unsignedIntegerValue];
        NSUInteger partial = [p[@"partialCount"] unsignedIntegerValue];
        NSUInteger zero = [p[@"zeroCount"] unsignedIntegerValue];
        NSInteger actualTotal = [p[@"actualTotal"] integerValue];
        NSMutableString *s = [NSMutableString stringWithFormat:@"命中 %lu 人 · 实际可扣 %lu 人\n预计扣除 %@ 元",
            (unsigned long)targets.count, (unsigned long)eff, [WXFreightStore amountFromCents:actualTotal]];
        if (partial > 0 || zero > 0) {
            [s appendFormat:@"\n其中 %lu 人余额不足将扣至 ¥0，%lu 人余额为 0 跳过",
                (unsigned long)partial, (unsigned long)zero];
        }
        self.estimateLabel.text = s;
    }
}

- (void)openManualPicker {
    WXFreightCustomerPickerVC *picker = [[WXFreightCustomerPickerVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    picker.selectionMode = YES;
    picker.isDebitMode = self.isDebitMode;
    picker.debitCents = [WXFreightStore centsFromAmount:self.amountField.text];
    picker.allWxids = self.allWxids;
    picker.monthlyBreakdown = self.monthlyBreakdown;
    picker.freightBalances = self.freightBalances;
    picker.selectedSet = [self.manualSelectedWxids mutableCopy];
    __weak typeof(self) weakSelf = self;
    picker.onFinishSelection = ^(NSSet<NSString *> *selected) {
        weakSelf.manualSelectedWxids = [selected mutableCopy];
        [weakSelf refreshAllStates];
    };
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)openPreviewList {
    NSArray<NSString *> *targets = [self resolvedTargetWxids];
    if (!targets.count) return;
    WXFreightCustomerPickerVC *preview = [[WXFreightCustomerPickerVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    preview.selectionMode = NO;
    preview.isDebitMode = self.isDebitMode;
    preview.debitCents = [WXFreightStore centsFromAmount:self.amountField.text];
    preview.allWxids = targets;
    preview.monthlyBreakdown = self.monthlyBreakdown;
    preview.freightBalances = self.freightBalances;
    [self.navigationController pushViewController:preview animated:YES];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)previewAndConfirm {
    [self.view endEditing:YES];
    if ([WXSettings shared].testMode) {
        [self showAlertTitle:@"当前为测试模式" message:@"测试模式下不会写入真实运费账户，请先在常用设置关闭测试模式。"];
        return;
    }
    NSArray<NSString *> *targets = [self resolvedTargetWxids];
    if (!targets.count) {
        [self showAlertTitle:@"没有命中的客户" message:@"请调整发放对象或先勾选至少一位客户。"];
        return;
    }
    NSInteger cents = [WXFreightStore centsFromAmount:self.amountField.text];
    if (cents <= 0 || targets.count > (NSUInteger)(NSIntegerMax / cents)) {
        [self showAlertTitle:@"金额无效" message:@"请输入大于零的金额，最多两位小数。"];
        return;
    }

    BOOL debit = self.isDebitMode;
    NSDate *now = NSDate.date;
    NSDate *expiry = [self resolvedExpirationDateAt:now];
    if (!debit && expiry && [expiry compare:now] != NSOrderedDescending) {
        [self showAlertTitle:@"有效期无效" message:@"所选到期日期已过，请重新选择有效期限。"];
        return;
    }
    NSString *note = [self.noteField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSString *perStr = [WXFreightStore amountFromCents:cents];

    NSString *opKind = debit ? @"debit" : @"grant";
    NSDictionary *dupBatch = [[WXFreightStore shared] sameDayDuplicateBatchForKind:opKind
                                                                         customers:targets
                                                                             cents:cents
                                                                                at:now];
    BOOL isDuplicateToday = (dupBatch != nil);

    NSMutableString *msg = [NSMutableString string];
    if (isDuplicateToday) {
        NSDateFormatter *tf = [NSDateFormatter new];
        tf.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        tf.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        tf.dateFormat = @"HH:mm";
        NSString *prevTime = [dupBatch[@"date"] isKindOfClass:NSDate.class] ? [tf stringFromDate:dupBatch[@"date"]] : @"今日";
        NSString *prevTotal = [WXFreightStore amountFromCents:[dupBatch[@"total"] integerValue]];
        [msg appendFormat:@"重复警告：今日 %@ 已对相同 %lu 人执行过同金额%@（总额 %@ 元），继续将再次生效！\n",
            prevTime, (unsigned long)targets.count, debit ? @"扣除" : @"发放", prevTotal];
    }
    [msg appendFormat:@"操作类型：%@\n", debit ? @"批量扣除运费补贴" : @"批量增加运费补贴"];
    [msg appendFormat:@"发放对象：%@\n", [self audienceDescription]];
    if (!debit) {
        NSString *totalStr = [WXFreightStore amountFromCents:cents * (NSInteger)targets.count];
        [msg appendFormat:@"生效人数：%lu 人\n", (unsigned long)targets.count];
        [msg appendFormat:@"每位金额：%@ 元\n", perStr];
        [msg appendFormat:@"预计总额：%@ 元\n", totalStr];
        [msg appendFormat:@"有效期限：%@", [WXFreightStore labelForExpiration:expiry]];
    } else {
        NSDictionary *p = [[WXFreightStore shared] previewDebitBatchForCustomers:targets cents:cents at:now];
        NSUInteger eff = [p[@"effectiveCount"] unsignedIntegerValue];
        if (eff == 0) {
            [self showAlertTitle:@"无法扣除" message:@"所选客户当前均无可用运费余额。"];
            return;
        }
        [msg appendFormat:@"命中人数：%lu 人\n", (unsigned long)targets.count];
        [msg appendFormat:@"实际可扣：%lu 人\n", (unsigned long)eff];
        [msg appendFormat:@"每位扣减：%@ 元\n", perStr];
        [msg appendFormat:@"预计实扣：%@ 元", [WXFreightStore amountFromCents:[p[@"actualTotal"] integerValue]]];
        if ([p[@"partialCount"] unsignedIntegerValue] > 0) {
            [msg appendFormat:@"\n余额不足：%@ 人（将扣至 ¥0.00）", p[@"partialCount"]];
        }
        if ([p[@"zeroCount"] unsignedIntegerValue] > 0) {
            [msg appendFormat:@"\n余额为 0：%@ 人（自动跳过）", p[@"zeroCount"]];
        }
    }
    if (note.length) [msg appendFormat:@"\n备注：%@", note];

    NSString *modalTitle = isDuplicateToday
        ? (debit ? @"重复扣除警告" : @"重复发放警告")
        : (debit ? @"确认批量扣除" : @"确认批量发放");
    NSString *confirmBtnTitle = isDuplicateToday
        ? (debit ? @"仍要重复扣除" : @"仍要重复发放")
        : (debit ? @"确认扣除" : @"确认发放");

    NSString *batch = NSUUID.UUID.UUIDString;
    __weak typeof(self) weakSelf = self;
    WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:modalTitle
                                                               message:msg
                                                          confirmTitle:confirmBtnTitle
                                                           cancelTitle:@"返回修改"
                                                           destructive:(debit || isDuplicateToday)
                                                             onConfirm:^{
        [weakSelf authorizeAndExecuteBatch:batch isDebit:debit targets:targets cents:cents expiry:expiry note:note isDuplicateToday:isDuplicateToday];
    }];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)authorizeAndExecuteBatch:(NSString *)batch isDebit:(BOOL)debit targets:(NSArray<NSString *> *)targets
                           cents:(NSInteger)cents expiry:(NSDate *)expiry note:(NSString *)note
                isDuplicateToday:(BOOL)isDuplicateToday {
    if (self.executing) return;
    __weak typeof(self) weakSelf = self;
    void (^run)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.executing) return;
        if ([WXSettings shared].testMode) {
            [self showAlertTitle:@"本批未入账" message:@"当前已切换为测试模式，请返回核对。"];
            return;
        }
        self.executing = YES;
        NSDate *now = NSDate.date;
        NSDictionary *result = debit
            ? [[WXFreightStore shared] debitBatch:batch customers:targets cents:cents note:note at:now]
            : [[WXFreightStore shared] grantBatch:batch customers:targets cents:cents expiresAt:expiry note:note at:now];
        self.executing = NO;
        if (result[@"error"]) {
            [self showAlertTitle:(debit ? @"扣除未完成" : @"发放未完成") message:result[@"error"]];
            return;
        }
        [self reloadDataSnapshot];
        [self refreshEstimate];

        NSString *totalStr = [WXFreightStore amountFromCents:[result[@"total"] integerValue]];
        NSString *summary = debit
            ? [NSString stringWithFormat:@"成功扣除 %@ 人 · 余额为 0 跳过 %@ 人\n实际扣减总额 %@ 元",
                result[@"success"], result[@"zeroBalance"] ?: @0, totalStr]
            : [NSString stringWithFormat:@"成功发放 %@ 人 · 跳过 %@ 人\n实际发放总额 %@ 元",
                result[@"success"], result[@"skipped"] ?: @0, totalStr];

        NSArray<NSString *> *affected = debit ? (result[@"affectedCustomers"] ?: @[]) : (result[@"customers"] ?: @[]);
        UIAlertController *done = [WXMemberUI alertControllerWithTitle:(debit ? @"批量扣除完成" : @"批量发放完成")
                                                               message:summary
                                                        preferredStyle:UIAlertControllerStyleAlert];
        if (affected.count > 0) {
            [done addAction:[UIAlertAction actionWithTitle:@"逐人查看通知草稿" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                WXFreightBatchResultNoticesVC *notices = [[WXFreightBatchResultNoticesVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
                notices.batch = batch;
                notices.isDebit = debit;
                notices.customers = affected;
                [self.navigationController pushViewController:notices animated:YES];
            }]];
        }
        [done addAction:[UIAlertAction actionWithTitle:@"复制通用群发通知" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSString *per = [WXFreightStore amountFromCents:cents];
            NSString *exp = [WXFreightStore labelForExpiration:expiry];
            NSString *tpl = debit
                ? [NSString stringWithFormat:@"您好，本次已扣除运费补贴 %@ 元%@，如有疑问随时联系我~",
                    per, note.length ? [NSString stringWithFormat:@"（%@）", note] : @""]
                : [NSString stringWithFormat:@"老板您好，已为您发放 %@ 元运费补贴 ✅\n有效期限：%@%@\n下单可直接抵扣，感谢一直以来的支持！",
                    per, exp, note.length ? [NSString stringWithFormat:@"\n说明：%@", note] : @""];
            [UIPasteboard generalPasteboard].string = tpl;
            [self showAlertTitle:@"已复制群发通知" message:tpl];
        }]];
        [done addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:done animated:YES completion:nil];
    };

    if ([WXAppLock shared].isPasswordSet) {
        [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL ok) {
            if (ok) dispatch_async(dispatch_get_main_queue(), run);
        }];
    } else if (isDuplicateToday) {
        UIAlertController *second = [WXMemberUI alertControllerWithTitle:@"再次确认重复操作"
                                                                 message:@"今天已对相同客户执行过相同金额的批量运费操作（当前未开启管理密码）。确定仍要重复入账吗？"
                                                          preferredStyle:UIAlertControllerStyleAlert];
        [second addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [second addAction:[UIAlertAction actionWithTitle:@"确认重复执行" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            run();
        }]];
        [self presentViewController:second animated:YES completion:nil];
    } else {
        run();
    }
}
@end


#pragma mark - WXFreightBatchHistoryVC (历史批量运费记录与补发通知)

@interface WXFreightBatchHistoryVC ()
@property (nonatomic, copy) NSArray<NSDictionary *> *batches;
@end

@implementation WXFreightBatchHistoryVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"批量操作记录";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 76.0;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.batches = [[WXFreightStore shared] recentBatches] ?: @[];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.batches.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.batches.count ? @"点选任一批次可查看涉及客户并补复制逐人通知草稿。" : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.batches.count) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        WXUIStyleCell(empty);
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        empty.imageView.image = WXUIIconBadge(@"clock.arrow.circlepath", WXUINeutralColor());
        empty.textLabel.text = @"暂无批量操作记录";
        empty.detailTextLabel.text = @"完成批量发放或扣除运费补贴后会自动归档在这里";
        return empty;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"freight-batch-hist"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"freight-batch-hist"];
        cell.backgroundColor = WXUISurface();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        UIView *iconBox = [UIView new];
        iconBox.tag = 7201;
        iconBox.translatesAutoresizingMaskIntoConstraints = NO;
        [iconBox.widthAnchor constraintEqualToConstant:34.0].active = YES;
        [iconBox.heightAnchor constraintEqualToConstant:34.0].active = YES;

        UILabel *titleL = WXUILabel(@"", UIFontTextStyleSubheadline, UIColor.labelColor);
        titleL.tag = 7202;
        titleL.font = WXUIFont(15.0, UIFontWeightSemibold);
        titleL.numberOfLines = 1;

        UILabel *subL = WXUILabel(@"", UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
        subL.tag = 7203;
        subL.font = WXUIFont(12.5, UIFontWeightRegular);
        subL.numberOfLines = 2;

        UIStackView *left = WXUIStack(@[titleL, subL], UILayoutConstraintAxisVertical, 3.0);
        [left setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [left setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UILabel *amtL = [UILabel new];
        amtL.tag = 7204;
        amtL.font = [UIFont monospacedDigitSystemFontOfSize:16.0 weight:UIFontWeightBold];
        amtL.textAlignment = NSTextAlignmentRight;
        [amtL setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [amtL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *row = WXUIStack(@[iconBox, left, amtL], UILayoutConstraintAxisHorizontal, 11.0);
        row.alignment = UIStackViewAlignmentCenter;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16.0],
            [row.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-10.0],
            [row.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:11.0],
            [row.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-11.0],
        ]];
    }
    NSDictionary *item = self.batches[(NSUInteger)indexPath.row];
    BOOL debit = [item[@"kind"] isEqualToString:@"debit"];
    UIView *iconBox = [cell.contentView viewWithTag:7201];
    for (UIView *v in [iconBox.subviews copy]) [v removeFromSuperview];
    UIView *badge = WXUIIconBadgeView(debit ? @"minus.circle.fill" : @"plus.circle.fill",
                                      debit ? WXUIDangerColor() : WXUIAccent(), 34.0);
    [iconBox addSubview:badge];
    [NSLayoutConstraint activateConstraints:@[
        [badge.centerXAnchor constraintEqualToAnchor:iconBox.centerXAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:iconBox.centerYAnchor],
    ]];

    UILabel *titleL = [cell.contentView viewWithTag:7202];
    UILabel *subL = [cell.contentView viewWithTag:7203];
    UILabel *amtL = [cell.contentView viewWithTag:7204];

    NSString *perStr = [WXFreightStore amountFromCents:[item[@"perCustomer"] integerValue]];
    titleL.text = [NSString stringWithFormat:@"%@ · %@ 人（每位 ¥%@）",
        debit ? @"批量扣除" : @"批量发放", item[@"success"] ?: @0, perStr];

    NSString *timeStr = @"历史批次";
    if ([item[@"date"] isKindOfClass:NSDate.class]) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        df.dateFormat = @"MM-dd HH:mm";
        timeStr = [df stringFromDate:item[@"date"]] ?: @"历史批次";
    }
    NSString *note = [item[@"note"] isKindOfClass:NSString.class] ? item[@"note"] : @"";
    subL.text = note.length ? [NSString stringWithFormat:@"%@ · %@", timeStr, note] : timeStr;

    amtL.text = [NSString stringWithFormat:@"%@¥%@",
        debit ? @"-" : @"+", [WXFreightStore amountFromCents:[item[@"total"] integerValue]]];
    amtL.textColor = debit ? WXUIDangerColor() : WXUIAccent();
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.batches.count) return;
    NSDictionary *item = self.batches[(NSUInteger)indexPath.row];
    BOOL debit = [item[@"kind"] isEqualToString:@"debit"];
    NSArray<NSString *> *customers = debit
        ? ([item[@"affectedCustomers"] isKindOfClass:NSArray.class] ? item[@"affectedCustomers"] : item[@"customers"])
        : item[@"customers"];
    if (!customers.count) return;
    WXFreightBatchResultNoticesVC *notices = [[WXFreightBatchResultNoticesVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    notices.batch = item[@"batchId"];
    notices.isDebit = debit;
    notices.customers = customers;
    [self.navigationController pushViewController:notices animated:YES];
}

@end
