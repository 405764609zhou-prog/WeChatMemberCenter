//
//  WXUIHelper.m
//  WeChatPoints
//

#import "WXMemberUI.h"
#import "WXUIHelper.h"
#import "WXConfig.h"
#import "WXPointsStore.h"
#import "WXSyncService.h"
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

+ (NSString *)presentClaimCodePopupForWxid:(NSString *)wxid regenerate:(BOOL)regenerate
    fromViewController:(UIViewController *)presenter {
    if (!presenter || wxid.length == 0) return nil;
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *customer = [store resolvedWxidForWxid:wxid] ?: wxid;
    NSString *code = regenerate ? [store regenerateClaimCodeForWxid:customer]
        : [store claimCodeForWxid:customer];
    NSString *name = [store aliasForWxid:customer] ?: customer;
    NSString *previewText = nil;
    NSString *copyText = nil;
    if (code.length) {
        copyText = [NSString stringWithFormat:@"您的会员积分商城已开通，拿货积分可免费换好礼👇\n\n商城入口：%@?code=%@\n认领码：%@（10 分钟内有效，点开链接直接绑定）",
                    [WXSyncService currentMallURL], code, code];
        previewText = [NSString stringWithFormat:@"客户：%@\n\n%@", name, copyText];
        // 只传码的 SHA-256 哈希，绝不传明文码；推送失败不影响弹窗，进 outbox 下次补推。
        NSString *codeHash = [WXSyncService sha256HexString:code];
        NSDate *codeExpiresAt = [store claimCodeExpiresAtForWxid:customer];
        [[WXSyncService sharedService] pushClaimCodeHash:codeHash forWxid:customer
            expiresAt:codeExpiresAt completion:^(NSDictionary *result, NSError *error) {
            if (error) NSLog(@"[WeChatPoints] claim code sync failed, will retry on next sync: %@", error.localizedDescription);
        }];
        [store clearPendingClaimCodeForWxid:customer];
        if (regenerate) {
            [store appendOpLog:@"认领码补发" detail:[NSString stringWithFormat:@"%@ · 已生成新码", customer]];
        }
    } else {
        copyText = [NSString stringWithFormat:@"会员商城：%@\n认领码生成失败，请稍后重试。", [WXSyncService currentMallURL]];
        previewText = [NSString stringWithFormat:@"客户：%@\n\n%@", name, copyText];
    }
    NSString *title = regenerate ? [NSString stringWithFormat:@"补发认领码 · %@", name]
        : [NSString stringWithFormat:@"新客户入会 · %@", name];
    UIAlertController *alert = [self copyAlertWithTitle:title message:previewText
        copyText:copyText copyButtonTitle:@"复制发给客户"];
    if (copyText.length) {
        [alert addAction:[UIAlertAction actionWithTitle:@"填入当前聊天框" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if ([WXInputHelper fillInputWithText:copyText]) {
                [WXMemberUI showToast:@"已填入聊天输入框"];
            } else {
                [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyText}]
                                                 options:@{UIPasteboardOptionLocalOnly:@YES}];
                [WXMemberUI showToast:@"未在聊天页，已复制到剪贴板"];
            }
        }]];
    }
    [presenter presentViewController:alert animated:YES completion:nil];
    return code;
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
    NSString *code = [store claimCodeForWxid:customer];
    if (code.length) {
        NSString *codeHash = [WXSyncService sha256HexString:code];
        NSDate *codeExpiresAt = [store claimCodeExpiresAtForWxid:customer];
        [[WXSyncService sharedService] pushClaimCodeHash:codeHash forWxid:customer
            expiresAt:codeExpiresAt completion:^(NSDictionary *result, NSError *error) {
            if (error) NSLog(@"[WeChatPoints] claim code sync failed: %@", error.localizedDescription);
        }];
    }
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
        NSString *copyPayload = code.length
            ? [NSString stringWithFormat:@"您的专属会员商城（点开查积分、换好礼）：\n%@\n\n如需绑定，6 位认领码：%@（10 分钟内有效）", link, code]
            : [NSString stringWithFormat:@"您的专属会员商城（点开查积分、换好礼）：\n%@", link];
        NSString *message = [NSString stringWithFormat:@"客户：%@\n\n%@", name, copyPayload];
        UIAlertController *alert = [self copyAlertWithTitle:[NSString stringWithFormat:@"会员专链 · %@", name]
            message:message copyText:copyPayload copyButtonTitle:@"复制发给客户"];
        if (copyPayload.length) {
            [alert addAction:[UIAlertAction actionWithTitle:@"填入当前聊天框" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                if ([WXInputHelper fillInputWithText:copyPayload]) {
                    [WXMemberUI showToast:@"已填入聊天输入框"];
                } else {
                    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyPayload}]
                                                     options:@{UIPasteboardOptionLocalOnly:@YES}];
                    [WXMemberUI showToast:@"未在聊天页，已复制到剪贴板"];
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
