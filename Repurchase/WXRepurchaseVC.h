//
//  WXRepurchaseVC.h
//  WeChatRepurchase
//  UI 层：今日跟进浮层、客户详情、主页和设置
//

#import <UIKit/UIKit.h>
@class WXRepCustomer;

/// 主页（看板 + 全部客户 + 跟进历史）
@interface WXRepurchaseMainVC : UIViewController
@end

/// 设置
@interface WXRepurchaseSettingsVC : UIViewController
+ (UIViewController *)settingsHome;
@end

/// 负责把「点球」通知转成浮层、把「打开主页」通知转成模态
@interface WXRepurchaseRouter : NSObject
+ (void)install;
+ (void)setBallTapHandler:(BOOL (^)(void))handler;
+ (void)openFollowUpFrom:(UIViewController *)presenter;
+ (void)openComposerForWxid:(NSString *)wxid from:(UIViewController *)presenter;
+ (BOOL)openComposerForCustomer:(WXRepCustomer *)customer from:(UIViewController *)presenter;
+ (NSUInteger)currentFollowUpCount;
@end
