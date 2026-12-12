#import <UIKit/UIKit.h>

@interface WXSettingsHubItem : NSObject
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *detail;
@property (nonatomic, copy, readonly) NSString *(^detailProvider)(void);
@property (nonatomic, copy, readonly) NSString *icon;
@property (nonatomic, copy, readonly) UIViewController *(^open)(void);
+ (instancetype)item:(NSString *)title detail:(NSString *)detail icon:(NSString *)icon
                open:(UIViewController *(^)(void))open;
+ (instancetype)item:(NSString *)title detailProvider:(NSString *(^)(void))detailProvider icon:(NSString *)icon
                open:(UIViewController *(^)(void))open;
@end

@interface WXSettingsHubVC : UITableViewController
@property (nonatomic, copy) NSString *headerTitle;
@property (nonatomic, copy) NSString *headerSubtitle;
@property (nonatomic, copy) NSString *headerIcon;
@property (nonatomic, strong) UIColor *headerAccent;
@property (nonatomic, copy) NSString *primaryHeaderTitle;
@property (nonatomic, copy) NSString *supportHeaderTitle;
@property (nonatomic, copy) NSString *supportFooterText;
@property (nonatomic, strong) UIView *customHeaderView;
@property (nonatomic, copy) void (^onWillAppear)(void);
- (instancetype)initWithTitle:(NSString *)title primary:(NSArray<WXSettingsHubItem *> *)primary
                       support:(NSArray<WXSettingsHubItem *> *)support;
@end
