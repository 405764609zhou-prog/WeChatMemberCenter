#import "WXMemberUI.h"
#import "WXSettingsHubVC.h"

@interface WXSettingsHubItem ()
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *detail;
@property (nonatomic, copy, readwrite) NSString *(^detailProvider)(void);
@property (nonatomic, copy, readwrite) NSString *icon;
@property (nonatomic, copy, readwrite) UIViewController *(^open)(void);
@end

@implementation WXSettingsHubItem
+ (instancetype)item:(NSString *)title detail:(NSString *)detail icon:(NSString *)icon
                open:(UIViewController *(^)(void))open {
    WXSettingsHubItem *item = [self new];
    item.title = title;
    item.detail = detail;
    item.icon = icon;
    item.open = open;
    return item;
}
+ (instancetype)item:(NSString *)title detailProvider:(NSString *(^)(void))detailProvider icon:(NSString *)icon
                open:(UIViewController *(^)(void))open {
    WXSettingsHubItem *item = [self new];
    item.title = title;
    item.detailProvider = detailProvider;
    item.icon = icon;
    item.open = open;
    return item;
}
@end

static UIColor *WXHubAccentForItem(WXSettingsHubItem *item) {
    NSString *ic = item.icon ?: @"";
    if ([ic containsString:@"star"] || [ic containsString:@"crown"]) return WXUIHonor();
    if ([ic containsString:@"bubble"] || [ic containsString:@"lock"] || [ic containsString:@"shield"] || [ic containsString:@"book"]) return WXUIBlueColor();
    if ([ic containsString:@"sparkle"] || [ic containsString:@"bell.slash"]) return WXUIWarningColor();
    if ([ic containsString:@"waveform"] || [ic containsString:@"slider"] || [ic containsString:@"gear"]) return WXUINeutralColor();
    return WXUIAccent();
}

static UIImage *WXHubBadgeImage(NSString *symbolName, UIColor *accent) {
    return WXUIIconBadge(symbolName, accent);
}

@interface WXSettingsHubVC ()
@property (nonatomic, copy) NSArray<NSArray<WXSettingsHubItem *> *> *groups;
@property (nonatomic, strong) UIView *bannerWrapper;
@property (nonatomic, strong) UILabel *bannerTitleLabel;
@property (nonatomic, strong) UILabel *bannerSubLabel;
@end

@implementation WXSettingsHubVC
- (instancetype)initWithTitle:(NSString *)title primary:(NSArray<WXSettingsHubItem *> *)primary
                       support:(NSArray<WXSettingsHubItem *> *)support {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        self.title = title;
        self.groups = support.count ? @[primary, support] : @[primary];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    self.tableView.backgroundColor = WXUIBackground();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 68, 0, 0);
    if (@available(iOS 15.0, *)) {
        self.tableView.sectionHeaderTopPadding = 12;
    }

    if (self.customHeaderView) {
        UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, MAX(320, self.view.bounds.size.width), 120)];
        UIView *card = self.customHeaderView;
        card.translatesAutoresizingMaskIntoConstraints = NO;
        [wrapper addSubview:card];
        [NSLayoutConstraint activateConstraints:@[
            [card.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:16],
            [card.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-16],
            [card.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:12],
            [card.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-4],
        ]];
        self.bannerWrapper = wrapper;
        self.tableView.tableHeaderView = wrapper;
    } else if (self.headerTitle.length > 0) {
        UIColor *accent = self.headerAccent ?: [UIColor colorWithRed:0.08 green:0.26 blue:0.22 alpha:1.0];
        UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, MAX(320, self.view.bounds.size.width), 92)];
        UIView *card = [UIView new];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        WXUIStyleCard(card, accent);
        [wrapper addSubview:card];

        UIImageView *iconView = nil;
        if (self.headerIcon.length > 0) {
            UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold];
            UIImage *symImg = [[UIImage systemImageNamed:self.headerIcon withConfiguration:sym] imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
            iconView = [[UIImageView alloc] initWithImage:symImg];
            iconView.contentMode = UIViewContentModeCenter;
            iconView.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.16];
            iconView.layer.cornerRadius = 11;
            [iconView.widthAnchor constraintEqualToConstant:40].active = YES;
            [iconView.heightAnchor constraintEqualToConstant:40].active = YES;
        }

        UILabel *titleLbl = [UILabel new];
        titleLbl.text = self.headerTitle;
        titleLbl.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        titleLbl.adjustsFontForContentSizeCategory = YES;
        titleLbl.textColor = [UIColor whiteColor];
        titleLbl.numberOfLines = 0;
        self.bannerTitleLabel = titleLbl;

        UILabel *subLbl = [UILabel new];
        subLbl.text = self.headerSubtitle ?: @"";
        subLbl.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        subLbl.adjustsFontForContentSizeCategory = YES;
        subLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.84];
        subLbl.numberOfLines = 0;
        self.bannerSubLabel = subLbl;

        UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:self.headerSubtitle.length ? @[titleLbl, subLbl] : @[titleLbl]];
        texts.axis = UILayoutConstraintAxisVertical;
        texts.spacing = 4;

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:iconView ? @[iconView, texts] : @[texts]];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 12;
        [card addSubview:row];

        [NSLayoutConstraint activateConstraints:@[
            [card.leadingAnchor constraintEqualToAnchor:wrapper.leadingAnchor constant:16],
            [card.trailingAnchor constraintEqualToAnchor:wrapper.trailingAnchor constant:-16],
            [card.topAnchor constraintEqualToAnchor:wrapper.topAnchor constant:12],
            [card.bottomAnchor constraintEqualToAnchor:wrapper.bottomAnchor constant:-4],
            [row.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
            [row.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
            [row.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
            [row.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        ]];
        self.bannerWrapper = wrapper;
        self.tableView.tableHeaderView = wrapper;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.onWillAppear) self.onWillAppear();
    [self.tableView reloadData];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.bannerWrapper && self.tableView.bounds.size.width > 0) {
        CGFloat w = self.tableView.bounds.size.width;
        CGSize fit = [self.bannerWrapper systemLayoutSizeFittingSize:CGSizeMake(w, 0)
                                        withHorizontalFittingPriority:UILayoutPriorityRequired
                                              verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        CGFloat h = ceil(fit.height);
        if (fabs(self.bannerWrapper.frame.size.width - w) > 0.5 || fabs(self.bannerWrapper.frame.size.height - h) > 0.5) {
            self.bannerWrapper.frame = CGRectMake(0, 0, w, h);
            self.tableView.tableHeaderView = self.bannerWrapper;
        }
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.groups[section].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return self.primaryHeaderTitle.length ? self.primaryHeaderTitle : @"常用设置";
    return self.supportHeaderTitle.length ? self.supportHeaderTitle : @"维护与安全";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1 && self.supportFooterText.length) return self.supportFooterText;
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SettingsDestination"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"SettingsDestination"];
    WXSettingsHubItem *item = self.groups[indexPath.section][indexPath.row];
    UIColor *accent = WXHubAccentForItem(item);
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = item.title;
    content.secondaryText = item.detailProvider ? item.detailProvider() : item.detail;
    content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    content.image = WXHubBadgeImage(item.icon, accent);
    content.imageProperties.reservedLayoutSize = CGSizeMake(38, 38);
    content.imageToTextPadding = 14;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(13, 16, 13, 13);
    cell.contentConfiguration = content;
    UIBackgroundConfiguration *bg = [UIBackgroundConfiguration listGroupedCellConfiguration];
    bg.backgroundColor = WXUISurface();
    cell.backgroundConfiguration = bg;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *destination = self.groups[indexPath.section][indexPath.row].open();
    if (destination) [self.navigationController pushViewController:destination animated:YES];
}
@end
