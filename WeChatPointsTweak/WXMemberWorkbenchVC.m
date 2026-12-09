#import "WXMemberWorkbenchVC.h"
#import "WXAppLock.h"
#import "WXOperatingPlan.h"
#import "WXPluginBridge.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSettingsVC.h"
#import "WXSyncService.h"
#import "WXUIHelper.h"
#import "../Repurchase/WXRepurchaseVC.h"
#import "../Repurchase/WXRepurchaseBall.h"
#import "../Repurchase/WXRepurchaseEngine.h"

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

@interface WXWorkbenchTile : UIControl
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint;
@end

@implementation WXWorkbenchTile
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.layer.cornerRadius = 16;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    UIColor *c = tint ?: WXWorkbenchAccent();
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol withConfiguration:cfg]];
    icon.tintColor = c;
    icon.contentMode = UIViewContentModeCenter;
    icon.backgroundColor = [c colorWithAlphaComponent:0.12];
    icon.layer.cornerRadius = 10;
    [icon.widthAnchor constraintEqualToConstant:36].active = YES;
    [icon.heightAnchor constraintEqualToConstant:36].active = YES;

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

    UIStackView *top = WXWorkbenchStack(@[icon, [UIView new], _badgeLabel], UILayoutConstraintAxisHorizontal, 6);
    top.alignment = UIStackViewAlignmentCenter;

    UILabel *name = WXWorkbenchLabel(title, UIFontTextStyleHeadline, [UIColor labelColor]);
    name.numberOfLines = 1;
    _summaryLabel = WXWorkbenchLabel(summary, UIFontTextStyleCaption1, [UIColor secondaryLabelColor]);
    _summaryLabel.numberOfLines = 2;

    UIStackView *col = WXWorkbenchStack(@[top, name, _summaryLabel], UILayoutConstraintAxisVertical, 8);
    col.userInteractionEnabled = NO;
    [self addSubview:col];
    WXWorkbenchPinView(col, self, 14);
    [self.heightAnchor constraintGreaterThanOrEqualToConstant:104].active = YES;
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
    self.title = @"商城榜单";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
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
@property (nonatomic, strong) UILabel *customerCaption;
@property (nonatomic, strong) UILabel *purchaseCaption;
@property (nonatomic, strong) UILabel *pointsCaption;
@property (nonatomic, strong) UISegmentedControl *periodSwitch;
@property (nonatomic, strong) UIView *syncDot;
@property (nonatomic, strong) UILabel *syncPillLabel;
@property (nonatomic, strong) UIStackView *overviewMetrics;
@property (nonatomic, strong) WXWorkbenchTile *followUp;
@property (nonatomic, strong) WXWorkbenchTile *syncRow;
@property (nonatomic, strong) WXWorkbenchRow *syncKeyRow;
@property (nonatomic, strong) WXWorkbenchRow *resyncRow;
@property (nonatomic, strong) WXWorkbenchRow *pendingClaimRow;
@property (nonatomic, strong) WXWorkbenchRow *operatingGoal;
@property (nonatomic, strong) WXWorkbenchRow *operatingToday;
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
    overview.backgroundColor = [UIColor colorWithRed:0.08 green:0.35 blue:0.28 alpha:1];
    overview.layer.cornerRadius = 20;
    UILabel *overviewTitle = WXWorkbenchLabel(@"经营概览", UIFontTextStyleHeadline, [UIColor whiteColor]);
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
    UIStackView *overviewTop = WXWorkbenchStack(@[overviewTitle, [UIView new], syncPill], UILayoutConstraintAxisHorizontal, 8);
    overviewTop.alignment = UIStackViewAlignmentCenter;

    self.periodSwitch = [[UISegmentedControl alloc] initWithItems:@[@"累计概览", @"本月新增"]];
    self.periodSwitch.selectedSegmentIndex = 0;
    self.periodSwitch.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.14];
    self.periodSwitch.selectedSegmentTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.92];
    [self.periodSwitch setTitleTextAttributes:@{NSForegroundColorAttributeName: [[UIColor whiteColor] colorWithAlphaComponent:0.85], NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    [self.periodSwitch setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor colorWithRed:0.08 green:0.35 blue:0.28 alpha:1], NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
    [self.periodSwitch addTarget:self action:@selector(refreshLedger) forControlEvents:UIControlEventValueChanged];

    self.customerCount = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.purchaseTotal = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
    self.pointsTotal = WXWorkbenchLabel(@"", UIFontTextStyleTitle2, [UIColor whiteColor]);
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
    [self updateOverviewLayout];
    UIStackView *overviewContent = WXWorkbenchStack(@[overviewTop, self.periodSwitch, metrics], UILayoutConstraintAxisVertical, 14);
    [overview addSubview:overviewContent];
    WXWorkbenchPinView(overviewContent, overview, 18);

    // 2×2 核心磁贴网格：一屏直达最高频 4 项功能
    self.followUp = [[WXWorkbenchTile alloc] initWithTitle:@"今日跟进" summary:@"" symbol:@"sparkles" tint:WXWorkbenchAccent()];
    [self.followUp addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *customers = [[WXWorkbenchTile alloc] initWithTitle:@"客户与账本"
        summary:@"查客户、米数与流水" symbol:@"person.2.fill" tint:[UIColor systemTealColor]];
    [customers addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *shop = [[WXWorkbenchTile alloc] initWithTitle:@"商城榜单"
        summary:@"周榜·月榜·年榜导出" symbol:@"chart.bar.fill" tint:[UIColor systemOrangeColor]];
    [shop addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];
    self.syncRow = [[WXWorkbenchTile alloc] initWithTitle:@"云端同步"
        summary:@"上传记账 + 拉取商城" symbol:@"arrow.triangle.2.circlepath" tint:[UIColor systemBlueColor]];
    [self.syncRow addTarget:self action:@selector(syncNowTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *gridRow1 = WXWorkbenchStack(@[self.followUp, customers], UILayoutConstraintAxisHorizontal, 12);
    gridRow1.distribution = UIStackViewDistributionFillEqually;
    UIStackView *gridRow2 = WXWorkbenchStack(@[shop, self.syncRow], UILayoutConstraintAxisHorizontal, 12);
    gridRow2.distribution = UIStackViewDistributionFillEqually;
    UIStackView *dailyGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"常用业务"), gridRow1, gridRow2],
                                               UILayoutConstraintAxisVertical, 12);

    self.operatingGoal = [[WXWorkbenchRow alloc] initWithTitle:@"本月目标" summary:@"" symbol:@"target"];
    [self.operatingGoal addTarget:self action:@selector(editOperatingTargets) forControlEvents:UIControlEventTouchUpInside];
    self.operatingToday = [[WXWorkbenchRow alloc] initWithTitle:@"今日必做" summary:@"" symbol:@"checklist"];
    [self.operatingToday addTarget:self action:@selector(showOperatingTasks) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *review = [[WXWorkbenchTile alloc] initWithTitle:@"周月复盘"
        summary:@"净米数、门店与退货" symbol:@"chart.bar.xaxis" tint:UIColor.systemTealColor];
    [review addTarget:self action:@selector(chooseOperatingReview) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchTile *care = [[WXWorkbenchTile alloc] initWithTitle:@"客户维护"
        summary:@"客户多久没返单" symbol:@"person.2.wave.2" tint:WXWorkbenchAccent()];
    [care addTarget:self action:@selector(showCustomerCare) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *operatingRow = WXWorkbenchStack(@[review, care], UILayoutConstraintAxisHorizontal, 12);
    operatingRow.distribution = UIStackViewDistributionFillEqually;
    UIStackView *operating = WXWorkbenchStack(@[self.operatingGoal, self.operatingToday, operatingRow],
                                              UILayoutConstraintAxisVertical, 10);

    self.pendingClaimRow = [[WXWorkbenchRow alloc] initWithTitle:@"待补发认领码"
        summary:@"暂无待补发的认领码" symbol:@"envelope"];
    [self.pendingClaimRow addTarget:self action:@selector(pendingClaimTapped) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *adminWeb = [[WXWorkbenchRow alloc] initWithTitle:@"网页管理后台"
        summary:@"一键进入后台 · 管理客户、榜单氛围与发奖" symbol:@"safari"];
    [adminWeb addTarget:self action:@selector(openAdminWebPanel) forControlEvents:UIControlEventTouchUpInside];
    WXWorkbenchRow *settings = [[WXWorkbenchRow alloc] initWithTitle:@"会员设置"
        summary:@"等级、通知、记账规则、同步密钥与备份" symbol:@"gearshape"];
    [settings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *auxGroup = WXWorkbenchStack(@[WXWorkbenchSectionHeader(@"管理与配置"), adminWeb, self.pendingClaimRow, settings],
                                             UILayoutConstraintAxisVertical, 10);
    UIStackView *actions = WXWorkbenchStack(@[dailyGroup, auxGroup], UILayoutConstraintAxisVertical, 18);
    WXWorkbenchPlaceStack(WXWorkbenchStack(@[overview, operating, actions], UILayoutConstraintAxisVertical, 18), self.view);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(followUpDidChange:) name:WXRepFollowChangedNotification object:nil];
    [center addObserver:self selector:@selector(outboxArchived:) name:WXSyncOutboxArchivedNotification object:nil];
    [center addObserver:self selector:@selector(cloudPulled:) name:WXPointsDidPullCloudNotification object:nil];
    [center addObserver:self selector:@selector(cloudPulled:) name:WeChatPointsDataFileDidUpdateNotification object:nil];
    [center addObserver:self selector:@selector(cloudPulled:) name:UIApplicationSignificantTimeChangeNotification object:nil];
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
    [self refreshLedger];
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
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSDictionary *context = [WXPluginBridge operatingContext];
    NSDictionary *ledger = context[@"ledger"];
    [self updateOperatingRows:context];
    if (self.periodSwitch && self.periodSwitch.selectedSegmentIndex == 1) {
        self.customerCaption.text = @"本月活跃（人）";
        self.purchaseCaption.text = @"本月净采购（米）";
        self.pointsCaption.text = @"本月积分净增";
        self.customerCount.text = [NSNumberFormatter localizedStringFromNumber:ledger[@"monthlyActiveCustomers"] numberStyle:NSNumberFormatterDecimalStyle];
        self.purchaseTotal.text = [NSNumberFormatter localizedStringFromNumber:ledger[@"monthlyNetMeters"] numberStyle:NSNumberFormatterDecimalStyle];
        self.pointsTotal.text = [NSNumberFormatter localizedStringFromNumber:ledger[@"monthlyNetPoints"] numberStyle:NSNumberFormatterDecimalStyle];
        return;
    }
    NSDictionary *statistics = [store statistics];
    self.customerCaption.text = @"会员人数";
    self.purchaseCaption.text = @"累计采购（米）";
    self.pointsCaption.text = @"当前总积分";
    self.customerCount.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"customers"] ?: @0
                                                               numberStyle:NSNumberFormatterDecimalStyle];
    self.purchaseTotal.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"totalMeters"] ?: @0
                                                               numberStyle:NSNumberFormatterDecimalStyle];
    self.pointsTotal.text = [NSNumberFormatter localizedStringFromNumber:statistics[@"totalPoints"] ?: @0
                                                             numberStyle:NSNumberFormatterDecimalStyle];
}

- (void)updateOperatingRows:(NSDictionary *)context {
    NSDictionary *ledger = context[@"ledger"];
    NSInteger target = [context[@"monthlyTarget"] integerValue];
    NSInteger remaining = [context[@"remainingWorkdays"] integerValue];
    NSInteger rate = [context[@"dailyRequiredMeters"] integerValue];
    NSString *scope = [ledger[@"hasArchivedRecords"] boolValue] ? @"本机可读流水（有旧归档）" : @"本机账本（含已同步流水）";
    NSString *meterText = [NSString stringWithFormat:@"%@ 米",
        [NSNumberFormatter localizedStringFromNumber:ledger[@"monthlyNetMeters"] numberStyle:NSNumberFormatterDecimalStyle]];
    NSString *pace = target == 0 ? @"点此设定本月目标" :
        (rate > 0 ? [NSString stringWithFormat:@"剩 %ld 个工作日 · 日均还需 %ld 米", (long)remaining, (long)rate] :
            ([ledger[@"monthlyNetMeters"] integerValue] >= target ? @"本月目标已达成" : @"本月暂无剩余工作日"));
    NSString *progress = target > 0 ? [NSString stringWithFormat:@"%@ / %ld 米", meterText, (long)target] : meterText;
    self.operatingGoal.summaryLabel.text = [NSString stringWithFormat:@"%@ · %@\n%@", scope, progress, pace];
    NSInteger pending = [context[@"pendingFollowUps"] integerValue];
    BOOL casePosted = [context[@"casePosted"] boolValue];
    NSString *next = pending > 0 ? @"先从到期待跟进客户中挑一位。" : (casePosted ? @"看看还有哪项需要记录。" : @"先从一张真实案例照片开始。");
    if (casePosted && [context[@"newCustomers"] integerValue] >= [context[@"newCustomerTarget"] integerValue] &&
        [context[@"completedFollowUps"] integerValue] >= [context[@"followUpTarget"] integerValue]) {
        next = @"今天的计划已完成。";
    }
    self.operatingToday.summaryLabel.text = [NSString stringWithFormat:@"新客 %@/%@ · 跟进 %@/%@ · 案例 %@\n%@",
        context[@"newCustomers"], context[@"newCustomerTarget"], context[@"completedFollowUps"],
        context[@"followUpTarget"], casePosted ? @"已发" : @"待发", next];
}

- (WXOperatingPlan *)currentOperatingPlan {
    return [[WXOperatingPlan alloc] initWithDefaults:NSUserDefaults.standardUserDefaults date:[NSDate date]];
}

- (NSInteger)operatingNumberInField:(UITextField *)field {
    NSString *input = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    if (!input.length || input.length > 7 || [input rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound) return -1;
    return input.integerValue;
}

- (void)editOperatingTargets {
    WXOperatingPlan *plan = [self currentOperatingPlan];
    NSArray *names = @[@"本月目标（米）", @"每日新增客户（人）", @"每日跟进老客（人）"];
    NSArray *values = @[@(plan.monthlyTarget), @(plan.dailyNewCustomerTarget), @(plan.dailyFollowUpTarget)];
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"经营目标"
        message:@"工作日暂按周一至周六。三项依次填写本月米数、每日新增客户人数、每日跟进人数。填 0 暂停对应目标。"
        preferredStyle:UIAlertControllerStyleAlert];
    [values enumerateObjectsUsingBlock:^(NSNumber *value, NSUInteger index, BOOL *stop) {
        [dialog addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = names[index];
            field.accessibilityLabel = names[index];
            field.keyboardType = UIKeyboardTypeNumberPad;
            field.text = value.stringValue;
        }];
    }];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakDialog = dialog;
    [dialog addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray<UITextField *> *fields = weakDialog.textFields;
        if (fields.count != 3) return;
        NSInteger meters = [weakSelf operatingNumberInField:fields[0]];
        NSInteger customers = [weakSelf operatingNumberInField:fields[1]];
        NSInteger follow = [weakSelf operatingNumberInField:fields[2]];
        if (meters < 0 || customers < 0 || customers > 999 || follow < 0 || follow > 999) {
            [weakSelf showOperatingMessage:@"请填写有效目标" message:@"米数填 0 到 9999999，人数各填 0 到 999。"];
            return;
        }
        [plan setMonthlyTarget:meters];
        [plan setDailyNewCustomerTarget:customers];
        [plan setDailyFollowUpTarget:follow];
        [weakSelf refreshLedger];
    }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)showOperatingMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [dialog addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)showOperatingTasks {
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"今日必做"
        message:self.operatingToday.summaryLabel.text preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [dialog addAction:[UIAlertAction actionWithTitle:@"记录今天新增客户" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf recordNewOperatingCustomers]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"选一位客户跟进" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf showCustomerCare]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"准备或确认案例朋友圈" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf showOperatingCase]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"先缓一缓" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)recordNewOperatingCustomers {
    WXOperatingPlan *plan = [self currentOperatingPlan];
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"今天实际新增客户"
        message:@"填今天截至现在新增的客户总数，同一客户只算一次。"
        preferredStyle:UIAlertControllerStyleAlert];
    [dialog addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = @(plan.newCustomerCount).stringValue;
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.accessibilityLabel = @"今天新增客户总数";
    }];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakDialog = dialog;
    [dialog addAction:[UIAlertAction actionWithTitle:@"保存人数" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSInteger count = [weakSelf operatingNumberInField:weakDialog.textFields.firstObject];
        if (count < 0 || count > 999) {
            [weakSelf showOperatingMessage:@"请填写人数" message:@"填写 0 到 999 的整数。"];
            return;
        }
        [plan setNewCustomerCount:count];
        [weakSelf refreshLedger];
    }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)showOperatingCase {
    WXOperatingPlan *plan = [self currentOperatingPlan];
    NSString *today = plan.dayKey;
    NSString *message = plan.casePosted ? @"今天已确认发出。误点可以撤回完成状态。" :
        @"先挑一张能发的实拍。想想客户这次要解决什么、实际选了哪款布或窗纱，把这两件事讲清楚就够了。等你实际发出再确认。";
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"案例朋友圈"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [dialog addAction:[UIAlertAction actionWithTitle:plan.casePosted ? @"撤回完成" : @"我已经发了"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if (![today isEqualToString:[weakSelf currentOperatingPlan].dayKey]) {
            [weakSelf refreshLedger];
            [weakSelf showOperatingMessage:@"日期已变化" message:@"请从工作台重新打开今天的案例任务。"];
            return;
        }
        [plan setCasePosted:!plan.casePosted];
        [weakSelf refreshLedger];
    }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"等会再说" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)chooseOperatingReview {
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"经营复盘"
        message:@"按北京时间看本机账本。周一至周日算一周。"
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [dialog addAction:[UIAlertAction actionWithTitle:@"看周业绩与下周动作" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf showOperatingReviewForWeek:YES]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"看月业绩与下月动作" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf showOperatingReviewForWeek:NO]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (NSString *)operatingPerformanceLine:(NSString *)label ledger:(NSDictionary *)ledger {
    NSInteger stores = [ledger[@"monthlyActiveCustomers"] integerValue];
    NSInteger gross = [ledger[@"purchaseMeters"] integerValue];
    NSString *average = stores > 0 ? [NSString stringWithFormat:@" · 店均拿货 %.0f 米", (double)gross / stores] : @"";
    return [NSString stringWithFormat:@"%@ · 净 %@ 米\n%@ 家拿货 · 退 %@ 米%@", label, ledger[@"monthlyNetMeters"],
        ledger[@"monthlyActiveCustomers"], ledger[@"returnMeters"], average];
}

- (NSString *)operatingNextActionFrom:(NSDictionary *)previous comparedWith:(NSDictionary *)earlier {
    double stores = [previous[@"monthlyActiveCustomers"] doubleValue];
    double oldStores = [earlier[@"monthlyActiveCustomers"] doubleValue];
    double gross = [previous[@"purchaseMeters"] doubleValue];
    double oldGross = [earlier[@"purchaseMeters"] doubleValue];
    double returns = [previous[@"returnMeters"] doubleValue];
    double oldReturns = [earlier[@"returnMeters"] doubleValue];
    if (gross > 0 && returns / gross >= 0.10 && (oldGross <= 0 || returns / gross > oldReturns / oldGross)) {
        return @"上期退货占拿货量一成以上。先核对退货涉及的规格、批次和客户反馈，再决定是否扩大推广。";
    }
    if (stores < 3 || oldStores < 3) {
        return @"两个完整周期里至少一期拿货门店不够 3 家。先从到期客户里选一位，问清下一次用料或补货时间，积累一周真实反馈。";
    }
    if (stores < oldStores) {
        return @"上期拿货门店比前一期少。先联系已到期的老客，区分库存未消化、需求推迟和规格不合，再安排下一次联系。";
    }
    if (gross / stores < oldGross / oldStores) {
        return @"上期店均拿货下降。挑近期小单客户，问这是试单还是只补缺货规格，再决定跟进样品、规格或补单。";
    }
    return @"上期门店数和店均拿货都保持住了。优先维护有稳定返单节奏的客户，收集一个能复用的真实案例。";
}

- (void)showOperatingReviewForWeek:(BOOL)weekly {
    NSDictionary *review = [[WXPointsStore sharedStore] performanceReviewForPeriod:weekly ? @"week" : @"month" date:[NSDate date]];
    NSDictionary *current = review[@"current"], *previous = review[@"previous"], *earlier = review[@"earlier"];
    NSString *currentLabel = weekly ? @"本周截至今天" : @"本月截至今天";
    NSString *previousLabel = weekly ? @"上周整周" : @"上月整月";
    NSString *earlierLabel = weekly ? @"上上周整周" : @"上上月整月";
    BOOL archive = [current[@"hasArchivedRecords"] boolValue];
    NSString *next = archive ? @"先核查归档覆盖范围。与现有跟进名单按客户逐一对照，避免把数据缺口当成业绩下降。" :
        [self operatingNextActionFrom:previous comparedWith:earlier];
    NSString *message = [NSString stringWithFormat:@"%@\n\n%@\n\n%@\n\n%@%@",
        [self operatingPerformanceLine:currentLabel ledger:current],
        [self operatingPerformanceLine:previousLabel ledger:previous],
        [self operatingPerformanceLine:earlierLabel ledger:earlier],
        next, archive ? @"\n\n已有归档，本页只统计可读明细。" : @""];
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:weekly ? @"周业绩与下周安排" : @"月业绩与下月安排"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [dialog addAction:[UIAlertAction actionWithTitle:@"看看该维护的客户" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf showCustomerCare]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)showCustomerCare {
    NSArray<WXRepCustomer *> *today = [WXRepurchaseEngine todayList];
    NSMutableArray<WXRepCustomer *> *overdue = [NSMutableArray array];
    NSMutableArray<WXRepCustomer *> *priority = [NSMutableArray array];
    for (WXRepCustomer *customer in today) {
        if (!customer.scheduledFollowUp && [WXRepCommon isMutedForWxid:customer.wxid]) continue;
        if (customer.state == WXRepStateDue || customer.state == WXRepStateSleeping) [overdue addObject:customer];
        if (customer.scheduledFollowUp || [customer.valueTier isEqualToString:@"高价值"]) [priority addObject:customer];
    }
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:@"客户维护"
        message:[NSString stringWithFormat:@"今日名单里，久未返单 %lu 家，已约或高价值客户 %lu 家。先选一类，只做最值得的一次联系。",
            (unsigned long)overdue.count, (unsigned long)priority.count]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    if (overdue.count) {
        [dialog addAction:[UIAlertAction actionWithTitle:@"久未返单" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [weakSelf chooseCareCustomer:overdue title:@"久未返单"]; }]];
    }
    if (priority.count) {
        [dialog addAction:[UIAlertAction actionWithTitle:@"重点维护" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [weakSelf chooseCareCustomer:priority title:@"重点维护"]; }]];
    }
    [dialog addAction:[UIAlertAction actionWithTitle:@"打开现有跟进清单" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf openFollowUp]; }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)chooseCareCustomer:(NSArray<WXRepCustomer *> *)customers title:(NSString *)title {
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:title
        message:customers.count > 3 ? @"显示优先的 3 位，完整名单见今日跟进。" : nil
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger index = 0; index < MIN(customers.count, 3); index++) {
        WXRepCustomer *customer = customers[index];
        NSString *label = [NSString stringWithFormat:@"%@ · %ld 天未拿货", customer.name, (long)customer.daysSince];
        [dialog addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [weakSelf showCareReason:customer]; }]];
    }
    [dialog addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)showCareReason:(WXRepCustomer *)customer {
    NSString *reason = [WXRepurchaseEngine reasonForCustomer:customer];
    NSString *step = customer.state == WXRepStateSleeping ? @"先问对方最近做什么项目，等有回应再谈补货。" :
        @"可以先问那批布现在用得怎样，还有没有缺规格或色号。";
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:customer.name
        message:[NSString stringWithFormat:@"%@\n\n%@", reason, step] preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [dialog addAction:[UIAlertAction actionWithTitle:@"打开跟进与话术" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            [WXRepurchaseRouter openComposerForCustomer:customer from:weakSelf];
        }]];
    [dialog addAction:[UIAlertAction actionWithTitle:@"暂缓" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:dialog animated:YES completion:nil];
}

- (void)refreshFollowUp {
    NSUInteger count = [WXRepurchaseRouter currentFollowUpCount];
    self.followUp.badgeLabel.hidden = (count == 0);
    self.followUp.badgeLabel.text = count > 99 ? @" 99+ " : [NSString stringWithFormat:@" %lu ", (unsigned long)count];
    if (count > 0) {
        self.followUp.summaryLabel.text = [NSString stringWithFormat:@"%lu 位待跟进 · AI 话术", (unsigned long)count];
        return;
    }
    NSUInteger totalCustomers = [[WXPointsStore sharedStore] totalCount];
    self.followUp.summaryLabel.text = totalCustomers > 0
        ? [NSString stringWithFormat:@"暂无到期 · 共 %lu 位客户", (unsigned long)totalCustomers]
        : @"记账后自动纳入跟进";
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
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"自动同步与全量校对"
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
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"自动双向同步频率"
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
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"定时全量校对周期"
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
                [self refreshSyncScheduleSummary];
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
