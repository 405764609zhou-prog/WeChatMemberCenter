//
//  Tweak.m
//  WeChatPoints
//
//  纯 Objective-C Runtime method swizzling 实现。
//  不依赖 Cydia Substrate / Substitute / 越狱环境，兼容巨魔(TrollStore)注入。
//
//  工作原理：
//   App 启动时本 dylib 被加载，constructor 里找到微信的消息管理类，
//   把"消息 addition"方法替换成我们的函数。我们的函数先识别指令，
//   再决定是否调用原实现。
//

#import "WXMemberUI.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXPointsStore.h"
#import "WXFreightStore.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "WXMemberCommand.h"
#import "WXSettingsVC.h"
#import "WXInputHelper.h"
#import "WXPluginRegister.h"
#import "WXUIHelper.h"
#import "WXPluginBridge.h"
#import "WXSyncService.h"
#import "WXContactHelper.h"
#import "WXMemberCustomerVC.h"
#import "../Repurchase/WXRepurchaseModule.h"
#import "../Repurchase/WXRepurchaseVC.h"

#pragma mark - 原始 IMP 保存（调用原实现用）

static IMP gOrig2_addMsg   = NULL;   // AsyncOnAddMsg:MsgWrap: / AddMsg:MsgWrap:
static SEL gOrig2_addMsgSEL = NULL;  // 避免同一个方法同时挂载收、发消息拦截
static IMP gOrig1_addMsg   = NULL;   // onAddMessage: / addMessage:
static BOOL gHooked        = NO;

// 发送前拦截（方案A）：hook 微信发送消息方法
static IMP gOrigSend       = NULL;
static SEL gOrigSendSEL    = NULL;   // 当前使用的发送拦截选择器
static BOOL gSendHooked    = NO;

// 输入即处理（方案C，主）：hook UITextView 的 insertText:
static IMP gOrigInsertText = NULL;
static BOOL gInputHooked   = NO;
static BOOL gInputBusy     = NO;   // 防止替换输入框时重入
static NSTimeInterval gLastInputHandleTime = 0;

// v0.13.0 客户侧功能（独立加法，不触碰 v0.7 记账内核）：
// 老板自己的 wxid —— 在老板主动发消息时由发送 hook 学到（微信填好的 m_nsFromUsr，100% 可靠）。
// 这是固定值，不会像"最近客户 wxid"那样被串改，也不猜任何聊天页私有字段。
static NSString *gMyWxidLearned = nil;
static NSString * const kWXTweakStateLock = @"WXTweakStateLock";

#pragma mark - 工具函数

static id WXSafeValue(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    id v = nil;
    @try { v = [obj valueForKey:key]; }
    @catch (NSException *e) { return nil; }
    return v;
}

static NSString *WXStringValue(id obj, NSString *key) {
    id v = WXSafeValue(obj, key);
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

/// 自动识别自己的 wxid；失败返回 nil（未取到前不永久缓存，允许后续重试）
static NSString *WXDetectMyWxid(void) {
    if (kWXMyWxid.length > 0) return kWXMyWxid;
    @synchronized (kWXTweakStateLock) {
        static NSString *cached = nil;
        if (cached.length > 0) return cached;
        NSArray *specs = @[
            @[@"MMUserContext",  @"sharedContext",   @"m_nsUsrName"],
            @[@"MMUserContext",  @"sharedContext",   @"m_nsMyWxid"],
            @[@"CAccountMgr",    @"getInstance",     @"m_nsUsrName"],
            @[@"CAccountMgr",    @"sharedInstance",  @"m_nsUsrName"],
            @[@"AccountManager", @"sharedManager",   @"m_nsUsrName"]
        ];
        for (NSArray *sp in specs) {
            Class c = NSClassFromString(sp[0]);
            if (!c) continue;
            SEL sel = NSSelectorFromString(sp[1]);
            if (![c respondsToSelector:sel]) continue;
            id obj = nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            obj = [c performSelector:sel];
#pragma clang diagnostic pop
            if (!obj) continue;
            @try {
                id v = [obj valueForKey:sp[2]];
                if ([v isKindOfClass:[NSString class]] && [v length] > 0) {
                    cached = [v copy];
                    break;
                }
            } @catch (NSException *e) { }
        }
        if (cached.length > 0) {
            NSLog(@"[WeChatPoints] auto wxid = %@", cached);
        }
        return cached;
    }
}

static void WXShowText(NSString *title, NSString *text) {
    if (text.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *vc = [WXUIHelper topViewController];
        if (!vc) return;
        UIAlertController *ac =
            [WXMemberUI alertControllerWithTitle:title
                                                message:text
                                         preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"知道了"
                                               style:UIAlertActionStyleDefault
                                             handler:nil]];
        [vc presentViewController:ac animated:YES completion:nil];
    });
}

#pragma mark - 去重

static NSString *WXLastKey = nil;
static NSTimeInterval WXLastTime = 0;

static UIWindow *WXFindActiveWindow(void) {
    Class passCls = NSClassFromString(@"WXRepPassWindow");
    BOOL (^usable)(UIWindow *) = ^BOOL(UIWindow *w) {
        if (!w || w.hidden || !w.rootViewController) return NO;
        if (passCls && [w isKindOfClass:passCls]) return NO;
        return YES;
    };
    if (@available(iOS 13.0, *)) {
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (sc.activationState != UISceneActivationStateForegroundActive ||
                ![sc isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                if (w.isKeyWindow && usable(w)) return w;
            }
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                if (usable(w)) return w;
            }
        }
    }
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.isKeyWindow && usable(w)) return w;
    }
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (usable(w)) return w;
    }
    return nil;
}

static BOOL WXHasCommandBoundary(NSString *text, NSString *cmd) {
    if (![text hasPrefix:cmd]) return NO;
    if (text.length == cmd.length) return YES;
    unichar next = [text characterAtIndex:cmd.length];
    return [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:next];
}

static BOOL WXIsDuplicate(id wrap, NSString *content, NSString *from, NSString *to) {
    NSString *lid = WXStringValue(wrap, kWXFieldLocalID);
    if (lid.length == 0) {
        id num = WXSafeValue(wrap, @"m_uiMesLocalID");
        if ([num respondsToSelector:@selector(longLongValue)] && [num longLongValue] > 0) {
            lid = [NSString stringWithFormat:@"ui:%lld", [num longLongValue]];
        }
    }
    if (lid.length == 0) {
        id svr = WXSafeValue(wrap, @"m_n64MesSvrID");
        if ([svr respondsToSelector:@selector(longLongValue)] && [svr longLongValue] > 0) {
            lid = [NSString stringWithFormat:@"svr:%lld", [svr longLongValue]];
        }
    }
    NSString *key = lid.length > 0
        ? [NSString stringWithFormat:@"id:%@", lid]
        : [NSString stringWithFormat:@"c:%@|f:%@|t:%@", content, from, to];
    @synchronized (kWXTweakStateLock) {
        NSTimeInterval now = [NSDate date].timeIntervalSinceReferenceDate;
        BOOL dup = [key isEqualToString:WXLastKey] && (now - WXLastTime) < 2.0;
        WXLastKey = key;
        WXLastTime = now;
        return dup;
    }
}

#pragma mark - 指令分发

/// 生成记账回执卡片文本
static NSString *WXReceiptText(NSString *wxid, NSInteger delta, NSInteger meters, NSString *note, BOOL preview) {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSInteger pts = [store pointsForWxid:wxid] + (preview ? delta : 0);
    NSInteger totalMeters = [store metersForWxid:wxid] + (preview ? meters : 0);
    if (totalMeters < 0) totalMeters = 0;
    NSDictionary *lv = [[WXSettings shared] levelForMeters:totalMeters];
    NSString *name = [store aliasForWxid:wxid];
    NSString *action = meters == 0
        ? [NSString stringWithFormat:@"积分调整 %+ld", (long)delta]
        : [NSString stringWithFormat:@"米数调整 %+ld 米 / 积分调整 %+ld", (long)meters, (long)delta];

    return [NSString stringWithFormat:
            @"🎉 记账成功\n\n"
            @"客户 %@ %@\n"
            @"本次米数：%ld 米\n\n"
            @"当前等级：%@\n"
            @"等级福利：%@\n"
            @"当前积分：%ld\n"
            @"累计采购：%ld 米\n"
            @"当前排名：第 %lu 名 / 共 %lu 位客户\n\n"
            @"备注：%@",
            name, action,
            (long)meters,
            lv[@"name"] ?: @"—",
            lv[@"benefit"] ?: @"—",
            (long)pts,
            (long)totalMeters,
            (unsigned long)[store rankForWxid:wxid],
            (unsigned long)[store totalCount],
            note.length > 0 ? note : @"无"];
}

/// 重复操作检测（同一客户、同样数值，短时间内重复）
/// 用滑动窗口字典替代单一全局槽位：客户多、交替登记时，单个槽位只能记住最后一笔，
/// 会导致"客户A→客户B→客户A"的重复登记漏检。这里按 客户+数值 分别记录时间，
/// 并加锁保证多个 hook 线程同时进来时不会互相覆盖（防止误记/漏记）。
static NSMutableDictionary<NSString *, NSNumber *> *WXDupWindow = nil;
static NSLock *WXDupLock = nil;

static BOOL WXIsDuplicateRecord(NSString *wxid, NSInteger delta, NSInteger meters, NSString *kind, NSDate *effectiveDate) {
    WXSettings *cfg = [WXSettings shared];
    if (!cfg.duplicateConfirm) return NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        WXDupWindow = [NSMutableDictionary dictionary];
        WXDupLock = [NSLock new];
    });
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%ld|%@|%.0f", wxid ?: @"", (long)delta, (long)meters,
        kind, effectiveDate.timeIntervalSince1970];
    NSTimeInterval now = [NSDate date].timeIntervalSinceReferenceDate;
    NSTimeInterval window = cfg.duplicateWindowSeconds;

    [WXDupLock lock];
    // 清理过期条目，避免长会话里窗口无限膨胀
    if (WXDupWindow.count > 200) {
        NSMutableArray *stale = [NSMutableArray array];
        for (NSString *k in WXDupWindow) {
            if (now - [WXDupWindow[k] doubleValue] > window * 2) [stale addObject:k];
        }
        [WXDupWindow removeObjectsForKeys:stale];
    }
    NSNumber *last = WXDupWindow[key];
    BOOL dup = last && (now - [last doubleValue]) < window;
    WXDupWindow[key] = @(now);
    [WXDupLock unlock];
    return dup;
}

static NSString *WXDetectChatTargetWxid(id wrap);

static void WXFinishRecordNotice(NSString *wxid, NSString *raw, NSString *draft, NSString *receipt,
                                 NSString *receiptTitle, WXNoticeComposerContext *composer, NSUInteger retries) {
    UIViewController *visible = [WXUIHelper topViewController];
    NSString *activeCustomer = WXDetectChatTargetWxid(nil);
    BOOL confirmed = activeCustomer.length && [activeCustomer isEqualToString:wxid];
    BOOL canApply = draft && (confirmed || !activeCustomer.length);
    BOOL applied = canApply && [composer replaceWithText:draft inController:visible allowEmpty:draft.length > 0];
    if (!applied && canApply && confirmed) {
        WXNoticeComposerContext *activeComposer = [WXNoticeComposerContext captureInController:visible
            command:raw allowEmpty:draft.length > 0];
        applied = [activeComposer replaceWithText:draft inController:visible allowEmpty:draft.length > 0];
    }
    if (draft.length && !applied && retries &&
        (!activeCustomer.length || confirmed || [visible isKindOfClass:[UIAlertController class]])) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            WXFinishRecordNotice(wxid, raw, draft, receipt, receiptTitle, composer, retries - 1);
        });
        return;
    }
    if (draft.length && !applied && visible.viewIfLoaded.window &&
        ![visible isKindOfClass:[UIAlertController class]]) {
        NSString *message = receipt.length
            ? [NSString stringWithFormat:@"%@\n\n通知已生成。请复制后在对应客户的聊天中粘贴。", receipt]
            : @"通知已生成。请复制后在对应客户的聊天中粘贴。";
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:receiptTitle
            message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"复制通知" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [UIPasteboard generalPasteboard].string = draft; }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        [visible presentViewController:alert animated:YES completion:nil];
    } else if (receipt.length) {
        WXShowText(receiptTitle, receipt);
    }
}

@interface WXAddressPasteBanner : UIView
@property (nonatomic, copy) void (^onPaste)(WXAddressPasteBanner *banner);
@property (nonatomic, copy) void (^onSkip)(WXAddressPasteBanner *banner);
@property (nonatomic, strong) UILabel *titleLabel;
@end

@implementation WXAddressPasteBanner
- (void)handlePaste { if (self.onPaste) self.onPaste(self); }
- (void)handleSkip { if (self.onSkip) self.onSkip(self); }
@end

/// 保存成功后才更新当前会话的通知草稿和回执。
/// 认领码 / 会员专链弹窗不再在 #下单 记账后自动弹出，由老板按需手动发送 #会员 触发。

static void WXCommitRecord(NSString *wxid, NSInteger delta, NSInteger meters,
                           NSString *note, NSString *raw, NSString *kind, NSDate *effectiveDate,
                           BOOL testMode, WXNoticeComposerContext *composer, NSUInteger referralCount, NSUInteger referralRate) {
    static dispatch_queue_t records;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        records = dispatch_queue_create("com.wxp.record-commands", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_sync(records, ^{
        WXPointsStore *store = [WXPointsStore sharedStore];
        NSString *customer = [store resolvedWxidForWxid:wxid];
        NSError *error = nil;
        BOOL saved = testMode || [store addDelta:delta meters:meters forWxid:customer note:note raw:raw kind:kind
            effectiveDate:effectiveDate referralCount:referralCount referralRate:referralRate error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!saved) {
                WXShowText(@"未能保存这笔记账", error.localizedDescription ?: @"余额与流水保持原值。");
                return;
            }
            WXSettings *cfg = [WXSettings shared];
            void (^finishNoticeAndNewMember)(void) = ^{
                NSString *draft = cfg.clearCommandInput ? @"" : nil;
                if (cfg.autoFillNotice) {
                    if ([kind isEqualToString:WXMemberPurchaseKind]) {
                        draft = testMode
                            ? [cfg previewNoticeForWxid:customer delta:delta meters:meters note:note isAdd:YES]
                            : [cfg renderNoticeForWxid:customer delta:delta meters:meters note:note isAdd:YES];
                    } else {
                        draft = [cfg memberNoticeForKind:kind customer:customer delta:delta meters:meters preview:testMode
                            referralCount:referralCount referralRate:referralRate];
                    }
                }
                NSString *receipt = cfg.showReceipt ? WXReceiptText(customer, delta, meters, note, testMode) : nil;
                NSString *title = testMode ? @"测试预览（未写入）" : @"已记账";
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    WXFinishRecordNotice(wxid, raw, draft, receipt, title, composer, 2);
                });
            };
            BOOL hasSavedArea = [store provinceForWxid:customer].length > 0 || [store cityForWxid:customer].length > 0;
            BOOL wantBanner = !testMode && [kind isEqualToString:WXMemberPurchaseKind] &&
                (cfg.alwaysShowShippingBanner || !hasSavedArea);
            UIViewController *topVC = [WXUIHelper topViewController];
            UIWindow *hostWin = topVC.viewIfLoaded.window ?: WXFindActiveWindow();
            if (wantBanner && hostWin) {
                UIView *oldBanner = [hostWin viewWithTag:90581];
                if (oldBanner) {
                    if ([oldBanner isKindOfClass:[WXAddressPasteBanner class]] &&
                        ((WXAddressPasteBanner *)oldBanner).onSkip) {
                        ((WXAddressPasteBanner *)oldBanner).onSkip((WXAddressPasteBanner *)oldBanner);
                    } else {
                        [oldBanner removeFromSuperview];
                    }
                }
                CGFloat topInset = hostWin.safeAreaInsets.top;
                CGFloat inset = WXUIAdaptivePageInset(hostWin.bounds.size.width);
                CGFloat w = hostWin.bounds.size.width - inset * 2.0;
                WXAddressPasteBanner *banner = [[WXAddressPasteBanner alloc] initWithFrame:CGRectMake(inset, MAX(44.0, topInset) + 8.0, w, 102.0)];
                banner.tag = 90581;
                banner.backgroundColor = UIColor.clearColor;

                WXUILiquidGlassView *glass = [[WXUILiquidGlassView alloc] initWithCornerRadius:22.0 circular:NO];
                glass.frame = banner.bounds;
                glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [banner addSubview:glass];
                UIView *glassContent = [glass glassContentView];

                UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 12.0, w - 32.0, 24.0)];
                lbl.font = WXUIFont(14.0, UIFontWeightSemibold);
                lbl.textColor = UIColor.labelColor;
                lbl.text = hasSavedArea
                    ? @"已记账 · 若换了新地址，复制后点【粘贴更新】"
                    : @"已记账 · 请复制客户地址后点【粘贴并生成通知】";
                [glassContent addSubview:lbl];
                banner.titleLabel = lbl;

                UIButton *pasteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
                pasteBtn.frame = CGRectMake(16.0, 44.0, MAX(120.0, w - 122.0), 44.0);
                pasteBtn.backgroundColor = WXUIDeepGreen();
                [pasteBtn setTitle:(hasSavedArea ? @"粘贴更新地址" : @"粘贴地址并生成通知") forState:UIControlStateNormal];
                [pasteBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
                pasteBtn.titleLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
                pasteBtn.layer.cornerCurve = kCACornerCurveContinuous;
                pasteBtn.layer.cornerRadius = 14.0;
                [pasteBtn addTarget:banner action:@selector(handlePaste) forControlEvents:UIControlEventTouchUpInside];
                [glassContent addSubview:pasteBtn];

                UIButton *skipBtn = [UIButton buttonWithType:UIButtonTypeSystem];
                skipBtn.frame = CGRectMake(w - 94.0, 44.0, 78.0, 44.0);
                skipBtn.backgroundColor = WXUIAccentSurface();
                [skipBtn setTitle:(hasSavedArea ? @"关闭" : @"跳过") forState:UIControlStateNormal];
                [skipBtn setTitleColor:WXUIAccent() forState:UIControlStateNormal];
                skipBtn.titleLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
                skipBtn.layer.cornerCurve = kCACornerCurveContinuous;
                skipBtn.layer.cornerRadius = 14.0;
                [skipBtn addTarget:banner action:@selector(handleSkip) forControlEvents:UIControlEventTouchUpInside];
                [glassContent addSubview:skipBtn];

                __block BOOL bannerHandled = NO;
                void (^dismissAndFinish)(WXAddressPasteBanner *) = ^(WXAddressPasteBanner *b) {
                    if (bannerHandled) return;
                    bannerHandled = YES;
                    [b removeFromSuperview];
                    finishNoticeAndNewMember();
                };
                banner.onPaste = ^(WXAddressPasteBanner *b) {
                    NSString *addr = [[UIPasteboard generalPasteboard].string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
                    if (addr.length == 0) {
                        b.titleLabel.text = @"剪贴板为空，请先在聊天里长按复制客户地址";
                        return;
                    }
                    NSString *prov = [WXPointsStore shippingProvinceFromAddress:addr] ?: @"";
                    NSString *city = [WXPointsStore cityFromAddress:addr] ?: @"";
                    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
                    NSRegularExpression *phoneRe = [NSRegularExpression regularExpressionWithPattern:@"(?<![0-9])(1[3-9][0-9]{9})(?![0-9])" options:0 error:nil];
                    NSTextCheckingResult *pm = [phoneRe firstMatchInString:addr options:0 range:NSMakeRange(0, addr.length)];
                    if (pm) {
                        NSString *phone = [addr substringWithRange:[pm rangeAtIndex:1]];
                        fields[@"phone"] = phone;
                        NSString *after = [[addr substringFromIndex:NSMaxRange(pm.range)] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \r\n\t，,；;"]];
                        if (after.length >= 2 && after.length <= 6 && ![WXPointsStore shippingProvinceFromAddress:after].length) {
                            fields[@"recipient"] = after;
                            NSString *before = [[addr substringToIndex:pm.range.location] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \r\n\t，,；;"]];
                            if (before.length > 0) addr = before;
                        }
                    }
                    fields[@"address"] = addr;
                    if (prov.length > 0) fields[@"province"] = prov;
                    if (city.length > 0) fields[@"city"] = city;
                    [store updateShipping:fields forWxid:customer];
                    dismissAndFinish(b);
                };
                banner.onSkip = ^(WXAddressPasteBanner *b) {
                    dismissAndFinish(b);
                };
                [hostWin addSubview:banner];
                __weak WXAddressPasteBanner *weakBanner = banner;
                NSTimeInterval bannerTimeout = hasSavedArea ? 15.0 : 60.0;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(bannerTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    WXAddressPasteBanner *strongBanner = weakBanner;
                    if (strongBanner && strongBanner.superview) {
                        dismissAndFinish(strongBanner);
                    }
                });
            } else {
                finishNoticeAndNewMember();
            }
        });
    });
}

/// 重复操作二次确认
static void WXAskDuplicateThen(NSString *wxid, NSInteger delta, NSInteger meters,
                               NSString *note, NSString *raw, NSString *kind, NSDate *effectiveDate,
                               BOOL testMode, WXNoticeComposerContext *composer,
                               NSUInteger referralCount, NSUInteger referralRate) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *vc = [WXUIHelper topViewController];
        if (!vc) { WXShowText(@"请重新确认", @"检测到重复记账。回到客户会话后再试。"); return; }
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"重复操作提醒"
                                                                    message:[NSString stringWithFormat:
                                                                             @"同一客户短时间内重复登记积分 %+ld、拿货 %+ld 米。\n是否确认继续？",
                                                                             (long)delta, (long)meters]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"确认继续" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            WXCommitRecord(wxid, delta, meters, note, raw, kind, effectiveDate, testMode, composer, referralCount, referralRate);
        }]];
        [vc presentViewController:ac animated:YES completion:nil];
    });
}

static BOOL WXHasFreightAmountPrefix(NSString *text, NSString *prefix) {
    if (![text hasPrefix:prefix]) return NO;
    if (text.length == prefix.length) return YES;
    unichar next = [text characterAtIndex:prefix.length];
    return (next >= '0' && next <= '9') || next == '+' || next == '-' || next == '.' ||
        [NSCharacterSet.whitespaceCharacterSet characterIsMember:next];
}

static NSString *WXFreightCommandKind(NSString *text, WXSettings *settings) {
    if ([text isEqualToString:[settings fullCommand:@"运费查询"]]) return @"query";
    if (WXHasFreightAmountPrefix(text, [settings fullCommand:@"运费补贴"])) return @"grant";
    if (WXHasFreightAmountPrefix(text, [settings fullCommand:@"运费扣除"])) return @"debit";
    if (WXHasFreightAmountPrefix(text, [settings fullCommand:@"退回补贴"])) return @"restore";
    return nil;
}

static NSInteger WXFreightCommandCents(NSString *text, NSString *kind, WXSettings *settings) {
    NSDictionary *prefixes = @{@"grant":@"运费补贴", @"debit":@"运费扣除", @"restore":@"退回补贴"};
    NSString *prefix = prefixes[kind];
    if (!prefix) return 0;
    NSString *amount = [text substringFromIndex:[settings fullCommand:prefix].length];
    amount = [amount stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([amount hasPrefix:@"+"]) amount = [amount substringFromIndex:1];
    if ([amount hasSuffix:@"元"]) amount = [amount substringToIndex:amount.length - 1];
    return [WXFreightStore centsFromAmount:[amount stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
}

static void WXHandleFreightCommand(NSString *text, NSString *kind, NSString *wxid, WXSettings *settings,
                                   WXNoticeComposerContext *typedComposer) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = [WXUIHelper topViewController];
        if (!presenter.viewIfLoaded.window || [presenter isKindOfClass:UIAlertController.class] ||
            presenter.presentedViewController) return;
        if (![WXDetectChatTargetWxid(nil) isEqualToString:wxid]) {
            if (!typedComposer) WXShowText(@"运费指令未执行", @"请在对应客户的单聊窗口重新操作。");
            return;
        }
        WXNoticeComposerContext *composer = typedComposer ?: [WXNoticeComposerContext captureInController:presenter
            command:text allowEmpty:NO];
        WXFreightStore *freight = WXFreightStore.shared;
        if ([kind isEqualToString:@"query"]) {
            [composer replaceWithText:@"" inController:presenter allowEmpty:NO];
            NSString *customer = [WXPointsStore.sharedStore resolvedWxidForWxid:wxid] ?: wxid;
            NSDictionary *account = [freight summaryForCustomer:customer at:NSDate.date];
            if (!account.count) { WXShowText(@"运费补贴", @"暂时无法读取本机运费账户。"); return; }
            NSString *balance = [WXFreightStore amountFromCents:[account[@"balance"] integerValue]];
            NSMutableString *message = [NSMutableString stringWithFormat:@"本机余额 %@ 元", balance];
            [message appendFormat:@"\n有效期限：%@", [WXFreightStore expirationSummaryForAccount:account]];
            WXShowText(@"运费补贴", message);
            return;
        }
        NSInteger cents = WXFreightCommandCents(text, kind, settings);
        if (!cents) { WXShowText(@"运费补贴", @"请输入大于零的金额，最多两位小数。"); return; }
        BOOL cleared = [composer replaceWithText:@"" inController:presenter allowEmpty:NO];
        if (typedComposer && !cleared) return;
        if (settings.testMode) { WXShowText(@"测试预览（未写入）", text); return; }
        NSString *operation = NSUUID.UUID.UUIDString;
        WXPointsStore *ledger = WXPointsStore.sharedStore;
        NSString *customer = [ledger resolvedWxidForWxid:wxid] ?: wxid;
        NSString *detail = [NSString stringWithFormat:@"%@\n%@", [ledger aliasForWxid:customer], text];
        UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"确认运费操作"
            message:detail preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"确认记账" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSDate *now = NSDate.date;
            NSDate *until = [WXFreightStore defaultExpirationFromDate:now];
            NSString *currentCustomer = [ledger resolvedWxidForWxid:wxid] ?: wxid;
            if (![currentCustomer isEqualToString:customer]) { WXShowText(@"运费补贴", @"客户档案已变化，请重新操作。"); return; }
            NSDictionary *result = [freight apply:kind cents:cents customer:customer expiresAt:until source:@"command"
                note:nil operation:operation batch:nil at:now];
            if (result[@"error"]) { WXShowText(@"运费补贴", result[@"error"]); return; }
            NSString *draft = [settings freightNoticeForEntry:result[@"entry"] customer:customer];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *top = [WXUIHelper topViewController];
                [top presentViewController:[WXUIHelper copyAlertWithTitle:@"运费通知草稿" message:draft
                    copyText:draft copyButtonTitle:@"复制通知"] animated:YES completion:nil];
            });
        }]];
        [presenter presentViewController:confirm animated:YES completion:nil];
    });
}

static BOOL WXHandleCommand(NSString *content, NSString *fromWxid, NSString *toWxid, BOOL foregroundCommand) {
    if (content.length == 0) return NO;

    NSString *trim = [content stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    WXSettings *cfg = [WXSettings shared];
    NSString *freightKind = WXFreightCommandKind(trim, cfg);
    if (freightKind) {
        if (toWxid.length && ![toWxid hasSuffix:@"@chatroom"] && ![fromWxid isEqualToString:toWxid]) {
            WXHandleFreightCommand(trim, freightKind, toWxid, cfg, nil);
        }
        return YES;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    // 打开设置面板（备用入口，需过管理密码；主入口是悬浮球）
    if ([trim isEqualToString:[cfg fullCommand:cfg.settingsCommand]]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [WXSettingsVC presentVerifiedFrom:[WXUIHelper topViewController]];
        });
        return YES;
    }

    // 旧指令保留为同一跟进队列的入口。
    if ([trim isEqualToString:[cfg fullCommand:kWXRepurchaseCommand]]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [WXSettingsVC presentFollowUpVerifiedFrom:[WXUIHelper topViewController]];
        });
        return YES;
    }

    // 查询指令
    for (NSString *q in cfg.queryCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) {
            NSString *customer = [store resolvedWxidForWxid:toWxid] ?: toWxid;
            NSString *summary = [store summaryForWxid:customer];
            NSString *reply = [store customerQueryReplyForWxid:customer contactWxid:toWxid];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *presenter = [WXUIHelper topViewController];
                [presenter presentViewController:[WXUIHelper queryResultAlertWithTitle:@"客户积分"
                    message:summary copyText:reply] animated:YES completion:nil];
            });
            return YES;
        }
    }
    // 全量导出
    for (NSString *q in cfg.exportCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) {
            WXShowText(@"全部客户", [store summaryAll]);
            return YES;
        }
    }

    // 备注
    NSString *aliasFull = [cfg fullCommand:cfg.aliasCommand];
    if (WXHasCommandBoundary(trim, aliasFull)) {
        NSString *alias = [[trim substringFromIndex:aliasFull.length]
                           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (alias.length == 0) {
            WXShowText(@"提示", [NSString stringWithFormat:@"用法： %@ 空格 客户名，例如  %@ 张三", aliasFull, aliasFull]);
        } else {
            [store setAlias:alias forWxid:toWxid];
            WXShowText(@"已备注", [NSString stringWithFormat:@"%@ 已保存", alias]);
        }
        return YES;
    }

    // #会员（专链）：老板在客户微信里发 #会员，弹该客户的专链，老板复制发给客户。
    // 只在老板方向触发（收消息 / 发送前拦截只处理老板发出的消息）；
    // 客户发 #会员不触发（客户侧只认 #查询，其余指令静默忽略）。
    if ([trim isEqualToString:[cfg fullCommand:@"会员"]]) {
        NSString *customer = [store resolvedWxidForWxid:toWxid] ?: toWxid;
        dispatch_async(dispatch_get_main_queue(), ^{
            [WXUIHelper presentMemberLinkPopupForWxid:customer fromViewController:[WXUIHelper topViewController]];
        });
        return YES;
    }

    if (!WXRecognizesAccountingCommand(trim, cfg)) return NO;
    NSString *problem = nil;
    NSDictionary *record = WXParseAccountingCommand(trim, cfg, &problem);
    if (!record) { WXShowText(@"请检查记账指令", problem); return YES; }
    NSInteger delta = [record[@"delta"] integerValue];
    NSInteger meters = [record[@"meters"] integerValue];
    NSString *kind = record[@"kind"];
    NSString *note = record[@"note"];
    NSDate *effectiveDate = record[@"effectiveDate"];
    WXNoticeComposerContext *composer = nil;
    if ((cfg.autoFillNotice || cfg.clearCommandInput) && [NSThread isMainThread]) {
        UIViewController *controller = [WXUIHelper topViewController];
        NSString *active = WXDetectChatTargetWxid(nil);
        BOOL confirmed = [toWxid isEqualToString:active];
        if (confirmed || (foregroundCommand && !active.length)) {
            composer = [WXNoticeComposerContext captureInController:controller command:content allowEmpty:confirmed];
        }
    }

    if ([kind isEqualToString:WXMemberReferralKind]) {
        NSUInteger count = [record[@"referralCount"] unsignedIntegerValue];
        NSUInteger rate = [record[@"referralRate"] unsignedIntegerValue];
        BOOL preview = cfg.testMode;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *message = [NSString stringWithFormat:@"推荐 %lu 人，每人 %lu 积分，共 %ld 积分。%@",
                (unsigned long)count, (unsigned long)rate, (long)delta, preview ? @"当前为测试模式。" : @""];
            UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"确认推荐奖励" message:message
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                if (!preview && WXIsDuplicateRecord(toWxid, delta, meters, kind, effectiveDate)) {
                    WXShowText(@"已拦截重复推荐", @"10 秒内已记过相同推荐奖励，本次未重复入账。");
                    return;
                }
                WXCommitRecord(toWxid, delta, meters, note, content, kind, effectiveDate, preview, composer, count, rate);
            }]];
            [[WXUIHelper topViewController] presentViewController:alert animated:YES completion:nil];
        });
        return YES;
    }

    if (cfg.testMode) {
        WXCommitRecord(toWxid, delta, meters, note, content, kind, effectiveDate, YES, composer, 0, 0);
        return YES;
    }

    if (WXIsDuplicateRecord(toWxid, delta, meters, kind, effectiveDate)) {
        WXAskDuplicateThen(toWxid, delta, meters, note, content, kind, effectiveDate, NO, composer, 0, 0);
    } else {
        WXCommitRecord(toWxid, delta, meters, note, content, kind, effectiveDate, NO, composer, 0, 0);
    }
    return YES;
}

static NSString *WXMyWxidForDirection(void);

/// 处理一条 wrap，返回是否是指令
static BOOL WXProcessWrap(id wrap) {
    NSString *content = WXStringValue(wrap, kWXFieldContent);
    NSString *from    = WXStringValue(wrap, kWXFieldFrom);
    NSString *to      = WXStringValue(wrap, kWXFieldTo);
    if (content.length == 0) return NO;

    NSString *my = WXMyWxidForDirection();
    if (my.length == 0 || from.length == 0 || to.length == 0) return NO;
    if (![from isEqualToString:my] || [to isEqualToString:my]) return NO;
    if ([from hasSuffix:@"@chatroom"] || [to hasSuffix:@"@chatroom"]) return NO;

    NSString *trim = [content stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (WXIsDuplicate(wrap, content, from, to)) return WXFreightCommandKind(trim, WXSettings.shared) != nil;

    return WXHandleCommand(content, from, to, NO);
}

#pragma mark - 发送前拦截（方案A）

/// 从当前聊天会话推断对方 wxid（发送时 wrap 的 to 字段可能还没填）
static NSString *WXDetectChatTargetWxid(id wrap) {
    // 1) 优先用消息对象里的目标字段
    NSString *to = WXStringValue(wrap, kWXFieldTo);
    if (to.length > 0) return to;
    // 2) 从当前聊天页控制器取（候选字段名）
    UIViewController *vc = [WXUIHelper topViewController];
    NSString *chat = [WXContactHelper accountForChatController:vc];
    if (chat.length) return chat;
    NSArray *keys = @[@"m_nsToUsr", @"m_nsChatRoomUserName", @"m_chatUserName",
                      @"m_nsUserName", @"toUser", @"m_nsToUser", @"m_contactUserName"];
    for (NSString *k in keys) {
        NSString *v = WXStringValue(vc, k);
        if (v.length > 0) return v;
    }
    // 3) 从会话对象的 contact / chatInfo 里再找一层
    NSArray *objKeys = @[@"m_contact", @"m_chatContact", @"m_conversation", @"m_chatInfo"];
    for (NSString *ok in objKeys) {
        id sub = WXSafeValue(vc, ok);
        if (!sub) continue;
        for (NSString *k in keys) {
            NSString *v = WXStringValue(sub, k);
            if (v.length > 0) return v;
        }
    }
    return nil;
}

/// 纯判定：content 是否是一条管理指令（不执行任何副作用）
static BOOL WXIsCommandText(NSString *content) {
    if (content.length == 0) return NO;
    NSString *trim = [content stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    WXSettings *cfg = [WXSettings shared];
    NSString *prefix = cfg.prefix ?: @"#";
    if (![trim hasPrefix:prefix]) return NO;

    // 无参数的整串指令
    if ([trim isEqualToString:[cfg fullCommand:cfg.settingsCommand]]) return YES;
    if ([trim isEqualToString:[cfg fullCommand:@"会员"]]) return YES;  // #会员：老板发专链指令，发送前拦截，不发给客户
    if ([trim isEqualToString:[cfg fullCommand:kWXRepurchaseCommand]]) return YES;
    if (WXFreightCommandKind(trim, cfg)) return YES;
    for (NSString *q in cfg.queryCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) return YES;
    }
    for (NSString *q in cfg.exportCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) return YES;
    }
    if (WXHasCommandBoundary(trim, [cfg fullCommand:cfg.aliasCommand])) return YES;

    return WXRecognizesAccountingCommand(trim, cfg);
}

#pragma mark - 客户侧指令（v0.13.0 独立加法，绝不进入 v0.7 记账内核）

/// 运行期取本机微信账号名（微信自己给的，比手填更可靠）。
/// v0.13.4：SettingUtil +getLocalUsrName:0 是社区常用的本地账号名入口；
/// 参数类型按真实签名决定，避免传错类型直接崩。
static NSString *WXDetectLocalUsrName(void) {
    static NSString *cached = nil;
    if (cached.length > 0) return cached;

    Class su = NSClassFromString(@"SettingUtil");
    SEL sel = NSSelectorFromString(@"getLocalUsrName:");
    if (su && [su respondsToSelector:sel]) {
        Method m = class_getClassMethod(su, sel);
        if (!m) m = class_getInstanceMethod(su, sel);
        int argType = 0;
        if (m) {
            const char *enc = method_getTypeEncoding(m);
            if (enc) {
                for (const char *p = enc; *p; p++) {
                    if (*p == ':') { argType = p[1]; break; }
                }
            }
        }
        id v = nil;
        @try {
            if (argType == (int)'@') {
                v = ((id (*)(id, SEL, id))objc_msgSend)(su, sel, (id)@"");
            } else {
                v = ((id (*)(id, SEL, int))objc_msgSend)(su, sel, 0);
            }
        } @catch (NSException *e) { v = nil; }
        if ([v isKindOfClass:[NSString class]] && [v length] >= 5) {
            cached = [v copy];
            return cached;
        }
    }

    // 账号管理器里的账号名字段
    NSArray *specs = @[
        @[@"MMUserContext",  @"sharedContext",   @"m_nsUsrName"],
        @[@"MMUserContext",  @"sharedContext",   @"m_nsUserName"],
        @[@"CAccountMgr",    @"getInstance",     @"m_nsUsrName"],
        @[@"CAccountMgr",    @"getInstance",     @"m_nsUserName"],
        @[@"AccountManager", @"sharedManager",   @"m_nsUsrName"]
    ];
    for (NSArray *sp in specs) {
        Class c = NSClassFromString(sp[0]);
        if (!c) continue;
        SEL s = NSSelectorFromString(sp[1]);
        if (![c respondsToSelector:s]) continue;
        id obj = ((id (*)(id, SEL))objc_msgSend)(c, s);
        if (!obj) continue;
        id v = WXSafeValue(obj, sp[2]);
        if ([v isKindOfClass:[NSString class]] && [v length] >= 5) {
            cached = [v copy];
            return cached;
        }
    }
    return nil;
}

/// 方向判定用的"我自己 wxid"：优先用配置里手填的识别码（老板明确填的，最可控），
/// 其次用发送 hook 学到的值，再读上次持久化的值，最后才退回 v0.7 自带的自动检测。
/// v0.13.4 修正：原来"运行时学到的值"排在手填值前面，而那个值在真实微信上往往学不到
/// （发送 hook 挂不上），导致方向判定永远失败、连手填的识别码都用不上。
/// 拿不到就返回 nil，调用方必须保守放行。
/// 方向判定用的"我自己 wxid"。
/// v0.13.4 优先级修正：
///   1) 微信运行期告诉我们的本机账号名 —— 最可靠
///   2) 发送 hook 里学到并持久化的值
///   3) 配置文件里手填的识别码（老板明确填的）
///   4) v0.7 自带的自动检测
/// v0.13.2 之前把"运行时学到的值"排在手填值前面，而那个值在真实微信上常常学不到
/// （发送 hook 挂不上），结果方向判定永远失败 → 客户指令落进 v0.7 记账路径
/// → 老板端弹出"客户积分"且显示的是老板自己的分。
static NSString *WXMyWxidForDirection(void) {
    NSString *local = WXDetectLocalUsrName();
    if (local.length > 0) return local;
    @synchronized (kWXTweakStateLock) {
        if (gMyWxidLearned.length > 0) return gMyWxidLearned;
    }
    if (kWXMyWxid.length > 0) return kWXMyWxid;
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"WXP_MyWxid"];
    if (saved.length > 0) {
        @synchronized (kWXTweakStateLock) { gMyWxidLearned = [saved copy]; }
        return saved;
    }
    return WXDetectMyWxid();
}

/// 客户侧查询识别（独立于老板的指令前缀，不影响 v0.7 记账）。
/// v0.13.4：实测客户发的是 "@查询" / "#查询" / "@查积分" / "@积分"，前缀五花八门。
/// 这里只认"去掉前缀后整条正好等于某个查询词"，避免误伤客户的普通聊天。
static BOOL WXIsCustomerQueryText(NSString *content) {
    if (content.length == 0) return NO;
    WXSettings *cfg = [WXSettings shared];
    NSString *trim = [content stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trim.length == 0) return NO;

    // 仅处理当前指令前缀下的完整查询词。
    NSString *prefix = cfg.prefix.length ? cfg.prefix : @"#";
    if (![trim hasPrefix:prefix]) return NO;
    NSString *body = [trim substringFromIndex:prefix.length];
    body = [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (body.length == 0) return NO;
    if ([body isEqualToString:@"查询"]) return YES;

    for (NSString *q in cfg.queryCommands) {
        if (q.length == 0) continue;
        if ([body isEqualToString:q]) return YES;
    }
    return NO;
}

/// v0.14.1 安全模式：客户查询结果只在老板本机展示，并支持一键复制后手动发给客户。
/// 绝不构造 CMessageWrap、绝不直调微信私有发送 API —— 这是 v0.14.0 闪退的根因。
/// 全程在主线程、只做 UIKit 弹窗，不碰任何微信内部类。
static void WXShowCustomerQueryResult(NSString *wxid, NSString *text, NSString *status) {
    if (text.length == 0) return;
    NSString *name = [[WXPointsStore sharedStore] aliasForWxid:wxid] ?: wxid ?: @"客户";
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UIViewController *vc = [WXUIHelper topViewController];
            if (!vc) return;
            NSString *message = status.length ? [NSString stringWithFormat:@"%@\n\n%@", status, text] : text;
            UIAlertController *ac = [WXUIHelper queryResultAlertWithTitle:[NSString stringWithFormat:@"客户查询 · %@", name]
                message:message copyText:text];
            [vc presentViewController:ac animated:YES completion:nil];
        } @catch (NSException *e) {
            NSLog(@"[WeChatPoints] safe query result UI exception: %@", e.reason);
        }
    });
}

/// 客户查询按授权展示本机回复草稿；加减和管理类指令不执行。
static void WXHandleCustomerCommand(NSString *content, NSString *customerWxid) {
    if (content.length == 0 || customerWxid.length == 0) return;
    if (!WXIsCustomerQueryText(content)) {
        NSLog(@"[WeChatPoints] customer command ignored (not a query): %@", content);
        return;
    }
    // 客户 3 秒内重复查询去重，避免双 hook 或重试触发多次弹窗
    static NSMutableDictionary<NSString *, NSNumber *> *sLastQueryAt = nil;
    static dispatch_once_t qOnce;
    dispatch_once(&qOnce, ^{ sLastQueryAt = [NSMutableDictionary dictionary]; });
    NSTimeInterval now = [NSDate date].timeIntervalSinceReferenceDate;
    @synchronized (kWXTweakStateLock) {
        NSNumber *prev = sLastQueryAt[customerWxid];
        if (prev && (now - [prev doubleValue]) < 3.0) return;
        sLastQueryAt[customerWxid] = @(now);
    }
    // #查询安全模式：只在老板本机弹窗、一键复制后手动发，绝不自动发微信消息。
    NSString *cmdWord = @"查询";
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *dataWxid = [store resolvedWxidForWxid:customerWxid] ?: customerWxid;
    if (![store queryAllowedForWxid:dataWxid]) {
        NSLog(@"[WeChatPoints] customer query blocked (not authorized): %@", customerWxid);
        [[WXPointsStore sharedStore] appendOpLog:@"客户查询未授权"
                                          detail:[NSString stringWithFormat:@"from=%@ 档案=%@",
                                                  customerWxid, dataWxid]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            NSString *name = [store aliasForWxid:dataWxid];
            WXShowText([NSString stringWithFormat:@"客户查询 · %@", name], [NSString stringWithFormat:@"收到客户的 %@，尚未开启此客户的查询权限。", [[WXSettings shared] fullCommand:cmdWord]]);
        });
        return;
    }
    // 客户刚在商城兑换完可能立刻发 #查询，先轻量拉取一次云端最新事件（最多等 1.5 秒）再生成回复草稿
    __block BOOL presented = NO;
    void (^presentReply)(NSUInteger) = ^(NSUInteger pulledCount) {
        if (presented) return;
        presented = YES;
        if (![store queryAllowedForWxid:dataWxid]) return;
        NSString *summary = [store customerQueryReplyForWxid:dataWxid contactWxid:customerWxid];
        if (!summary.length) return;
        NSString *status = pulledCount > 0
            ? [NSString stringWithFormat:@"已同步商城最新 %lu 笔变更，可复制后手动回复", (unsigned long)pulledCount]
            : [NSString stringWithFormat:@"收到客户的 %@，可复制后手动回复", [[WXSettings shared] fullCommand:cmdWord]];
        [store appendOpLog:@"客户查询" detail:[NSString stringWithFormat:@"%@ · %@", customerWxid, status]];
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive)
            WXShowCustomerQueryResult(dataWxid, summary, status);
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        [[WXSyncService sharedService] pullCloudEventsIfNeededWithMinInterval:5.0
                                                                   completion:^(NSDictionary *result, NSError *error) {
            presentReply([result[@"applied"] unsignedIntegerValue]);
        }];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        presentReply(0);
    });
}


/// 判断是否"客户发来的指令"。是则处理掉并返回 YES：调用方让消息照常显示，
/// 且绝不进入 WXProcessWrap 记账路径。识别不出自己身份时返回 NO，保守交回原逻辑。
/// 判断是否"客户发来的指令"。是则处理掉并返回 YES：调用方让消息照常显示，
/// 且绝不进入 WXProcessWrap 记账路径。识别不出自己身份时返回 NO，保守交回原逻辑。
/// v0.13.4：
///   - 查询识别使用当前配置的指令前缀。
///   - 方向判定不再要求"收件人一定等于我"（微信收消息时 m_nsToUsr 可能为空），
///     改为"发件人不是我 + 收件人是我或未知"
static BOOL WXIsCustomerSideCommand(id wrap) {
    NSString *content = WXStringValue(wrap, kWXFieldContent);
    if (content.length == 0) return NO;
    NSString *from = WXStringValue(wrap, kWXFieldFrom);
    NSString *to   = WXStringValue(wrap, kWXFieldTo);
    if ([from hasSuffix:@"@chatroom"] || [to hasSuffix:@"@chatroom"]) return NO;
    NSString *my   = WXMyWxidForDirection();
    if (my.length == 0 || from.length == 0) return NO;   // 认不出身份：不猜
    if ([from isEqualToString:my]) return NO;            // 自己发出来的
    BOOL isQuery = WXIsCustomerQueryText(content);
    if (!isQuery && !WXIsCommandText(content)) return NO;   // 普通聊天，不接管
    if (to.length > 0 && ![to isEqualToString:my]) {
        // 明确不是发给我的 → 不接管，交回原逻辑
        [[WXPointsStore sharedStore] appendOpLog:@"客户指令未分流"
                                          detail:[NSString stringWithFormat:@"from=%@ to=%@ my=%@",
                                                  from, to, my]];
        return NO;
    }
    if (isQuery) {
        WXHandleCustomerCommand(content, from);
    } else {
        // 客户发来的加减/管理类指令：静默忽略（不记账、不弹窗）
        NSLog(@"[WeChatPoints] customer command ignored (not a query): %@", content);
    }
    return YES;
}

#pragma mark - 输入即处理（方案C，主方案）

/// 判断输入框文本是否"已经输完一条完整记账指令"。
/// 输入时只认数字后的明确单位。无单位的旧指令在点击发送时处理。
static BOOL WXInputIsCompleteRecord(NSString *text) {
    if (text.length == 0) return NO;
    NSString *trim = [text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    WXSettings *cfg = [WXSettings shared];
    NSString *prefix = cfg.prefix ?: @"#";
    if (![trim hasPrefix:prefix]) return NO;
    // 管理类指令（#设置/#查/#导出/#复购/#备注…）不走输入即处理，
    // 它们靠"发送前拦截/收消息兜底"处理，避免输到一半误弹窗。
    if ([trim isEqualToString:[cfg fullCommand:cfg.settingsCommand]]) return NO;
    if ([trim isEqualToString:[cfg fullCommand:kWXRepurchaseCommand]]) return NO;
    BOOL isManage = NO;
    for (NSString *q in cfg.queryCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) { isManage = YES; break; }
    }
    if (!isManage) for (NSString *q in cfg.exportCommands) {
        if ([trim isEqualToString:[cfg fullCommand:q]]) { isManage = YES; break; }
    }
    if (WXHasCommandBoundary(trim, [cfg fullCommand:cfg.aliasCommand])) isManage = YES;
    if (isManage) return NO;

    NSString *body = [[trim substringFromIndex:prefix.length]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!WXParseAccountingCommand(trim, cfg, NULL)) return NO;
    return [body rangeOfString:@"[0-9]\\s*(?:米|积分|分)$"
        options:NSRegularExpressionSearch].location != NSNotFound;
}

/// 输入即处理：对已经输完的记账指令，立即记账 + 把输入框替换成客户通知文案。
/// 返回 YES 表示本次输入已被消费（文本会被替换）。
static BOOL WXHandleInputReactive(UITextView *tv) {
    if (gInputBusy) return NO;
    WXSettings *cfg = [WXSettings shared];
    if (!cfg.inputReactive) return NO;
    NSString *text = tv.text ?: @"";
    if (!WXInputIsCompleteRecord(text)) return NO;

    // 防抖：同一输入框 1 秒内不重复处理（避免 setText 触发的再次进入）
    NSTimeInterval now = [NSDate date].timeIntervalSinceReferenceDate;
    if (now - gLastInputHandleTime < 1.0) return NO;

    NSString *toWxid = WXDetectChatTargetWxid(nil);
    if (toWxid.length == 0 || [toWxid hasSuffix:@"@chatroom"]) {
        NSLog(@"[WeChatPoints] input-reactive: target unknown or chatroom, skip");
        return NO;
    }
    NSString *myWxid = WXMyWxidForDirection() ?: @"";

    gInputBusy = YES;
    gLastInputHandleTime = now;
    @try {
        BOOL handled = WXHandleCommand(text, myWxid, toWxid, YES);
        if (!handled) { gInputBusy = NO; return NO; }
        // 延迟解除 busy，避开 setText 触发的连锁
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ gInputBusy = NO; });
        NSLog(@"[WeChatPoints] input-reactive: handled command -> %@", toWxid);
        return YES;
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] input-reactive exception: %@, pass through", e.reason);
        gInputBusy = NO;
        return NO;
    }
}

/// hook UITextView 的 insertText: —— 用户输入每个字符都会走这里
static void WXInsertTextHook(id self, SEL _cmd, id text) {
    // 先执行原插入，让文本真正进入输入框
    if (gOrigInsertText) ((void (*)(id, SEL, id))gOrigInsertText)(self, _cmd, text);

    if (gInputBusy || ![WXSettings shared].inputReactive) return;
    @try {
        if (![self isKindOfClass:[UITextView class]]) return;
        UITextView *tv = (UITextView *)self;
        if (![WXInputHelper isChatInputView:tv]) return;
        // 同步处理：输入完整指令后立即替换（不阻塞微信主流程，操作很轻）
        (void)WXHandleInputReactive(tv);
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] insertText hook exception: %@", e.reason);
    }
}

/// 安装输入即处理 hook（hook UITextView 的 insertText:，系统类，一定存在）
static void WXInstallInputHook(void) {
    if (gInputHooked || ![WXSettings shared].inputReactive) return;
    Class tvClass = [UITextView class];
    SEL sel = @selector(insertText:);
    Method m = class_getInstanceMethod(tvClass, sel);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    gOrigInsertText = orig;
    method_setImplementation(m, (IMP)WXInsertTextHook);
    gInputHooked = YES;
    NSLog(@"[WeChatPoints] input-reactive hook installed on UITextView insertText:");
}

static void WXObserveFreightInput(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __block NSUInteger revision = 0;
        [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                NSUInteger request = ++revision;
                UITextView *field = note.object;
                WXSettings *settings = WXSettings.shared;
                if (!settings.inputReactive || ![field isKindOfClass:UITextView.class] || field.markedTextRange) return;
                NSString *text = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                NSString *kind = WXFreightCommandKind(text, settings);
                if (!kind || WXFreightCommandCents(text, kind, settings) <= 0 ||
                    ![WXInputHelper isChatInputView:field]) return;
                UIViewController *presenter = [WXUIHelper topViewController];
                NSString *target = [WXContactHelper accountForChatController:presenter] ?: WXDetectChatTargetWxid(nil);
                if (!target.length || [target hasSuffix:@"@chatroom"] ||
                    [target isEqualToString:WXMyWxidForDirection()]) return;
                if (![field isDescendantOfView:presenter.viewIfLoaded]) return;
                WXNoticeComposerContext *composer = [WXNoticeComposerContext captureInController:presenter command:text allowEmpty:NO];
                if (!composer) return;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (request != revision || !settings.inputReactive ||
                        ![[field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:text]) return;
                    WXHandleFreightCommand(text, kind, target, settings, composer);
                });
            }];
    });
}

/// 发送前处理一条消息文本。返回 YES 表示已拦截（不调用原实现，消息不会发出）。
static BOOL WXProcessBeforeSend(id wrap) {
    WXSettings *cfg = [WXSettings shared];
    NSString *content = WXStringValue(wrap, kWXFieldContent);
    NSString *trim = [content stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *freightKind = WXFreightCommandKind(trim, cfg);
    if (!cfg.interceptBeforeSend && !freightKind) return NO;
    if (!WXIsCommandText(content)) return NO;

    NSString *toWxid = freightKind && !NSThread.isMainThread ? WXStringValue(wrap, kWXFieldTo) : WXDetectChatTargetWxid(wrap);
    NSString *myWxid = WXMyWxidForDirection() ?: @"";
    if (freightKind) {
        if (!toWxid.length || [toWxid hasSuffix:@"@chatroom"] || [toWxid isEqualToString:myWxid]) {
            WXShowText(@"运费指令未执行", @"请在对应客户的单聊窗口重新操作。");
        } else if (!WXIsDuplicate(wrap, content, myWxid, toWxid)) {
            WXHandleFreightCommand(trim, freightKind, toWxid, cfg, nil);
        }
        return YES;
    }
    if (toWxid.length == 0 || [toWxid hasSuffix:@"@chatroom"]) {
        // 取不到目标或群聊就放行，宁可让指令发出也不能记错客户
        NSLog(@"[WeChatPoints] before-send: target wxid unknown or chatroom, let it pass");
        return NO;
    }

    @try {
        // 复用完整指令处理（记账 + 清输入 + 填通知 + 回执）
        BOOL handled = WXHandleCommand(content, myWxid, toWxid, YES);
        if (handled) {
            NSLog(@"[WeChatPoints] intercepted command before send -> %@", toWxid);
        }
        return handled;
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] before-send exception: %@, let it pass", e.reason);
        return NO;   // 异常一律放行，绝不阻塞微信正常发消息
    }
}

/// v0.13.0：在老板主动发消息时，从微信填好的 m_nsFromUsr 学到"我自己 wxid"。
/// 这是固定身份值（不是客户），不会串客户；持久化后重启仍有效。
static void WXLearnMyWxid(id wrap) {
    if (!wrap) return;
    NSString *f = WXStringValue(wrap, kWXFieldFrom);
    if (f.length == 0) return;
    @synchronized (kWXTweakStateLock) {
        if ([f isEqualToString:gMyWxidLearned]) return;
    }
    // v0.13.4：若 from 与收件人相同，说明拿到的不是"发件人"，不能拿来当自己身份
    NSString *to = WXStringValue(wrap, kWXFieldTo);
    if (to.length > 0 && [to isEqualToString:f]) return;
    @synchronized (kWXTweakStateLock) {
        gMyWxidLearned = [f copy];
    }
    [[NSUserDefaults standardUserDefaults] setObject:f forKey:@"WXP_MyWxid"];
    NSLog(@"[WeChatPoints] learned my wxid = %@", f);
}

// 单参数发送方法： - (void)SendMessage:(CMessageWrap *)wrap
static void WXSendHook1(id self, SEL _cmd, id wrap) {
    WXLearnMyWxid(wrap);
    if (WXProcessBeforeSend(wrap)) return;   // 拦截：不发送
    if (gOrigSend) ((void (*)(id, SEL, id))gOrigSend)(self, _cmd, wrap);
}

// 双参数发送方法： - (void)SendMessage:(id)a toUser:(id)b  （wrap 通常在第一个参数）
static void WXSendHook2(id self, SEL _cmd, id a1, id a2) {
    id wrap = WXStringValue(a1, kWXFieldContent).length > 0 ? a1 : a2;
    WXLearnMyWxid(wrap);
    if (WXProcessBeforeSend(wrap)) return;
    if (gOrigSend) ((void (*)(id, SEL, id, id))gOrigSend)(self, _cmd, a1, a2);
}

/// v0.13.5：纯判定——这条消息是不是"我自己发出的指令"（无副作用，不记账、不改输入框）。
/// 用途：让「发送前拦截」不再依赖发送 hook。
/// 之前 interceptBeforeSend 只在 WXSendHook1/2 里被读到，而发送 hook 未必挂得上
/// （CMessageMgr 上若没有 SendMessage: 系列，就只剩收消息 hook），
/// 结果后台开着「发送前拦截」其实完全没生效，客户仍会收到 # 原始指令。
/// 现在只要判定成立，就在收消息 hook 里直接不投递，效果等同于发送前拦截。
static BOOL WXIsOutgoingCommand(id wrap) {
    NSString *content = WXStringValue(wrap, kWXFieldContent);
    if (!WXIsCommandText(content)) return NO;
    NSString *from = WXStringValue(wrap, kWXFieldFrom);
    NSString *to   = WXStringValue(wrap, kWXFieldTo);
    NSString *my   = WXMyWxidForDirection();
    if (my.length == 0 || to.length == 0) return NO;      // 认不出自己或目标为空：保守放行
    if (![from isEqualToString:my]) return NO;            // 不是自己发的
    if ([to isEqualToString:my]) return NO;               // 自己发给自己
    if ([from hasSuffix:@"@chatroom"] || [to hasSuffix:@"@chatroom"]) return NO;
    return YES;
}

#pragma mark - Hook 函数（C 函数，签名与 Objective-C 方法 ABI 一致）

// 两参数版本： - (void)AsyncOnAddMsg:(id)a MsgWrap:(id)wrap
static void WXHook2(id self, SEL _cmd, id a1, id a2) {
    @try {
        if (WXIsCustomerSideCommand(a2)) {
            if (gOrig2_addMsg) ((void (*)(id, SEL, id, id))gOrig2_addMsg)(self, _cmd, a1, a2);
            return;
        }
        BOOL isCmd = WXProcessWrap(a2);
        if (isCmd) [WXPluginBridge didHandleCommand:WXStringValue(a2, kWXFieldContent)
                                        targetWxid:WXStringValue(a2, kWXFieldTo)];
        NSString *trim = [WXStringValue(a2, kWXFieldContent) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL dropCmd = isCmd && ([WXSettings shared].swallowCommand || WXFreightCommandKind(trim, WXSettings.shared));
        if (!dropCmd && [WXSettings shared].interceptBeforeSend && WXIsOutgoingCommand(a2)) {
            dropCmd = YES;
        }
        if (dropCmd) {
            NSLog(@"[WeChatPoints] swallowed command: %@", WXStringValue(a2, kWXFieldContent));
            return;
        }
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] WXHook2 exception: %@", e);
    }
    if (gOrig2_addMsg) ((void (*)(id, SEL, id, id))gOrig2_addMsg)(self, _cmd, a1, a2);
}

// 单参数版本： - (void)onAddMessage:(id)wrap
static void WXHook1(id self, SEL _cmd, id a1) {
    @try {
        if (WXIsCustomerSideCommand(a1)) {
            if (gOrig1_addMsg) ((void (*)(id, SEL, id))gOrig1_addMsg)(self, _cmd, a1);
            return;
        }
        BOOL isCmd = WXProcessWrap(a1);
        if (isCmd) [WXPluginBridge didHandleCommand:WXStringValue(a1, kWXFieldContent)
                                        targetWxid:WXStringValue(a1, kWXFieldTo)];
        NSString *trim = [WXStringValue(a1, kWXFieldContent) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL dropCmd = isCmd && ([WXSettings shared].swallowCommand || WXFreightCommandKind(trim, WXSettings.shared));
        if (!dropCmd && [WXSettings shared].interceptBeforeSend && WXIsOutgoingCommand(a1)) {
            dropCmd = YES;
        }
        if (dropCmd) {
            NSLog(@"[WeChatPoints] swallowed command: %@", WXStringValue(a1, kWXFieldContent));
            return;
        }
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] WXHook1 exception: %@", e);
    }
    if (gOrig1_addMsg) ((void (*)(id, SEL, id))gOrig1_addMsg)(self, _cmd, a1);
}

#pragma mark - 安装 hook

static BOOL TryHook2(Class cls, NSString *selName) {
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP orig = method_getImplementation(m);
    if (orig == (IMP)WXHook2) return NO;
    gOrig2_addMsg = orig;
    gOrig2_addMsgSEL = sel;
    method_setImplementation(m, (IMP)WXHook2);
    NSLog(@"[WeChatPoints] hooked 2-arg: %@", selName);
    return YES;
}

static BOOL TryHook1(Class cls, NSString *selName) {
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP orig = method_getImplementation(m);
    if (orig == (IMP)WXHook1) return NO;
    gOrig1_addMsg = orig;
    method_setImplementation(m, (IMP)WXHook1);
    NSLog(@"[WeChatPoints] hooked 1-arg: %@", selName);
    return YES;
}

static void WXInstallHooks(void) {
    if (gHooked) return;

    Class mgr = NSClassFromString(kWXMessageMgrClass);
    if (!mgr) {
        NSLog(@"[WeChatPoints] class %@ not found, retry later", kWXMessageMgrClass);
        return;
    }

    // 先试配置里指定的首选 selector，再依次尝试已知候选
    NSMutableArray *twoArg = [NSMutableArray arrayWithObjects:
                              kWXMessageHookSelector,
                              @"AddMsg:MsgWrap:",
                              @"AsyncOnAddMsg:MsgWrap:",
                              @"addMsg:msgWrap:",
                              nil];
    NSMutableArray *oneArg = [NSMutableArray arrayWithObjects:
                              @"onAddMessage:",
                              @"addMessage:",
                              nil];

    for (NSString *s in twoArg) {
        if (TryHook2(mgr, s)) { gHooked = YES; break; }
    }
    for (NSString *s in oneArg) {
        if (TryHook1(mgr, s)) { gHooked = YES; break; }
    }

    if (gHooked) {
        NSLog(@"[WeChatPoints] hooks installed OK");
    } else {
        NSLog(@"[WeChatPoints] NO hook attached. Use tools/probe.js to find selectors for your WeChat version.");
    }
}

static BOOL TryHookSend(Class cls, NSString *selName, BOOL twoArgs) {
    SEL sel = NSSelectorFromString(selName);
    // 已被收消息 hook 占用同一个选择器时不能再挂一次，否则会自调用死循环
    if (gOrig2_addMsgSEL && sel_isEqual(sel, gOrig2_addMsgSEL)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP orig = method_getImplementation(m);
    if (orig == (IMP)WXSendHook1 || orig == (IMP)WXSendHook2) return NO;
    gOrigSend = orig;
    gOrigSendSEL = sel;
    if (twoArgs) method_setImplementation(m, (IMP)WXSendHook2);
    else method_setImplementation(m, (IMP)WXSendHook1);
    NSLog(@"[WeChatPoints] hooked SEND method %@ on %@ (2args=%d)", selName, NSStringFromClass(cls), twoArgs);
    return YES;
}

static void WXInstallSendHooks(void) {
    if (gSendHooked) return;
    // 始终安装 hook；开关由 WXProcessBeforeSend 内部实时判断，后台切换可立即生效
    for (NSString *cn in kWXSendMgrClasses) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        // 先试单参数候选
        NSArray *one = @[@"SendMessage:", @"sendMessage:", @"sendTextMessage:"];
        for (NSString *s in one) {
            if (TryHookSend(c, s, NO)) { gSendHooked = YES; break; }
        }
        if (gSendHooked) break;
        // 再试双参数候选
        // v0.13.4：微信 8.x 真正的发送入口是 AddMsg:MsgWrap:，排到最前优先挂上
        NSArray *two = @[@"AddMsg:MsgWrap:", @"SendMessage:toUser:", @"sendMessage:toUser:",
                         @"sendMsg:toUser:"];
        for (NSString *s in two) {
            if (TryHookSend(c, s, YES)) { gSendHooked = YES; break; }
        }
        if (gSendHooked) break;
    }
    if (!gSendHooked) {
        NSLog(@"[WeChatPoints] NO send hook attached; fallback to add-msg swallow still active");
    }
}

/// v0.13.5：把本次启动的实际 hook 结果写进后台「操作日志」。
/// 以前「发送前拦截有没有用」只能靠猜（发送 hook 挂没挂上根本看不见），
/// 现在每次启动都留一条现场记录，出问题一看日志就知道是哪一环。
static void WXLogRuntimeDiag(void) {
    static BOOL logged = NO;
    if (logged) return;
    logged = YES;

    WXSettings *cfg = [WXSettings shared];
    NSString *recv;
    if (gOrig2_addMsgSEL) recv = NSStringFromSelector(gOrig2_addMsgSEL);
    else if (gOrig1_addMsg) recv = @"onAddMessage:(1参数)";
    else recv = @"未挂载";

    NSString *send = gOrigSendSEL ? NSStringFromSelector(gOrigSendSEL) : @"未挂载";
    NSString *my   = WXMyWxidForDirection();

    NSString *detail = [NSString stringWithFormat:
        @"v%@ · 收消息hook=%@ · 发送hook=%@ · 发送前拦截=%@（%@） · 本地吞掉=%@ · 我的wxid=%@",
        kWXPluginVersion, recv, send,
        cfg.interceptBeforeSend ? @"开" : @"关",
        gSendHooked ? @"走发送层" : @"走收消息层",
        cfg.swallowCommand ? @"开" : @"关",
        my.length > 0 ? my : @"未识别"];
    [[WXPointsStore sharedStore] appendOpLog:@"插件启动" detail:detail];
    // v0.14.0：同时留一份给后台「运行诊断」直接读，不用去翻操作日志
    [[NSUserDefaults standardUserDefaults] setObject:detail forKey:@"WXP_RuntimeDiag"];
    NSLog(@"[WeChatPoints] diag: %@", detail);
}

#pragma mark - 入口

__attribute__((constructor)) static void WXInit(void) {
    NSLog(@"[WeChatPoints] loaded v%@ (runtime swizzling, no substrate)", kWXPluginVersion);
    (void)[WXSettings shared];           // 预加载配置（含一次性迁移）
    (void)[WXPointsStore sharedStore];   // 预加载数据
    // H-2 收尾：延迟写盘（备注/标签/查询权限）重试一次后仍失败，弹窗提示老板检查存储。
    // 注意：主记账路径是同步写盘、失败直接在 WXCommitRecord 提示，不走这条通知。
    static id wxDelayedSaveFailedObserver = nil;
    if (!wxDelayedSaveFailedObserver) {
        wxDelayedSaveFailedObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:WXMemberDelayedSaveFailedNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            WXShowText(@"未能保存", @"备注/标签等修改未能写入账本（已重试一次），请检查手机存储空间后重试。");
        }];
    }
    WXStartRepurchaseModule();
    [WXRepurchaseRouter setBallTapHandler:^BOOL {
        UIViewController *top = [WXUIHelper topViewController];
        if (!top || top.presentedViewController || [top isKindOfClass:[UIAlertController class]]) return NO;
        NSString *wxid = [WXContactHelper accountForChatController:top];
        if (!wxid.length || [wxid hasSuffix:@"@chatroom"]) return NO;

        WXPointsStore *store = [WXPointsStore sharedStore];
        NSString *resolved = [store resolvedWxidForWxid:wxid] ?: wxid;
        NSString *name = [store aliasForWxid:resolved];
        if (!name.length) name = [WXContactHelper displayNameForWxid:resolved] ?: resolved;
        NSInteger meters = [store metersForWxid:resolved];
        NSInteger points = [store pointsForWxid:resolved];
        WXSettings *cfg = [WXSettings shared];
        NSDictionary *curLv = [cfg levelForMeters:meters];
        NSDictionary *nextLv = [cfg nextLevelForMeters:meters];
        NSString *lvName = curLv[@"name"] ?: @"普通会员";

        NSMutableString *msg = [NSMutableString stringWithFormat:@"当前积分 %ld · 累计采购 %ld 米", (long)points, (long)meters];
        if (nextLv) {
            NSInteger gap = MAX(0, [nextLv[@"min"] integerValue] - meters);
            if (gap > 0) {
                NSString *prefix = (gap <= 300) ? @"\n🔥 临门一脚：" : @"\n";
                [msg appendFormat:@"%@再拿 %ld 米即可升至「%@」", prefix, (long)gap, nextLv[@"name"] ?: @"下一等级"];
            }
        } else {
            [msg appendString:@"\n已达最高会员等级"];
        }

        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:[NSString stringWithFormat:@"%@ · %@", name, lvName]
                                                                       message:msg
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        NSString *pfx = cfg.prefix.length ? cfg.prefix : @"#";
        [sheet addAction:[UIAlertAction actionWithTitle:@"快捷记一笔（回填指令）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *guide = [NSString stringWithFormat:
                @"只输数字默认记下单，例如 120。\n"
                @"退货 ｜ %@退货50米\n"
                @"积分 ｜ %@积分100分 · %@扣积分20分\n"
                @"推荐 ｜ %@推荐2\n"
                @"兑换 ｜ %@兑换200\n"
                @"运费 ｜ %@运费补贴50 · %@运费查询",
                pfx, pfx, pfx, pfx, pfx, pfx, pfx];
            UIAlertController *ac = [WXMemberUI alertControllerWithTitle:[NSString stringWithFormat:@"给「%@」快捷记账", name]
                                                                        message:guide
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = [NSString stringWithFormat:@"输数字默认下单，或输 %@退货100 等指令", pfx];
                tf.keyboardType = UIKeyboardTypeDefault;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = @"可选备注，例如 雪纺白色（留空不填）";
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:@"回填到输入框" style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
                NSString *raw = [ac.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (raw.length == 0) return;
                NSString *noteStr = ac.textFields.count > 1
                    ? [ac.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                    : @"";
                NSString *baseCmd = nil;
                NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
                if ([raw rangeOfCharacterFromSet:nonDigits].location == NSNotFound && [raw integerValue] > 0) {
                    baseCmd = [NSString stringWithFormat:@"%@下单%ld米", pfx, (long)[raw integerValue]];
                } else {
                    if ([raw hasPrefix:@"＃"] && ![pfx isEqualToString:@"＃"]) {
                        raw = [pfx stringByAppendingString:[raw substringFromIndex:1]];
                    }
                    if ([raw hasPrefix:pfx] || [raw hasPrefix:@"#"]) {
                        baseCmd = raw;
                    } else {
                        baseCmd = [pfx stringByAppendingString:raw];
                    }
                }
                NSString *cmd = noteStr.length > 0
                    ? [NSString stringWithFormat:@"%@ %@", baseCmd, noteStr]
                    : baseCmd;
                [WXInputHelper fillInputWithText:cmd];
            }]];
            dispatch_async(dispatch_get_main_queue(), ^{
                [top presentViewController:ac animated:NO completion:nil];
            });
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"查看客户详情与流水" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            WXMemberCustomerVC *vc = [[WXMemberCustomerVC alloc] initWithWxid:resolved];
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            nav.modalPresentationStyle = UIModalPresentationPageSheet;
            __weak UINavigationController *weakNav = nav;
            vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
                [UIAction actionWithTitle:@"关闭" image:nil identifier:nil handler:^(__kindof UIAction *action) {
                    [weakNav dismissViewControllerAnimated:YES completion:nil];
                }]];
            [top presentViewController:nav animated:YES completion:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"打开今日待跟进" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXRepurchaseRouter openFollowUpFrom:top];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        if (sheet.popoverPresentationController) {
            sheet.popoverPresentationController.sourceView = top.view;
            sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMidY(top.view.bounds), 1, 1);
        }
        [top presentViewController:sheet animated:YES completion:nil];
        return YES;
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:WXMemberCustomerDidMergeNotification
        object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            WXReconcileRepurchaseCustomerAliases(note.userInfo);
        }];
    dispatch_async(dispatch_get_main_queue(), ^{
        WXReconcileRepurchaseCustomerAliases([[WXPointsStore sharedStore] mergedCustomerAliases]);
    });
    WXInstallHooks();
    WXInstallSendHooks();
    WXInstallInputHook();                    // 输入即处理（方案C，主方案）
    WXObserveFreightInput();
    [WXPluginRegister registerIfPossible]; // 注册进「我」→「插件」列表（框架存在时）

    // 设置关闭后若用户新开启了「输入即处理」，无需重启微信即热安装输入 hook
    extern NSString * const kWXSettingsPanelDidClose;
    [[NSNotificationCenter defaultCenter]
     addObserverForName:kWXSettingsPanelDidClose
                 object:nil
                  queue:[NSOperationQueue mainQueue]
             usingBlock:^(NSNotification *note) {
                 WXInstallInputHook();
             }];

    // 自动定时双向同步 + 自动定时全量校对重推（仅在前台静默运行，绝不弹窗打扰）
    static BOOL sAutoSyncRunning = NO;
    void (^runScheduledAutoSync)(void) = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            WXSyncService *sync = [WXSyncService sharedService];
            if (![sync hasRepKey] || sAutoSyncRunning) return;
            WXSettings *s = [WXSettings shared];
            NSTimeInterval nowTs = [[NSDate date] timeIntervalSince1970];
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            // 1. 低频自动全量校对重推
            if (s.autoResyncIntervalHours > 0) {
                NSTimeInterval lastResync = [ud doubleForKey:@"WXP_LastAutoResyncAt"];
                if (nowTs - lastResync >= (NSTimeInterval)s.autoResyncIntervalHours * 3600.0) {
                    sAutoSyncRunning = YES;
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                        NSArray *events = [[WXPointsStore sharedStore] allSyncEvents];
                        [sync resyncAllEvents:events completion:^(NSDictionary *res, NSError *err) {
                            if (!err) [ud setDouble:[[NSDate date] timeIntervalSince1970] forKey:@"WXP_LastAutoResyncAt"];
                            [sync pullCloudEventsIfNeededWithMinInterval:5.0 completion:^(NSDictionary *pRes, NSError *pErr) {
                                dispatch_async(dispatch_get_main_queue(), ^{ sAutoSyncRunning = NO; });
                            }];
                        }];
                    });
                    return;
                }
            }
            // 2. 高频轻量自动双向同步
            if (s.autoSyncIntervalMinutes > 0) {
                NSTimeInterval lastBi = [ud doubleForKey:@"WXP_LastAutoBiSyncAt"];
                NSTimeInterval minGap = MAX(60.0, (NSTimeInterval)s.autoSyncIntervalMinutes * 60.0);
                if (nowTs - lastBi >= minGap) {
                    sAutoSyncRunning = YES;
                    [sync bidirectionalSyncWithCompletion:^(NSDictionary *res, NSError *err) {
                        if (!err) [ud setDouble:[[NSDate date] timeIntervalSince1970] forKey:@"WXP_LastAutoBiSyncAt"];
                        dispatch_async(dispatch_get_main_queue(), ^{ sAutoSyncRunning = NO; });
                    }];
                }
            }
        });
    };

    [[NSNotificationCenter defaultCenter]
     addObserverForName:UIApplicationDidBecomeActiveNotification
                 object:nil
                  queue:[NSOperationQueue mainQueue]
             usingBlock:^(NSNotification *note) {
                 runScheduledAutoSync();
             }];

    // 前台运行期间每 60 秒轻量检查一次是否到达设定周期（退到后台不执行）
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:60.0 repeats:YES block:^(NSTimer *timer) {
            if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
                runScheduledAutoSync();
            }
        }];
    });

    // 微信启动完成后重试：此时微信内部类都已加载
    [[NSNotificationCenter defaultCenter]
     addObserverForName:UIApplicationDidFinishLaunchingNotification
                 object:nil
                  queue:[NSOperationQueue mainQueue]
             usingBlock:^(NSNotification *note) {
                 WXInstallHooks();
                 WXInstallSendHooks();
                 WXInstallInputHook();
                 [WXPluginRegister registerIfPossible];
             }];

    // 兜底：若通知已错过或框架单例尚未创建，延迟再试（各函数内部幂等）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       WXInstallHooks();
                       WXInstallSendHooks();
                       WXInstallInputHook();
                       [WXPluginRegister registerIfPossible];
                   });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       // 此时微信内部类都已加载，再补一次 hook 并记录真实结果
                       WXInstallHooks();
                       WXInstallSendHooks();
                       WXInstallInputHook();
                       [WXPluginRegister registerIfPossible];
                       WXLogRuntimeDiag();
                   });
}
