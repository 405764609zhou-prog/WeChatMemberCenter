//
//  WXUIHelper.m
//  WeChatPoints
//

#import "WXMemberUI.h"
#import "WXUIHelper.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXPointsStore.h"
#import "WXSyncService.h"
#import "WXContactHelper.h"
#import "WXInputHelper.h"

@implementation WXUIHelper

+ (UIAlertController *)copyAlertWithTitle:(NSString *)title message:(NSString *)message
    copyText:(NSString *)copyText copyButtonTitle:(NSString *)copyButtonTitle {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:copyButtonTitle ?: @"复制"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyText ?: @""}]
            options:@{UIPasteboardOptionLocalOnly:@YES}];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    return alert;
}

+ (void)presentMemberLinkPopupForWxid:(NSString *)wxid
    fromViewController:(UIViewController *)presenter {
    if (!presenter || wxid.length == 0) return;
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *customer = [store resolvedWxidForWxid:wxid] ?: wxid;
    BOOL hasBasic = ([[store recordsForWxid:customer limit:1] count] > 0 ||
                     [store metersForWxid:customer] != 0 ||
                     [store pointsForWxid:customer] != 0 ||
                     [store provinceForWxid:customer].length > 0);
    if (!hasBasic) {
        UIAlertController *warn = [WXMemberUI alertControllerWithTitle:@"请先下单建档"
            message:@"该客户暂无会员基本信息或下单记录，请先发送 #下单 指令完成建档后再生成会员专链。"
            preferredStyle:UIAlertControllerStyleAlert];
        [warn addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:warn animated:YES completion:nil];
        return;
    }
    NSString *name = [store aliasForWxid:customer] ?: customer;
    [[WXSyncService sharedService] fetchMemberLinkForWxid:customer
        completion:^(NSString *link, NSError *error) {
        UIViewController *top = [self topViewController] ?: presenter;
        if (!link.length) {
            UIAlertController *failure = [WXMemberUI alertControllerWithTitle:@"专链获取失败"
                message:[NSString stringWithFormat:@"未能取到该客户的会员专链，请检查同步密钥与网络后重试。(%@)",
                         error.localizedDescription ?: @"未知错误"]
                preferredStyle:UIAlertControllerStyleAlert];
            [failure addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [top presentViewController:failure animated:YES completion:nil];
            return;
        }
        [store clearPendingClaimCodeForWxid:customer];
        NSString *copyPayload = [[WXSettings shared] renderMemberLinkMessageForLink:link];
        NSString *message = [NSString stringWithFormat:@"客户：%@\n\n%@", name, copyPayload];
        UIAlertController *alert = [self copyAlertWithTitle:[NSString stringWithFormat:@"会员专链 · %@", name]
            message:message copyText:copyPayload copyButtonTitle:@"复制发给客户"];
        if (copyPayload.length) {
            [alert addAction:[UIAlertAction actionWithTitle:@"填入当前聊天框" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                UIViewController *visible = [self topViewController];
                NSString *activeChat = [WXContactHelper accountForChatController:visible];
                NSString *resolvedActive = activeChat.length ? ([store resolvedWxidForWxid:activeChat] ?: activeChat) : nil;
                BOOL chatMatches = resolvedActive.length > 0 && [resolvedActive isEqualToString:customer];
                if (chatMatches && [WXInputHelper fillInputWithText:copyPayload]) {
                    [WXMemberUI showToast:@"已填入聊天输入框"];
                } else {
                    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyPayload}]
                                                     options:@{UIPasteboardOptionLocalOnly:@YES}];
                    [WXMemberUI showToast:activeChat.length ? @"当前聊天已切换，已复制到剪贴板防误填" : @"未在聊天页，已复制到剪贴板"];
                }
            }]];
        }
        [top presentViewController:alert animated:YES completion:nil];
        [store appendOpLog:@"发送会员专链" detail:customer];
    }];
}

+ (UIAlertController *)queryResultAlertWithTitle:(NSString *)title message:(NSString *)message copyText:(NSString *)copyText {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制查询结果" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyText ?: @""}]
            options:@{UIPasteboardOptionLocalOnly:@YES}];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    return alert;
}

+ (UIViewController *)topViewController {
    return [self topViewControllerExcludingWindow:nil];
}

+ (UIViewController *)topViewControllerExcludingWindow:(UIWindow *)exclude {
    UIViewController *(^resolve)(void) = ^UIViewController * {
        Class passCls = NSClassFromString(@"WXRepPassWindow");
        BOOL (^isUsableWindow)(UIWindow *) = ^BOOL(UIWindow *w) {
            if (!w || w == exclude || w.hidden || !w.rootViewController) return NO;
            if (passCls && [w isKindOfClass:passCls]) return NO;
            return YES;
        };
        UIWindow *keyWin = nil;
        if (@available(iOS 13.0, *)) {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if (sc.activationState != UISceneActivationStateForegroundActive ||
                    ![sc isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.isKeyWindow && isUsableWindow(w)) { keyWin = w; break; }
                }
                if (!keyWin) {
                    for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                        if (isUsableWindow(w)) { keyWin = w; break; }
                    }
                }
                if (keyWin) break;
            }
        }
        if (!keyWin) {
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (w.isKeyWindow && isUsableWindow(w)) { keyWin = w; break; }
            }
            if (!keyWin) {
                for (UIWindow *w in [UIApplication sharedApplication].windows) {
                    if (isUsableWindow(w)) { keyWin = w; break; }
                }
            }
        }
        if (!keyWin) return nil;

        UIViewController *vc = keyWin.rootViewController;
        while (vc) {
            UIViewController *next = vc.presentedViewController;
            if (!next && [vc isKindOfClass:[UINavigationController class]]) {
                next = ((UINavigationController *)vc).visibleViewController;
            } else if (!next && [vc isKindOfClass:[UITabBarController class]]) {
                next = ((UITabBarController *)vc).selectedViewController;
            }
            if (!next || next == vc) break;
            vc = next;
        }
        return vc;
    };
    if ([NSThread isMainThread]) return resolve();
    __block UIViewController *result = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        result = resolve();
    });
    return result;
}

@end
