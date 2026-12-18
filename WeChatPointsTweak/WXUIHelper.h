//
//  WXUIHelper.h
//  WeChatPoints
//
//  公共 UI 工具：统一"找顶层控制器"，避免多个模块重复实现。
//

#import <UIKit/UIKit.h>

@interface WXUIHelper : NSObject
+ (UIAlertController *)queryResultAlertWithTitle:(NSString *)title message:(NSString *)message copyText:(NSString *)copyText;

/// 带复制按钮的通用弹窗：copyButtonTitle 为复制按钮文案，点后把 copyText 放进剪贴板。
+ (UIAlertController *)copyAlertWithTitle:(NSString *)title message:(NSString *)message
    copyText:(NSString *)copyText copyButtonTitle:(NSString *)copyButtonTitle;

/// 会员专链弹窗（#会员触发）：向商城获取当前有效的三位短链。
/// 弹窗显示专链全文 + 复制按钮。只弹在老板手机上，老板手动复制发送。
/// 必须在主线程调用。
+ (void)presentMemberLinkPopupForWxid:(NSString *)wxid
    fromViewController:(UIViewController *)presenter;

/// 找当前最顶层的可见控制器
+ (UIViewController *)topViewController;

/// 找顶层控制器，但跳过指定 window（悬浮球入口用，避免命中自己的窗口）
+ (UIViewController *)topViewControllerExcludingWindow:(UIWindow *)exclude;

@end
