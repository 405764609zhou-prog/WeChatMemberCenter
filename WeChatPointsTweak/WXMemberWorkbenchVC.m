#import "WXMemberUI.h"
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
    return WXUIAccent();
}

static UILabel *WXWorkbenchLabel(NSString *text, UIFontTextStyle style, UIColor *color) {
    return WXUILabel(text, style, color);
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
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:WXUIPageInset],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-WXUIPageInset],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:540],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-2 * WXUIPageInset]
    ]];
    NSLayoutConstraint *preferredWidth =
        [stack.widthAnchor constraintEqualToConstant:540];
    preferredWidth.priority = UILayoutPriorityRequired - 1;
    preferredWidth.active = YES;
    [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor].active = YES;
}

@interface WXWorkbenchTile : UIControl
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint;
@end

@implementation WXWorkbenchTile
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    UIColor *c = tint ?: WXWorkbenchAccent();
    UIImageView *icon = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 19, UIImageSymbolWeightSemibold)];
    icon.tintColor = c;
    icon.contentMode = UIViewContentModeCenter;
    icon.backgroundColor = [c colorWithAlphaComponent:0.12];
    icon.layer.cornerRadius = WXUIControlRadius;
    [icon.widthAnchor constraintEqualToConstant:42].active = YES;
    [icon.heightAnchor constraintEqualToConstant:42].active = YES;

    _badgeLabel = [UILabel new];
    _badgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    _badgeLabel.textColor = [UIColor whiteColor];
    _badgeLabel.backgroundColor = [UIColor colorWithRed:0.95 green:0.42 blue:0.24 alpha:1.0];
    _badgeLabel.textAlignment = NSTextAlignmentCenter;
    _badgeLabel.layer.cornerRadius = 10;
    _badgeLabel.clipsToBounds = YES;
    _badgeLabel.hidden = YES;
    [_badgeLabel.heightAnchor constraintEqualToConstant:20].active = YES;
    [_badgeLabel.widthAnchor constraintGreaterThanOrEqualToConstant:22].active = YES;

    UIView *top = [UIView new];
    [top addSubview:icon];
    WXWorkbenchPinView(icon, top, 0);
    [top addSubview:_badgeLabel];
    _badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_badgeLabel.topAnchor constraintEqualToAnchor:top.topAnchor constant:-4],
        [_badgeLabel.trailingAnchor constraintEqualToAnchor:top.trailingAnchor constant:5]
    ]];

    UILabel *name = WXWorkbenchLabel(title, UIFontTextStyleFootnote, [UIColor labelColor]);
    name.textAlignment = NSTextAlignmentCenter;
    _summaryLabel = WXWorkbenchLabel(summary, UIFontTextStyleCaption1, [UIColor secondaryLabelColor]);

    UIStackView *col = WXWorkbenchStack(@[top, name], UILayoutConstraintAxisVertical, 6);
    col.alignment = UIStackViewAlignmentCenter;
    [name.widthAnchor constraintLessThanOrEqualToAnchor:col.widthAnchor].active = YES;
    col.userInteractionEnabled = NO;
    [self addSubview:col];
    WXWorkbenchPinView(col, self, 6);
    [self.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    return self;
}
- (NSString *)accessibilityValue { return self.summaryLabel.text; }
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}
@end

@interface WXWorkbenchRow : UIControl
@property (nonatomic, strong) UILabel *summaryLabel;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol;
@end

@implementation WXWorkbenchRow
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    WXUIStyleCard(self, nil);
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
@property (nonatomic, strong) UISegmentedControl *periodSegment;
@property (nonatomic, strong) UISegmentedControl *presets;
@property (nonatomic, strong) UIDatePicker *picker;
@property (nonatomic, strong) UILabel *rangeLabel;
@property (nonatomic, strong) UILabel *columnsLabel;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) NSCalendar *calendar;
@property (nonatomic, strong) UIStackView *previewRows;
@property (nonatomic, copy) NSDictionary *ranking;
@property (nonatomic, assign) NSUInteger previewGeneration;
@property (nonatomic, assign) BOOL exporting;
@end

@implementation WXWeeklyShopExportVC
- (NSString *)currentPeriod {
    NSInteger idx = self.periodSegment ? self.periodSegment.selectedSegmentIndex : 0;
    return idx == 1 ? @"month" : (idx == 2 ? @"year" : @"week");
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"商城榜单";
    self.view.backgroundColor = WXUIBackground();
    self.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    self.calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    self.calendar.firstWeekday = 2;
    self.calendar.minimumDaysInFirstWeek = 4;

    UILabel *instruction = WXWorkbenchLabel(@"本机统计支持切换周榜、月榜、年榜预览与导出（多手机全量汇总请在管理后台「业绩统计」查看）。", UIFontTextStyleSubheadline,
                                             [UIColor secondaryLabelColor]);
    self.periodSegment = [[UISegmentedControl alloc] initWithItems:@[@"周榜", @"月榜", @"年榜"]];
    self.periodSegment.selectedSegmentIndex = 0;
    [self.periodSegment.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
    [self.periodSegment addTarget:self action:@selector(selectPeriod:) forControlEvents:UIControlEventValueChanged];

    self.presets = [[UISegmentedControl alloc] initWithItems:@[@"本周", @"上周", @"其他周"]];
    self.presets.selectedSegmentIndex = 0;
    [self.presets.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
    [self.presets addTarget:self action:@selector(selectPreset:) forControlEvents:UIControlEventValueChanged];

    self.picker = [UIDatePicker new];
    self.picker.datePickerMode = UIDatePickerModeDate;
    self.picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    self.picker.calendar = self.calendar;
    self.picker.timeZone = self.calendar.timeZone;
    self.picker.maximumDate = [NSDate date];
    [self.picker addTarget:self action:@selector(updateRange) forControlEvents:UIControlEventValueChanged];
    UILabel *dateTitle = WXWorkbenchLabel(@"选择榜单日期", UIFontTextStyleBody, [UIColor labelColor]);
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

    self.columnsLabel = WXWorkbenchLabel(@"CSV 包含周期起始、榜单脱敏名、净采购米数和省份（仅统计本机账本；多手机汇总请在管理后台导出）。",
                                         UIFontTextStyleFootnote, [UIColor secondaryLabelColor]);
    self.previewRows = WXWorkbenchStack(@[], UILayoutConstraintAxisVertical, 10);
    UIStackView *controls = WXWorkbenchStack(@[instruction, self.periodSegment, self.presets, dateRow,
                                               self.rangeLabel, self.exportButton, self.previewRows, self.columnsLabel],
                                           UILayoutConstraintAxisVertical, 14);
    WXWorkbenchPlaceStack(controls, self.view);
    [self updateRange];
}

- (void)selectPeriod:(UISegmentedControl *)control {
    NSString *p = [self currentPeriod];
    NSArray<NSString *> *titles = [p isEqualToString:@"month"] ? @[@"本月", @"上月", @"其他月"]
        : ([p isEqualToString:@"year"] ? @[@"今年", @"去年", @"其他年"] : @[@"本周", @"上周", @"其他周"]);
    for (NSUInteger i = 0; i < 3; i++) {
        [self.presets setTitle:titles[i] forSegmentAtIndex:i];
    }
    self.presets.selectedSegmentIndex = 0;
    self.picker.superview.hidden = YES;
    self.picker.date = [NSDate date];
    [self updateRange];
}

- (void)selectPreset:(UISegmentedControl *)control {
    self.picker.superview.hidden = control.selectedSegmentIndex != 2;
    if (control.selectedSegmentIndex == 2) return;
    NSString *p = [self currentPeriod];
    NSDate *now = [NSDate date];
    if (control.selectedSegmentIndex == 0) {
        self.picker.date = now;
    } else if ([p isEqualToString:@"month"]) {
        self.picker.date = [self.calendar dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:now options:0];
    } else if ([p isEqualToString:@"year"]) {
        self.picker.date = [self.calendar dateByAddingUnit:NSCalendarUnitYear value:-1 toDate:now options:0];
    } else {
        self.picker.date = [self.calendar dateByAddingUnit:NSCalendarUnitDay value:-7 toDate:now options:0];
    }
    [self updateRange];
}

- (void)updateRange {
    NSString *period = [self currentPeriod];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.calendar = self.calendar;
    formatter.timeZone = self.calendar.timeZone;
    if ([period isEqualToString:@"month"]) {
        formatter.dateFormat = @"yyyy 年 MM 月";
        self.rangeLabel.text = [formatter stringFromDate:self.picker.date];
    } else if ([period isEqualToString:@"year"]) {
        formatter.dateFormat = @"yyyy 年度";
        self.rangeLabel.text = [formatter stringFromDate:self.picker.date];
    } else {
        NSDate *monday = nil;
        if (![self.calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&monday interval:NULL forDate:self.picker.date]) return;
        NSDate *sunday = [self.calendar dateByAddingUnit:NSCalendarUnitDay value:6 toDate:monday options:0];
        formatter.dateFormat = @"yyyy.MM.dd";
        NSString *from = [formatter stringFromDate:monday];
        if ([self.calendar component:NSCalendarUnitYear fromDate:monday] == [self.calendar component:NSCalendarUnitYear fromDate:sunday]) {
            formatter.dateFormat = @"MM.dd";
        }
        self.rangeLabel.text = [NSString stringWithFormat:@"%@ – %@", from, [formatter stringFromDate:sunday]];
    }
    self.ranking = nil;
    self.exportButton.enabled = NO;
    self.exportButton.alpha = 0.45;
    [self.exportButton setTitle:@"正在统计…" forState:UIControlStateDisabled];
    for (UIView *view in self.previewRows.arrangedSubviews) [view removeFromSuperview];
    NSDate *date = self.picker.date;
    NSUInteger generation = ++self.previewGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *ranking = [[WXPointsStore sharedStore] rankingForPeriod:period date:date error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.previewGeneration != generation) return;
            self.ranking = ranking;
            NSArray *rows = ranking[@"rows"];
            self.exportButton.enabled = rows.count > 0 && !self.exporting;
            self.exportButton.alpha = self.exportButton.enabled ? 1.0 : 0.45;
            [self.exportButton setTitle:@"暂无可导出的榜单" forState:UIControlStateDisabled];
            if (rows.count == 0) {
                UILabel *empty = WXWorkbenchLabel(@"所选时间段还没有净采购记录，记账后会自动汇总到这里。",
                    UIFontTextStyleSubheadline, [UIColor secondaryLabelColor]);
                empty.textAlignment = NSTextAlignmentCenter;
                [self.previewRows addArrangedSubview:empty];
                return;
            }
            NSUInteger place = 0;
            for (NSDictionary *row in rows) {
                ++place;
                NSString *rankText = [NSString stringWithFormat:@"%02lu", (unsigned long)place];
                UILabel *rank = WXWorkbenchLabel(rankText, UIFontTextStyleSubheadline,
                    place <= 3 ? WXUIHonor() : UIColor.secondaryLabelColor);
                rank.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:place <= 3 ? UIFontWeightSemibold : UIFontWeightRegular];
                [rank.widthAnchor constraintGreaterThanOrEqualToConstant:30].active = YES;
                [rank setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                UILabel *name = WXWorkbenchLabel(row[@"name"], UIFontTextStyleBody, [UIColor labelColor]);
                UILabel *meters = WXWorkbenchLabel([NSString stringWithFormat:@"%@ 米", row[@"meters"]],
                    UIFontTextStyleSubheadline, WXWorkbenchAccent());
                meters.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
                meters.textAlignment = NSTextAlignmentRight;
                [meters setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                UIStackView *entry = WXWorkbenchStack(@[rank, name, meters], UILayoutConstraintAxisHorizontal, WXUISpacing);
                entry.alignment = UIStackViewAlignmentCenter;
                [entry.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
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
        NSString *path = [[WXPointsStore sharedStore] exportRankingCSV:ranking error:&error];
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
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"无法导出"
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
    UILabel *label = WXWorkbenchLabel(text, UIFontTextStyleHeadline, UIColor.labelColor);
    label.accessibilityTraits |= UIAccessibilityTraitHeader;
    return label;
}

@interface WXMemberWorkbenchVC ()
@property (nonatomic, strong) UILabel *customerCount;
@property (nonatomic, strong) UILabel *purchaseTotal;
@property (nonatomic, strong) UILabel *pointsTotal;
@property (nonatomic, strong) UILabel *customerCaption;
@property (nonatomic, strong) UILabel *purchaseCaption;
@property (nonatomic, strong) UILabel *pointsCaption;
@property (nonatomic, strong) UISegmentedControl *periodSwitch;
@property (nonatomic, strong) UIView *syncDot;
@property (nonatomic, strong) UILabel *syncPillLabel;
@property (nonatomic, strong) UIStackView *overviewMetrics;
@property (nonatomic, strong) UIStackView *overviewHeader;
@property (nonatomic, strong) NSArray<UIStackView *> *shortcutRows;
@property (nonatomic, strong) NSArray<UIStackView *> *shortcutPairs;
@property (nonatomic, strong) WXWorkbenchTile *followUp;
@property (nonatomic, strong) WXWorkbenchTile *syncRow;
@property (nonatomic, strong) WXWorkbenchRow *syncKeyRow;
@property (nonatomic, strong) WXWorkbenchRow *resyncRow;
@property (nonatomic, strong) WXWorkbenchRow *pendingClaimRow;
@property (nonatomic, assign) BOOL syncBusy;
@property (nonatomic, assign) BOOL loadingLedger;
@property (nonatomic, assign) BOOL reloadLedgerPending;
@property (nonatomic, assign) BOOL loadingFollowUp;
@property (nonatomic, assign) BOOL reloadFollowUpPending;
@property (nonatomic, assign) BOOL displayedMonthly;
@end

@implementation WXMemberWorkbenchVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"会员工作台";
    self.view.backgroundColor = WXUIBackground();
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
        style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    self.navigationController.navigationBar.tintColor = WXWorkbenchAccent();

    UIView *overview = [UIView new];
    WXUIStyleCard(overview, WXUIDeepGreen());
    UILabel *overviewTitle = WXWorkbenchLabel(@"经营概览", UIFontTextStyleTitle3, [UIColor whiteColor]);
    overviewTitle.accessibilityTraits |= UIAccessibilityTraitHeader;

    UIView *syncPill = [UIView new];
    syncPill.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.16];
    syncPill.layer.cornerRadius = 11;
    self.syncDot = [UIView new];
    self.syncDot.translatesAutoresizingMaskIntoConstraints = NO;
    self.syncDot.backgroundColor = [UIColor colorWithRed:0.35 green:0.90 blue:0.65 alpha:1.0];
    self.syncDot.layer.cornerRadius = 3.5;
    [self.syncDot.widthAnchor constraintEqualToConstant:7].active = YES;
    [self.syncDot.heightAnchor constraintEqualToConstant:7].active = YES;
    self.syncPillLabel = WXWorkbenchLabel(@"检查同步中", UIFontTextStyleCaption1, [UIColor whiteColor]);
    UIStackView *pillRow = WXWorkbenchStack(@[self.syncDot, self.syncPillLabel], UILayoutConstraintAxisHorizontal, 6);
    pillRow.alignment = UIStackViewAlignmentCenter;
    [syncPill addSubview:pillRow];
    [NSLayoutConstraint activateConstraints:@[
        [pillRow.leadingAnchor constraintEqualToAnchor:syncPill.leadingAnchor constant:10],
        [pillRow.trailingAnchor constraintEqualToAnchor:syncPill.trailingAnchor constant:-10],
        [pillRow.topAnchor constraintEqualToAnchor:syncPill.topAnchor constant:4],
        [pillRow.bottomAnchor constraintEqualToAnchor:syncPill.bottomAnchor constant:-4],
    ]];
    [overviewTitle setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [syncPill setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    [self.syncPillLabel setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    self.overviewHeader = WXWorkbenchStack(@[overviewTitle, syncPill], UILayoutConstraintAxisHorizontal, 8);

    self.periodSwitch = [[UISegmentedControl alloc] initWithItems:@[@"累计概览", @"本月新增"]];
    self.periodSwitch.selectedSegmentIndex = 0;
    self.periodSwitch.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.14];
    self.periodSwitch.selectedSegmentTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.92];
    [self.periodSwitch setTitleTextAttributes:@{NSForegroundColorAttributeName: [[UIColor whiteColor] colorWithAlphaComponent:0.85], NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    [self.periodSwitch setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor colorWithRed:0.08 green:0.35 blue:0.28 alpha:1], NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
    [self.periodSwitch addTarget:self action:@selector(refreshLedger) forControlEvents:UIControlEventValueChanged];

    self.customerCount = WXWorkbenchLabel(@"—", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.purchaseTotal = WXWorkbenchLabel(@"—", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.pointsTotal = WXWorkbenchLabel(@"—", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.customerCount.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    self.purchaseTotal.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    self.pointsTotal.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightBold];
    UIColor *muted = [[UIColor whiteColor] colorWithAlphaComponent:0.78];
    self.customerCaption = WXWorkbenchLabel(@"会员人数", UIFontTextStyleCaption1, muted);
    self.purchaseCaption = WXWorkbenchLabel(@"累计采购（米）", UIFontTextStyleCaption1, muted);
    self.pointsCaption = WXWorkbenchLabel(@"当前总积分", UIFontTextStyleCaption1, muted);
    UIStackView *members = WXWorkbenchStack(@[self.customerCount, self.customerCaption], UILayoutConstraintAxisVertical, 4);
    UIStackView *purchase = WXWorkbenchStack(@[self.purchaseTotal, self.purchaseCaption], UILayoutConstraintAxisVertical, 4);
    UIStackView *points = WXWorkbenchStack(@[self.pointsTotal, self.pointsCaption], UILayoutConstraintAxisVertical, 4);
    UIStackView *metrics = WXWorkbenchStack(@[members, purchase, points], UILayoutConstraintAxisHorizontal, 10);
    self.overviewMetrics = metrics;
    UIStackView *overviewContent = WXWorkbenchStack(@[self.overviewHeader, self.periodSwitch, metrics], UILayoutConstraintAxisVertical, 14);
    [overview addSubview:overviewContent];
    WXWorkbenchPinView(overviewContent, overview, 18);

    self.followUp = [[WXWorkbenchTile alloc] initWithTitle:@"今日跟进" summary:@"" symbol:@"calendar.badge.clock" tint:WXWorkbenchAccent()];
    [self.followUp addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *customers = [[WXWorkbenchTile alloc] initWithTitle:@"客户账本"
        summary:@"查客户、米数与流水" symbol:@"person.2" tint:WXUIAccent()];
    [customers addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *shop = [[WXWorkbenchTile alloc] initWithTitle:@"商城榜单"
        summary:@"周榜·月榜·年榜导出" symbol:@"chart.bar" tint:WXUIAccent()];
    [shop addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];
    self.syncRow = [[WXWorkbenchTile alloc] initWithTitle:@"云端同步"
        summary:@"上传记账 + 拉取商城" symbol:@"arrow.triangle.2.circlepath" tint:WXUIAccent()];
    [self.syncRow addTarget:self action:@selector(syncNowTapped) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchTile *(^shortcut)(NSString *, NSString *, SEL) = ^WXWorkbenchTile *(NSString *title, NSString *symbol, SEL action) {
        WXWorkbenchTile *tile = [[WXWorkbenchTile alloc] initWithTitle:title summary:@"" symbol:symbol tint:WXUIAccent()];
        [tile addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        return tile;
    };
    WXWorkbenchTile *levels = shortcut(@"会员等级", @"star.circle", @selector(openMemberLevels));
    WXWorkbenchTile *freightSettings = shortcut(@"运费补贴", @"truck.box", @selector(openFreightManagement));
    WXWorkbenchTile *notices = shortcut(@"通知设置", @"text.bubble", @selector(openCustomerNotice));
    WXWorkbenchTile *memberSettings = shortcut(@"会员设置", @"gearshape", @selector(openSettings));
    self.shortcutPairs = @[
        WXWorkbenchStack(@[customers, levels], UILayoutConstraintAxisHorizontal, 0),
        WXWorkbenchStack(@[freightSettings, notices], UILayoutConstraintAxisHorizontal, 0),
        WXWorkbenchStack(@[self.followUp, shop], UILayoutConstraintAxisHorizontal, 0),
        WXWorkbenchStack(@[self.syncRow, memberSettings], UILayoutConstraintAxisHorizontal, 0)
    ];
    self.shortcutRows = @[
        WXWorkbenchStack([self.shortcutPairs subarrayWithRange:NSMakeRange(0, 2)], UILayoutConstraintAxisHorizontal, 0),
        WXWorkbenchStack([self.shortcutPairs subarrayWithRange:NSMakeRange(2, 2)], UILayoutConstraintAxisHorizontal, 0)
    ];
    UIStackView *shortcutGrid = WXWorkbenchStack(self.shortcutRows, UILayoutConstraintAxisVertical, 6);
    UIView *shortcutCard = [UIView new];
    WXUIStyleCard(shortcutCard, nil);
    [shortcutCard addSubview:shortcutGrid];
    WXWorkbenchPinView(shortcutGrid, shortcutCard, 8);
    UIStackView *dailyGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"常用业务"), shortcutCard],
                                               UILayoutConstraintAxisVertical, 8);
    UIStackView *statusContent = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"业务动态"), self.followUp.summaryLabel,
        self.syncRow.summaryLabel], UILayoutConstraintAxisVertical, 6);
    UIView *status = [UIView new];
    WXUIStyleCard(status, nil);
    [status addSubview:statusContent];
    WXWorkbenchPinView(statusContent, status, 14);

    self.pendingClaimRow = [[WXWorkbenchRow alloc] initWithTitle:@"待补发认领码"
        summary:@"暂无待补发的认领码" symbol:@"envelope"];
    [self.pendingClaimRow addTarget:self action:@selector(pendingClaimTapped) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *adminWeb = [[WXWorkbenchRow alloc] initWithTitle:@"网页管理后台"
        summary:@"一键进入后台 · 管理客户、榜单氛围与发奖" symbol:@"safari"];
    [adminWeb addTarget:self action:@selector(openAdminWebPanel) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *auxGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"管理与配置"), adminWeb, self.pendingClaimRow],
                                             UILayoutConstraintAxisVertical, 10);
    [self updateOverviewLayout];
    WXWorkbenchPlaceStack(WXWorkbenchStack(@[overview, dailyGroup, status, auxGroup],
        UILayoutConstraintAxisVertical, 18), self.view);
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
        [self refreshSyncStatus];
    }];
}

- (void)appDidBecomeActive:(NSNotification *)notification {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:30.0 completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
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
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"同步积压已归档"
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
    self.overviewHeader.axis = largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.overviewHeader.alignment = largeText ? UIStackViewAlignmentLeading : UIStackViewAlignmentCenter;
    self.overviewMetrics.axis = largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.overviewMetrics.distribution = largeText ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;
    for (UIStackView *row in self.shortcutRows) {
        row.axis = largeText ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
        row.distribution = largeText ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;
        row.alignment = largeText ? UIStackViewAlignmentFill : UIStackViewAlignmentTop;
    }
    for (UIStackView *pair in self.shortcutPairs) {
        pair.distribution = UIStackViewDistributionFillEqually;
        pair.alignment = UIStackViewAlignmentTop;
    }
}

- (void)refreshLedger {
    BOOL monthly = self.periodSwitch.selectedSegmentIndex == 1;
    if (monthly != self.displayedMonthly) {
        self.displayedMonthly = monthly;
        self.customerCount.text = @"—";
        self.purchaseTotal.text = @"—";
        self.pointsTotal.text = @"—";
        self.customerCaption.text = monthly ? @"本月活跃客户" : @"会员人数";
        self.purchaseCaption.text = monthly ? @"本月净采购（米）" : @"累计采购（米）";
        self.pointsCaption.text = monthly ? @"本月积分净增" : @"当前总积分";
    }
    if (self.loadingLedger) {
        self.reloadLedgerPending = YES;
        return;
    }
    self.loadingLedger = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        WXPointsStore *store = WXPointsStore.sharedStore;
        NSDictionary *data = monthly ? [store ledgerSummaryForMonth:NSDate.date] : [store ledgerTotals];
        NSNumber *customers = data[monthly ? @"monthlyActiveCustomers" : @"customers"] ?: @0;
        NSNumber *meters = data[monthly ? @"monthlyNetMeters" : @"totalMeters"] ?: @0;
        NSNumber *points = data[monthly ? @"monthlyNetPoints" : @"totalPoints"] ?: @0;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.loadingLedger = NO;
            if (monthly == (self.periodSwitch.selectedSegmentIndex == 1)) {
                self.customerCount.text = [NSNumberFormatter localizedStringFromNumber:customers numberStyle:NSNumberFormatterDecimalStyle];
                self.purchaseTotal.text = [NSNumberFormatter localizedStringFromNumber:meters numberStyle:NSNumberFormatterDecimalStyle];
                self.pointsTotal.text = [NSNumberFormatter localizedStringFromNumber:points numberStyle:NSNumberFormatterDecimalStyle];
            }
            if (self.reloadLedgerPending) {
                self.reloadLedgerPending = NO;
                [self refreshLedger];
            }
        });
    });
}

- (void)refreshFollowUp {
    if (self.loadingFollowUp) {
        self.reloadFollowUpPending = YES;
        return;
    }
    self.loadingFollowUp = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSUInteger count = [WXRepurchaseRouter currentFollowUpCount];
        NSUInteger totalCustomers = WXPointsStore.sharedStore.totalCount;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.loadingFollowUp = NO;
            self.followUp.badgeLabel.hidden = count == 0;
            self.followUp.badgeLabel.text = count > 99 ? @" 99+ " : [NSString stringWithFormat:@" %lu ", (unsigned long)count];
            self.followUp.summaryLabel.text = count
                ? [NSString stringWithFormat:@"%lu 位待跟进 · AI 话术", (unsigned long)count]
                : (totalCustomers ? [NSString stringWithFormat:@"暂无到期 · 共 %lu 位客户", (unsigned long)totalCustomers] : @"记账后自动纳入跟进");
            if (self.reloadFollowUpPending) {
                self.reloadFollowUpPending = NO;
                [self refreshFollowUp];
            }
        });
    });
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

- (void)openMemberLevels {
    [self.navigationController pushViewController:[WXSettingsVC memberLevelsPage] animated:YES];
}

- (void)openFreightManagement {
    [self.navigationController pushViewController:[WXSettingsVC freightManagementPage] animated:YES];
}

- (void)openCustomerNotice {
    [self.navigationController pushViewController:[WXSettingsVC customerNoticePage] animated:YES];
}

- (void)openAdminWebPanel {
    [WXSyncService presentAdminPanelFrom:self];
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
        BOOL hasKey = [[WXSyncService sharedService] hasRepKey];
        self.syncDot.backgroundColor = !hasKey
            ? [UIColor colorWithRed:0.95 green:0.65 blue:0.25 alpha:1.0]
            : (pending > 0 ? [UIColor colorWithRed:0.98 green:0.78 blue:0.25 alpha:1.0]
                           : [UIColor colorWithRed:0.35 green:0.90 blue:0.65 alpha:1.0]);
        self.syncPillLabel.text = !hasKey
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
        [self refreshSyncScheduleSummary];
    }];
}

- (NSString *)autoSyncIntervalText {
    NSInteger m = [WXSettings shared].autoSyncIntervalMinutes;
    return m <= 0 ? @"已关闭" : [NSString stringWithFormat:@"每 %ld 分钟", (long)m];
}

- (NSString *)autoResyncIntervalText {
    NSInteger h = [WXSettings shared].autoResyncIntervalHours;
    if (h <= 0) return @"已关闭";
    if (h >= 24 && h % 24 == 0) return [NSString stringWithFormat:@"每 %ld 天", (long)(h / 24)];
    return [NSString stringWithFormat:@"每 %ld 小时", (long)h];
}

- (void)refreshSyncScheduleSummary {
    self.resyncRow.summaryLabel.text = [NSString stringWithFormat:@"自动同步 %@ · 全量校对 %@",
        [self autoSyncIntervalText], [self autoResyncIntervalText]];
}

- (void)syncScheduleMenuTapped {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"自动同步与全量校对"
        message:@"开启后微信前台运行或切回前台时自动静默完成双向同步与全量校对，不影响聊天操作。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"立即双向同步一次" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf syncNowTapped];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"自动双向同步频率（当前：%@）", [self autoSyncIntervalText]]
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf pickAutoSyncInterval];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"定时全量校对周期（当前：%@）", [self autoResyncIntervalText]]
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf pickAutoResyncInterval];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"立即手动全量重推全部账本" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf resyncTapped];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.resyncRow;
    sheet.popoverPresentationController.sourceRect = self.resyncRow.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickAutoSyncInterval {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"自动双向同步频率"
        message:@"微信前台时按此间隔静默上传记账并拉取商城兑换/调账。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *opts = @[@0, @1, @5, @15, @30, @60];
    NSArray<NSString *> *labels = @[@"关闭（仅手动同步）", @"每 1 分钟", @"每 5 分钟（推荐）", @"每 15 分钟", @"每 30 分钟", @"每 60 分钟"];
    NSInteger cur = [WXSettings shared].autoSyncIntervalMinutes;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < opts.count; i++) {
        NSInteger val = opts[i].integerValue;
        NSString *t = (val == cur) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXSettings shared].autoSyncIntervalMinutes = val;
            [[WXSettings shared] save];
            [weakSelf refreshSyncScheduleSummary];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.resyncRow;
    ac.popoverPresentationController.sourceRect = self.resyncRow.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickAutoResyncInterval {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"定时全量校对周期"
        message:@"定期把本地全部有效记账与云端校对一次，后端按记录去重，防止漏单。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *opts = @[@0, @12, @24, @72, @168];
    NSArray<NSString *> *labels = @[@"关闭（仅手动重推）", @"每 12 小时", @"每 24 小时（推荐）", @"每 3 天", @"每 7 天"];
    NSInteger cur = [WXSettings shared].autoResyncIntervalHours;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < opts.count; i++) {
        NSInteger val = opts[i].integerValue;
        NSString *t = (val == cur) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXSettings shared].autoResyncIntervalHours = val;
            [[WXSettings shared] save];
            [weakSelf refreshSyncScheduleSummary];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.resyncRow;
    ac.popoverPresentationController.sourceRect = self.resyncRow.bounds;
    [self presentViewController:ac animated:YES completion:nil];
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
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title
            message:[parts componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        if (overLimitDropped > 0) [[WXSyncService sharedService] clearOverLimitDroppedCount];
    }];
}

/// 全量重推：二次确认后把本地全部账本记录按 100 条一批重新推一遍
///（后端按 (record_id, kind) 去重；认领码与专链不走这条重推，各有补推通道）。
- (void)resyncTapped {
    UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"全量重推"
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
                [self refreshSyncScheduleSummary];
                if (!self.viewIfLoaded.window) return;
                NSUInteger pushed = [result[@"pushed"] unsignedIntegerValue];
                NSUInteger failed = [result[@"failed"] unsignedIntegerValue];
                NSUInteger total = [result[@"total"] unsignedIntegerValue];
                NSString *title = error ? @"全量重推未完成" : @"全量重推完成";
                NSString *message = [NSString stringWithFormat:@"共 %lu 条记录，成功 %lu 条，失败 %lu 条。失败的记录仍在本地账本里，可稍后再次重推。",
                    (unsigned long)total, (unsigned long)pushed, (unsigned long)failed];
                UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title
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
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"待补发认领码"
            message:@"暂无待补发的认领码。入会弹窗超时未弹出的客户会出现在这里。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"待补发认领码"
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
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"设置同步密钥"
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
