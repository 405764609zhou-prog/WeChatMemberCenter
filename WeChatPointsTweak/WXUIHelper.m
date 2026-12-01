//
//  WXUIHelper.m
//  WeChatPoints
//

#import "WXUIHelper.h"

@implementation WXUIHelper

+ (UIAlertController *)queryResultAlertWithTitle:(NSString *)title message:(NSString *)message copyText:(NSString *)copyText {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制查询结果" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":copyText}]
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
