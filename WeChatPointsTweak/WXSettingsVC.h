//
//  WXSettingsVC.h
//  WeChatPoints
//
//  可视化管理面板（纯代码 UITableView），可在微信内直接弹出。
//

#import <UIKit/UIKit.h>

@interface WXSettingsVC : UITableViewController

/// 直接弹出（调用方已完成密码验证）
+ (void)presentFrom:(UIViewController *)vc;

/// 先经过管理密码验证，再弹出
+ (void)presentVerifiedFrom:(UIViewController *)vc;
+ (void)presentFollowUpVerifiedFrom:(UIViewController *)vc;

/// 先经过管理密码验证，再弹出；验证/展示完成后回调 shown=是否真正弹出面板
+ (void)presentVerifiedFrom:(UIViewController *)vc completion:(void (^)(BOOL shown))completion;

/// 工作台已完成入口验证；在当前导航中打开客户列表或会员设置。
+ (UIViewController *)managementPageForCustomers:(BOOL)customersOnly;
+ (UIViewController *)customerListPageFocusingSearch:(BOOL)focusSearch;
+ (UIViewController *)memberLevelsPage;
+ (UIViewController *)freightManagementPage;
+ (UIViewController *)customerNoticePage;

@end
