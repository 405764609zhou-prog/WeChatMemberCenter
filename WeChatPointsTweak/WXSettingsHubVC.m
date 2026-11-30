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

static UIImage *WXHubBadgeImage(NSString *symbolName, UIColor *accent) {
    CGSize size = CGSizeMake(36, 36);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:9];
        [[accent colorWithAlphaComponent:0.15] setFill];
        [bg fill];
        UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
        UIImage *img = [[UIImage systemImageNamed:symbolName withConfiguration:sym] imageWithTintColor:accent renderingMode:UIImageRenderingModeAlwaysOriginal];
        CGSize isz = img.size;
        [img drawInRect:CGRectMake((size.width - isz.width) / 2.0, (size.height - isz.height) / 2.0, isz.width, isz.height)];
    }];
}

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
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 66, 0, 0);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.groups[section].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"常用设置" : @"维护与安全";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SettingsDestination"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"SettingsDestination"];
    WXSettingsHubItem *item = self.groups[indexPath.section][indexPath.row];
    UIColor *accent = WXHubAccentForItem(item);
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = item.title;
    content.secondaryText = item.detail;
    content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    content.image = WXHubBadgeImage(item.icon, accent);
    content.imageProperties.reservedLayoutSize = CGSizeMake(36, 36);
    content.imageToTextPadding = 14;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(13, 16, 13, 13);
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *destination = self.groups[indexPath.section][indexPath.row].open();
    if (destination) [self.navigationController pushViewController:destination animated:YES];
}
@end
