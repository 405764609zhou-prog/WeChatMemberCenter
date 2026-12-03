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

/// 认领码弹窗（新客户入会与 M10 补发共用同一弹窗）：生成或复用认领码并展示，
/// 同时把码哈希推给后端（失败进 outbox 下次补推）。regenerate=YES 时强制生成新码。
/// 返回展示的认领码，生成失败返回 nil。必须在主线程调用。
/// 展示成功后清除该客户的待补发登记（M-N2/M10）。
+ (NSString *)presentClaimCodePopupForWxid:(NSString *)wxid regenerate:(BOOL)regenerate
    fromViewController:(UIViewController *)presenter;

/// 会员专链弹窗（#会员触发）：本地有 token 直接用，没有则向后端申请，
/// 弹窗显示专链全文 + 复制按钮。只弹在老板手机上，老板手动复制发送。
/// 必须在主线程调用。
+ (void)presentMemberLinkPopupForWxid:(NSString *)wxid
    fromViewController:(UIViewController *)presenter;

/// 找当前最顶层的可见控制器
+ (UIViewController *)topViewController;

/// 找顶层控制器，但跳过指定 window（悬浮球入口用，避免命中自己的窗口）
+ (UIViewController *)topViewControllerExcludingWindow:(UIWindow *)exclude;

@end
