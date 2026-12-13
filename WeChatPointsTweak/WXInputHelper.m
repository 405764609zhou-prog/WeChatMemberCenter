//
//  WXInputHelper.m
//  WeChatPoints
//
//  思路：
//  1. 从当前前台 window 的 rootViewController 出发，递归遍历整个 view 树，
//     找出所有可见的 UITextView（微信输入框 MMGrowTextView 是它的子类）。
//  2. 优先选当前的第一响应者（正在聚焦的输入框），否则选可见、可编辑的那个。
//  3. 用 insertText: 追加文本 —— 这会走 UITextView 的标准输入路径，
//     自动触发 textViewDidChange: 等 delegate，微信据此刷新发送按钮和状态。
//     不调用任何"发送"方法，消息只停在输入框，由用户自己确认发送。
//  4. 全程 @try 保护，找不到输入框就返回 NO，不会影响主流程。
//

#import "WXInputHelper.h"
#import "WXContactHelper.h"
#import <UIKit/UIKit.h>

@implementation WXInputHelper

/// 递归收集 view 树里的 UITextView
static void WXCollectTextViews(UIView *view, NSMutableArray<UITextView *> *out) {
    if (!view || view.hidden || view.alpha <= 0.01 || !view.userInteractionEnabled) return;
    if ([view isKindOfClass:[UITextView class]] && !view.hidden && view.alpha > 0.01) {
        UITextView *tv = (UITextView *)view;
        // 排除不可编辑的（如展示用的只读文本框）
        if (tv.editable) [out addObject:tv];
    }
    for (UIView *sub in view.subviews) {
        WXCollectTextViews(sub, out);
    }
}

/// 找当前前台 window
static UIWindow *WXKeyWindow(void) {
    Class passCls = NSClassFromString(@"WXRepPassWindow");
    BOOL (^isUsableWindow)(UIWindow *) = ^BOOL(UIWindow *w) {
        if (!w || w.hidden || !w.rootViewController) return NO;
        if (passCls && [w isKindOfClass:passCls]) return NO;
        NSString *cls = NSStringFromClass([w class]);
        if ([cls containsString:@"Keyboard"] || [cls containsString:@"TextEffects"]) return NO;
        return YES;
    };
    if (@available(iOS 13.0, *)) {
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (sc.activationState == UISceneActivationStateForegroundActive &&
                [sc isKindOfClass:[UIWindowScene class]]) {
                NSArray<UIWindow *> *wins = ((UIWindowScene *)sc).windows;
                for (UIWindow *w in wins) {
                    if (w.isKeyWindow && isUsableWindow(w)) return w;
                }
                for (UIWindow *w in wins) {
                    if (isUsableWindow(w)) return w;
                }
            }
        }
    }
    NSArray<UIWindow *> *appWins = [UIApplication sharedApplication].windows;
    for (UIWindow *w in appWins) {
        if (w.isKeyWindow && isUsableWindow(w)) return w;
    }
    for (UIWindow *w in appWins) {
        if (isUsableWindow(w)) return w;
    }
    return nil;
}

+ (BOOL)fillInputWithText:(NSString *)text {
    if (text.length == 0) return NO;
    return [self setInputText:text];
}

+ (BOOL)clearInput {
    return [self setInputText:@""];
}

/// 找当前主输入框：优先第一响应者，否则取面积最大的可编辑 UITextView
+ (UITextView *)findMainTextView {
    UIWindow *win = WXKeyWindow();
    if (!win) return nil;
    NSMutableArray<UITextView *> *textViews = [NSMutableArray array];
    WXCollectTextViews(win.rootViewController.view, textViews);
    if (textViews.count == 0) WXCollectTextViews(win, textViews);
    if (textViews.count == 0) return nil;

    UITextView *target = nil;
    for (UITextView *tv in textViews) {
        if ([tv isFirstResponder]) { target = tv; break; }
    }
    if (!target) {
        CGFloat best = 0;
        for (UITextView *tv in textViews) {
            CGFloat area = tv.bounds.size.width * tv.bounds.size.height;
            if (area > best) { best = area; target = tv; }
        }
    }
    return target ?: textViews.firstObject;
}

+ (NSString *)currentInputText {
    __block NSString *result = nil;
    void (^work)(void) = ^{
        @try {
            UITextView *tv = [self findMainTextView];
            result = tv ? (tv.text ?: @"") : nil;
        } @catch (NSException *e) { result = nil; }
    };
    if ([NSThread isMainThread]) work(); else dispatch_sync(dispatch_get_main_queue(), work);
    return result;
}

+ (BOOL)isChatInputView:(UITextView *)tv {
    if (!tv || ![tv isKindOfClass:[UITextView class]] || !tv.editable) return NO;
    // MMGrowTextView 是微信聊天输入框类名，命中即认
    NSString *cls = NSStringFromClass([tv class]);
    if ([cls rangeOfString:@"GrowTextView"].location != NSNotFound ||
        [cls rangeOfString:@"MMTextView"].location != NSNotFound) return YES;
    // 排除插件自身编辑器/弹窗/表单里的输入框（只检查最近所属 UIViewController）
    for (UIResponder *r = tv; r; r = r.nextResponder) {
        if ([r isKindOfClass:[UIAlertController class]] || [r isKindOfClass:[UITableViewCell class]]) return NO;
        if ([r isKindOfClass:[UIViewController class]]) {
            NSString *vcName = NSStringFromClass([r class]);
            if ([vcName hasPrefix:@"WX"]) return NO;
            break;
        }
    }
    // 兜底：面积过小的（搜索框/备注框）不当主输入框；聊天框通常较宽
    if (tv.bounds.size.width < 150) return NO;
    return YES;
}

+ (BOOL)setTextView:(UITextView *)tv text:(NSString *)text {
    if (!tv || !text) return NO;
    __block BOOL done = NO;
    void (^work)(void) = ^{
        @try {
            [tv becomeFirstResponder];
            [tv setText:text];
            if (text.length > 0) {
                NSRange end = NSMakeRange(text.length, 0);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                [tv setSelectedRange:end];
#pragma clang diagnostic pop
            }
            id delegate = tv.delegate;
            SEL didChange = NSSelectorFromString(@"textViewDidChange:");
            if (delegate && [delegate respondsToSelector:didChange]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [delegate performSelector:didChange withObject:tv];
#pragma clang diagnostic pop
            }
            done = [tv.text isEqualToString:text];
        } @catch (NSException *e) {
            NSLog(@"[WeChatPoints] setTextView failed: %@", e.reason);
        }
    };
    if ([NSThread isMainThread]) work(); else dispatch_sync(dispatch_get_main_queue(), work);
    return done;
}

+ (BOOL)setInputText:(NSString *)text {
    if (!text) return NO;

    __block BOOL done = NO;
    void (^work)(void) = ^{
        @try {
            UITextView *target = [self findMainTextView];
            if (!target) return;

            // 直接设置文本（覆盖旧内容），再手动触发 delegate 让微信刷新状态。
            // 不调用任何发送方法，消息只停在输入框，由用户自己确认发送。
            // text 为空时等价于清空输入框。
            [target becomeFirstResponder];
            [target setText:text ?: @""];

            // 光标移到末尾（setSelectedRange 在新 SDK 被标记 deprecated，抑制以免 -Werror）
            if (target.text.length > 0) {
                NSRange end = NSMakeRange(target.text.length, 0);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                [target setSelectedRange:end];
#pragma clang diagnostic pop
            }

            // 主动触发 delegate，确保微信刷新发送按钮/字数统计等状态
            id delegate = target.delegate;
            SEL didChange = NSSelectorFromString(@"textViewDidChange:");
            if (delegate && [delegate respondsToSelector:didChange]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [delegate performSelector:didChange withObject:target];
#pragma clang diagnostic pop
            }

            NSLog(@"[WeChatPoints] filled input box (%lu chars) into %@",
                  (unsigned long)text.length, NSStringFromClass([target class]));
            done = YES;
        } @catch (NSException *e) {
            NSLog(@"[WeChatPoints] fill input failed: %@", e.reason);
            done = NO;
        }
    };

    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_sync(dispatch_get_main_queue(), work);
    }
    return done;
}

@end

@interface WXNoticeComposerContext ()
@property (nonatomic, weak) UIViewController *owner;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, weak) UITextView *field;
@property (nonatomic, copy) NSString *command;
@property (nonatomic, copy) NSString *chatAccount;
@end

@implementation WXNoticeComposerContext

+ (instancetype)captureInController:(UIViewController *)controller
    command:(NSString *)command allowEmpty:(BOOL)allowEmpty {
    UIView *screen = controller.viewIfLoaded;
    if (!screen.window || (!command.length && !allowEmpty)) return nil;
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *expected = [command stringByTrimmingCharactersInSet:whitespace] ?: @"";
    NSMutableArray<UITextView *> *fields = [NSMutableArray array];
    WXCollectTextViews(screen, fields);

    UITextView *match = nil;
    UITextView *empty = nil;
    NSUInteger emptyCount = 0;
    for (UITextView *field in fields) {
        if (![WXInputHelper isChatInputView:field] || field.window != screen.window) continue;
        NSString *input = [field.text stringByTrimmingCharactersInSet:whitespace];
        if (expected.length && [input isEqualToString:expected]) {
            if (!match || field.isFirstResponder) match = field;
        } else if (allowEmpty && !input.length) {
            emptyCount++;
            if (!empty || field.isFirstResponder) empty = field;
        }
    }
    UITextView *target = match ?: ((emptyCount == 1 || empty.isFirstResponder) ? empty : nil);
    if (!target) return nil;
    WXNoticeComposerContext *context = [self new];
    context.owner = controller;
    context.window = screen.window;
    context.field = target;
    context.command = expected;
    context.chatAccount = [WXContactHelper accountForChatController:controller];
    return context;
}

- (BOOL)replaceWithText:(NSString *)text inController:(UIViewController *)controller
    allowEmpty:(BOOL)allowEmpty {
    UITextView *field = self.field;
    if (!field || controller != self.owner || field.window != self.window || !field.window ||
        !field.editable || field.markedTextRange || ![field isDescendantOfView:controller.viewIfLoaded]) return NO;
    if (self.chatAccount.length && ![WXContactHelper isChatForWxid:self.chatAccount controller:controller]) return NO;
    for (UIView *ancestor = field; ancestor; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01 || !ancestor.userInteractionEnabled) return NO;
        if (ancestor == controller.viewIfLoaded) break;
    }
    NSString *input = [field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![input isEqualToString:self.command] && !(allowEmpty && !input.length)) return NO;
    return [WXInputHelper setTextView:field text:text];
}
@end
