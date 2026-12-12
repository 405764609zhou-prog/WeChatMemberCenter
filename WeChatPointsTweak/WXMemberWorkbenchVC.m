#import "WXMemberUI.h"
#import "WXMemberWorkbenchVC.h"
#import "WXAppLock.h"
#import "WXFreightFormVC.h"
#import "WXFreightStore.h"
#import "WXMemberCustomerVC.h"
#import "WXPluginBridge.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXSettingsVC.h"
#import "WXSyncService.h"
#import "WXUIHelper.h"
#import "../Repurchase/WXRepurchaseVC.h"
#import "../Repurchase/WXRepurchaseBall.h"

extern NSString * const kWXSettingsPanelDidClose;

static UIStackView *WXWorkbenchStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing) {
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
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:inset],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-inset],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:600],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-2 * inset]
    ]];
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToConstant:600];
    preferredWidth.priority = UILayoutPriorityRequired - 1;
    preferredWidth.active = YES;
    [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor].active = YES;
}

#pragma mark - WXWorkbenchBadgePill (无空格 Hack 的精确圆角数字红点)

@interface WXWorkbenchBadgePill : UIView
@property (nonatomic, strong) UILabel *label;
- (void)setCount:(NSUInteger)count;
@end

@implementation WXWorkbenchBadgePill
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = WXUIDangerColor();
        self.layer.cornerRadius = 10.0;
        self.clipsToBounds = YES;
        self.hidden = YES;
        self.userInteractionEnabled = NO;

        _label = [UILabel new];
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        _label.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightBold];
        _label.textColor = UIColor.whiteColor;
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];

        [NSLayoutConstraint activateConstraints:@[
            [self.heightAnchor constraintEqualToConstant:20.0],
            [self.widthAnchor constraintGreaterThanOrEqualToConstant:20.0],
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6.0],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6.0],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
        [self setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    }
    return self;
}
- (void)setCount:(NSUInteger)count {
    self.hidden = (count == 0);
    self.label.text = count > 99 ? @"99+" : [NSString stringWithFormat:@"%lu", (unsigned long)count];
}
@end

#pragma mark - WXWorkbenchTile (首屏 4 格高频捷径按钮)

@interface WXWorkbenchTile : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) WXWorkbenchBadgePill *badge;
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint;
@end

@implementation WXWorkbenchTile
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint {
    if (self = [super initWithFrame:CGRectZero]) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = title;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        WXUIStyleCard(self, nil);
        self.layer.cornerRadius = 16.0;

        UIView *icon = WXUIIconBadgeView(symbol, tint, 38.0);
        _titleLabel = WXUILabel(title, UIFontTextStyleFootnote, UIColor.labelColor);
        _titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 1;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.80;

        UIStackView *col = WXWorkbenchStack(@[icon, _titleLabel], UILayoutConstraintAxisVertical, 7.0);
        col.alignment = UIStackViewAlignmentCenter;
        col.userInteractionEnabled = NO;
        [self addSubview:col];

        _badge = [WXWorkbenchBadgePill new];
        [self addSubview:_badge];

        [NSLayoutConstraint activateConstraints:@[
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:82.0],
            [col.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [col.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [col.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:6.0],
            [col.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-6.0],
            [_badge.topAnchor constraintEqualToAnchor:self.topAnchor constant:7.0],
            [_badge.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-7.0],
        ]];
    }
    return self;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? WXUISecondarySurface() : WXUISurface();
}
@end

#pragma mark - WXWorkbenchRow (统一 34x34 Squircle 图标 + 62pt 精准对齐分割线)

@interface WXWorkbenchRow : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) WXWorkbenchBadgePill *badge;
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint;
@end

@implementation WXWorkbenchRow
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol tint:(UIColor *)tint {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    UIView *icon = WXUIIconBadgeView(symbol, tint ?: WXUIAccent(), 34.0);

    _titleLabel = WXUILabel(title, UIFontTextStyleBody, UIColor.labelColor);
    _titleLabel.font = WXUIFont(15.5, UIFontWeightMedium);
    _summaryLabel = WXUILabel(summary ?: @"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    _summaryLabel.font = WXUIFont(12.5, UIFontWeightRegular);
    _summaryLabel.hidden = (summary.length == 0);
    UIStackView *labels = WXWorkbenchStack(@[_titleLabel, _summaryLabel], UILayoutConstraintAxisVertical, 2.0);
    [labels setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    _badge = [WXWorkbenchBadgePill new];

    UIImageView *arrow = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 12.5, UIImageSymbolWeightSemibold)];
    arrow.contentMode = UIViewContentModeScaleAspectFit;
    arrow.tintColor = UIColor.tertiaryLabelColor;
    [arrow.widthAnchor constraintEqualToConstant:10.0].active = YES;
    [arrow setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *row = WXWorkbenchStack(@[icon, labels, _badge, arrow], UILayoutConstraintAxisHorizontal, 12.0);
    row.alignment = UIStackViewAlignmentCenter;
    row.userInteractionEnabled = NO;
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
        [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:10.0],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10.0]
    ]];
    return self;
}

- (NSString *)accessibilityValue { return self.summaryLabel.text; }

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
                [sep.leadingAnchor constraintEqualToAnchor:sepWrap.leadingAnchor constant:62.0],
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

#pragma mark - WXQuickCustomerSearchVC (工作台全局秒搜客户)

@interface WXQuickCustomerSearchVC : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, copy) NSArray<NSString *> *allWxids;
@property (nonatomic, copy) NSArray<NSString *> *filteredWxids;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *balances;
@end

@implementation WXQuickCustomerSearchVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"快速找客户";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64.0;
    self.allWxids = [[WXPointsStore sharedStore] allWxidsSortedByPoints] ?: @[];
    self.filteredWxids = self.allWxids;
    self.balances = [[WXFreightStore shared] balancesAt:NSDate.date] ?: @{};

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"输入客户名、手机号、面料标签或 wxid";
    self.searchController.searchBar.tintColor = WXUIAccent();
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.searchController.searchBar becomeFirstResponder];
    });
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [[searchController.searchBar.text ?: @"" stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if (!q.length) {
        self.filteredWxids = self.allWxids;
        [self.tableView reloadData];
        return;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSMutableArray *res = [NSMutableArray array];
    for (NSString *w in self.allWxids) {
        NSString *name = [[store aliasForWxid:w] ?: @"" lowercaseString];
        NSString *phone = [([store shippingForWxid:w][@"phone"] ?: @"") lowercaseString];
        NSString *tags = [[[store tagsForWxid:w] componentsJoinedByString:@" "] lowercaseString];
        if ([name containsString:q] || [[w lowercaseString] containsString:q] ||
            [phone containsString:q] || [tags containsString:q]) {
            [res addObject:w];
        }
    }
    self.filteredWxids = res;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredWxids.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"quick-cust"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"quick-cust"];
    WXUIStyleCell(cell);
    NSString *wxid = self.filteredWxids[(NSUInteger)indexPath.row];
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *name = [store aliasForWxid:wxid] ?: wxid;
    NSInteger meters = [store metersForWxid:wxid];
    NSInteger pts = [store pointsForWxid:wxid];
    NSString *lv = [[WXSettings shared] levelForMeters:meters][@"name"] ?: @"普通会员";
    NSInteger bal = [self.balances[wxid] integerValue];
    cell.textLabel.text = [NSString stringWithFormat:@"%@  ·  %@", name, lv];
    cell.textLabel.font = WXUIFont(15.5, UIFontWeightSemibold);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"累计 %ld 米 · %ld 分 · 运费 ¥%@",
        (long)meters, (long)pts, [WXFreightStore amountFromCents:bal]];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *wxid = self.filteredWxids[(NSUInteger)indexPath.row];
    WXMemberCustomerVC *vc = [[WXMemberCustomerVC alloc] initWithWxid:wxid];
    [self.navigationController pushViewController:vc animated:YES];
}
@end

#pragma mark - WXWeeklyShopExportVC (手机端真实姓名展示，不脱敏；点击直达客户详情)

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

    self.rankedCountMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"上榜人数" symbol:@"person.2.fill" tint:WXUIBlueColor()];
    self.periodMetersMetric = [[WXUIBentoMetricView alloc] initWithTitle:@"周期净采" symbol:@"shippingbox.fill" tint:WXUIAccent()];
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
    UILabel *dateTitle = WXUILabel(@"选择榜单日期", UIFontTextStyleBody, UIColor.labelColor);
    UIStackView *dateRow = WXWorkbenchStack(@[dateTitle, self.picker], UILayoutConstraintAxisHorizontal, 12);
    dateRow.alignment = UIStackViewAlignmentCenter;
    dateRow.hidden = YES;

    self.rangeLabel = WXUISectionHeader(@"");

    self.previewRows = WXWorkbenchStack(@[], UILayoutConstraintAxisVertical, 0);
    self.rankingCard = [UIView new];
    self.rankingCard.clipsToBounds = YES;
    WXUIStyleCard(self.rankingCard, nil);
    [self.rankingCard addSubview:self.previewRows];
    WXWorkbenchPinView(self.previewRows, self.rankingCard, 10.0);

    self.exportButton = WXUIAction(@"导出 CSV", @"square.and.arrow.up", YES);
    [self.exportButton addTarget:self action:@selector(exportWeek) forControlEvents:UIControlEventTouchUpInside];

    UILabel *instruction = WXUILabel(@"手机端直接显示真实客户名（点击可查客户详情）；导出的 CSV 仍保持商城后台脱敏口径。",
                                     UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    self.columnsLabel = WXUILabel(@"支持切换周榜、月榜、年榜统计，按北京时间净采购米数排名。",
                                  UIFontTextStyleFootnote, UIColor.secondaryLabelColor);

    UIStackView *controls = WXWorkbenchStack(@[summaryCard, self.periodSegment, self.presets, dateRow,
                                               self.rangeLabel, self.rankingCard, self.exportButton,
                                               instruction, self.columnsLabel],
                                           UILayoutConstraintAxisVertical, WXUISpacing);
    [controls setCustomSpacing:16.0 afterView:summaryCard];
    [controls setCustomSpacing:16.0 afterView:self.rankingCard];
    WXWorkbenchPlaceStack(controls, self.view);
    [self updateRange];
}

- (void)selectPeriod:(UISegmentedControl *)control {
    NSString *p = [self currentPeriod];
    NSArray<NSString *> *titles = [p isEqualToString:@"month"] ? @[@"本月", @"上月", @"其他月"]
        : ([p isEqualToString:@"year"] ? @[@"今年", @"去年", @"其他年"] : @[@"本周", @"上周", @"其他周"]);
    for (NSUInteger i = 0; i < 3; i++) [self.presets setTitle:titles[i] forSegmentAtIndex:i];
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
    UILabel *loadingLabel = WXUILabel(@"正在统计周期榜单…", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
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
                UIImageView *emptyIcon = [[UIImageView alloc] initWithImage:WXUISymbol(@"chart.bar.xaxis", 28, UIImageSymbolWeightLight)];
                emptyIcon.tintColor = UIColor.tertiaryLabelColor;
                emptyIcon.contentMode = UIViewContentModeCenter;
                UILabel *emptyTitle = WXUILabel(@"本周期暂无开单", UIFontTextStyleHeadline, UIColor.labelColor);
                emptyTitle.textAlignment = NSTextAlignmentCenter;
                UILabel *empty = WXUILabel(@"记账后会自动汇总到这里", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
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
                [rankBadge.widthAnchor constraintEqualToConstant:26.0].active = YES;
                [rankBadge.heightAnchor constraintEqualToConstant:26.0].active = YES;
                [rankBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [rankBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

                // 手机端不做脱敏处理：优先展示真实客户名
                NSString *realName = [row[@"displayName"] isKindOfClass:NSString.class] && [row[@"displayName"] length]
                    ? row[@"displayName"] : (row[@"name"] ?: @"客户");
                NSString *prov = [row[@"province"] isKindOfClass:NSString.class] ? row[@"province"] : @"";
                UILabel *name = WXUILabel(realName, UIFontTextStyleBody, UIColor.labelColor);
                name.font = WXUIFont(15.5, topThree ? UIFontWeightSemibold : UIFontWeightRegular);
                UIView *nameView = name;
                if (prov.length > 0) {
                    UILabel *sub = WXUILabel(prov, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
                    nameView = WXWorkbenchStack(@[name, sub], UILayoutConstraintAxisVertical, 2.0);
                }
                [nameView setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
                [nameView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

                UILabel *meters = [UILabel new];
                meters.attributedText = [WXMemberUI attributedMetricValue:[self formattedNumber:row[@"meters"]]
                                                                     unit:@"米"
                                                                 baseSize:16.5
                                                                textColor:(topThree ? WXUIAccent() : UIColor.labelColor)
                                                                unitColor:UIColor.secondaryLabelColor];
                meters.numberOfLines = 1;
                meters.adjustsFontSizeToFitWidth = YES;
                meters.minimumScaleFactor = 0.65;
                meters.lineBreakMode = NSLineBreakByClipping;
                meters.textAlignment = NSTextAlignmentRight;
                [meters setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [meters setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

                UIStackView *entry = WXWorkbenchStack(@[rankBadge, nameView, meters], UILayoutConstraintAxisHorizontal, 12.0);
                entry.alignment = UIStackViewAlignmentCenter;
                entry.userInteractionEnabled = NO;

                UIControl *rowWrap = [UIControl new];
                [rowWrap addSubview:entry];
                [NSLayoutConstraint activateConstraints:@[
                    [rowWrap.heightAnchor constraintGreaterThanOrEqualToConstant:48.0],
                    [entry.leadingAnchor constraintEqualToAnchor:rowWrap.leadingAnchor constant:8.0],
                    [entry.trailingAnchor constraintEqualToAnchor:rowWrap.trailingAnchor constant:-8.0],
                    [entry.topAnchor constraintEqualToAnchor:rowWrap.topAnchor constant:8.0],
                    [entry.bottomAnchor constraintEqualToAnchor:rowWrap.bottomAnchor constant:-8.0]
                ]];
                NSString *wxid = [row[@"wxid"] isKindOfClass:NSString.class] ? row[@"wxid"] : @"";
                if (wxid.length) {
                    [rowWrap addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                        WXMemberCustomerVC *vc = [[WXMemberCustomerVC alloc] initWithWxid:wxid];
                        [weakSelf.navigationController pushViewController:vc animated:YES];
                    }] forControlEvents:UIControlEventTouchUpInside];
                }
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
        [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL verified) {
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

#pragma mark - WXMemberWorkbenchVC

@interface WXMemberWorkbenchVC ()
@property (nonatomic, strong) UISegmentedControl *overviewScopeSegment; // 0 本月, 1 累计
@property (nonatomic, strong) WXUIBentoGridCard *coreCard;
@property (nonatomic, strong) WXUIBentoMetricView *metric1;
@property (nonatomic, strong) WXUIBentoMetricView *metric2;
@property (nonatomic, strong) WXUIBentoMetricView *metric3;
@property (nonatomic, strong) UIView *goalFooterContainer;
@property (nonatomic, strong) UIView *momPillView;
@property (nonatomic, strong) UILabel *momPillLabel;
@property (nonatomic, strong) UIButton *goalEditButton;
@property (nonatomic, strong) UIView *metersGoalRow;
@property (nonatomic, strong) UILabel *metersGoalDetailLabel;
@property (nonatomic, strong) UILabel *metersGoalPctLabel;
@property (nonatomic, strong) UIProgressView *metersGoalBar;
@property (nonatomic, strong) UIView *freightGoalRow;
@property (nonatomic, strong) UILabel *freightGoalDetailLabel;
@property (nonatomic, strong) UILabel *freightGoalPctLabel;
@property (nonatomic, strong) UIProgressView *freightGoalBar;
@property (nonatomic, strong) UILabel *goalHintLabel;
@property (nonatomic, copy) NSDictionary *cachedLastMonthly;
@property (nonatomic, copy) NSDictionary *cachedFreightOverview;
@property (nonatomic, strong) UIControl *syncPillButton;
@property (nonatomic, strong) UIView *syncDot;
@property (nonatomic, strong) UILabel *syncPillLabel;
@property (nonatomic, strong) WXWorkbenchTile *followUpTile;
@property (nonatomic, strong) WXWorkbenchRow *syncRow;
@property (nonatomic, strong) WXWorkbenchRow *pendingClaimRow;
@property (nonatomic, copy) NSDictionary *cachedTotals;
@property (nonatomic, copy) NSDictionary *cachedMonthly;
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

    // 1. 顶部全局秒搜客户条
    UIControl *searchBarBtn = [UIControl new];
    WXUIStyleCard(searchBarBtn, nil);
    searchBarBtn.layer.cornerRadius = 14.0;
    [searchBarBtn addTarget:self action:@selector(openQuickSearch) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *sIcon = [[UIImageView alloc] initWithImage:WXUISymbol(@"magnifyingglass", 15.0, UIImageSymbolWeightMedium)];
    sIcon.tintColor = UIColor.secondaryLabelColor;
    [sIcon.widthAnchor constraintEqualToConstant:18.0].active = YES;
    UILabel *sHint = WXUILabel(@"搜索客户名、手机号、面料标签…", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
    sHint.font = WXUIFont(14.5, UIFontWeightRegular);
    UIStackView *sRow = WXWorkbenchStack(@[sIcon, sHint], UILayoutConstraintAxisHorizontal, 8.0);
    sRow.alignment = UIStackViewAlignmentCenter;
    sRow.userInteractionEnabled = NO;
    [searchBarBtn addSubview:sRow];
    [NSLayoutConstraint activateConstraints:@[
        [searchBarBtn.heightAnchor constraintEqualToConstant:44.0],
        [sRow.leadingAnchor constraintEqualToAnchor:searchBarBtn.leadingAnchor constant:14.0],
        [sRow.trailingAnchor constraintEqualToAnchor:searchBarBtn.trailingAnchor constant:-14.0],
        [sRow.centerYAnchor constraintEqualToAnchor:searchBarBtn.centerYAnchor],
    ]];

    // 2. 单卡紧凑核心数据区（本月 / 累计一键切换 + 顶部同步状态胶囊）
    self.overviewScopeSegment = [WXMemberUI styledSegmentedControlWithItems:@[@"本月", @"累计"]];
    self.overviewScopeSegment.selectedSegmentIndex = 0;
    [self.overviewScopeSegment addTarget:self action:@selector(applyOverviewMetrics) forControlEvents:UIControlEventValueChanged];
    [self.overviewScopeSegment.widthAnchor constraintEqualToConstant:116.0].active = YES;

    UILabel *pillLabel = nil;
    UIView *pillDot = nil;
    UIView *syncPill = WXUIStatusPill(@"检查中", WXUIAccent(), WXUIAccent(), WXUIAccentSurface(), &pillLabel, &pillDot);
    syncPill.userInteractionEnabled = NO;
    self.syncPillLabel = pillLabel;
    self.syncDot = pillDot;

    self.syncPillButton = [UIControl new];
    self.syncPillButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.syncPillButton addSubview:syncPill];
    WXWorkbenchPinView(syncPill, self.syncPillButton, 0);
    [self.syncPillButton addTarget:self action:@selector(syncNowTapped) forControlEvents:UIControlEventTouchUpInside];

    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *cardTopRow = WXWorkbenchStack(@[self.overviewScopeSegment, spacer, self.syncPillButton], UILayoutConstraintAxisHorizontal, 8.0);
    cardTopRow.alignment = UIStackViewAlignmentCenter;

    self.metric1 = [[WXUIBentoMetricView alloc] initWithTitle:@"本月开单" symbol:@"flame.fill" tint:WXUIWarningColor()];
    self.metric2 = [[WXUIBentoMetricView alloc] initWithTitle:@"本月采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    self.metric3 = [[WXUIBentoMetricView alloc] initWithTitle:@"本月积分" symbol:@"star.fill" tint:WXUIHonor()];
    WXUIBentoGridCard *coreCard = [[WXUIBentoGridCard alloc]
        initWithMetrics:@[self.metric1, self.metric2, self.metric3] title:nil];
    [coreCard updateHeaderView:cardTopRow];
    self.coreCard = coreCard;

    // 2b. 核心卡页脚：较上月环比胶囊 + 本月采购目标 / 运费预算进度条（仅在「本月」视图展示）
    UIView *footerSep = [UIView new];
    footerSep.backgroundColor = WXUISeparator();
    [footerSep.heightAnchor constraintEqualToConstant:0.5].active = YES;

    UILabel *momLbl = nil;
    self.momPillView = WXUIStatusPill(@"较上月 —", nil, WXUIAccent(), WXUIAccentSurface(), &momLbl, NULL);
    self.momPillLabel = momLbl;

    self.goalEditButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.goalEditButton setTitle:@"设目标" forState:UIControlStateNormal];
    [self.goalEditButton setImage:WXUISymbol(@"target", 12.5, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
    self.goalEditButton.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 3);
    self.goalEditButton.tintColor = WXUIAccent();
    [self.goalEditButton setTitleColor:WXUIAccent() forState:UIControlStateNormal];
    self.goalEditButton.titleLabel.font = WXUIFont(12.5, UIFontWeightSemibold);
    self.goalEditButton.contentEdgeInsets = UIEdgeInsetsMake(4, 6, 4, 2);
    [self.goalEditButton addTarget:self action:@selector(editMonthlyGoalsTapped) forControlEvents:UIControlEventTouchUpInside];

    UIView *goalSpacer = [UIView new];
    [goalSpacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *goalHeadRow = WXWorkbenchStack(@[self.momPillView, goalSpacer, self.goalEditButton], UILayoutConstraintAxisHorizontal, 8.0);
    goalHeadRow.alignment = UIStackViewAlignmentCenter;

    UIView *(^makeProgressBlock)(NSString *, UIColor *, UILabel **, UILabel **, UIProgressView **) =
    ^UIView *(NSString *title, UIColor *tint, UILabel **outDetail, UILabel **outPct, UIProgressView **outBar) {
        UILabel *tL = WXUILabel(title, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
        tL.font = WXUIFont(12.0, UIFontWeightMedium);
        UILabel *dL = [UILabel new];
        dL.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
        dL.textColor = UIColor.labelColor;
        dL.numberOfLines = 1;
        dL.adjustsFontSizeToFitWidth = YES;
        dL.minimumScaleFactor = 0.78;
        UILabel *pL = [UILabel new];
        pL.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightBold];
        pL.textColor = tint;
        pL.textAlignment = NSTextAlignmentRight;
        [pL setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [pL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIView *sp = [UIView new];
        [sp setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *top = WXWorkbenchStack(@[tL, dL, sp, pL], UILayoutConstraintAxisHorizontal, 6.0);
        top.alignment = UIStackViewAlignmentCenter;

        UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        bar.progressTintColor = tint;
        bar.trackTintColor = WXUISecondarySurface();
        bar.layer.cornerRadius = 3.5;
        bar.clipsToBounds = YES;
        [bar.heightAnchor constraintEqualToConstant:7.0].active = YES;

        if (outDetail) *outDetail = dL;
        if (outPct) *outPct = pL;
        if (outBar) *outBar = bar;
        return WXWorkbenchStack(@[top, bar], UILayoutConstraintAxisVertical, 5.0);
    };

    UILabel *mDet = nil, *mPct = nil, *fDet = nil, *fPct = nil;
    UIProgressView *mBar = nil, *fBar = nil;
    self.metersGoalRow = makeProgressBlock(@"采购目标", WXUIAccent(), &mDet, &mPct, &mBar);
    self.metersGoalDetailLabel = mDet;
    self.metersGoalPctLabel = mPct;
    self.metersGoalBar = mBar;

    self.freightGoalRow = makeProgressBlock(@"运费预算", WXUIBlueColor(), &fDet, &fPct, &fBar);
    self.freightGoalDetailLabel = fDet;
    self.freightGoalPctLabel = fPct;
    self.freightGoalBar = fBar;

    self.goalHintLabel = WXUILabel(@"可设置本月采购米数目标与运费预算，实时看达成进度", UIFontTextStyleCaption1, UIColor.tertiaryLabelColor);
    self.goalHintLabel.font = WXUIFont(11.5, UIFontWeightRegular);

    UIStackView *goalStack = WXWorkbenchStack(@[footerSep, goalHeadRow, self.metersGoalRow, self.freightGoalRow, self.goalHintLabel],
                                              UILayoutConstraintAxisVertical, 9.0);
    [goalStack setCustomSpacing:10.0 afterView:footerSep];
    self.goalFooterContainer = goalStack;
    [coreCard setFooterView:goalStack];

    // 3. 首屏 4 格高频捷径栏（客户管理 / 今日跟进 / 批量运费 / 商城榜单）
    WXWorkbenchTile *customersTile = [[WXWorkbenchTile alloc] initWithTitle:@"客户管理" symbol:@"person.2.fill" tint:WXUIBlueColor()];
    [customersTile addTarget:self action:@selector(openCustomers) forControlEvents:UIControlEventTouchUpInside];

    self.followUpTile = [[WXWorkbenchTile alloc] initWithTitle:@"今日跟进" symbol:@"calendar.badge.clock" tint:WXUIWarningColor()];
    self.followUpTile.accessibilityLabel = @"今日跟进";
    [self.followUpTile addTarget:self action:@selector(openFollowUp) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchTile *batchFreightTile = [[WXWorkbenchTile alloc] initWithTitle:@"批量运费" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [batchFreightTile addTarget:self action:@selector(openBatchFreight) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchTile *rankingTile = [[WXWorkbenchTile alloc] initWithTitle:@"商城榜单" symbol:@"crown.fill" tint:WXUIHonor()];
    [rankingTile addTarget:self action:@selector(openShopExport) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *quickGrid = WXWorkbenchStack(@[customersTile, self.followUpTile, batchFreightTile, rankingTile],
                                              UILayoutConstraintAxisHorizontal, 10.0);
    quickGrid.distribution = UIStackViewDistributionFillEqually;

    // 4. 精简分组列表（日常同步与配置）
    self.syncRow = [[WXWorkbenchRow alloc] initWithTitle:@"云端同步"
        summary:@"上传记账与拉取商城变更" symbol:@"arrow.triangle.2.circlepath" tint:WXUIBlueColor()];
    [self.syncRow addTarget:self action:@selector(syncRowTapped) forControlEvents:UIControlEventTouchUpInside];

    self.pendingClaimRow = [[WXWorkbenchRow alloc] initWithTitle:@"待发认领码"
        summary:@"" symbol:@"envelope.fill" tint:WXUIWarningColor()];
    [self.pendingClaimRow addTarget:self action:@selector(pendingClaimTapped) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *adminWeb = [[WXWorkbenchRow alloc] initWithTitle:@"管理后台"
        summary:@"网页端榜单氛围与发奖" symbol:@"safari.fill" tint:WXUIBlueColor()];
    [adminWeb addTarget:self action:@selector(openAdminWebPanel) forControlEvents:UIControlEventTouchUpInside];

    WXWorkbenchRow *memberSettings = [[WXWorkbenchRow alloc] initWithTitle:@"常用设置"
        summary:@"通知、等级、运费规则、复购与安全" symbol:@"gearshape.fill" tint:WXUINeutralColor()];
    [memberSettings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];

    UIView *manageCard = WXWorkbenchGroupedCard(@[
        self.syncRow, self.pendingClaimRow, adminWeb, memberSettings
    ]);
    UIStackView *manageGroup = WXWorkbenchStack(@[WXUISectionHeader(@"同步与工具"), manageCard],
                                                UILayoutConstraintAxisVertical, 10.0);

    UIStackView *rootStack = WXWorkbenchStack(@[searchBarBtn, coreCard, quickGrid, manageGroup],
                                              UILayoutConstraintAxisVertical, 14.0);
    [rootStack setCustomSpacing:20.0 afterView:quickGrid];
    WXWorkbenchPlaceStack(rootStack, self.view);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(followUpDidChange:) name:WXRepFollowChangedNotification object:nil];
    [center addObserver:self selector:@selector(outboxArchived:) name:WXSyncOutboxArchivedNotification object:nil];
    [center addObserver:self selector:@selector(cloudPulled:) name:WXPointsDidPullCloudNotification object:nil];
    [center addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(freightDidChange:) name:WXFreightDidChangeNotification object:nil];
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

- (void)outboxArchived:(NSNotification *)notification {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    NSUInteger count = [notification.userInfo[@"count"] unsignedIntegerValue];
    NSString *path = notification.userInfo[@"path"];
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"同步积压已归档"
        message:[NSString stringWithFormat:@"%lu 条超过 30 天未发出的旧同步记录已归档到本地文件（数据未丢失）：\n%@",
                 (unsigned long)count, path.length ? path : @"归档文件未生成"]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshPendingClaimRow {
    NSArray *pending = [[WXPointsStore sharedStore] pendingClaimCodeWxids];
    BOOL hidden = (pending.count == 0);
    self.pendingClaimRow.hidden = hidden;
    [self.pendingClaimRow.badge setCount:pending.count];
    self.pendingClaimRow.summaryLabel.text = pending.count > 0
        ? [NSString stringWithFormat:@"%lu 位客户待补发", (unsigned long)pending.count] : @"";
    self.pendingClaimRow.summaryLabel.hidden = hidden;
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

- (void)freightDidChange:(NSNotification *)notification {
    if (self.viewIfLoaded.window) [self refreshLedger];
}

- (void)editMonthlyGoalsTapped {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSInteger curMetersGoal = [ud integerForKey:@"WXP_MonthlyMetersGoal"];
    NSInteger curFreightCents = [ud integerForKey:@"WXP_MonthlyFreightBudgetCents"];
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"设置本月目标"
        message:@"填写后将在工作台展示实时达成进度；填 0 或留空可隐藏对应进度条。"
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"月采购目标（米），如 50000";
        tf.keyboardType = UIKeyboardTypeNumberPad;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        if (curMetersGoal > 0) tf.text = [NSString stringWithFormat:@"%ld", (long)curMetersGoal];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"月运费补贴预算（元），如 2000";
        tf.keyboardType = UIKeyboardTypeDecimalPad;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        if (curFreightCents > 0) tf.text = [WXFreightStore amountFromCents:curFreightCents];
    }];
    __weak typeof(self) weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *mStr = [ac.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSString *fStr = [ac.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSInteger mGoal = MAX(0, [mStr integerValue]);
        NSInteger fGoal = fStr.length ? [WXFreightStore centsFromAmount:fStr] : 0;
        [ud setInteger:mGoal forKey:@"WXP_MonthlyMetersGoal"];
        [ud setInteger:fGoal forKey:@"WXP_MonthlyFreightBudgetCents"];
        [weakSelf applyOverviewMetrics];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)updateGoalProgressFooter {
    BOOL showAll = (self.overviewScopeSegment.selectedSegmentIndex == 1);
    self.goalFooterContainer.hidden = showAll;
    if (showAll) return;

    NSInteger curMeters = [self.cachedMonthly[@"monthlyNetMeters"] integerValue];
    NSInteger lastMeters = [self.cachedLastMonthly[@"monthlyNetMeters"] integerValue];
    if (lastMeters > 0) {
        double pct = ((double)(curMeters - lastMeters) * 100.0) / (double)lastMeters;
        BOOL up = (pct >= 0.0);
        UIColor *c = up ? WXUIAccent() : WXUIWarningColor();
        self.momPillLabel.text = [NSString stringWithFormat:@"较上月 %@%.1f%%", up ? @"+" : @"", pct];
        self.momPillLabel.textColor = c;
        self.momPillView.backgroundColor = [c colorWithAlphaComponent:0.12];
    } else if (curMeters > 0) {
        self.momPillLabel.text = @"较上月 新增开单";
        self.momPillLabel.textColor = WXUIAccent();
        self.momPillView.backgroundColor = WXUIAccentSurface();
    } else {
        self.momPillLabel.text = @"上月暂无对比基数";
        self.momPillLabel.textColor = UIColor.secondaryLabelColor;
        self.momPillView.backgroundColor = WXUISecondarySurface();
    }

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSInteger metersGoal = [ud integerForKey:@"WXP_MonthlyMetersGoal"];
    NSInteger freightBudget = [ud integerForKey:@"WXP_MonthlyFreightBudgetCents"];

    BOOL hasMetersGoal = (metersGoal > 0);
    BOOL hasFreightGoal = (freightBudget > 0);
    self.metersGoalRow.hidden = !hasMetersGoal;
    self.freightGoalRow.hidden = !hasFreightGoal;
    self.goalHintLabel.hidden = (hasMetersGoal || hasFreightGoal);
    [self.goalEditButton setTitle:((hasMetersGoal || hasFreightGoal) ? @"调目标" : @"设目标") forState:UIControlStateNormal];

    if (hasMetersGoal) {
        double ratio = MAX(0.0, (double)curMeters / (double)metersGoal);
        self.metersGoalBar.progress = (float)MIN(1.0, ratio);
        self.metersGoalDetailLabel.text = [NSString stringWithFormat:@"%@ / %@ 米",
            [self formattedMetricNumber:@(MAX(0, curMeters))],
            [self formattedMetricNumber:@(metersGoal)]];
        self.metersGoalPctLabel.text = [NSString stringWithFormat:@"%.1f%%", ratio * 100.0];
        UIColor *mColor = ratio >= 1.0 ? WXUIAccent() : WXUIAccent();
        self.metersGoalBar.progressTintColor = mColor;
        self.metersGoalPctLabel.textColor = mColor;
    }

    if (hasFreightGoal) {
        NSInteger grantedCents = [self.cachedFreightOverview[@"granted"] integerValue];
        double ratio = MAX(0.0, (double)grantedCents / (double)freightBudget);
        self.freightGoalBar.progress = (float)MIN(1.0, ratio);
        self.freightGoalDetailLabel.text = [NSString stringWithFormat:@"¥%@ / ¥%@",
            [WXFreightStore amountFromCents:grantedCents],
            [WXFreightStore amountFromCents:freightBudget]];
        self.freightGoalPctLabel.text = [NSString stringWithFormat:@"%.1f%%", ratio * 100.0];
        UIColor *fColor = ratio >= 1.0 ? WXUIDangerColor() : (ratio >= 0.85 ? WXUIWarningColor() : WXUIBlueColor());
        self.freightGoalBar.progressTintColor = fColor;
        self.freightGoalPctLabel.textColor = fColor;
    }
}

- (void)applyOverviewMetrics {
    BOOL showAll = (self.overviewScopeSegment.selectedSegmentIndex == 1);
    if (showAll) {
        self.metric1.titleLabel.text = @"客户总数";
        self.metric2.titleLabel.text = @"累计采购";
        self.metric3.titleLabel.text = @"当前积分";
        [self.metric1 setValue:[self formattedMetricNumber:self.cachedTotals[@"customers"]] unit:@"人" accentColor:UIColor.labelColor];
        [self.metric2 setValue:[self formattedMetricNumber:self.cachedTotals[@"totalMeters"]] unit:@"米" accentColor:UIColor.labelColor];
        [self.metric3 setValue:[self formattedMetricNumber:self.cachedTotals[@"totalPoints"]] unit:@"分" accentColor:UIColor.labelColor];
    } else {
        self.metric1.titleLabel.text = @"本月开单";
        self.metric2.titleLabel.text = @"本月采购";
        self.metric3.titleLabel.text = @"本月积分";
        [self.metric1 setValue:[self formattedMetricNumber:self.cachedMonthly[@"monthlyActiveCustomers"]] unit:@"人" accentColor:UIColor.labelColor];
        [self.metric2 setValue:[self formattedMetricNumber:self.cachedMonthly[@"monthlyNetMeters"]] unit:@"米" accentColor:UIColor.labelColor];
        [self.metric3 setValue:[self formattedMetricNumber:self.cachedMonthly[@"monthlyNetPoints"]] unit:@"分" accentColor:UIColor.labelColor];
    }
    [self updateGoalProgressFooter];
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
        NSDate *now = NSDate.date;
        NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        cal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        NSDate *lastMonth = [cal dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:now options:0] ?: now;
        NSDictionary *totals = [store ledgerTotals];
        NSDictionary *monthly = [store ledgerSummaryForMonth:now];
        NSDictionary *lastMonthly = [store ledgerSummaryForMonth:lastMonth];
        NSDictionary *freightOverview = [[WXFreightStore shared] overviewAt:now];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.loadingLedger = NO;
            if (gen == self.ledgerGeneration) {
                self.cachedTotals = totals;
                self.cachedMonthly = monthly;
                self.cachedLastMonthly = lastMonthly;
                self.cachedFreightOverview = freightOverview;
                [self applyOverviewMetrics];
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
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.loadingFollowUp = NO;
            [self.followUpTile.badge setCount:count];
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

- (void)openQuickSearch {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    WXQuickCustomerSearchVC *vc = [[WXQuickCustomerSearchVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)openFollowUp {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [WXRepurchaseRouter openFollowUpFrom:self];
}

- (void)openCustomers {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:YES] animated:YES];
}

- (void)openBatchFreight {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXFreightBatchVC new] animated:YES];
}

- (void)openSettings {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXSettingsVC managementPageForCustomers:NO] animated:YES];
}

- (void)openAdminWebPanel {
    [WXSyncService presentAdminPanelFrom:self];
}

- (void)openShopExport {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    [self.navigationController pushViewController:[WXWeeklyShopExportVC new] animated:YES];
}

#pragma mark - 商城同步

- (void)refreshSyncStatus {
    __weak typeof(self) weakSelf = self;
    [[WXSyncService sharedService] fetchSyncStatusWithCompletion:^(NSDictionary *status, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSUInteger pending = [status[@"pendingCount"] unsignedIntegerValue];
        NSUInteger overLimitDropped = [status[@"overLimitDropped"] unsignedIntegerValue];
        id last = status[@"lastSyncAt"];
        NSString *lastText = @"尚未同步";
        if ([last isKindOfClass:[NSDate class]]) {
            NSDateFormatter *formatter = [NSDateFormatter new];
            formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
            formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
            formatter.dateFormat = @"HH:mm";
            lastText = [formatter stringFromDate:last];
        }
        BOOL hasKey = [[WXSyncService sharedService] hasRepKey];
        if (!hasKey) {
            self.syncRow.summaryLabel.text = @"未配置同步密钥 · 点击配置";
        } else if (pending > 0) {
            self.syncRow.summaryLabel.text = [NSString stringWithFormat:@"%lu 笔待上传 · 上次 %@", (unsigned long)pending, lastText];
        } else {
            self.syncRow.summaryLabel.text = overLimitDropped > 0
                ? [NSString stringWithFormat:@"已同步 %@ · %lu 笔超限未推", lastText, (unsigned long)overLimitDropped]
                : [NSString stringWithFormat:@"已同步 · %@", lastText];
        }
        self.syncRow.summaryLabel.hidden = NO;
        [self.syncRow.badge setCount:pending];

        UIColor *pillColor = (!hasKey || pending > 0) ? WXUIWarningColor() : WXUIAccent();
        self.syncDot.backgroundColor = pillColor;
        self.syncPillLabel.textColor = pillColor;
        UIView *pillContainer = self.syncPillButton.subviews.firstObject;
        if (pillContainer) {
            pillContainer.backgroundColor = (!hasKey || pending > 0)
                ? [WXUIWarningColor() colorWithAlphaComponent:0.14]
                : WXUIAccentSurface();
        }
        self.syncPillLabel.text = !hasKey
            ? @"未配密钥"
            : (pending > 0 ? [NSString stringWithFormat:@"%lu 笔待传", (unsigned long)pending] : @"云端已连");
    }];
}

- (void)syncRowTapped {
    if (![[WXSyncService sharedService] hasRepKey]) {
        [self promptForRepKeyThenSync:YES];
        return;
    }
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"云端同步"
        message:@"选择同步操作或调整自动同步频率" preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"立即双向同步" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf runSyncNow];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"自动同步频率设置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf pickAutoSyncInterval];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"更换同步密钥" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf promptForRepKeyThenSync:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"全量重推本地账本" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf resyncTapped];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.syncRow;
    sheet.popoverPresentationController.sourceRect = self.syncRow.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickAutoSyncInterval {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"自动双向同步频率"
        message:@"微信前台时按此间隔静默上传记账并拉取商城变更。" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *opts = @[@0, @1, @5, @15, @30, @60];
    NSArray<NSString *> *labels = @[@"关闭（仅手动同步）", @"每 1 分钟", @"每 5 分钟（推荐）", @"每 15 分钟", @"每 30 分钟", @"每 60 分钟"];
    NSInteger cur = [WXSettings shared].autoSyncIntervalMinutes;
    for (NSUInteger i = 0; i < opts.count; i++) {
        NSInteger val = opts[i].integerValue;
        NSString *t = (val == cur) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXSettings shared].autoSyncIntervalMinutes = val;
            [[WXSettings shared] save];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.syncRow;
    ac.popoverPresentationController.sourceRect = self.syncRow.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)syncNowTapped {
    if (![[WXSyncService sharedService] hasRepKey]) {
        [self promptForRepKeyThenSync:YES];
        return;
    }
    [self runSyncNow];
}

- (void)runSyncNow {
    if (self.syncBusy) return;
    self.syncBusy = YES;
    self.syncRow.summaryLabel.text = @"正在双向同步…";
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
        NSUInteger overLimitDropped = [result[@"eventsOverLimitDropped"] unsignedIntegerValue];
        BOOL allOK = eventsOK && pullOK;
        NSString *title = allOK ? @"双向同步完成" : (eventsOK ? @"上传完成，拉取异常" : @"同步失败");
        NSMutableArray *parts = [NSMutableArray array];
        [parts addObject:eventsOK ? @"本地待传记账已上传。" : [NSString stringWithFormat:@"上传失败：%@", error.localizedDescription ?: @"请检查网络"]];
        if (pullOK) {
            [parts addObject:pulledCount > 0
                ? [NSString stringWithFormat:@"已拉取并入账 %lu 笔云端变更。", (unsigned long)pulledCount]
                : @"云端暂无新的变更。"];
        }
        if (overLimitDropped > 0) {
            [parts addObject:[NSString stringWithFormat:@"另有 %lu 笔超限未同步，请分两笔记。", (unsigned long)overLimitDropped]];
            [[WXSyncService sharedService] clearOverLimitDroppedCount];
        }
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title
            message:[parts componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)resyncTapped {
    __weak typeof(self) weakSelf = self;
    WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:@"全量重推"
        message:@"操作内容：把本地全部有效记账重新推送给后端\n去重保护：后端按记录自动去重，不会重复入账"
        confirmTitle:@"确认重推"
        cancelTitle:@"取消"
        destructive:NO
        onConfirm:^{ [weakSelf runResync]; }];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)runResync {
    if (self.syncBusy) return;
    self.syncBusy = YES;
    self.syncRow.summaryLabel.text = @"正在全量重推…";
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
                if (!self.viewIfLoaded.window) return;
                NSString *message = [NSString stringWithFormat:@"共 %@ 条记录 · 成功 %@ 条 · 失败 %@ 条",
                    result[@"total"] ?: @0, result[@"pushed"] ?: @0, result[@"failed"] ?: @0];
                UIAlertController *alert = [WXMemberUI alertControllerWithTitle:(error ? @"全量重推未完成" : @"全量重推完成")
                    message:message preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }];
        });
    });
}

- (void)pendingClaimTapped {
    NSArray *pending = [[WXPointsStore sharedStore] pendingClaimCodeWxids];
    if (!pending.count) return;
    WXPointsStore *store = [WXPointsStore sharedStore];
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"待发认领码"
        message:@"选择客户重新生成认领码" preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *wxid in pending) {
        NSString *name = [store aliasForWxid:wxid] ?: wxid;
        [sheet addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [WXUIHelper presentClaimCodePopupForWxid:wxid regenerate:YES fromViewController:self];
            [self refreshPendingClaimRow];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.pendingClaimRow;
    sheet.popoverPresentationController.sourceRect = self.pendingClaimRow.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)promptForRepKeyThenSync:(BOOL)syncAfterSave {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"设置同步密钥"
        message:@"请输入商城后端分配的同步密钥（仅保存在本机钥匙串）。"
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
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!key.length) return;
        [[WXSyncService sharedService] setRepKey:key];
        [weakSelf refreshSyncStatus];
        if (syncAfterSave) [weakSelf runSyncNow];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
