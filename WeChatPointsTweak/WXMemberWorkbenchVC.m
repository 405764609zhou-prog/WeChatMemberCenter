#import "WXMemberWorkbenchVC.h"
#import "WXAppLock.h"
#import "WXPluginBridge.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSettingsVC.h"
#import "WXSyncService.h"
#import "WXUIHelper.h"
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

static UILabel *WXWorkbenchSectionHeader(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = [UIColor secondaryLabelColor];
    label.layoutMargins = UIEdgeInsetsMake(0, 6, 0, 6);
    return label;
}

@interface WXMemberWorkbenchVC ()
@property (nonatomic, strong) UILabel *customerCount;
@property (nonatomic, strong) UILabel *purchaseTotal;
@property (nonatomic, strong) UILabel *pointsTotal;
@property (nonatomic, strong) UILabel *syncPillLabel;
@property (nonatomic, strong) UIStackView *overviewMetrics;
@property (nonatomic, strong) WXWorkbenchRow *followUp;
@property (nonatomic, strong) WXWorkbenchRow *syncRow;
@property (nonatomic, strong) WXWorkbenchRow *syncKeyRow;
@property (nonatomic, strong) WXWorkbenchRow *resyncRow;
@property (nonatomic, strong) WXWorkbenchRow *pendingClaimRow;
@property (nonatomic, assign) BOOL syncBusy;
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

    UIView *syncPill = [UIView new];
    syncPill.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.15];
    syncPill.layer.cornerRadius = 10;
    self.syncPillLabel = WXWorkbenchLabel(@"检查同步中", UIFontTextStyleCaption1, [UIColor whiteColor]);
    [syncPill addSubview:self.syncPillLabel];
    self.syncPillLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.syncPillLabel.leadingAnchor constraintEqualToAnchor:syncPill.leadingAnchor constant:10],
        [self.syncPillLabel.trailingAnchor constraintEqualToAnchor:syncPill.trailingAnchor constant:-10],
        [self.syncPillLabel.topAnchor constraintEqualToAnchor:syncPill.topAnchor constant:4],
        [self.syncPillLabel.bottomAnchor constraintEqualToAnchor:syncPill.bottomAnchor constant:-4],
    ]];
    UIStackView *overviewTop = WXWorkbenchStack(@[overviewTitle, [UIView new], syncPill], UILayoutConstraintAxisHorizontal, 8);
    overviewTop.alignment = UIStackViewAlignmentCenter;

    self.customerCount = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.purchaseTotal = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.pointsTotal = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.customerCount.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    self.purchaseTotal.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    self.pointsTotal.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    UIColor *muted = [[UIColor whiteColor] colorWithAlphaComponent:0.78];
    UIStackView *members = WXWorkbenchStack(@[self.customerCount, WXWorkbenchLabel(@"会员人数", UIFontTextStyleCaption1, muted)],
                                           UILayoutConstraintAxisVertical, 4);
    UIStackView *purchase = WXWorkbenchStack(@[self.purchaseTotal, WXWorkbenchLabel(@"累计采购（米）", UIFontTextStyleCaption1, muted)],
                                            UILayoutConstraintAxisVertical, 4);
    UIStackView *points = WXWorkbenchStack(@[self.pointsTotal, WXWorkbenchLabel(@"当前总积分", UIFontTextStyleCaption1, muted)],
                                          UILayoutConstraintAxisVertical, 4);
    UIStackView *metrics = WXWorkbenchStack(@[members, purchase, points], UILayoutConstraintAxisHorizontal, 10);
    self.overviewMetrics = metrics;
    [self updateOverviewLayout];
    UIStackView *overviewContent = WXWorkbenchStack(@[overviewTop, metrics], UILayoutConstraintAxisVertical, 18);
    [overview addSubview:overviewContent];
    WXWorkbenchPinView(overviewContent, overview, 18);

    self.followUp = [[WXWorkbenchRow alloc] initWithTitle:@"今日跟进" summary:@"" symbol:@"list.bullet"];
    [self.followUp addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *customers = [[WXWorkbenchRow alloc] initWithTitle:@"客户与账本"
        summary:@"查找客户、采购与积分记录" symbol:@"person.2"];
    [customers addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *shop = [[WXWorkbenchRow alloc] initWithTitle:@"商城每周榜单"
        summary:@"按周导出采购排名 CSV" symbol:@"chart.bar"];
    [shop addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];
    self.syncRow = [[WXWorkbenchRow alloc] initWithTitle:@"双向同步 / 立即同步"
        summary:@"正在读取…" symbol:@"arrow.triangle.2.circlepath"];
    [self.syncRow addTarget:self action:@selector(syncNowTapped) forControlEvents:UIControlEventTouchUpInside];
    self.syncKeyRow = [[WXWorkbenchRow alloc] initWithTitle:@"同步密钥"
        summary:@"未配置，点击设置" symbol:@"key"];
    [self.syncKeyRow addTarget:self action:@selector(syncKeyTapped) forControlEvents:UIControlEventTouchUpInside];
    self.resyncRow = [[WXWorkbenchRow alloc] initWithTitle:@"全量重推"
        summary:@"重新同步账本，更新商城积分和采购米数" symbol:@"arrow.clockwise"];
    [self.resyncRow addTarget:self action:@selector(resyncTapped) forControlEvents:UIControlEventTouchUpInside];
    self.pendingClaimRow = [[WXWorkbenchRow alloc] initWithTitle:@"待补发认领码"
        summary:@"暂无待补发的认领码" symbol:@"envelope"];
    [self.pendingClaimRow addTarget:self action:@selector(pendingClaimTapped) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *settings = [[WXWorkbenchRow alloc] initWithTitle:@"会员设置"
        summary:@"等级、通知、记账规则、云端网址与备份" symbol:@"gearshape"];
    [settings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *dailyGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"日常业务"), self.followUp, customers, shop],
                                               UILayoutConstraintAxisVertical, 10);
    UIStackView *syncGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"多手机与云端双向同步"), self.syncRow, self.syncKeyRow, self.resyncRow, self.pendingClaimRow],
                                              UILayoutConstraintAxisVertical, 10);
    UIStackView *configGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"系统与规则"), settings],
                                                UILayoutConstraintAxisVertical, 10);
    UIStackView *actions = WXWorkbenchStack(@[dailyGroup, syncGroup, configGroup],
                                            UILayoutConstraintAxisVertical, 18);
    WXWorkbenchPlaceStack(WXWorkbenchStack(@[overview, actions], UILayoutConstraintAxisVertical, 20), self.view);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(followUpDidChange:) name:WXRepFollowChangedNotification object:nil];
    [center addObserver:self selector:@selector(outboxArchived:) name:WXSyncOutboxArchivedNotification object:nil];
    [center addObserver:self selector:@selector(cloudPulled:) name:WXPointsDidPullCloudNotification object:nil];
    [center addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshLedger];
    [self refreshFollowUp];
    [self refreshSyncStatus];
    [self refreshPendingClaimRow];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:30.0 completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if ([result[@"applied"] unsignedIntegerValue] > 0) [self refreshLedger];
        [self refreshSyncStatus];
    }];
}

- (void)appDidBecomeActive:(NSNotification *)notification {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:30.0 completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if ([result[@"applied"] unsignedIntegerValue] > 0) [self refreshLedger];
        [self refreshSyncStatus];
    }];
}

- (void)cloudPulled:(NSNotification *)notification {
    if (self.viewIfLoaded.window) {
        [self refreshLedger];
        [self refreshSyncStatus];
    }
}

/// L6 归档提示：outbox 超限 / 过期事件被归档到本地文件时弹一次，告诉老板数据没丢、在哪。
- (void)outboxArchived:(NSNotification *)notification {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    NSUInteger count = [notification.userInfo[@"count"] unsignedIntegerValue];
    NSString *path = notification.userInfo[@"path"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"同步积压已归档"
        message:[NSString stringWithFormat:@"%lu 条超过 30 天未发出的旧同步记录已先归档到本地文件（数据未丢失）：\n%@",
                 (unsigned long)count, path.length ? path : @"归档文件未生成"]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// M10：待补发认领码行副标题（无待补发时自动隐藏，减少界面干扰）。
- (void)refreshPendingClaimRow {
    NSArray *pending = [[WXPointsStore sharedStore] pendingClaimCodeWxids];
    self.pendingClaimRow.hidden = (pending.count == 0);
    self.pendingClaimRow.summaryLabel.text = pending.count > 0
        ? [NSString stringWithFormat:@"%lu 位客户待补发，点击选择补发", (unsigned long)pending.count]
        : @"暂无待补发的认领码";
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
    self.pointsTotal.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"totalPoints"] ?: @0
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

#pragma mark - 商城同步

/// 刷新同步行副标题：上次同步成功时间 + outbox 积压条数；未配密钥时注明。
- (void)refreshSyncStatus {
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] fetchSyncStatusWithCompletion:^(NSDictionary *status, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSUInteger pending = [status[@"pendingCount"] unsignedIntegerValue];
        // L-N3：之前被丢弃的超限事件条数（未确认前一直显示，提醒老板分两笔记）。
        NSUInteger overLimitDropped = [status[@"overLimitDropped"] unsignedIntegerValue];
        id last = status[@"lastSyncAt"];
        NSString *lastText;
        if ([last isKindOfClass:[NSDate class]]) {
            NSDateFormatter *formatter = [NSDateFormatter new];
            formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
            formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
            formatter.dateFormat = @"MM-dd HH:mm";
            lastText = [formatter stringFromDate:last];
        } else {
            lastText = @"尚未同步";
        }
        NSString *keyNote = [[WXSyncService sharedService] hasRepKey] ? @"" : @"（未配置同步密钥）";
        NSString *overLimitNote = overLimitDropped > 0
            ? [NSString stringWithFormat:@" · 有 %lu 笔超限未同步", (unsigned long)overLimitDropped] : @"";
        self.syncRow.summaryLabel.text = [NSString stringWithFormat:@"上次推送：%@ · 待传 %lu 条%@%@",
            lastText, (unsigned long)pending, keyNote, overLimitNote];
        self.syncPillLabel.text = ![[WXSyncService sharedService] hasRepKey]
            ? @"未配密钥"
            : (pending > 0 ? [NSString stringWithFormat:@"待上传 %lu 笔", (unsigned long)pending] : @"云端双向已连");
        // M-N7：显示当前密钥对应的 rep 名字（如“同步密钥：老板 rep-boss-01 已配置”），
        // 名字来自首次 /sync 成功响应里后端返回的 rep 信息（存 NSUserDefaults）；
        // 没有缓存时回退到原来的“已配置/未配置”。
        if (![[WXSyncService sharedService] hasRepKey]) {
            self.syncKeyRow.summaryLabel.text = @"未配置，点击设置";
        } else {
            NSDictionary *rep = [[WXSyncService sharedService] cachedRepInfo];
            NSString *repID = rep[@"rep_id"];
            NSString *name = rep[@"name"];
            if ([repID isKindOfClass:[NSString class]] && repID.length > 0) {
                self.syncKeyRow.summaryLabel.text = [name isKindOfClass:[NSString class]] && name.length > 0
                    ? [NSString stringWithFormat:@"同步密钥：%@ %@ 已配置，点击可更换", name, repID]
                    : [NSString stringWithFormat:@"同步密钥：%@ 已配置，点击可更换", repID];
            } else {
                self.syncKeyRow.summaryLabel.text = @"已配置，点击可更换";
            }
        }
    }];
}

/// 点“同步状态 / 立即同步”：未配密钥先弹框让老板输入（只进 Keychain），
/// 否则直接触发一次全量推送。成功/失败各弹一次提示。
- (void)syncNowTapped {
    if (![[WXSyncService sharedService] hasRepKey]) {
        [self promptForRepKeyThenSync];
        return;
    }
    [self runSyncNow];
}

- (void)runSyncNow {
    if (self.syncBusy) return;
    self.syncBusy = YES;
    self.syncRow.summaryLabel.text = @"正在双向同步（上传+拉取商城变更）…";
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] bidirectionalSyncWithCompletion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.syncBusy = NO;
        [self refreshLedger];
        [self refreshSyncStatus];
        [self refreshPendingClaimRow];
        if (!self.viewIfLoaded.window) return;
        BOOL eventsOK = [result[@"eventsOK"] boolValue] && [result[@"mergesOK"] boolValue];
        BOOL pullOK = eventsOK && !error && result[@"pulledApplied"] != nil;
        NSUInteger pulledCount = [result[@"pulledApplied"] unsignedIntegerValue];
        NSUInteger codesPending = [result[@"claimCodesPending"] unsignedIntegerValue];
        NSUInteger linksPending = [result[@"linksPending"] unsignedIntegerValue];
        NSUInteger overLimitDropped = [result[@"eventsOverLimitDropped"] unsignedIntegerValue];
        BOOL allOK = eventsOK && pullOK;
        NSString *title = allOK ? @"双向同步完成" : (eventsOK ? @"上传完成，拉取异常" : @"同步失败");
        NSMutableArray *parts = [NSMutableArray array];
        if (eventsOK) {
            NSMutableArray *pendingParts = [NSMutableArray array];
            if (codesPending > 0) [pendingParts addObject:[NSString stringWithFormat:@"认领码 %lu 条待补推", (unsigned long)codesPending]];
            if (linksPending > 0) [pendingParts addObject:[NSString stringWithFormat:@"专链 %lu 条待补推", (unsigned long)linksPending]];
            if (pendingParts.count > 0) {
                [parts addObject:[NSString stringWithFormat:@"本地记账已上传，%@。", [pendingParts componentsJoinedByString:@"、"]]];
            } else {
                [parts addObject:@"本地待传记账已全部推送到商城后端。"];
            }
        } else {
            [parts addObject:[NSString stringWithFormat:@"本地记账推送失败：%@", error.localizedDescription ?: @"请检查网络"]];
        }
        if (pullOK) {
            [parts addObject:pulledCount > 0
                ? [NSString stringWithFormat:@"已从云端拉取并应用 %lu 笔变更（商城兑换/奖励/调账）。", (unsigned long)pulledCount]
                : @"云端暂无新的兑换或奖励变更。"];
        } else {
            [parts addObject:[NSString stringWithFormat:@"云端变更拉取失败：%@", error.localizedDescription ?: @"请稍后重试"]];
        }
        if (overLimitDropped > 0) {
            [parts addObject:[NSString stringWithFormat:@"另有 %lu 笔超限未同步，请分两笔记。", (unsigned long)overLimitDropped]];
        }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
            message:[parts componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        if (overLimitDropped > 0) [[WXSyncService sharedService] clearOverLimitDroppedCount];
    }];
}

/// 全量重推：二次确认后把本地全部账本记录按 100 条一批重新推一遍
///（后端按 (record_id, kind) 去重；认领码与专链不走这条重推，各有补推通道）。
- (void)resyncTapped {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"全量重推"
        message:@"把本地全部账本记录重新推给后端一遍（按 100 条一批，后端按记录去重，不会重复记账）。\n\n先推掉待补发的认领码 / 专链 / 积压事件，再重推全部记录。确定要重推吗？"
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"确认重推" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf runResync]; }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)runResync {
    if (self.syncBusy) return;
    self.syncBusy = YES;
    self.resyncRow.summaryLabel.text = @"正在整理并全量重推…";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *events = [[WXPointsStore sharedStore] allSyncEvents];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[WXSyncService sharedService] resyncAllEvents:events completion:^(NSDictionary *result, NSError *error) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.syncBusy = NO;
                [self refreshSyncStatus];
                [self refreshPendingClaimRow];
                self.resyncRow.summaryLabel.text = @"重新同步账本，更新商城积分和采购米数";
                if (!self.viewIfLoaded.window) return;
                NSUInteger pushed = [result[@"pushed"] unsignedIntegerValue];
                NSUInteger failed = [result[@"failed"] unsignedIntegerValue];
                NSUInteger total = [result[@"total"] unsignedIntegerValue];
                NSString *title = error ? @"全量重推未完成" : @"全量重推完成";
                NSString *message = [NSString stringWithFormat:@"共 %lu 条记录，成功 %lu 条，失败 %lu 条。失败的记录仍在本地账本里，可稍后再次重推。",
                    (unsigned long)total, (unsigned long)pushed, (unsigned long)failed];
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                    message:message preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }];
        });
    });
}

/// 待补发认领码（M10/M-N2）：列出待补发的客户，点一位就重新生成并显示认领码
///（与首次流程同一弹窗），补发的码同样推给后端。
- (void)pendingClaimTapped {
    NSArray *pending = [[WXPointsStore sharedStore] pendingClaimCodeWxids];
    if (pending.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"待补发认领码"
            message:@"暂无待补发的认领码。入会弹窗超时未弹出的客户会出现在这里。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"待补发认领码"
        message:@"选择一位客户，重新生成并显示认领码（与首次流程同一弹窗）。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *wxid in pending) {
        NSString *name = [store aliasForWxid:wxid] ?: wxid;
        [sheet addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
            [WXUIHelper presentClaimCodePopupForWxid:wxid regenerate:YES fromViewController:self];
            [self refreshPendingClaimRow];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.pendingClaimRow;
    sheet.popoverPresentationController.sourceRect = self.pendingClaimRow.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

/// 点“同步密钥”：随时可设置、更换密钥；只保存，不自动同步。
- (void)syncKeyTapped {
    [self promptForRepKeyThenSync:NO];
}

- (void)promptForRepKeyThenSync {
    [self promptForRepKeyThenSync:YES];
}

- (void)promptForRepKeyThenSync:(BOOL)syncAfterSave {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"设置同步密钥"
        message:@"请输入商城后端给本机分配的同步密钥，只保存在本机钥匙串中，不会上传或记录。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"同步密钥";
        textField.secureTextEntry = YES;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:syncAfterSave ? @"保存并同步" : @"保存" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
        NSString *key = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (key.length == 0) return;
        [[WXSyncService sharedService] setRepKey:key];
        [weakSelf refreshSyncStatus];
        if (syncAfterSave) [weakSelf runSyncNow];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
