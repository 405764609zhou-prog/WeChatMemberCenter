#import "WXSettingsHubVC.h"

@interface WXSettingsHubItem ()
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *detail;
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
@end

static UIColor *WXHubAccentForItem(WXSettingsHubItem *item) {
    NSString *icon = item.icon ?: @"";
    if ([icon containsString:@"bell"]) {
        return [UIColor colorWithRed:0.10 green:0.55 blue:0.42 alpha:1.0];
    }
    if ([icon containsString:@"crown"]) {
        return [UIColor colorWithRed:0.85 green:0.55 blue:0.08 alpha:1.0];
    }
    if ([icon containsString:@"number"] || [icon containsString:@"command"]) {
        return [UIColor systemIndigoColor];
    }
    if ([icon containsString:@"lock"] || [icon containsString:@"shield"]) {
        return [UIColor systemBlueColor];
    }
    if ([icon containsString:@"waveform"] || [icon containsString:@"stethoscope"]) {
        return [UIColor colorWithRed:0.90 green:0.38 blue:0.25 alpha:1.0];
    }
    return [UIColor colorWithRed:0.10 green:0.38 blue:0.32 alpha:1.0];
}

@interface WXSettingsHubCell : UITableViewCell
@property (nonatomic, strong) UIView *iconBadge;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
- (void)configureWithItem:(WXSettingsHubItem *)item;
@end

@implementation WXSettingsHubCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        _iconBadge = [UIView new];
        _iconBadge.translatesAutoresizingMaskIntoConstraints = NO;
        _iconBadge.layer.cornerRadius = 10;
        [self.contentView addSubview:_iconBadge];

        _iconView = [UIImageView new];
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [_iconBadge addSubview:_iconView];

        _titleLabel = [UILabel new];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        _titleLabel.textColor = [UIColor labelColor];
        _titleLabel.numberOfLines = 0;

        _detailLabel = [UILabel new];
        _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _detailLabel.textColor = [UIColor secondaryLabelColor];
        _detailLabel.numberOfLines = 0;

        UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _detailLabel]];
        textStack.translatesAutoresizingMaskIntoConstraints = NO;
        textStack.axis = UILayoutConstraintAxisVertical;
        textStack.spacing = 3;
        [self.contentView addSubview:textStack];

        [NSLayoutConstraint activateConstraints:@[
            [_iconBadge.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconBadge.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconBadge.widthAnchor constraintEqualToConstant:38],
            [_iconBadge.heightAnchor constraintEqualToConstant:38],

            [_iconView.centerXAnchor constraintEqualToAnchor:_iconBadge.centerXAnchor],
            [_iconView.centerYAnchor constraintEqualToAnchor:_iconBadge.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:20],
            [_iconView.heightAnchor constraintEqualToConstant:20],

            [textStack.leadingAnchor constraintEqualToAnchor:_iconBadge.trailingAnchor constant:14],
            [textStack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10],
            [textStack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13],
            [textStack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13],
        ]];
    }
    return self;
}

- (void)configureWithItem:(WXSettingsHubItem *)item {
    UIColor *accent = WXHubAccentForItem(item);
    self.iconBadge.backgroundColor = [accent colorWithAlphaComponent:0.14];
    UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    self.iconView.image = [UIImage systemImageNamed:item.icon withConfiguration:sym];
    self.iconView.tintColor = accent;
    self.titleLabel.text = item.title;
    self.detailLabel.text = item.detail;
}

@end

@interface WXSettingsHubVC ()
@property (nonatomic, copy) NSArray<NSArray<WXSettingsHubItem *> *> *groups;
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
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 70;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 68, 0, 0);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.groups[section].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"常用设置" : @"维护与安全";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    WXSettingsHubCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SettingsDestination"];
    if (!cell) cell = [[WXSettingsHubCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"SettingsDestination"];
    [cell configureWithItem:self.groups[indexPath.section][indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *destination = self.groups[indexPath.section][indexPath.row].open();
    if (destination) [self.navigationController pushViewController:destination animated:YES];
}
@end
