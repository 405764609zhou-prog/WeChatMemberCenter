#import "WXMemberWorkbenchVC.h"
#import "WXAppLock.h"
#import "WXPluginBridge.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSettingsVC.h"
#import "../Repurchase/WXRepurchaseVC.h"
#import "../Repurchase/WXRepurchaseBall.h"

extern NSString * const kWXSettingsPanelDidClose;

static UIColor *WXWorkbenchAccent(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.47 green:0.79 blue:0.72 alpha:1]
            : [UIColor colorWithRed:0.10 green:0.38 blue:0.32 alpha:1];
    }];
}

static UILabel *WXWorkbenchLabel(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = color;
    return label;
}

static UIStackView *WXWorkbenchStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis,
                                    CGFloat spacing) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

static void WXWorkbenchPinView(UIView *child, UIView *parent, CGFloat inset) {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:inset],
        [child.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-inset],
        [child.topAnchor constraintEqualToAnchor:parent.topAnchor constant:inset],
        [child.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor constant:-inset]
    ]];
}

static void WXWorkbenchPlaceStack(UIStackView *stack, UIView *parent) {
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:scroll];
    [scroll addSubview:stack];
    UILayoutGuide *safe = parent.safeAreaLayoutGuide;
    UILayoutGuide *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-20],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:540],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-40]
    ]];
    NSLayoutConstraint *preferredWidth =
        [stack.widthAnchor constraintEqualToConstant:540];
    preferredWidth.priority = UILayoutPriorityRequired - 1;
    preferredWidth.active = YES;
    [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor].active = YES;
}

@interface WXWorkbenchRow : UIControl
@property (nonatomic, strong) UILabel *summaryLabel;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol;
@end

@implementation WXWorkbenchRow
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.layer.cornerRadius = 16;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = WXWorkbenchAccent();
    icon.contentMode = UIViewContentModeCenter;
    icon.backgroundColor = [WXWorkbenchAccent() colorWithAlphaComponent:0.10];
    icon.layer.cornerRadius = 11;
    [icon.widthAnchor constraintEqualToConstant:42].active = YES;
    [icon.heightAnchor constraintEqualToConstant:42].active = YES;

    UILabel *name = WXWorkbenchLabel(title, UIFontTextStyleHeadline, [UIColor labelColor]);
    _summaryLabel = WXWorkbenchLabel(summary, UIFontTextStyleSubheadline, [UIColor secondaryLabelColor]);
    UIStackView *labels = WXWorkbenchStack(@[name, _summaryLabel], UILayoutConstraintAxisVertical, 4);
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward"]];
    arrow.contentMode = UIViewContentModeScaleAspectFit;
    arrow.tintColor = [UIColor tertiaryLabelColor];
    [arrow.widthAnchor constraintEqualToConstant:10].active = YES;

    UIStackView *row = WXWorkbenchStack(@[icon, labels, arrow], UILayoutConstraintAxisHorizontal, 14);
    row.alignment = UIStackViewAlignmentCenter;
    row.userInteractionEnabled = NO;
    [self addSubview:row];
    WXWorkbenchPinView(row, self, 14);
    return self;
}

- (NSString *)accessibilityValue {
    return self.summaryLabel.text;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1;
}
@end

@interface WXWeeklyShopExportVC : UIViewController
@property (nonatomic, strong) UIDatePicker *picker;
@property (nonatomic, strong) UILabel *rangeLabel;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) NSCalendar *calendar;
@property (nonatomic, strong) UIStackView *previewRows;
@property (nonatomic, copy) NSDictionary *ranking;
@property (nonatomic, assign) NSUInteger previewGeneration;
@property (nonatomic, assign) BOOL exporting;
@end

@implementation WXWeeklyShopExportVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"商城每周榜单";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    self.calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    self.calendar.firstWeekday = 2;
    self.calendar.minimumDaysInFirstWeek = 4;

    UILabel *instruction = WXWorkbenchLabel(@"核对周榜后，导出 CSV 到商城后台。", UIFontTextStyleSubheadline,
                                             [UIColor secondaryLabelColor]);
    UISegmentedControl *presets = [[UISegmentedControl alloc] initWithItems:@[@"本周", @"上周", @"其他周"]];
    presets.selectedSegmentIndex = 0;
    [presets.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [presets addTarget:self action:@selector(selectWeek:) forControlEvents:UIControlEventValueChanged];

    self.picker = [UIDatePicker new];
    self.picker.datePickerMode = UIDatePickerModeDate;
    self.picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    self.picker.calendar = self.calendar;
    self.picker.timeZone = self.calendar.timeZone;
    self.picker.maximumDate = [NSDate date];
    [self.picker addTarget:self action:@selector(updateRange) forControlEvents:UIControlEventValueChanged];
    UILabel *dateTitle = WXWorkbenchLabel(@"选择周内日期", UIFontTextStyleBody, [UIColor labelColor]);
    UIStackView *dateRow = WXWorkbenchStack(@[dateTitle, self.picker], UILayoutConstraintAxisHorizontal, 12);
    dateRow.alignment = UIStackViewAlignmentCenter;
    dateRow.hidden = YES;

    self.rangeLabel = WXWorkbenchLabel(@"", UIFontTextStyleHeadline, [UIColor labelColor]);
    self.exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.exportButton.backgroundColor = WXWorkbenchAccent();
    self.exportButton.layer.cornerRadius = 12;
    [self.exportButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.exportButton setTitle:@"导出 CSV" forState:UIControlStateNormal];
    self.exportButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.exportButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    [self.exportButton.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    [self.exportButton addTarget:self action:@selector(exportWeek) forControlEvents:UIControlEventTouchUpInside];

    UILabel *columns = WXWorkbenchLabel(@"CSV 包含周起始日、榜单显示名、净采购米数和已确认的省份。", UIFontTextStyleFootnote,
                                         [UIColor secondaryLabelColor]);
    self.previewRows = WXWorkbenchStack(@[], UILayoutConstraintAxisVertical, 10);
    UIStackView *controls = WXWorkbenchStack(@[instruction, presets, dateRow, self.rangeLabel, self.exportButton,
                                               self.previewRows, columns],
                                           UILayoutConstraintAxisVertical, 16);
    WXWorkbenchPlaceStack(controls, self.view);
    [self updateRange];
}

- (void)selectWeek:(UISegmentedControl *)control {
    self.picker.superview.hidden = control.selectedSegmentIndex != 2;
    if (control.selectedSegmentIndex == 2) return;
    self.picker.date = [self.calendar dateByAddingUnit:NSCalendarUnitDay
        value:control.selectedSegmentIndex == 1 ? -7 : 0 toDate:[NSDate date] options:0];
    [self updateRange];
}

- (void)updateRange {
    NSDate *monday = nil;
    if (![self.calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&monday interval:NULL forDate:self.picker.date]) return;
    NSDate *sunday = [self.calendar dateByAddingUnit:NSCalendarUnitDay value:6 toDate:monday options:0];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.calendar = self.calendar;
    formatter.timeZone = self.calendar.timeZone;
    formatter.dateFormat = @"yyyy.MM.dd";
    NSString *from = [formatter stringFromDate:monday];
    if ([self.calendar component:NSCalendarUnitYear fromDate:monday] == [self.calendar component:NSCalendarUnitYear fromDate:sunday]) {
        formatter.dateFormat = @"MM.dd";
    }
    self.rangeLabel.text = [NSString stringWithFormat:@"%@ – %@", from, [formatter stringFromDate:sunday]];
    self.ranking = nil;
    self.exportButton.enabled = NO;
    self.exportButton.alpha = 0.45;
    [self.exportButton setTitle:@"正在统计…" forState:UIControlStateDisabled];
    for (UIView *view in self.previewRows.arrangedSubviews) [view removeFromSuperview];
    NSDate *date = self.picker.date;
    NSUInteger generation = ++self.previewGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *ranking = [[WXPointsStore sharedStore] weeklyRankingForDate:date error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.previewGeneration != generation) return;
            self.ranking = ranking;
            NSArray *rows = ranking[@"rows"];
            self.exportButton.enabled = rows.count > 0 && !self.exporting;
            self.exportButton.alpha = self.exportButton.enabled ? 1.0 : 0.45;
            [self.exportButton setTitle:@"暂无可导出的榜单" forState:UIControlStateDisabled];
            if (rows.count == 0) {
                UILabel *empty = WXWorkbenchLabel(@"本周还没有净采购记录，记账后会自动汇总到这里。",
                    UIFontTextStyleSubheadline, [UIColor secondaryLabelColor]);
                empty.textAlignment = NSTextAlignmentCenter;
                [self.previewRows addArrangedSubview:empty];
                return;
            }
            NSUInteger place = 0;
            for (NSDictionary *row in rows) {
                ++place;
                NSString *rankText = place <= 3 ? @[@"🥇", @"🥈", @"🥉"][place - 1]
                    : [NSString stringWithFormat:@"%02lu", (unsigned long)place];
                UILabel *rank = WXWorkbenchLabel(rankText, UIFontTextStyleSubheadline,
                    place <= 3 ? [UIColor labelColor] : [UIColor secondaryLabelColor]);
                rank.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:place <= 3 ? UIFontWeightSemibold : UIFontWeightRegular];
                [rank.widthAnchor constraintGreaterThanOrEqualToConstant:30].active = YES;
                [rank setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                UILabel *name = WXWorkbenchLabel(row[@"name"], UIFontTextStyleBody, [UIColor labelColor]);
                UILabel *meters = WXWorkbenchLabel([NSString stringWithFormat:@"%@ 米", row[@"meters"]],
                    UIFontTextStyleSubheadline, WXWorkbenchAccent());
                meters.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
                meters.textAlignment = NSTextAlignmentRight;
                [meters setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                UIStackView *entry = WXWorkbenchStack(@[rank, name, meters], UILayoutConstraintAxisHorizontal, 10);
                entry.alignment = UIStackViewAlignmentCenter;
                [entry.heightAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
                [self.previewRows addArrangedSubview:entry];
            }
        });
    });
}

- (void)exportWeek {
    NSDictionary *ranking = self.ranking;
    if ([[WXSettings shared] isActionProtected:@"export"]) {
        [[WXAppLock shared] verifyWithCompletion:^(BOOL verified) {
            if (verified) dispatch_async(dispatch_get_main_queue(), ^{ [self saveWeek:ranking]; });
        }];
    } else {
        [self saveWeek:ranking];
    }
}

- (void)saveWeek:(NSDictionary *)ranking {
    if (!self.exportButton.enabled || ranking != self.ranking) return;
    self.exporting = YES;
    NSUInteger generation = self.previewGeneration;
    self.exportButton.enabled = NO;
    [self.exportButton setTitle:@"正在生成榜单…" forState:UIControlStateDisabled];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *path = [[WXPointsStore sharedStore] exportWeeklyRankingCSV:ranking error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf finishExportAtPath:path error:error generation:generation]; });
    });
}

- (void)finishExportAtPath:(NSString *)path error:(NSError *)error generation:(NSUInteger)generation {
    self.exporting = NO;
    self.exportButton.enabled = [self.ranking[@"rows"] count] > 0;
    self.exportButton.alpha = self.exportButton.enabled ? 1.0 : 0.45;
    if (generation != self.previewGeneration) return;
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    if (path.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法导出"
            message:error.localizedDescription ?: @"未生成商城榜单文件" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                        applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.exportButton;
    share.popoverPresentationController.sourceRect = self.exportButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}
@end

@interface WXMemberWorkbenchVC ()
@property (nonatomic, strong) UILabel *customerCount;
@property (nonatomic, strong) UILabel *purchaseTotal;
@property (nonatomic, strong) UIStackView *overviewMetrics;
@property (nonatomic, strong) WXWorkbenchRow *followUp;
@end

@implementation WXMemberWorkbenchVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"会员工作台";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
        style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    self.navigationController.navigationBar.tintColor = WXWorkbenchAccent();

    UIView *overview = [UIView new];
    overview.backgroundColor = [UIColor colorWithRed:0.08 green:0.26 blue:0.22 alpha:1];
    overview.layer.cornerRadius = 20;
    UILabel *overviewTitle = WXWorkbenchLabel(@"经营概览", UIFontTextStyleHeadline, [UIColor whiteColor]);
    overviewTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.customerCount = WXWorkbenchLabel(@"", UIFontTextStyleTitle1, [UIColor whiteColor]);
    self.purchaseTotal = WXWorkbenchLabel(@"", UIFontTextStyleTitle1, [UIColor whiteColor]);
    UIColor *muted = [[UIColor whiteColor] colorWithAlphaComponent:0.78];
    UIStackView *members = WXWorkbenchStack(@[self.customerCount, WXWorkbenchLabel(@"会员人数", UIFontTextStyleFootnote, muted)],
                                           UILayoutConstraintAxisVertical, 4);
    UIStackView *purchase = WXWorkbenchStack(@[self.purchaseTotal, WXWorkbenchLabel(@"累计采购（米）", UIFontTextStyleFootnote, muted)],
                                            UILayoutConstraintAxisVertical, 4);
    UIStackView *metrics = WXWorkbenchStack(@[members, purchase], UILayoutConstraintAxisHorizontal, 12);
    self.overviewMetrics = metrics;
    [self updateOverviewLayout];
    UIStackView *overviewContent = WXWorkbenchStack(@[overviewTitle, metrics], UILayoutConstraintAxisVertical, 20);
    [overview addSubview:overviewContent];
    WXWorkbenchPinView(overviewContent, overview, 20);

    self.followUp = [[WXWorkbenchRow alloc] initWithTitle:@"今日跟进" summary:@"" symbol:@"list.bullet"];
    [self.followUp addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *customers = [[WXWorkbenchRow alloc] initWithTitle:@"客户与账本"
        summary:@"查找客户、采购与积分记录" symbol:@"person.2"];
    [customers addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *shop = [[WXWorkbenchRow alloc] initWithTitle:@"商城每周榜单"
        summary:@"按周导出采购排名 CSV" symbol:@"chart.bar"];
    [shop addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *settings = [[WXWorkbenchRow alloc] initWithTitle:@"会员设置"
        summary:@"等级、通知、记账规则与备份" symbol:@"gearshape"];
    [settings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *actions = WXWorkbenchStack(@[self.followUp, customers, shop, settings],
                                          UILayoutConstraintAxisVertical, 10);
    WXWorkbenchPlaceStack(WXWorkbenchStack(@[overview, actions], UILayoutConstraintAxisVertical, 20), self.view);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(followUpDidChange:) name:WXRepFollowChangedNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshLedger];
    [self refreshFollowUp];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)followUpDidChange:(NSNotification *)notification {
    if (self.viewIfLoaded.window && self.navigationController.topViewController == self) {
        [self refreshLedger];
        [self refreshFollowUp];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) {
        [self updateOverviewLayout];
    }
}

- (void)updateOverviewLayout {
    BOOL largeText = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    self.overviewMetrics.axis = largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.overviewMetrics.distribution = largeText ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;
    self.overviewMetrics.alignment = largeText ? UIStackViewAlignmentFill : UIStackViewAlignmentTop;
}

- (void)refreshLedger {
    NSDictionary *statistics = [[WXPointsStore sharedStore] statistics];
    self.customerCount.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"customers"] ?: @0
                                                               numberStyle:NSNumberFormatterDecimalStyle];
    self.purchaseTotal.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"totalMeters"] ?: @0
                                                               numberStyle:NSNumberFormatterDecimalStyle];
}

- (void)refreshFollowUp {
    NSUInteger count = [WXRepurchaseRouter currentFollowUpCount];
    if (count > 0) {
        self.followUp.summaryLabel.text = [NSString stringWithFormat:@"%lu 位待跟进 · 可编辑 AI 草稿", (unsigned long)count];
        return;
    }
    NSUInteger totalCustomers = [[WXPointsStore sharedStore] totalCount];
    self.followUp.summaryLabel.text = totalCustomers > 0
        ? [NSString stringWithFormat:@"今日暂无到期 · 查看全部 %lu 位客户与记录", (unsigned long)totalCustomers]
        : @"暂无客户 · 记账后自动纳入跟进";
}

- (void)close {
    [[NSNotificationCenter defaultCenter] postNotificationName:kWXSettingsPanelDidClose object:nil];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)openFollowUp {
    [WXRepurchaseRouter openFollowUpFrom:self];
}

- (void)openCustomers {
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:YES] animated:YES];
}

- (void)openSettings {
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:NO] animated:YES];
}

- (void)openShopExport {
    [self.navigationController pushViewController:[WXWeeklyShopExportVC new] animated:YES];
}
@end
