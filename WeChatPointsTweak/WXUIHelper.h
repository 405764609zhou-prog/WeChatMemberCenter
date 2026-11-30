//
//  WXUIHelper.h
//  WeChatPoints
//
//  公共 UI 工具：统一"找顶层控制器"，避免多个模块重复实现。
//

#import <UIKit/UIKit.h>

@interface WXUIHelper : NSObject
+ (UIAlertController *)queryResultAlertWithTitle:(NSString *)title message:(NSString *)message copyText:(NSString *)copyText;

/// 找当前最顶层的可见控制器
+ (UIViewController *)topViewController;

/// 找顶层控制器，但跳过指定 window（悬浮球入口用，避免命中自己的窗口）
+ (UIViewController *)topViewControllerExcludingWindow:(UIWindow *)exclude;

@end
