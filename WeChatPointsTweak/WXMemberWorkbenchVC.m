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
    scroll.alwaysBounceVertical = YES;
    [parent addSubview:scroll];
    [scroll addSubview:stack];
    UILayoutGuide *safe = parent.safeAreaLayoutGuide;
    UILayoutGuide *content = scroll.contentLayoutGuide;
    CGFloat inset = WXUIAdaptivePageInset(CGRectGetWidth(UIScreen.mainScreen.bounds));
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:inset],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-inset],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:600],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-2 * inset]
    ]];
    NSLayoutConstraint *preferredWidth =
        [stack.widthAnchor constraintEqualToConstant:600];
    preferredWidth.priority = UILayoutPriorityRequired - 1;
    preferredWidth.active = YES;
    [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor].active = YES;
}

@interface WXWorkbenchRow : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol;
@end

@implementation WXWorkbenchRow
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol {
    return [self initWithTitle:title summary:summary symbol:symbol tint:nil];
}

- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    UIColor *accent = tint ?: WXWorkbenchAccent();
    UIImageView *icon = [[UIImageView alloc] initWithImage:WXUISymbol(symbol, 16, UIImageSymbolWeightSemibold)];
    icon.tintColor = accent;
    icon.contentMode = UIViewContentModeCenter;
    icon.backgroundColor = [accent colorWithAlphaComponent:0.12];
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.layer.cornerRadius = 11.0;
    [icon.widthAnchor constraintEqualToConstant:36.0].active = YES;
    [icon.heightAnchor constraintEqualToConstant:36.0].active = YES;

    _titleLabel = WXWorkbenchLabel(title, UIFontTextStyleBody, [UIColor labelColor]);
    _titleLabel.font = WXUIFont(16.0, UIFontWeightSemibold);
    _summaryLabel = WXWorkbenchLabel(summary ?: @"", UIFontTextStyleFootnote, [UIColor secondaryLabelColor]);
    _summaryLabel.font = WXUIFont(13.0, UIFontWeightRegular);
    _summaryLabel.hidden = (summary.length == 0);
    UIStackView *labels = WXWorkbenchStack(@[_titleLabel, _summaryLabel], UILayoutConstraintAxisVertical, 2.0);
    [labels setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    _badgeLabel = [UILabel new];
    _badgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
    _badgeLabel.textColor = UIColor.whiteColor;
    _badgeLabel.backgroundColor = WXUIDangerColor();
    _badgeLabel.textAlignment = NSTextAlignmentCenter;
    _badgeLabel.layer.cornerRadius = 11.0;
    _badgeLabel.clipsToBounds = YES;
    _badgeLabel.hidden = YES;
    [_badgeLabel.heightAnchor constraintEqualToConstant:22.0].active = YES;
    [_badgeLabel.widthAnchor constraintGreaterThanOrEqualToConstant:24.0].active = YES;
    [_badgeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_badgeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIImageView *arrow = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 13.0, UIImageSymbolWeightSemibold)];
    arrow.contentMode = UIViewContentModeScaleAspectFit;
    arrow.tintColor = [UIColor tertiaryLabelColor];
    [arrow.widthAnchor constraintEqualToConstant:10.0].active = YES;
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *row = WXWorkbenchStack(@[icon, labels, _badgeLabel, arrow], UILayoutConstraintAxisHorizontal, 12.0);
    row.alignment = UIStackViewAlignmentCenter;
    row.userInteractionEnabled = NO;
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
        [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:11.0],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-11.0]
    ]];
    return self;
}

- (NSString *)accessibilityValue {
    return self.summaryLabel.text;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? WXUISecondarySurface() : UIColor.clearColor;
}
@end

static UIView *WXWorkbenchGroupedCard(NSArray<WXWorkbenchRow *> *rows) {
    UIStackView *stack = WXWorkbenchStack(@[], UILayoutConstraintAxisVertical, 0);
    for (NSUInteger i = 0; i < rows.count; i++) {
        WXWorkbenchRow *row = rows[i];
        [stack addArrangedSubview:row];
        if (i + 1 < rows.count) {
            UIView *sepWrap = [UIView new];
            UIView *sep = [UIView new];
            sep.translatesAutoresizingMaskIntoConstraints = NO;
            sep.backgroundColor = WXUISeparator();
            [sepWrap addSubview:sep];
            [NSLayoutConstraint activateConstraints:@[
                [sep.leadingAnchor constraintEqualToAnchor:sepWrap.leadingAnchor constant:64.0],
                [sep.trailingAnchor constraintEqualToAnchor:sepWrap.trailingAnchor constant:-16.0],
                [sep.topAnchor constraintEqualToAnchor:sepWrap.topAnchor],
                [sep.bottomAnchor constraintEqualToAnchor:sepWrap.bottomAnchor],
                [sep.heightAnchor constraintEqualToConstant:0.5]
            ]];
            [stack addArrangedSubview:sepWrap];
        }
    }
    UIView *card = [UIView new];
    card.clipsToBounds = YES;
    WXUIStyleCard(card, nil);
    [card addSubview:stack];
    WXWorkbenchPinView(stack, card, 0);
    return card;
}

@interface WXWeeklyShopExportVC : UIViewController
@property (nonatomic, strong) UISegmentedControl *periodSegment;
@property (nonatomic, strong) UISegmentedControl *presets;
@property (nonatomic, strong) UIDatePicker *picker;
@property (nonatomic, strong) UILabel *rangeLabel;
@property (nonatomic, strong) UILabel *columnsLabel;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) NSCalendar *calendar;
@property (nonatomic, strong) UIStackView *previewRows;
@property (nonatomic, strong) UIView *rankingCard;
@property (nonatomic, strong) WXUIBentoMetricView *rankedCountMetric;
@property (nonatomic, strong) WXUIBentoMetricView *periodMetersMetric;
@property (nonatomic, strong) WXUIBentoMetricView *topMetersMetric;
@property (nonatomic, copy) NSDictionary *ranking;
@property (nonatomic, assign) NSUInteger previewGeneration;
@property (nonatomic, assign) BOOL exporting;
@end

@implementation WXWeeklyShopExportVC
- (NSString *)currentPeriod {
    NSInteger idx = self.periodSegment ? self.periodSegment.selectedSegmentIndex : 0;
    return idx == 1 ? @"month" : (idx == 2 ? @"year" : @"week");
}

- (NSString *)formattedNumber:(id)raw {
    if (!raw) return @"0";
    double val = [raw respondsToSelector:@selector(doubleValue)] ? [raw doubleValue] : 0.0;
    static NSNumberFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSNumberFormatter new];
        fmt.numberStyle = NSNumberFormatterDecimalStyle;
        fmt.maximumFractionDigits = 2;
        fmt.minimumFractionDigits = 0;
    });
    return [fmt stringFromNumber:@(val)] ?: [NSString stringWithFormat:@"%@", raw];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"商城榜单";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    self.calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    self.calendar.firstWeekday = 2;
    self.calendar.minimumDaysInFirstWeek = 4;

    self.rankedCountMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"上榜人数" symbol:@"person.2.fill" tint:WXUIAccent()];
    self.periodMetersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"周期净采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    self.topMetersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"榜首采购" symbol:@"crown.fill" tint:WXUIHonor()];
    WXUIBentoGridCard *summaryCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[self.rankedCountMetric, self.periodMetersMetric, self.topMetersMetric] title:nil];

    self.periodSegment = [WXMemberUI styledSegmentedControlWithItems:@[@"周榜", @"月榜", @"年榜"]];
    self.periodSegment.selectedSegmentIndex = 0;
    [self.periodSegment addTarget:self action:@selector(selectPeriod:) forControlEvents:UIControlEventValueChanged];

    self.presets = [WXMemberUI styledSegmentedControlWithItems:@[@"本周", @"上周", @"其他周"]];
    self.presets.selectedSegmentIndex = 0;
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

    self.rangeLabel = WXUISectionHeader(@"");
    self.rangeLabel.font = WXUIFont(18.0, UIFontWeightBold);

    self.previewRows = WXWorkbenchStack(@[], UILayoutConstraintAxisVertical, 0);
    self.rankingCard = [UIView new];
    self.rankingCard.clipsToBounds = YES;
    WXUIStyleCard(self.rankingCard, nil);
    [self.rankingCard addSubview:self.previewRows];
    WXWorkbenchPinView(self.previewRows, self.rankingCard, 12.0);

    self.exportButton = WXUIAction(@"导出 CSV", @"square.and.arrow.up", YES);
    [self.exportButton addTarget:self action:@selector(exportWeek) forControlEvents:UIControlEventTouchUpInside];

    UILabel *instruction = WXWorkbenchLabel(@"本机统计支持切换周榜、月榜、年榜预览与导出（多手机全量汇总请在管理后台「业绩统计」查看）。",
                                             UIFontTextStyleFootnote, [UIColor secondaryLabelColor]);
    self.columnsLabel = WXWorkbenchLabel(@"CSV 包含周期起始、榜单脱敏名、净采购米数和省份（仅统计本机账本；多手机汇总请在管理后台导出）。",
                                         UIFontTextStyleFootnote, [UIColor secondaryLabelColor]);

    UIStackView *controls = WXWorkbenchStack(@[summaryCard, self.periodSegment, self.presets, dateRow,
                                               self.rangeLabel, self.rankingCard, self.exportButton,
                                               instruction, self.columnsLabel],
                                           UILayoutConstraintAxisVertical, WXUISpacing);
    [controls setCustomSpacing:20.0 afterView:summaryCard];
    [controls setCustomSpacing:18.0 afterView:self.rankingCard];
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
    [self.rankedCountMetric setValue:@"—" unit:@"" accentColor:UIColor.labelColor];
    [self.periodMetersMetric setValue:@"—" unit:@"" accentColor:UIColor.labelColor];
    [self.topMetersMetric setValue:@"—" unit:@"" accentColor:UIColor.labelColor];
    for (UIView *view in [self.previewRows.arrangedSubviews copy]) {
        [self.previewRows removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = WXUIAccent();
    [spinner startAnimating];
    UILabel *loadingLabel = WXWorkbenchLabel(@"正在统计周期榜单…", UIFontTextStyleSubheadline, [UIColor secondaryLabelColor]);
    UIStackView *loadingRow = WXWorkbenchStack(@[spinner, loadingLabel], UILayoutConstraintAxisHorizontal, 8.0);
    loadingRow.alignment = UIStackViewAlignmentCenter;
    UIView *loadingWrap = [UIView new];
    [loadingWrap addSubview:loadingRow];
    [NSLayoutConstraint activateConstraints:@[
        [loadingRow.centerXAnchor constraintEqualToAnchor:loadingWrap.centerXAnchor],
        [loadingRow.topAnchor constraintEqualToAnchor:loadingWrap.topAnchor constant:24.0],
        [loadingRow.bottomAnchor constraintEqualToAnchor:loadingWrap.bottomAnchor constant:-24.0]
    ]];
    [self.previewRows addArrangedSubview:loadingWrap];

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
            for (UIView *view in [self.previewRows.arrangedSubviews copy]) {
                [self.previewRows removeArrangedSubview:view];
                [view removeFromSuperview];
            }
            self.exportButton.enabled = rows.count > 0 && !self.exporting;
            self.exportButton.alpha = self.exportButton.enabled ? 1.0 : 0.45;
            [self.exportButton setTitle:@"暂无可导出的榜单" forState:UIControlStateDisabled];

            double sumMeters = 0;
            for (NSDictionary *r in rows) sumMeters += [r[@"meters"] doubleValue];
            [self.rankedCountMetric setValue:[self formattedNumber:@(rows.count)] unit:@"人" accentColor:UIColor.labelColor];
            [self.periodMetersMetric setValue:[self formattedNumber:@(sumMeters)] unit:@"米" accentColor:UIColor.labelColor];
            [self.topMetersMetric setValue:(rows.count > 0 ? [self formattedNumber:rows.firstObject[@"meters"]] : @"0")
                                      unit:@"米" accentColor:UIColor.labelColor];

            if (rows.count == 0) {
                UIImageView *emptyIcon = [[UIImageView alloc] initWithImage:WXUISymbol(@"chart.bar.xaxis", 30, UIImageSymbolWeightLight)];
                emptyIcon.tintColor = UIColor.tertiaryLabelColor;
                emptyIcon.contentMode = UIViewContentModeCenter;
                UILabel *emptyTitle = WXWorkbenchLabel(@"所选时间段暂无净采购记录", UIFontTextStyleHeadline, [UIColor labelColor]);
                emptyTitle.textAlignment = NSTextAlignmentCenter;
                UILabel *empty = WXWorkbenchLabel(@"记账后会自动汇总到这里", UIFontTextStyleFootnote, [UIColor secondaryLabelColor]);
                empty.textAlignment = NSTextAlignmentCenter;
                UIStackView *emptyCol = WXWorkbenchStack(@[emptyIcon, emptyTitle, empty], UILayoutConstraintAxisVertical, 6.0);
                emptyCol.alignment = UIStackViewAlignmentCenter;
                UIView *wrap = [UIView new];
                [wrap addSubview:emptyCol];
                WXWorkbenchPinView(emptyCol, wrap, 24.0);
                [self.previewRows addArrangedSubview:wrap];
                return;
            }
            NSUInteger place = 0;
            for (NSDictionary *row in rows) {
                ++place;
                BOOL topThree = place <= 3;
                UILabel *rankBadge = [UILabel new];
                rankBadge.text = [NSString stringWithFormat:@"%lu", (unsigned long)place];
                rankBadge.textAlignment = NSTextAlignmentCenter;
                rankBadge.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightBold];
                rankBadge.layer.cornerRadius = 13.0;
                rankBadge.clipsToBounds = YES;
                if (place == 1) {
                    rankBadge.backgroundColor = [WXUIHonor() colorWithAlphaComponent:0.18];
                    rankBadge.textColor = WXUIHonor();
                } else if (place == 2) {
                    rankBadge.backgroundColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.18];
                    rankBadge.textColor = UIColor.secondaryLabelColor;
                } else if (place == 3) {
                    rankBadge.backgroundColor = [WXUIWarningColor() colorWithAlphaComponent:0.16];
                    rankBadge.textColor = WXUIWarningColor();
                } else {
                    rankBadge.backgroundColor = WXUISecondarySurface();
                    rankBadge.textColor = UIColor.secondaryLabelColor;
                }
                [rankBadge.widthAnchor constraintGreaterThanOrEqualToConstant:28.0].active = YES;
                [rankBadge.heightAnchor constraintEqualToConstant:26.0].active = YES;
                [rankBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [rankBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

                NSString *prov = [row[@"province"] isKindOfClass:NSString.class] ? row[@"province"] : @"";
                UILabel *name = WXWorkbenchLabel(row[@"name"], UIFontTextStyleBody, [UIColor labelColor]);
                name.font = WXUIFont(15.5, topThree ? UIFontWeightSemibold : UIFontWeightRegular);
                UIView *nameView = name;
                if (prov.length > 0) {
                    UILabel *sub = WXWorkbenchLabel(prov, UIFontTextStyleCaption1, [UIColor secondaryLabelColor]);
                    nameView = WXWorkbenchStack(@[name, sub], UILayoutConstraintAxisVertical, 2.0);
                }
                [nameView setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
                [nameView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

                UILabel *meters = [UILabel new];
                meters.attributedText = [WXMemberUI attributedMetricValue:[self formattedNumber:row[@"meters"]]
                                                                     unit:@"米"
                                                                 baseSize:17.0
                                                                textColor:(topThree ? WXUIAccent() : UIColor.labelColor)
                                                                unitColor:UIColor.secondaryLabelColor];
                meters.numberOfLines = 1;
                meters.adjustsFontSizeToFitWidth = YES;
                meters.minimumScaleFactor = 0.60;
                meters.lineBreakMode = NSLineBreakByClipping;
                meters.textAlignment = NSTextAlignmentRight;
                [meters setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [meters setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

                UIStackView *entry = WXWorkbenchStack(@[rankBadge, nameView, meters], UILayoutConstraintAxisHorizontal, 12.0);
                entry.alignment = UIStackViewAlignmentCenter;
                UIView *rowWrap = [UIView new];
                [rowWrap addSubview:entry];
                [NSLayoutConstraint activateConstraints:@[
                    [rowWrap.heightAnchor constraintGreaterThanOrEqualToConstant:48.0],
                    [entry.leadingAnchor constraintEqualToAnchor:rowWrap.leadingAnchor constant:8.0],
                    [entry.trailingAnchor constraintEqualToAnchor:rowWrap.trailingAnchor constant:-8.0],
                    [entry.topAnchor constraintEqualToAnchor:rowWrap.topAnchor constant:8.0],
                    [entry.bottomAnchor constraintEqualToAnchor:rowWrap.bottomAnchor constant:-8.0]
                ]];
                [self.previewRows addArrangedSubview:rowWrap];
                if (place < rows.count) {
                    UIView *sep = [UIView new];
                    sep.backgroundColor = WXUISeparator();
                    [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;
                    [self.previewRows addArrangedSubview:sep];
                }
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
@property (nonatomic, strong) WXUIBentoMetricView *allMembersMetric;
@property (nonatomic, strong) WXUIBentoMetricView *allMetersMetric;
@property (nonatomic, strong) WXUIBentoMetricView *allPointsMetric;
@property (nonatomic, strong) WXUIBentoMetricView *monthActiveMetric;
@property (nonatomic, strong) WXUIBentoMetricView *monthMetersMetric;
@property (nonatomic, strong) WXUIBentoMetricView *monthPointsMetric;
@property (nonatomic, strong) UIView *syncDot;
@property (nonatomic, strong) UILabel *syncPillLabel;
@property (nonatomic, strong) UIStackView *overviewHeader;
@property (nonatomic, strong) WXWorkbenchRow *followUp;
@property (nonatomic, strong) WXWorkbenchRow *syncRow;
@property (nonatomic, strong) WXWorkbenchRow *syncKeyRow;
@property (nonatomic, strong) WXWorkbenchRow *resyncRow;
@property (nonatomic, strong) WXWorkbenchRow *pendingClaimRow;
@property (nonatomic, strong) UIView *managementCard;
@property (nonatomic, assign) BOOL syncBusy;
@property (nonatomic, assign) BOOL loadingLedger;
@property (nonatomic, assign) BOOL reloadLedgerPending;
@property (nonatomic, assign) BOOL loadingFollowUp;
@property (nonatomic, assign) BOOL reloadFollowUpPending;
@property (nonatomic, assign) NSUInteger ledgerGeneration;
@end

@implementation WXMemberWorkbenchVC

- (NSString *)formattedMetricNumber:(id)raw {
    if (!raw) return @"0";
    double val = [raw respondsToSelector:@selector(doubleValue)] ? [raw doubleValue] : 0.0;
    static NSNumberFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSNumberFormatter new];
        fmt.numberStyle = NSNumberFormatterDecimalStyle;
        fmt.maximumFractionDigits = 2;
        fmt.minimumFractionDigits = 0;
    });
    return [fmt stringFromNumber:@(val)] ?: @"0";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"会员工作台";
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationController.navigationBar.prefersLargeTitles = YES;
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
        self.navigationItem.leftBarButtonItem = nil;
        self.navigationItem.rightBarButtonItem = [WXUIGlassButton barButtonItemWithSymbol:@"xmark"
            title:@"关闭" accessibilityIdentifier:@"workbench-close" target:self action:@selector(close)];
    } else {
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    }

    UILabel *overviewTitle = WXUISectionHeader(@"经营概览");
    [overviewTitle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIView *headerSpacer = [UIView new];
    [headerSpacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
    [headerSpacer setContentCompressionResistancePriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *pillLabel = nil;
    UIView *pillDot = nil;
    UIView *syncPill = WXUIStatusPill(@"检查同步中", WXUIAccent(), WXUIAccent(), WXUIAccentSurface(), &pillLabel, &pillDot);
    self.syncPillLabel = pillLabel;
    self.syncDot = pillDot;
    self.overviewHeader = WXWorkbenchStack(@[overviewTitle, headerSpacer, syncPill], UILayoutConstraintAxisHorizontal, 8.0);
    self.overviewHeader.alignment = UIStackViewAlignmentCenter;

    self.allMembersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"会员人数" symbol:@"person.2.fill" tint:WXUIAccent()];
    self.allMetersMetric  = [[WXUIBentoMetricView alloc] initWithTitle:@"累计采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    self.allPointsMetric  = [[WXUIBentoMetricView alloc] initWithTitle:@"当前总积分" symbol:@"star.fill" tint:WXUIAccent()];
    WXUIBentoGridCard *totalsCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[self.allMembersMetric, self.allMetersMetric, self.allPointsMetric] title:@"累计概览"];

    self.monthActiveMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"本月活跃" symbol:@"flame.fill" tint:WXUIAccent()];
    self.monthMetersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"本月净采购" symbol:@"cart.fill" tint:WXUIAccent()];
    self.monthPointsMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"本月积分净增" symbol:@"chart.line.uptrend.xyaxis" tint:WXUIAccent()];
    WXUIBentoGridCard *monthCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[self.monthActiveMetric, self.monthMetersMetric, self.monthPointsMetric] title:@"本月新增"];

    UIStackView *overviewGroup = WXWorkbenchStack(@[self.overviewHeader, totalsCard, monthCard], UILayoutConstraintAxisVertical, WXUISpacing);
    [overviewGroup setCustomSpacing:14.0 afterView:self.overviewHeader];

    self.followUp = [[WXWorkbenchRow alloc] initWithTitle:@"今日跟进"
        summary:@"记账后自动纳入跟进" symbol:@"calendar.badge.clock" tint:WXWorkbenchAccent()];
    [self.followUp addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *customers = [[WXWorkbenchRow alloc] initWithTitle:@"客户管理"
        summary:@"查客户、米数、积分与流水" symbol:@"person.2.fill" tint:WXUIAccent()];
    [customers addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *shop = [[WXWorkbenchRow alloc] initWithTitle:@"商城榜单"
        summary:@"周榜 · 月榜 · 年榜汇总与导出" symbol:@"chart.bar.fill" tint:WXUIAccent()];
    [shop addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];

    self.syncRow = [[WXWorkbenchRow alloc] initWithTitle:@"双向同步"
        summary:@"上传记账与拉取商城变更" symbol:@"arrow.triangle.2.circlepath" tint:WXUIAccent()];
    [self.syncRow addTarget:self action:@selector(syncNowTapped) forControlEvents:UIControlEventTouchUpInside];

    UIView *dailyCard = WXWorkbenchGroupedCard(@[self.followUp, customers, shop, self.syncRow]);
    UIStackView *dailyGroup = WXWorkbenchStack(@[WXUISectionHeader(@"常用业务"), dailyCard],
                                               UILayoutConstraintAxisVertical, WXUISpacing);

    self.pendingClaimRow = [[WXWorkbenchRow alloc] initWithTitle:@"待补发认领码"
        summary:@"暂无待补发的认领码" symbol:@"envelope.fill" tint:WXUIWarningColor()];
    [self.pendingClaimRow addTarget:self action:@selector(pendingClaimTapped) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *levels = [[WXWorkbenchRow alloc] initWithTitle:@"会员等级"
        summary:@"设置采购门槛、福利与文案" symbol:@"crown.fill" tint:WXUIHonor()];
    [levels addTarget:self action:@selector(openMemberLevels) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *freightSettings = [[WXWorkbenchRow alloc] initWithTitle:@"运费补贴"
        summary:@"批量发放与默认有效期设置" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [freightSettings addTarget:self action:@selector(openFreightManagement) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *notices = [[WXWorkbenchRow alloc] initWithTitle:@"通知设置"
        summary:@"模板、文案块、称呼与排名展示" symbol:@"text.bubble.fill" tint:WXUIAccent()];
    [notices addTarget:self action:@selector(openCustomerNotice) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *adminWeb = [[WXWorkbenchRow alloc] initWithTitle:@"会员管理后台"
        summary:@"管理客户、榜单氛围与发奖" symbol:@"safari.fill" tint:WXUIAccent()];
    [adminWeb addTarget:self action:@selector(openAdminWebPanel) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *memberSettings = [[WXWorkbenchRow alloc] initWithTitle:@"常用设置"
        summary:@"指令规则、安全密码、备份与诊断" symbol:@"gearshape.fill" tint:WXUIAccent()];
    [memberSettings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    self.managementCard = WXWorkbenchGroupedCard(@[self.pendingClaimRow, levels, freightSettings, notices, adminWeb, memberSettings]);
    UIStackView *auxGroup = WXWorkbenchStack(@[WXUISectionHeader(@"管理与配置"), self.managementCard],
                                             UILayoutConstraintAxisVertical, WXUISpacing);

    [self updateOverviewLayout];
    WXWorkbenchPlaceStack(WXWorkbenchStack(@[overviewGroup, dailyGroup, auxGroup],
        UILayoutConstraintAxisVertical, WXUISectionSpacing), self.view);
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
    BOOL hidden = (pending.count == 0);
    self.pendingClaimRow.hidden = hidden;
    self.pendingClaimRow.summaryLabel.text = pending.count > 0
        ? [NSString stringWithFormat:@"%lu 位客户待补发，点击选择补发", (unsigned long)pending.count]
        : @"暂无待补发的认领码";
    self.pendingClaimRow.summaryLabel.hidden = NO;
    UIStackView *stack = (UIStackView *)self.pendingClaimRow.superview;
    if ([stack isKindOfClass:[UIStackView class]]) {
        NSUInteger idx = [stack.arrangedSubviews indexOfObject:self.pendingClaimRow];
        if (idx != NSNotFound && idx + 1 < stack.arrangedSubviews.count) {
            stack.arrangedSubviews[idx + 1].hidden = hidden;
        }
    }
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
    if (self.overviewHeader.arrangedSubviews.count == 3) {
        self.overviewHeader.arrangedSubviews[1].hidden = largeText;
    }
}

- (void)refreshLedger {
    if (self.loadingLedger) {
        self.reloadLedgerPending = YES;
        return;
    }
    self.loadingLedger = YES;
    NSUInteger gen = ++self.ledgerGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        WXPointsStore *store = WXPointsStore.sharedStore;
        NSDictionary *totals = [store ledgerTotals];
        NSDictionary *monthly = [store ledgerSummaryForMonth:NSDate.date];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.loadingLedger = NO;
            if (gen == self.ledgerGeneration) {
                [self.allMembersMetric setValue:[self formattedMetricNumber:totals[@"customers"]] unit:@"人" accentColor:UIColor.labelColor];
                [self.allMetersMetric  setValue:[self formattedMetricNumber:totals[@"totalMeters"]] unit:@"米" accentColor:UIColor.labelColor];
                [self.allPointsMetric  setValue:[self formattedMetricNumber:totals[@"totalPoints"]] unit:@"分" accentColor:UIColor.labelColor];

                [self.monthActiveMetric setValue:[self formattedMetricNumber:monthly[@"monthlyActiveCustomers"]] unit:@"人" accentColor:UIColor.labelColor];
                [self.monthMetersMetric setValue:[self formattedMetricNumber:monthly[@"monthlyNetMeters"]] unit:@"米" accentColor:UIColor.labelColor];
                [self.monthPointsMetric setValue:[self formattedMetricNumber:monthly[@"monthlyNetPoints"]] unit:@"分" accentColor:UIColor.labelColor];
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
            self.followUp.summaryLabel.hidden = NO;
            self.followUp.summaryLabel.text = count
                ? [NSString stringWithFormat:@"%lu 位待跟进 · 点击查看 AI 话术", (unsigned long)count]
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
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [WXRepurchaseRouter openFollowUpFrom:self];
}

- (void)openCustomers {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:YES] animated:YES];
}

- (void)openSettings {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:NO] animated:YES];
}

- (void)openMemberLevels {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC memberLevelsPage] animated:YES];
}

- (void)openFreightManagement {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC freightManagementPage] animated:YES];
}

- (void)openCustomerNotice {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC customerNoticePage] animated:YES];
}

- (void)openAdminWebPanel {
    [WXSyncService presentAdminPanelFrom:self];
}

- (void)openShopExport {
    if (self.navigationController && self.navigationController.topViewController != self) return;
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
        self.syncRow.summaryLabel.hidden = NO;
        self.syncRow.summaryLabel.text = [NSString stringWithFormat:@"上次推送：%@ · 待传 %lu 条%@%@",
            lastText, (unsigned long)pending, keyNote, overLimitNote];
        BOOL hasKey = [[WXSyncService sharedService] hasRepKey];
        UIColor *pillColor = (!hasKey || pending > 0) ? WXUIWarningColor() : WXUIAccent();
        self.syncDot.backgroundColor = pillColor;
        self.syncPillLabel.textColor = pillColor;
        self.syncPillLabel.superview.superview.backgroundColor = (!hasKey || pending > 0)
            ? [WXUIWarningColor() colorWithAlphaComponent:0.14]
            : WXUIAccentSurface();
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
    __weak typeof(self) weakSelf = self;
    WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:@"全量重推"
        message:@"把本地全部账本记录重新推给后端一遍（按 100 条一批，后端按记录去重，不会重复记账）。\n先推掉待补发的认领码 / 专链 / 积压事件，再重推全部记录。确定要重推吗？"
        confirmTitle:@"确认重推"
        cancelTitle:@"取消"
        destructive:NO
        onConfirm:^{ [weakSelf runResync]; }];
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
