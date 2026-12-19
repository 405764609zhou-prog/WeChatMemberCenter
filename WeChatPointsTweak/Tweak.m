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
#import <Photos/Photos.h>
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
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXOrderTabView.h"
#import "WXOrderCoordinator.h"
#import "WXOrderSheetVCs.h"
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
    NSString *activeCustomer = [WXContactHelper accountForChatController:visible];
    BOOL confirmed = activeCustomer.length && [activeCustomer isEqualToString:wxid];
    BOOL canApply = draft.length && confirmed;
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
                [WXSettings.shared prepareNoticeLinkForCustomer:customer enabled:!testMode && WXSettings.shared.autoFillNotice && [kind isEqualToString:WXMemberPurchaseKind] completion:^{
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
                }];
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
                CGFloat inset = WXUIAdaptivePageInset(hostWin.bounds.size.width);
                WXAddressPasteBanner *banner = [WXAddressPasteBanner new];
                banner.translatesAutoresizingMaskIntoConstraints = NO;
                banner.tag = 90581;
                banner.backgroundColor = UIColor.clearColor;

                WXUILiquidGlassView *glass = [[WXUILiquidGlassView alloc] initWithCornerRadius:20.0 circular:NO];
                glass.translatesAutoresizingMaskIntoConstraints = NO;
                [banner addSubview:glass];
                UIView *glassContent = [glass glassContentView];

                UILabel *lbl = WXUILabel(hasSavedArea
                    ? @"已记账 · 若换了新地址，复制后点「粘贴更新」"
                    : @"已记账 · 复制客户地址后点「粘贴并生成通知」",
                    UIFontTextStyleFootnote, UIColor.labelColor);
                lbl.font = WXUIFont(13.5, UIFontWeightSemibold);
                banner.titleLabel = lbl;

                UIButton *pasteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
                pasteBtn.backgroundColor = WXUIDeepGreen();
                [pasteBtn setTitle:(hasSavedArea ? @"粘贴更新地址" : @"粘贴地址并生成通知") forState:UIControlStateNormal];
                [pasteBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
                pasteBtn.titleLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
                pasteBtn.layer.cornerCurve = kCACornerCurveContinuous;
                pasteBtn.layer.cornerRadius = 12.0;
                [pasteBtn.heightAnchor constraintGreaterThanOrEqualToConstant:44.0].active = YES;
                [pasteBtn addTarget:banner action:@selector(handlePaste) forControlEvents:UIControlEventTouchUpInside];

                UIButton *skipBtn = [UIButton buttonWithType:UIButtonTypeSystem];
                skipBtn.backgroundColor = WXUIAccentSurface();
                [skipBtn setTitle:(hasSavedArea ? @"关闭" : @"跳过") forState:UIControlStateNormal];
                [skipBtn setTitleColor:WXUIAccent() forState:UIControlStateNormal];
                skipBtn.titleLabel.font = WXUIFont(14.0, UIFontWeightSemibold);
                skipBtn.layer.cornerCurve = kCACornerCurveContinuous;
                skipBtn.layer.cornerRadius = 12.0;
                [skipBtn.widthAnchor constraintEqualToConstant:76.0].active = YES;
                [skipBtn.heightAnchor constraintGreaterThanOrEqualToConstant:44.0].active = YES;
                [skipBtn addTarget:banner action:@selector(handleSkip) forControlEvents:UIControlEventTouchUpInside];

                UIStackView *btnRow = WXUIStack(@[pasteBtn, skipBtn], UILayoutConstraintAxisHorizontal, 10.0);
                UIStackView *bCol = WXUIStack(@[lbl, btnRow], UILayoutConstraintAxisVertical, 10.0);
                bCol.translatesAutoresizingMaskIntoConstraints = NO;
                [glassContent addSubview:bCol];
                [NSLayoutConstraint activateConstraints:@[
                    [glass.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor],
                    [glass.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor],
                    [glass.topAnchor constraintEqualToAnchor:banner.topAnchor],
                    [glass.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor],
                    [bCol.leadingAnchor constraintEqualToAnchor:glassContent.leadingAnchor constant:14.0],
                    [bCol.trailingAnchor constraintEqualToAnchor:glassContent.trailingAnchor constant:-14.0],
                    [bCol.topAnchor constraintEqualToAnchor:glassContent.topAnchor constant:12.0],
                    [bCol.bottomAnchor constraintEqualToAnchor:glassContent.bottomAnchor constant:-12.0],
                ]];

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
                [NSLayoutConstraint activateConstraints:@[
                    [banner.leadingAnchor constraintEqualToAnchor:hostWin.safeAreaLayoutGuide.leadingAnchor constant:inset],
                    [banner.trailingAnchor constraintEqualToAnchor:hostWin.safeAreaLayoutGuide.trailingAnchor constant:-inset],
                    [banner.topAnchor constraintEqualToAnchor:hostWin.safeAreaLayoutGuide.topAnchor constant:8.0],
                ]];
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
        if (settings.testMode) {
            [composer replaceWithText:@"" inController:presenter allowEmpty:NO];
            WXShowText(@"测试预览（未写入）", text);
            return;
        }
        NSString *operation = NSUUID.UUID.UUIDString;
        WXPointsStore *ledger = WXPointsStore.sharedStore;
        NSString *customer = [ledger resolvedWxidForWxid:wxid] ?: wxid;
        BOOL isDebit = [kind isEqualToString:@"debit"];
        NSString *detail = [NSString stringWithFormat:@"客户：%@\n指令：%@\n金额：%@ 元",
            [ledger aliasForWxid:customer], text, [WXFreightStore amountFromCents:cents]];
        WXUIConfirmModalVC *confirm = [WXUIConfirmModalVC confirmWithTitle:@"确认运费操作"
            message:detail
            confirmTitle:@"确认记账"
            cancelTitle:@"取消"
            destructive:isDebit
            onConfirm:^{
                NSDate *now = NSDate.date;
                NSDate *until = isDebit ? nil : [WXFreightStore defaultExpirationFromDate:now];
                NSString *currentCustomer = [ledger resolvedWxidForWxid:wxid] ?: wxid;
                if (![currentCustomer isEqualToString:customer]) { WXShowText(@"运费补贴", @"客户档案已变化，请重新操作。"); return; }
                NSDictionary *result = [freight apply:kind cents:cents customer:customer expiresAt:until source:@"command"
                    note:nil operation:operation batch:nil at:now];
                if (result[@"error"]) { WXShowText(@"运费补贴", result[@"error"]); return; }
                NSString *draft = [settings freightNoticeForEntry:result[@"entry"] customer:customer];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (settings.autoFillNotice && draft.length) {
                        WXFinishRecordNotice(wxid, text, draft, nil, @"运费通知草稿", composer, 2);
                    } else {
                        [composer replaceWithText:@"" inController:[WXUIHelper topViewController] allowEmpty:NO];
                        UIViewController *top = [WXUIHelper topViewController];
                        [top presentViewController:[WXUIHelper copyAlertWithTitle:@"运费通知草稿" message:draft
                            copyText:draft copyButtonTitle:@"复制通知"] animated:YES completion:nil];
                    }
                });
            }];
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

    // 仅老板发出的完整指令可重建通知，不经过记账入口。
    if ([trim isEqualToString:[cfg fullCommand:@"通知"]]) {
        if (!toWxid.length || [toWxid hasSuffix:@"@chatroom"] || [fromWxid isEqual:toWxid]) return YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![WXContactHelper isChatForWxid:toWxid controller:WXUIHelper.topViewController]) return;
            NSString *draft = [cfg purchaseNoticeForCustomer:toWxid orderID:nil];
            if (!draft.length) WXShowText(@"暂不能生成通知", @"没有可用的拿货记录。");
            else WXFinishRecordNotice(toWxid, content, draft, nil, @"重新生成客户通知", nil, 2);
        });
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
    if ([trim isEqualToString:[cfg fullCommand:@"通知"]]) return YES;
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
    // 取消输入停顿 0.9 秒抢弹确认框（输 #运费补贴500 停顿一秒易误弹 50 且清空输入框）；
    // 运费指令改由「发送前拦截」或单聊半屏抽屉触发，清晰不打断。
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


#pragma mark - 单聊透明毛玻璃浮层抽屉（Liquid Glass 风格 · 半透聊天背景 · 顺手抵扣运费 · 贴地址 · 键盘避让）

static UIView *WXGlassInnerCard(UIView *content, CGFloat inset) {
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [WXMemberUI translucentGlassCardBackground];
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 0.6;
    card.layer.borderColor = [WXMemberUI translucentGlassBorderColor].CGColor;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-inset],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:inset],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-inset],
    ]];
    return card;
}

static NSString *WXClipRegexFirst(NSString *text, NSString *pattern) {
    if (!text.length) return @"";
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!m || m.numberOfRanges < 2) return @"";
    return [[text substringWithRange:[m rangeAtIndex:1]]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSDictionary<NSString *, NSString *> *WXParseClipboardShippingFields(NSString *rawText) {
    NSString *clean = [[rawText stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (!clean.length || clean.length > 3000) return nil;
    NSString *recipient = WXClipRegexFirst(clean, @"(?:收货人|收件人|联系人|姓名)[：:\\s]*([^\\s，,；;\\n]+)");
    NSString *phone = WXClipRegexFirst(clean, @"(?<![0-9])(1[3-9][0-9]{9})(?![0-9])");
    NSString *addr = WXClipRegexFirst(clean, @"(?:收货地址|收件地址|详细地址|地址)[：:\\s]*([^\\n]+)");

    NSCharacterSet *trimSet = [NSCharacterSet characterSetWithCharactersInString:@" \r\n\t，,；;：:"];
    if (!addr.length) addr = clean;
    if (phone.length && (!recipient.length || [addr isEqualToString:clean])) {
        NSRange pr = [clean rangeOfString:phone];
        if (pr.location != NSNotFound) {
            NSString *before = [[clean substringToIndex:pr.location] stringByTrimmingCharactersInSet:trimSet];
            NSString *after = [[clean substringFromIndex:NSMaxRange(pr)] stringByTrimmingCharactersInSet:trimSet];
            if (!recipient.length && after.length >= 2 && after.length <= 6 &&
                ![WXPointsStore shippingProvinceFromAddress:after].length) {
                recipient = after;
                if (before.length > 0 && [addr isEqualToString:clean]) addr = before;
            } else if (!recipient.length && before.length >= 2 && before.length <= 6 &&
                       ![WXPointsStore shippingProvinceFromAddress:before].length && after.length > 4) {
                recipient = before;
                if ([addr isEqualToString:clean]) addr = after;
            }
        }
    }
    NSString *prov = [WXPointsStore shippingProvinceFromAddress:addr] ?: @"";
    if (!prov.length) prov = [WXPointsStore shippingProvinceFromAddress:clean] ?: @"";
    NSString *city = [WXPointsStore cityFromAddress:addr] ?: @"";
    if (!city.length) city = [WXPointsStore cityFromAddress:clean] ?: @"";
    if (!prov.length && !phone.length) return nil;

    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    fields[@"address"] = addr;
    if (recipient.length) fields[@"recipient"] = recipient;
    if (phone.length) fields[@"phone"] = phone;
    if (prov.length) fields[@"province"] = prov;
    if (city.length) fields[@"city"] = city;
    return [fields copy];
}

static BOOL WXCanSilentlySaveToPhotos(void) {
    if (@available(iOS 14.0, *)) {
        PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
        return status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited;
    }
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatus];
    return status == PHAuthorizationStatusAuthorized;
}

static NSString *WXRenderOneStepShortNotice(NSString *resolvedCustomer, NSDictionary *order, BOOL testMode) {
    WXSettings *cfg = [WXSettings shared];
    if (!cfg.autoFillNotice || !resolvedCustomer.length || ![order isKindOfClass:NSDictionary.class]) return nil;
    NSInteger meters = [order[@"default_points"] integerValue];
    NSInteger points = [order[@"points_awarded"] integerValue];
    if (meters <= 0 && points <= 0) return nil;
    NSString *note = [order[@"remark"] isKindOfClass:NSString.class] ? order[@"remark"] : @"";
    // 100% 复用原纯文字短通知模板，绝不附带货款/实付金额汇总
    return testMode
        ? [cfg previewNoticeForWxid:resolvedCustomer delta:points meters:meters note:note isAdd:YES]
        : [cfg renderNoticeForWxid:resolvedCustomer delta:points meters:meters note:note isAdd:YES];
}

static BOOL WXFillOneStepChatInputOnly(NSString *lockedChatWxid, NSString *resolvedCustomer, NSString *notice) {
    if (!notice.length) return NO;
    UIViewController *visible = [WXUIHelper topViewController];
    NSString *activeChat = [WXContactHelper accountForChatController:visible];
    if (!activeChat.length) return NO;
    NSString *target = resolvedCustomer.length ? resolvedCustomer : (lockedChatWxid ?: @"");
    if (!target.length || ![WXOrderCoordinator customer:target matchesLockedChat:activeChat]) return NO;
    // 仅写入微信聊天输入框，绝不写入 UIPasteboard，避免与单据图剪贴板冲突
    WXNoticeComposerContext *composer = [WXNoticeComposerContext captureInController:visible command:nil allowEmpty:YES];
    return [composer replaceWithText:notice inController:visible allowEmpty:YES];
}

static NSString *WXOneStepOrderToast(BOOL filled, BOOL copiedImage, BOOL savedToAlbum, BOOL textFallbackOnly, BOOL testMode) {
    if (testMode) {
        if (filled && copiedImage) return @"测试预览（未写入）· 通知已填入输入框，单据图已复制";
        if (copiedImage) return @"测试预览（未写入）· 单据图已复制";
        if (filled) return @"测试预览（未写入）· 通知已填入输入框";
        return @"测试预览（未写入）";
    }
    if (textFallbackOnly) {
        return filled ? @"下单成功 · 通知已填入输入框，核对文字已复制" : @"下单成功 · 核对文字已复制";
    }
    if (filled && copiedImage && savedToAlbum) return @"下单成功 · 通知已填入输入框，单据图已复制并存相册";
    if (filled && copiedImage) return @"下单成功 · 通知已填入输入框，单据图已复制";
    if (copiedImage && savedToAlbum) return @"下单成功 · 单据图已复制并存相册";
    if (copiedImage) return @"下单成功 · 单据图已复制";
    if (filled) return @"下单成功 · 通知已填入输入框";
    return @"下单成功";
}

static NSDictionary *WXDeliverSalesSlip(NSDictionary *confirmedOrder,
                                                      NSArray<NSData *> *pagePNGs,
                                                      NSArray<UIImage *> *pageImages,
                                                      BOOL textFallbackOnly,
                                                      BOOL testMode) {
    BOOL copiedImage = NO;
    BOOL savedToAlbum = NO;
    // 通道 2：剪贴板只放单据图片（极长单文字兜底时放核对文字），有权限时静默异步存相册
    if (textFallbackOnly) {
        NSString *fallbackText = [WXOrderEngine confirmationTextForOrder:confirmedOrder ?: @{}
            customerName:confirmedOrder[@"customer_name"] ?: @"" params:[WXOrderStore parameters]];
        if (fallbackText.length) UIPasteboard.generalPasteboard.string = fallbackText;
    } else if (pagePNGs.count > 0) {
        NSMutableArray<NSDictionary<NSString *, id> *> *pbItems = [NSMutableArray arrayWithCapacity:pagePNGs.count];
        for (NSData *png in pagePNGs) {
            if ([png isKindOfClass:NSData.class] && png.length > 0) [pbItems addObject:@{@"public.png": png}];
        }
        if (pbItems.count > 0) {
            UIPasteboard.generalPasteboard.items = pbItems;
            copiedImage = YES;
        }
        if (!testMode && pageImages.count > 0 && WXCanSilentlySaveToPhotos()) {
            NSArray<UIImage *> *imagesToSave = [pageImages copy];
            savedToAlbum = YES;
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                for (UIImage *img in imagesToSave) {
                    if ([img isKindOfClass:UIImage.class]) {
                        [PHAssetChangeRequest creationRequestForAssetFromImage:img];
                    }
                }
            } completionHandler:^(BOOL success, NSError *error) {
                if (!success && error) {
                    NSLog(@"[WeChatPoints] silent photo album save skipped: %@", error.localizedDescription);
                }
            }];
        }
    }

    return @{@"copiedImage":@(copiedImage), @"savedToAlbum":@(savedToAlbum)};
}

static NSDictionary *WXDeliverOneStepOrderChannelsNow(NSString *lockedChatWxid,
                                                      NSString *resolvedCustomer,
                                                      NSDictionary *confirmedOrder,
                                                      NSDictionary *slip,
                                                      BOOL textFallbackOnly,
                                                      BOOL testMode) {
    BOOL copiedImage = [slip[@"copiedImage"] boolValue];
    BOOL savedToAlbum = [slip[@"savedToAlbum"] boolValue];
    // 通道 1：100% 原版纯文字短通知仅直填聊天输入框（绝不写剪贴板）
    NSString *notice = WXRenderOneStepShortNotice(resolvedCustomer, confirmedOrder, testMode);
    BOOL filled = WXFillOneStepChatInputOnly(lockedChatWxid, resolvedCustomer, notice);
    NSString *toast = WXOneStepOrderToast(filled, copiedImage, savedToAlbum, textFallbackOnly, testMode);
    return @{
        @"notice": notice ?: @"",
        @"filled": @(filled),
        @"copiedImage": @(copiedImage),
        @"savedToAlbum": @(savedToAlbum),
        @"toast": toast ?: @"下单成功"
    };
}

static void WXDeliverOneStepOrderChannels(NSString *lockedChatWxid,
                                          NSString *resolvedCustomer,
                                          NSDictionary *confirmedOrder,
                                          NSArray<NSData *> *pagePNGs,
                                          NSArray<UIImage *> *pageImages,
                                          BOOL textFallbackOnly,
                                          BOOL testMode,
                                          NSUInteger inputRetries) {
    NSDictionary *slip = WXDeliverSalesSlip(confirmedOrder, pagePNGs, pageImages, textFallbackOnly, testMode);
    [WXSettings.shared prepareNoticeLinkForCustomer:resolvedCustomer enabled:!testMode && WXSettings.shared.autoFillNotice completion:^{
        NSDictionary *outcome = WXDeliverOneStepOrderChannelsNow(lockedChatWxid, resolvedCustomer, confirmedOrder,
            slip, textFallbackOnly, testMode);
        NSString *notice = outcome[@"notice"];
        BOOL filled = [outcome[@"filled"] boolValue];
        BOOL copiedImage = [outcome[@"copiedImage"] boolValue];
        BOOL savedToAlbum = [outcome[@"savedToAlbum"] boolValue];
        NSString *toast = outcome[@"toast"];
        if (notice.length && !filled && inputRetries > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                BOOL retryFilled = WXFillOneStepChatInputOnly(lockedChatWxid, resolvedCustomer, notice);
                NSString *finalToast = WXOneStepOrderToast(retryFilled, copiedImage, savedToAlbum, textFallbackOnly, testMode);
                [WXMemberUI showToast:finalToast];
            });
            return;
        }
        [WXMemberUI showToast:toast];
    }];
}

@interface WXChatQuickDrawerVC : UIViewController <UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *rawWxid;
@property (nonatomic, copy) NSString *lockedChatWxid;
@property (nonatomic, assign) BOOL openedFromCustomerManagement;
@property (nonatomic, copy) NSString *resolvedWxid;
@property (nonatomic, copy) NSString *customerName;
@property (nonatomic, weak) UIViewController *chatPresenter;
@property (nonatomic, assign) NSInteger availableFreightCents;
@property (nonatomic, strong) WXOrderTabView *orderTab;
@property (nonatomic, strong) UIView *legacyForm;
@property (nonatomic, strong) UIButton *recentReturns;
@property (nonatomic, strong) WXUIBentoMetricView *orderPointsMetric;
@property (nonatomic, strong) WXUIBentoMetricView *orderMetersMetric;
@property (nonatomic, strong) WXUIBentoMetricView *orderFreightMetric;
@property (nonatomic, strong) UILabel *orderDebtLabel;
@property (nonatomic, strong) UIView *dragHeaderZoneView;
@property (nonatomic, strong) UIView *assetCardView;
@property (nonatomic, assign) CGFloat assetCardSavedHeight;
@property (nonatomic, strong) UIView *fixedHeaderView;
@property (nonatomic, strong) UIView *fixedFooterView;
@property (nonatomic, strong) WXUILiquidGlassView *glassSheet;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) NSLayoutConstraint *sheetBottomConstraint;
@property (nonatomic, strong) UIStackView *quickFooter;
@property (nonatomic, strong) id keyboardObserver;
@property (nonatomic, strong) id keyboardHideObserver;
@property (nonatomic, strong) UISegmentedControl *actionSegment;   // 0 下单, 1 退货, 2 运费, 3 调积分
@property (nonatomic, strong) UISegmentedControl *subModeSegment;  // 运费: 增加/扣除; 积分: 增加/扣除/兑换
@property (nonatomic, strong) UILabel *inputCaptionLabel;
@property (nonatomic, strong) UITextField *valueField;
@property (nonatomic, strong) UIView *chipHolder;
@property (nonatomic, strong) NSArray<UIButton *> *activeChipButtons;
@property (nonatomic, strong) UIView *deductFreightBox;
@property (nonatomic, strong) UISwitch *deductFreightSwitch;
@property (nonatomic, strong) UITextField *deductFreightField;
@property (nonatomic, strong) UIView *deductFreightInputRow;
@property (nonatomic, strong) UIView *dateRow;
@property (nonatomic, strong) UIDatePicker *returnDatePicker;
@property (nonatomic, strong) UITextField *noteField;
@property (nonatomic, strong) UIButton *submitBtn;
@property (nonatomic, assign) BOOL submitting;
+ (NSDictionary *)deliverOneStepOrderForSmoke:(NSDictionary *)order
                                   lockedChat:(NSString *)chat
                             resolvedCustomer:(NSString *)customer
                                     pagePNGs:(NSArray<NSData *> *)pagePNGs
                                   pageImages:(NSArray<UIImage *> *)pageImages
                             textFallbackOnly:(BOOL)textFallbackOnly;
@end

@implementation WXChatQuickDrawerVC

+ (NSDictionary *)deliverOneStepOrderForSmoke:(NSDictionary *)order
                                   lockedChat:(NSString *)chat
                             resolvedCustomer:(NSString *)customer
                                     pagePNGs:(NSArray<NSData *> *)pagePNGs
                                   pageImages:(NSArray<UIImage *> *)pageImages
                             textFallbackOnly:(BOOL)textFallbackOnly {
    return WXDeliverOneStepOrderChannelsNow(chat, customer, order,
        WXDeliverSalesSlip(order, pagePNGs, pageImages, textFallbackOnly, WXSettings.shared.testMode),
        textFallbackOnly, WXSettings.shared.testMode);
}

- (void)dealloc {
    if (_keyboardObserver) [NSNotificationCenter.defaultCenter removeObserver:_keyboardObserver];
    if (_keyboardHideObserver) [NSNotificationCenter.defaultCenter removeObserver:_keyboardHideObserver];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.20];

    UIControl *backdrop = [UIControl new];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [backdrop addTarget:self action:@selector(dismissDrawer) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:backdrop];

    self.glassSheet = [[WXUILiquidGlassView alloc] initWithCornerRadius:26.0 circular:NO];
    self.glassSheet.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.glassSheet];
    UIView *sheetContent = [self.glassSheet glassContentView];

    UIView *dragHeaderZone = [UIView new];
    dragHeaderZone.translatesAutoresizingMaskIntoConstraints = NO;
    self.dragHeaderZoneView = dragHeaderZone;
    [sheetContent addSubview:dragHeaderZone];
    UIPanGestureRecognizer *dismissPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onSheetPan:)];
    [dragHeaderZone addGestureRecognizer:dismissPan];

    UIView *handle = [UIView new];
    handle.translatesAutoresizingMaskIntoConstraints = NO;
    handle.backgroundColor = [UIColor.secondaryLabelColor colorWithAlphaComponent:0.35];
    handle.layer.cornerRadius = 2.5;
    [dragHeaderZone addSubview:handle];

    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *cfg = [WXSettings shared];
    NSInteger meters = [store metersForWxid:self.resolvedWxid];
    NSInteger points = [store pointsForWxid:self.resolvedWxid];
    NSDictionary *curLv = [cfg levelForMeters:meters];
    NSDictionary *nextLv = [cfg nextLevelForMeters:meters];
    NSString *lvName = curLv[@"name"] ?: @"普通会员";
    NSDictionary *freightAcc = [[WXFreightStore shared] readOnlySummaryForCustomer:self.resolvedWxid at:NSDate.date];
    NSInteger freightCents = [freightAcc[@"balance"] integerValue];
    self.availableFreightCents = freightCents;
    NSString *freightExp = [WXFreightStore expirationSummaryForAccount:freightAcc];

    NSString *initial = WXUIFirstCharacter(self.customerName, @"客");
    UILabel *avatar = [UILabel new];
    avatar.translatesAutoresizingMaskIntoConstraints = NO;
    avatar.text = initial;
    avatar.textAlignment = NSTextAlignmentCenter;
    avatar.font = WXUIFont(16.5, UIFontWeightBold);
    avatar.textColor = WXUIAccent();
    avatar.backgroundColor = WXUIAccentSurface();
    avatar.layer.cornerRadius = 19.0;
    avatar.clipsToBounds = YES;
    [avatar.widthAnchor constraintEqualToConstant:38.0].active = YES;
    [avatar.heightAnchor constraintEqualToConstant:38.0].active = YES;

    UILabel *nameLbl = WXUILabel(self.customerName, UIFontTextStyleHeadline, UIColor.labelColor);
    nameLbl.font = WXUIFont(16.0, UIFontWeightBold);
    nameLbl.numberOfLines = 1;
    nameLbl.lineBreakMode = NSLineBreakByTruncatingTail;

    UIView *lvPill = WXUIStatusPill(lvName, nil, WXUIAccent(), WXUIAccentSurface(), nil, nil);
    NSString *subText = nil;
    UIColor *subColor = UIColor.secondaryLabelColor;
    if (nextLv) {
        NSInteger gap = MAX(0, [nextLv[@"min"] integerValue] - meters);
        if (gap > 0 && gap <= 300) {
            subText = [NSString stringWithFormat:@"🔥 差 %ld 米升「%@」", (long)gap, nextLv[@"name"] ?: @"下一级"];
            subColor = WXUIWarningColor();
        } else {
            subText = [NSString stringWithFormat:@"差 %ld 米升「%@」", (long)gap, nextLv[@"name"] ?: @"下一级"];
        }
    } else {
        subText = [NSString stringWithFormat:@"最高等级 · 运费%@", freightExp];
    }
    UILabel *subLbl = WXUILabel(subText, UIFontTextStyleCaption1, subColor);
    subLbl.font = WXUIFont(11.5, UIFontWeightMedium);
    subLbl.numberOfLines = 1;
    subLbl.lineBreakMode = NSLineBreakByTruncatingTail;
    [subLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *metaRow = WXUIStack(@[lvPill, subLbl], UILayoutConstraintAxisHorizontal, 6.0);
    metaRow.alignment = UIStackViewAlignmentCenter;

    UIStackView *titleCol = WXUIStack(@[nameLbl, metaRow], UILayoutConstraintAxisVertical, 3.0);
    [titleCol setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [titleCol setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    WXUIGlassButton *closeBtn = [WXUIGlassButton circleButtonWithSymbol:@"xmark" accessibilityLabel:@"关闭"
                                                                 target:self action:@selector(dismissDrawer)];
    UIStackView *header = WXUIStack(@[avatar, titleCol, closeBtn], UILayoutConstraintAxisHorizontal, 10.0);
    header.alignment = UIStackViewAlignmentCenter;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [dragHeaderZone addSubview:header];

    WXUIBentoMetricView *mMeters = [[WXUIBentoMetricView alloc] initWithTitle:@"累计采购" symbol:@"shippingbox.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *mPoints = [[WXUIBentoMetricView alloc] initWithTitle:@"可用积分" symbol:@"star.fill" tint:WXUIHonor()];
    WXUIBentoMetricView *mFreight = [[WXUIBentoMetricView alloc] initWithTitle:@"运费余额" symbol:@"truck.box.fill" tint:WXUIBlueColor()];
    [mMeters setValue:[NSNumberFormatter localizedStringFromNumber:@(meters) numberStyle:NSNumberFormatterDecimalStyle] ?: @"0"
                 unit:@"米" accentColor:UIColor.labelColor fontSize:18.5];
    [mPoints setValue:[NSNumberFormatter localizedStringFromNumber:@(MAX(0, points)) numberStyle:NSNumberFormatterDecimalStyle] ?: @"0"
                 unit:@"分" accentColor:UIColor.labelColor fontSize:18.5];
    self.orderPointsMetric = mPoints;
    self.orderPointsMetric.accessibilityIdentifier = @"sales-order-available-points";
    self.orderMetersMetric = mMeters;
    self.orderFreightMetric = mFreight;
    self.orderDebtLabel = WXUILabel(@"", UIFontTextStyleCaption1, WXUIDangerColor());
    self.orderDebtLabel.numberOfLines = 0;
    self.orderDebtLabel.accessibilityIdentifier = @"sales-order-debt";
    [self updateOrderDebt:points];
    [mFreight setValue:[NSString stringWithFormat:@"¥%@", [WXFreightStore amountFromCents:freightCents]]
                  unit:@"" accentColor:(freightCents > 0 ? WXUIAccent() : UIColor.labelColor) fontSize:18.5];
    WXUIBentoGridCard *assetCard = [[WXUIBentoGridCard alloc] initWithMetrics:@[mMeters, mPoints, mFreight] title:nil];
    assetCard.backgroundColor = [WXMemberUI translucentGlassCardBackground];
    assetCard.layer.cornerRadius = 18.0;
    assetCard.layer.borderWidth = 0.6;
    assetCard.layer.borderColor = [WXMemberUI translucentGlassBorderColor].CGColor;
    self.assetCardView = assetCard;

    self.actionSegment = [WXMemberUI styledSegmentedControlWithItems:@[@"下单", @"退货", @"运费", @"调积分"]];
    self.actionSegment.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.14];
    self.actionSegment.selectedSegmentIndex = 0;
    [self.actionSegment addTarget:self action:@selector(actionSegmentChanged) forControlEvents:UIControlEventValueChanged];

    self.subModeSegment = [WXMemberUI styledSegmentedControlWithItems:@[@"增加补贴", @"扣除补贴"]];
    self.subModeSegment.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.14];
    self.subModeSegment.selectedSegmentIndex = 0;
    self.subModeSegment.hidden = YES;
    [self.subModeSegment addTarget:self action:@selector(subModeSegmentChanged) forControlEvents:UIControlEventValueChanged];

    self.inputCaptionLabel = WXUILabel(@"本次采购米数", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    self.inputCaptionLabel.font = WXUIFont(13.0, UIFontWeightSemibold);

    self.valueField = [WXMemberUI styledTextFieldWithPlaceholder:@"输入数值"];
    self.valueField.backgroundColor = [WXMemberUI translucentGlassCardBackground];
    self.valueField.layer.borderWidth = 0.5;
    self.valueField.layer.borderColor = WXUISeparator().CGColor;
    self.valueField.keyboardType = UIKeyboardTypeNumberPad;
    self.valueField.font = WXUIMonospacedFont(23.0, UIFontWeightBold);
    self.valueField.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self.view action:@selector(endEditing:)];
    [self.valueField addTarget:self action:@selector(valueFieldDidEdit) forControlEvents:UIControlEventEditingChanged];

    self.chipHolder = [UIView new];
    self.chipHolder.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *dfLbl = WXUILabel([NSString stringWithFormat:@"顺手抵扣运费（可用 ¥%@）", [WXFreightStore amountFromCents:freightCents]],
                               UIFontTextStyleFootnote, UIColor.labelColor);
    dfLbl.font = WXUIFont(13.5, UIFontWeightMedium);
    self.deductFreightSwitch = [UISwitch new];
    self.deductFreightSwitch.onTintColor = WXUIAccent();
    [self.deductFreightSwitch addTarget:self action:@selector(deductFreightSwitchChanged) forControlEvents:UIControlEventValueChanged];
    UIStackView *dfHead = WXUIStack(@[dfLbl, self.deductFreightSwitch], UILayoutConstraintAxisHorizontal, 8.0);
    dfHead.alignment = UIStackViewAlignmentCenter;

    self.deductFreightField = [WXMemberUI styledTextFieldWithPlaceholder:[NSString stringWithFormat:@"抵扣金额（最多 ¥%@）", [WXFreightStore amountFromCents:freightCents]]];
    self.deductFreightField.backgroundColor = [WXMemberUI translucentGlassCardBackground];
    self.deductFreightField.layer.borderWidth = 0.5;
    self.deductFreightField.layer.borderColor = WXUISeparator().CGColor;
    self.deductFreightField.keyboardType = UIKeyboardTypeDecimalPad;
    self.deductFreightField.font = WXUIMonospacedFont(16.0, UIFontWeightSemibold);
    self.deductFreightField.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self.view action:@selector(endEditing:)];

    UIButton *fillAllFreightBtn = [WXMemberUI quickChipButtonWithTitle:@"全抵" selected:YES];
    [fillAllFreightBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [fillAllFreightBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [fillAllFreightBtn addTarget:self action:@selector(fillAllFreightTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *dfInputRow = WXUIStack(@[self.deductFreightField, fillAllFreightBtn], UILayoutConstraintAxisHorizontal, 8.0);
    dfInputRow.alignment = UIStackViewAlignmentCenter;
    self.deductFreightInputRow = dfInputRow;
    self.deductFreightInputRow.hidden = YES;

    self.deductFreightBox = WXUIStack(@[dfHead, dfInputRow], UILayoutConstraintAxisVertical, 8.0);
    self.deductFreightBox.hidden = (freightCents <= 0);

    self.returnDatePicker = [UIDatePicker new];
    self.returnDatePicker.datePickerMode = UIDatePickerModeDate;
    self.returnDatePicker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    self.returnDatePicker.maximumDate = NSDate.date;
    self.returnDatePicker.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    UILabel *dateLbl = WXUILabel(@"退货日期（跨周补录可选）", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    UIStackView *dRow = WXUIStack(@[dateLbl, self.returnDatePicker], UILayoutConstraintAxisHorizontal, 8.0);
    dRow.alignment = UIStackViewAlignmentCenter;
    self.dateRow = dRow;
    self.dateRow.hidden = YES;

    self.noteField = [WXMemberUI styledTextFieldWithPlaceholder:@"备注（选填，如：雪纺白色）"];
    self.noteField.backgroundColor = [WXMemberUI translucentGlassCardBackground];
    self.noteField.layer.borderWidth = 0.5;
    self.noteField.layer.borderColor = WXUISeparator().CGColor;
    self.noteField.returnKeyType = UIReturnKeyDone;
    self.noteField.inputAccessoryView = [WXMemberUI keyboardDoneToolbarWithTarget:self.view action:@selector(endEditing:)];

    UIView *legacyCard = WXGlassInnerCard(WXUIStack(@[
        self.subModeSegment,
        self.inputCaptionLabel,
        self.valueField,
        self.chipHolder,
        self.deductFreightBox,
        self.dateRow,
        self.noteField
    ], UILayoutConstraintAxisVertical, 9.0), 13.0);
    UIView *legacyWrap = [UIView new];
    legacyWrap.clipsToBounds = YES;
    legacyCard.translatesAutoresizingMaskIntoConstraints = NO;
    [legacyWrap addSubview:legacyCard];
    NSLayoutConstraint *legacyBottom = [legacyCard.bottomAnchor constraintEqualToAnchor:legacyWrap.bottomAnchor];
    legacyBottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [legacyCard.leadingAnchor constraintEqualToAnchor:legacyWrap.leadingAnchor],
        [legacyCard.trailingAnchor constraintEqualToAnchor:legacyWrap.trailingAnchor],
        [legacyCard.topAnchor constraintEqualToAnchor:legacyWrap.topAnchor],
        legacyBottom,
    ]];
    self.legacyForm = legacyWrap;

    self.submitBtn = WXUIAction(@"确认下单并填入通知", @"checkmark.circle.fill", YES);
    [self.submitBtn addTarget:self action:@selector(submitAction) forControlEvents:UIControlEventTouchUpInside];

    UIButton *(^makeGlassPillBtn)(NSString *, NSString *, SEL) = ^UIButton *(NSString *title, NSString *sym, SEL sel) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        [b setImage:WXUISymbol(sym, 12.5, UIImageSymbolWeightMedium) forState:UIControlStateNormal];
        b.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 3);
        b.tintColor = WXUIAccent();
        [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        b.titleLabel.font = WXUIFont(12.0, UIFontWeightSemibold);
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.78;
        b.backgroundColor = [WXMemberUI translucentGlassCardBackground];
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.layer.cornerRadius = 15.0;
        b.layer.borderWidth = 0.6;
        b.layer.borderColor = [WXMemberUI translucentGlassBorderColor].CGColor;
        b.contentEdgeInsets = UIEdgeInsetsMake(6, 5, 6, 5);
        [b.heightAnchor constraintGreaterThanOrEqualToConstant:34.0].active = YES;
        [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    UIButton *btnProfile = makeGlassPillBtn(@"档案", @"person.text.rectangle", @selector(openProfile));
    UIButton *btnAddr    = makeGlassPillBtn(@"贴地址", @"doc.on.clipboard", @selector(quickPasteShippingAddress));
    UIButton *btnLink    = makeGlassPillBtn(@"专链", @"link", @selector(openMemberLink));
    UIButton *btnFollow  = makeGlassPillBtn(@"跟进", @"calendar.badge.clock", @selector(openFollowUp));
    UIStackView *footerBtns = WXUIStack(@[btnProfile, btnAddr, btnLink, btnFollow], UILayoutConstraintAxisHorizontal, 6.0);
    footerBtns.distribution = UIStackViewDistributionFillEqually;
    self.quickFooter = footerBtns;

    self.scrollView = [UIScrollView new];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.showsVerticalScrollIndicator = NO;
    self.orderTab = [[WXOrderTabView alloc] initWithHost:self customer:self.resolvedWxid name:self.customerName];
    __weak typeof(self) drawer = self;
    self.orderTab.lockedChatWxid = self.lockedChatWxid;
    self.orderTab.requiresLockedChat = !self.openedFromCustomerManagement;
    self.orderTab.ordersChanged = ^{ [drawer refreshOrderMetrics]; };
    self.orderTab.onOrderConfirmed = ^(NSDictionary *confirmedOrder,
                                       NSArray<NSData *> *pagePNGs,
                                       NSArray<UIImage *> *pageImages,
                                       BOOL textFallbackOnly) {
        WXChatQuickDrawerVC *strongDrawer = drawer;
        if (!strongDrawer) return;
        NSString *chatWxid = [strongDrawer.lockedChatWxid copy];
        NSString *resolved = [strongDrawer.resolvedWxid copy];
        BOOL testMode = WXSettings.shared.testMode;
        [strongDrawer dismissViewControllerAnimated:NO completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                WXDeliverOneStepOrderChannels(chatWxid, resolved, confirmedOrder, pagePNGs, pageImages, textFallbackOnly, testMode, 1);
            });
        }];
    };
    self.recentReturns = WXUIAction(@"选择近期订单退货（推荐）", @"arrow.uturn.backward", NO);
    [self.recentReturns addTarget:self action:@selector(showRecentOrderReturns) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *fixedHeader = WXUIStack(@[assetCard,self.orderDebtLabel,self.actionSegment], UILayoutConstraintAxisVertical, 4);
    fixedHeader.accessibilityIdentifier = @"sales-drawer-fixed-header";
    fixedHeader.translatesAutoresizingMaskIntoConstraints = NO;
    self.fixedHeaderView = fixedHeader;
    UIStackView *fixedFooter = WXUIStack(@[self.orderTab.footerView,self.submitBtn,footerBtns], UILayoutConstraintAxisVertical, 4);
    fixedFooter.accessibilityIdentifier = @"sales-drawer-fixed-footer";
    fixedFooter.translatesAutoresizingMaskIntoConstraints = NO;
    self.fixedFooterView = fixedFooter;
    self.scrollView.accessibilityIdentifier = @"sales-drawer-form-scroll";
    [sheetContent addSubview:fixedHeader];
    [sheetContent addSubview:fixedFooter];
    UIStackView *body = WXUIStack(@[self.orderTab,self.recentReturns,self.legacyForm], UILayoutConstraintAxisVertical, 6);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:body];
    [sheetContent addSubview:self.scrollView];

    NSLayoutConstraint *sheetHeight = [self.glassSheet.heightAnchor constraintEqualToAnchor:self.view.heightAnchor multiplier:0.85];
    sheetHeight.priority = UILayoutPriorityDefaultHigh;
    self.sheetBottomConstraint = [self.glassSheet.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-4];
    self.keyboardObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillChangeFrameNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [drawer adjustOrderKeyboard:note]; }];
    self.keyboardHideObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [drawer adjustOrderKeyboard:note]; }];
    UITapGestureRecognizer *endTyping = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(endOrderTyping)];
    endTyping.cancelsTouchesInView = NO;
    endTyping.delegate = self;
    [sheetContent addGestureRecognizer:endTyping];

    NSLayoutConstraint *minScrollHeight = [self.scrollView.heightAnchor constraintGreaterThanOrEqualToConstant:120.0];
    minScrollHeight.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.glassSheet.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:10.0],
        [self.glassSheet.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-10.0],
        self.sheetBottomConstraint,
        [self.glassSheet.topAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4],
        sheetHeight,

        [dragHeaderZone.leadingAnchor constraintEqualToAnchor:sheetContent.leadingAnchor],
        [dragHeaderZone.trailingAnchor constraintEqualToAnchor:sheetContent.trailingAnchor],
        [dragHeaderZone.topAnchor constraintEqualToAnchor:sheetContent.topAnchor],

        [handle.topAnchor constraintEqualToAnchor:dragHeaderZone.topAnchor constant:6.0],
        [handle.centerXAnchor constraintEqualToAnchor:dragHeaderZone.centerXAnchor],
        [handle.widthAnchor constraintEqualToConstant:38.0],
        [handle.heightAnchor constraintEqualToConstant:5.0],

        [header.leadingAnchor constraintEqualToAnchor:dragHeaderZone.leadingAnchor constant:14.0],
        [header.trailingAnchor constraintEqualToAnchor:dragHeaderZone.trailingAnchor constant:-10.0],
        [header.topAnchor constraintEqualToAnchor:handle.bottomAnchor constant:6.0],
        [header.bottomAnchor constraintEqualToAnchor:dragHeaderZone.bottomAnchor constant:-6.0],

        [self.scrollView.leadingAnchor constraintEqualToAnchor:sheetContent.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:sheetContent.trailingAnchor],
        [fixedHeader.topAnchor constraintEqualToAnchor:dragHeaderZone.bottomAnchor constant:2],
        [fixedHeader.leadingAnchor constraintEqualToAnchor:sheetContent.leadingAnchor constant:14],
        [fixedHeader.trailingAnchor constraintEqualToAnchor:sheetContent.trailingAnchor constant:-14],
        [fixedFooter.leadingAnchor constraintEqualToAnchor:sheetContent.leadingAnchor constant:14],
        [fixedFooter.trailingAnchor constraintEqualToAnchor:sheetContent.trailingAnchor constant:-14],
        [fixedFooter.bottomAnchor constraintEqualToAnchor:sheetContent.bottomAnchor constant:-6],
        [self.scrollView.topAnchor constraintEqualToAnchor:fixedHeader.bottomAnchor constant:3],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:fixedFooter.topAnchor constant:-3],
        minScrollHeight,

        [body.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor constant:14.0],
        [body.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor constant:-14.0],
        [body.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:2.0],
        [body.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:-6.0],
        [body.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor constant:-28.0],
    ]];

    [self actionSegmentChanged];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.glassSheet.transform = CGAffineTransformMakeTranslation(0, 420.0);
    [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.28)
                          delay:0 usingSpringWithDamping:0.88 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.glassSheet.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)onSheetPan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.view];
    if (g.state == UIGestureRecognizerStateChanged) {
        if (t.y > 0) self.glassSheet.transform = CGAffineTransformMakeTranslation(0, t.y);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (t.y > 85.0 || [g velocityInView:self.view].y > 550.0) {
            [self dismissDrawer];
        } else {
            [UIView animateWithDuration:0.22 animations:^{ self.glassSheet.transform = CGAffineTransformIdentity; }];
        }
    }
}

- (void)dismissDrawer {
    [self.view endEditing:YES];
    [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.20) animations:^{
        self.glassSheet.transform = CGAffineTransformMakeTranslation(0, 460.0);
        self.view.backgroundColor = UIColor.clearColor;
    } completion:^(BOOL finished) {
        [self dismissViewControllerAnimated:NO completion:nil];
    }];
}

- (void)deductFreightSwitchChanged {
    self.deductFreightInputRow.hidden = !self.deductFreightSwitch.on;
    if (self.deductFreightSwitch.on && !self.deductFreightField.text.length && self.availableFreightCents > 0) {
        self.deductFreightField.text = [WXFreightStore amountFromCents:self.availableFreightCents];
    }
}

- (void)fillAllFreightTapped {
    if (self.availableFreightCents > 0) {
        self.deductFreightField.text = [WXFreightStore amountFromCents:self.availableFreightCents];
    }
}

- (void)updateChipHighlightForValue:(NSString *)val {
    for (UIButton *chip in self.activeChipButtons) {
        BOOL sel = (val.length > 0 && [chip.accessibilityHint isEqualToString:val]);
        chip.backgroundColor = sel ? WXUIAccentSurface() : WXUISecondarySurface();
        [chip setTitleColor:(sel ? WXUIAccent() : UIColor.labelColor) forState:UIControlStateNormal];
        chip.layer.borderWidth = sel ? 1.0 : 0.0;
        chip.layer.borderColor = sel ? [WXUIAccent() colorWithAlphaComponent:0.50].CGColor : nil;
    }
}

- (void)valueFieldDidEdit {
    NSString *v = [self.valueField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    [self updateChipHighlightForValue:v];
}

- (void)installChips:(NSArray<NSString *> *)labels values:(NSArray<NSString *> *)vals {
    for (UIView *v in [self.chipHolder.subviews copy]) [v removeFromSuperview];
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.alwaysBounceHorizontal = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *row = WXUIStack(@[], UILayoutConstraintAxisHorizontal, 8.0);
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:row];
    NSMutableArray<UIButton *> *btns = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < labels.count; i++) {
        NSString *val = (i < vals.count) ? vals[i] : @"";
        UIButton *chip = [WXMemberUI quickChipButtonWithTitle:labels[i] selected:NO];
        chip.accessibilityHint = val;
        [chip addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakSelf.valueField.text = val;
            [weakSelf updateChipHighlightForValue:val];
        }] forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:chip];
        [btns addObject:chip];
    }
    self.activeChipButtons = btns;
    [self.chipHolder addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:36.0],
        [scroll.leadingAnchor constraintEqualToAnchor:self.chipHolder.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.chipHolder.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.chipHolder.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.chipHolder.bottomAnchor],
    ]];
}

- (void)subModeSegmentChanged {
    NSInteger idx = self.actionSegment.selectedSegmentIndex;
    NSInteger sub = self.subModeSegment.selectedSegmentIndex;
    if (idx == 2) {
        BOOL debit = (sub == 1);
        self.submitBtn.backgroundColor = debit ? WXUIDangerColor() : WXUIDeepGreen();
        [self.submitBtn setTitle:(debit ? @"确认扣除运费并填入通知" : @"确认发放运费并填入通知") forState:UIControlStateNormal];
    } else if (idx == 3) {
        if (sub == 0) {
            self.submitBtn.backgroundColor = WXUIDeepGreen();
            [self.submitBtn setTitle:@"确认加积分并填入通知" forState:UIControlStateNormal];
        } else if (sub == 1) {
            self.submitBtn.backgroundColor = WXUIDangerColor();
            [self.submitBtn setTitle:@"确认扣积分并填入通知" forState:UIControlStateNormal];
        } else {
            self.submitBtn.backgroundColor = WXUIWarningColor();
            [self.submitBtn setTitle:@"确认礼品兑换并填入通知" forState:UIControlStateNormal];
        }
    }
}

- (void)endOrderTyping { [self.view endEditing:YES]; }

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    for (UIView *view = touch.view; view; view = view.superview)
        if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UITextView.class]) return NO;
    return YES;
}

- (void)adjustOrderKeyboard:(NSNotification *)note {
    UIWindow *window = self.viewIfLoaded.window;
    if (!window || self.presentedViewController) return;
    BOOL hiding = [note.name isEqual:UIKeyboardWillHideNotification];
    CGRect frame = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]
        fromCoordinateSpace:window.screen.coordinateSpace];
    CGFloat available = CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom;
    CGFloat overlap = hiding ? 0 : MAX(0,available - CGRectGetMinY(frame));
    self.quickFooter.hidden = !hiding && overlap > 0;
    if (!self.assetCardView.hidden && CGRectGetHeight(self.assetCardView.bounds) > 1.0) {
        self.assetCardSavedHeight = CGRectGetHeight(self.assetCardView.bounds);
    }
    CGFloat fullHeaderH = CGRectGetHeight(self.fixedHeaderView.bounds) +
        (self.assetCardView.hidden ? self.assetCardSavedHeight : 0.0);
    CGFloat fullChromeH = CGRectGetHeight(self.dragHeaderZoneView.bounds) + fullHeaderH +
        CGRectGetHeight(self.fixedFooterView.bounds) + 28.0;
    CGFloat usableAboveKB = MAX(0, CGRectGetMinY(frame) - self.view.safeAreaInsets.top - 8.0);
    BOOL tightViewport = !hiding && overlap > 0 && (usableAboveKB - fullChromeH < 120.0);
    self.assetCardView.hidden = tightViewport;
    CGFloat effectiveChrome = MAX(180.0, fullChromeH - (tightViewport ? self.assetCardSavedHeight : 0.0));
    CGFloat maxLift = MAX(0, available - self.view.safeAreaInsets.top - (effectiveChrome + 120.0));
    self.sheetBottomConstraint.constant = -4 - MIN(overlap, maxLift);
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions options = ([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16) |
        UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:duration delay:0 options:options animations:^{
        [self.view layoutIfNeeded];
        CGRect viewport = [self.scrollView convertRect:self.scrollView.bounds toView:self.view];
        CGFloat inset = hiding ? 0 : MAX(0, CGRectGetMaxY(viewport) - CGRectGetMinY(frame) + 16);
        self.scrollView.contentInset = UIEdgeInsetsMake(0,0,inset,0);
        self.scrollView.scrollIndicatorInsets = self.scrollView.contentInset;
        [self.orderTab revealFocusedField];
    } completion:nil];
}

- (void)updateOrderDebt:(NSInteger)points {
    self.orderDebtLabel.hidden = points >= 0;
    if (points < 0) self.orderDebtLabel.text = WXOrderPointsDebtText(points);
}

- (void)refreshOrderMetrics {
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSInteger points = [store pointsForWxid:self.resolvedWxid];
    NSInteger meters = [store metersForWxid:self.resolvedWxid];
    self.availableFreightCents = [[WXFreightStore.shared readOnlySummaryForCustomer:self.resolvedWxid at:NSDate.date][@"balance"] integerValue];
    [self.orderPointsMetric setValue:[NSNumberFormatter localizedStringFromNumber:@(MAX(0,points)) numberStyle:NSNumberFormatterDecimalStyle]
        unit:@"分" accentColor:UIColor.labelColor fontSize:18.5];
    [self.orderMetersMetric setValue:[NSNumberFormatter localizedStringFromNumber:@(meters) numberStyle:NSNumberFormatterDecimalStyle]
        unit:@"米" accentColor:UIColor.labelColor fontSize:18.5];
    [self.orderFreightMetric setValue:[NSString stringWithFormat:@"¥%@",[WXFreightStore amountFromCents:self.availableFreightCents]]
        unit:@"" accentColor:self.availableFreightCents ? WXUIAccent() : UIColor.labelColor fontSize:18.5];
    [self updateOrderDebt:points];
}

- (void)showRecentOrderReturns {
    [self.view endEditing:YES];
    __weak typeof(self) weakSelf = self;
    [WXOrderSheetVCs presentReturnsForCustomer:self.resolvedWxid from:self changed:^{ [weakSelf refreshOrderMetrics]; }];
}

- (void)actionSegmentChanged {
    NSInteger idx = self.actionSegment.selectedSegmentIndex;
    self.orderTab.hidden = idx != 0;
    self.orderTab.footerView.hidden = idx != 0;
    self.legacyForm.hidden = idx == 0;
    self.submitBtn.hidden = idx == 0;
    self.recentReturns.hidden = idx != 1;
    if (idx == 0) { [self.orderTab refreshFreight]; }
    self.valueField.text = @"";
    self.dateRow.hidden = (idx != 1);
    self.deductFreightBox.hidden = YES;
    if (idx != 0) {
        self.deductFreightSwitch.on = NO;
        self.deductFreightInputRow.hidden = YES;
    }

    if (idx == 0) {
        self.subModeSegment.hidden = YES;
        for (UIView *v in [self.chipHolder.subviews copy]) [v removeFromSuperview];
        self.activeChipButtons = @[];
    } else if (idx == 1) {
        self.subModeSegment.hidden = YES;
        self.inputCaptionLabel.text = @"本次退货米数（同步扣减积分）";
        self.valueField.placeholder = @"输入退货米数";
        self.valueField.keyboardType = UIKeyboardTypeNumberPad;
        self.submitBtn.backgroundColor = WXUIDangerColor();
        [self.submitBtn setTitle:@"确认退货并填入通知" forState:UIControlStateNormal];
        [self installChips:@[@"10米", @"20米", @"50米", @"100米", @"200米"]
                    values:@[@"10", @"20", @"50", @"100", @"200"]];
    } else if (idx == 2) {
        self.subModeSegment.hidden = NO;
        [self.subModeSegment removeAllSegments];
        [self.subModeSegment insertSegmentWithTitle:@"增加补贴" atIndex:0 animated:NO];
        [self.subModeSegment insertSegmentWithTitle:@"扣除补贴" atIndex:1 animated:NO];
        self.subModeSegment.selectedSegmentIndex = 0;
        self.inputCaptionLabel.text = @"运费补贴金额（元）";
        self.valueField.placeholder = @"输入金额，例如 50";
        self.valueField.keyboardType = UIKeyboardTypeDecimalPad;
        [self installChips:@[@"¥10", @"¥20", @"¥50", @"¥100", @"¥200"]
                    values:@[@"10", @"20", @"50", @"100", @"200"]];
        [self subModeSegmentChanged];
    } else {
        self.subModeSegment.hidden = NO;
        [self.subModeSegment removeAllSegments];
        [self.subModeSegment insertSegmentWithTitle:@"加积分" atIndex:0 animated:NO];
        [self.subModeSegment insertSegmentWithTitle:@"扣积分" atIndex:1 animated:NO];
        [self.subModeSegment insertSegmentWithTitle:@"礼品兑换" atIndex:2 animated:NO];
        self.subModeSegment.selectedSegmentIndex = 0;
        self.inputCaptionLabel.text = @"积分变动数值";
        self.valueField.placeholder = @"输入积分数";
        self.valueField.keyboardType = UIKeyboardTypeNumberPad;
        [self installChips:@[@"50分", @"100分", @"200分", @"500分", @"1000分"]
                    values:@[@"50", @"100", @"200", @"500", @"1000"]];
        [self subModeSegmentChanged];
    }
    [self.valueField reloadInputViews];
}

- (void)showTip:(NSString *)title msg:(NSString *)msg {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)commitLedgerRecordDelta:(NSInteger)delta meters:(NSInteger)meters kind:(NSString *)kind
                           note:(NSString *)note effectiveDate:(NSDate *)effectiveDate
                freightDebitCents:(NSInteger)freightDebitCents testMode:(BOOL)testMode {
    WXSettings *cfg = [WXSettings shared];
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSError *err = nil;
    BOOL combined = freightDebitCents > 0 && [kind isEqualToString:WXMemberPurchaseKind];
    NSDictionary *freightEntry = !testMode && combined ? [store addOrderMeters:meters freightDebitCents:freightDebitCents
        forWxid:self.resolvedWxid note:note error:&err] : nil;
    BOOL saved = testMode || (combined ? freightEntry != nil : [store addDelta:delta meters:meters forWxid:self.resolvedWxid
                                        note:note raw:@"quick_drawer" kind:kind
                               effectiveDate:effectiveDate referralCount:0 referralRate:0 error:&err]);
    if (!saved) {
        self.submitting = NO;
        [self showTip:@"未能保存" msg:(err.localizedDescription ?: @"请检查客户余额或采购记录。")];
        return;
    }

    NSString *freightSuffix = nil;
    if (freightEntry) {
        NSInteger afterCents = [freightEntry[@"after"] integerValue];
        freightSuffix = [NSString stringWithFormat:@"\n本次运费抵扣：%@ 元（运费余额：%@ 元）",
            [WXFreightStore amountFromCents:freightDebitCents], [WXFreightStore amountFromCents:afterCents]];
    }
    [WXSettings.shared prepareNoticeLinkForCustomer:self.resolvedWxid enabled:!testMode && WXSettings.shared.autoFillNotice && [kind isEqualToString:WXMemberPurchaseKind] completion:^{
        self.submitting = NO;

        NSString *draft = nil;
        if (cfg.autoFillNotice) {
            if ([kind isEqualToString:WXMemberPurchaseKind]) {
                draft = testMode
                    ? [cfg previewNoticeForWxid:self.resolvedWxid delta:delta meters:meters note:note isAdd:YES]
                    : [cfg renderNoticeForWxid:self.resolvedWxid delta:delta meters:meters note:note isAdd:YES];
            } else {
                draft = [cfg memberNoticeForKind:kind customer:self.resolvedWxid delta:delta meters:meters
                                         preview:testMode referralCount:0 referralRate:0];
            }
            if (draft.length && freightSuffix.length) {
                draft = [draft stringByAppendingString:freightSuffix];
            }
        }
        NSString *receipt = (cfg.showReceipt || !cfg.autoFillNotice)
            ? WXReceiptText(self.resolvedWxid, delta, meters, note, testMode) : nil;
        NSString *receiptTitle = testMode ? @"测试预览（未写入）" : @"已记账";
        NSString *chatWxid = [self.rawWxid copy];
        [self dismissViewControllerAnimated:NO completion:^{
            WXFinishRecordNotice(chatWxid, nil, draft, receipt, receiptTitle, nil, 2);
        }];
    }];
}

- (void)submitAction {
    if (self.submitting) return;
    [self.view endEditing:YES];
    NSInteger idx = self.actionSegment.selectedSegmentIndex;
    NSString *valStr = [self.valueField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *note = [self.noteField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    WXSettings *cfg = [WXSettings shared];
    BOOL testMode = cfg.testMode;

    if (idx == 2) {
        NSInteger cents = [WXFreightStore centsFromAmount:valStr];
        if (cents <= 0) { [self showTip:@"金额无效" msg:@"请输入大于零的运费金额，最多两位小数。"]; return; }
        BOOL debit = (self.subModeSegment.selectedSegmentIndex == 1);
        NSString *kind = debit ? @"debit" : @"grant";
        if (testMode) {
            [self showTip:@"测试模式（未写入）" msg:[NSString stringWithFormat:@"%@ ¥%@", debit ? @"扣除运费" : @"发放运费", [WXFreightStore amountFromCents:cents]]];
            return;
        }
        self.submitting = YES;
        NSDate *now = NSDate.date;
        NSDate *until = debit ? nil : [WXFreightStore defaultExpirationFromDate:now];
        NSDictionary *res = [[WXFreightStore shared] apply:kind cents:cents customer:self.resolvedWxid
                                                 expiresAt:until source:@"quick_drawer" note:note
                                                 operation:NSUUID.UUID.UUIDString batch:nil at:now];
        self.submitting = NO;
        if (res[@"error"]) { [self showTip:@"操作未完成" msg:res[@"error"]]; return; }
        NSString *draft = [cfg freightNoticeForEntry:res[@"entry"] customer:self.resolvedWxid];
        NSString *chatWxid = [self.rawWxid copy];
        [self dismissViewControllerAnimated:NO completion:^{
            if (cfg.autoFillNotice) WXFinishRecordNotice(chatWxid, nil, draft, nil, @"运费已更新", nil, 2);
            else if (draft.length) {
                [UIPasteboard generalPasteboard].string = draft;
                [WXMemberUI showToast:@"运费已更新，通知已复制到剪贴板"];
            }
        }];
        return;
    }

    NSInteger num = WXMemberParseDrawerAmount(valStr);
    if (!num) {
        [self showTip:@"数值无效" msg:@"单笔米数或积分必须在 1 到 100,000 之间。"];
        return;
    }

    NSInteger freightDebitCents = 0;
    if (idx == 0 && self.deductFreightSwitch.on) {
        freightDebitCents = [WXFreightStore centsFromAmount:self.deductFreightField.text ?: @""];
        if (freightDebitCents <= 0 || freightDebitCents > self.availableFreightCents) {
            [self showTip:@"抵扣金额无效" msg:[NSString stringWithFormat:@"请输入 0.01 到 %@ 元之间的抵扣金额。",
                [WXFreightStore amountFromCents:self.availableFreightCents]]];
            return;
        }
    }

    NSInteger delta = 0, meters = 0;
    NSString *kind = WXMemberPurchaseKind;
    NSDate *effectiveDate = nil;
    if (idx == 0) {
        delta = num; meters = num; kind = WXMemberPurchaseKind;
    } else if (idx == 1) {
        delta = -num; meters = -num; kind = WXMemberReturnKind;
        NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        cal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        if (![cal isDateInToday:self.returnDatePicker.date]) {
            effectiveDate = self.returnDatePicker.date;
        }
    } else {
        NSInteger sub = self.subModeSegment.selectedSegmentIndex;
        if (sub == 0) { delta = num; kind = WXMemberCreditKind; }
        else if (sub == 1) { delta = -num; kind = WXMemberDebitKind; }
        else { delta = -num; kind = WXMemberRedemptionKind; }
    }

    self.submitting = YES;
    if (!testMode && WXIsDuplicateRecord(self.resolvedWxid, delta, meters, kind, effectiveDate)) {
        __weak typeof(self) weakSelf = self;
        WXUIConfirmModalVC *dup = [WXUIConfirmModalVC confirmWithTitle:@"重复记账提醒"
            message:[NSString stringWithFormat:@"客户：%@\n说明：短时间内已记过相同数值（积分 %+ld / 米数 %+ld），确定继续入账？",
                     self.customerName ?: @"客户", (long)delta, (long)meters]
            confirmTitle:@"确认继续"
            cancelTitle:@"取消"
            destructive:YES
            onConfirm:^{
                [weakSelf commitLedgerRecordDelta:delta meters:meters kind:kind note:note effectiveDate:effectiveDate
                                freightDebitCents:freightDebitCents testMode:NO];
            }];
        self.submitting = NO;
        [self presentViewController:dup animated:YES completion:nil];
        return;
    }
    [self commitLedgerRecordDelta:delta meters:meters kind:kind note:note effectiveDate:effectiveDate
                freightDebitCents:freightDebitCents testMode:testMode];
}

- (void)quickPasteShippingAddress {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    NSDictionary<NSString *, NSString *> *fields = WXParseClipboardShippingFields(clip);
    if (!fields.count) {
        [self showTip:@"未识别到收货地址" msg:@"请先在微信聊天里长按复制客户发来的地址/手机号，再点「贴地址」。"];
        return;
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    if ([store updateShipping:fields forWxid:self.resolvedWxid]) {
        NSString *summary = [NSString stringWithFormat:@"已更新地址：%@%@",
            fields[@"province"] ?: @"", fields[@"city"] ?: (fields[@"recipient"] ?: @"")];
        [WXMemberUI showToast:summary];
    } else {
        [self showTip:@"保存失败" msg:@"请确认该客户已建档，或稍后重试。"];
    }
}

- (void)openProfile {
    UIViewController *presenter = self.chatPresenter ?: [WXUIHelper topViewController];
    if ([presenter isKindOfClass:[WXMemberCustomerVC class]]) {
        [self dismissDrawer];
        return;
    }
    NSString *wxid = self.resolvedWxid;
    [self dismissViewControllerAnimated:NO completion:^{
        WXMemberCustomerVC *vc = [[WXMemberCustomerVC alloc] initWithWxid:wxid];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        __weak UINavigationController *weakNav = nav;
        vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
            [UIAction actionWithTitle:@"关闭" image:nil identifier:nil handler:^(__kindof UIAction *action) {
                [weakNav dismissViewControllerAnimated:YES completion:nil];
            }]];
        [presenter presentViewController:nav animated:YES completion:nil];
    }];
}

- (void)openMemberLink {
    UIViewController *presenter = self.chatPresenter ?: [WXUIHelper topViewController];
    NSString *wxid = self.resolvedWxid;
    [self dismissViewControllerAnimated:NO completion:^{
        [WXUIHelper presentMemberLinkPopupForWxid:wxid fromViewController:presenter];
    }];
}

- (void)openFollowUp {
    UIViewController *presenter = self.chatPresenter ?: [WXUIHelper topViewController];
    NSString *wxid = self.resolvedWxid;
    [self dismissViewControllerAnimated:NO completion:^{
        [WXRepurchaseRouter openFollowUpFrom:presenter];
    }];
}
@end

static BOOL WXIsPluginManagedViewController(UIViewController *vc) {
    if (!vc) return NO;
    NSString *clsName = NSStringFromClass(vc.class);
    if ([clsName hasPrefix:@"WXMember"] || [clsName hasPrefix:@"WXSettings"] ||
        [clsName hasPrefix:@"WXFreight"] || [clsName hasPrefix:@"WXRep"] ||
        [clsName hasPrefix:@"WXChatQuick"] || [clsName hasPrefix:@"WXQuickCustomer"] ||
        [clsName hasPrefix:@"WXWeeklyShop"]) {
        return YES;
    }
    if (vc.navigationController) {
        UIViewController *root = vc.navigationController.viewControllers.firstObject;
        if (root && root != vc) return WXIsPluginManagedViewController(root);
    }
    return NO;
}

#pragma mark - 入口

__attribute__((constructor)) static void WXInit(void) {
    NSLog(@"[WeChatPoints] loaded v%@ (runtime swizzling, no substrate)", kWXPluginVersion);
    (void)[WXPointsStore sharedStore];   // 先恢复未完成的文件提交，再加载配置
    (void)[WXSettings shared];
    if (WXMemberRecoveryBlocked()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            WXShowText(@"账本恢复未完成", @"写入已暂停。请检查设备存储后重启微信，插件会重新尝试恢复。");
        });
    }
    [NSNotificationCenter.defaultCenter addObserverForName:WXSyncLedgerRejectedNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notice) {
        NSString *message = notice.userInfo[@"message"];
        if (message.length) WXShowText(@"商城同步未完成", message);
    }];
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
        // 已在插件页面内（如工作台/客户详情/复购页/透明抽屉）：不再重复叠弹第二层工作台
        if (WXIsPluginManagedViewController(top)) {
            if ([top isKindOfClass:[WXChatQuickDrawerVC class]]) {
                [(WXChatQuickDrawerVC *)top dismissDrawer];
            } else if (top.navigationController && top.navigationController.viewControllers.count > 1) {
                [top.navigationController popToRootViewControllerAnimated:YES];
            }
            return YES;
        }
        NSString *wxid = [WXContactHelper accountForChatController:top];
        // 非客户单聊（微信主页等）：单击悬浮球直接打开会员工作台（免去背单击/双击手势）
        if (!wxid.length || [wxid hasSuffix:@"@chatroom"]) {
            [WXSettingsVC presentVerifiedFrom:top];
            return YES;
        }
        // 客户单聊：一步滑出 65% 半屏客户作战抽屉，上半屏仍可看聊天记录核对米数
        WXPointsStore *store = [WXPointsStore sharedStore];
        NSString *resolved = [store resolvedWxidForWxid:wxid] ?: wxid;
        NSString *name = [store aliasForWxid:resolved];
        if (!name.length) name = [WXContactHelper displayNameForWxid:resolved] ?: resolved;

        WXChatQuickDrawerVC *drawer = [WXChatQuickDrawerVC new];
        drawer.rawWxid = wxid;
        drawer.lockedChatWxid = wxid;
        drawer.resolvedWxid = resolved;
        drawer.customerName = name ?: @"客户";
        drawer.chatPresenter = top;
        drawer.modalPresentationStyle = UIModalPresentationOverFullScreen;
        drawer.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
        [top presentViewController:drawer animated:NO completion:nil];
        return YES;
    }];
    static id wxOpenDrawerObs = nil;
    if (!wxOpenDrawerObs) {
        wxOpenDrawerObs = [[NSNotificationCenter defaultCenter]
            addObserverForName:@"WXOpenQuickDrawerForWxidNotification"
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            NSString *wxid = [note.userInfo[@"wxid"] isKindOfClass:NSString.class] ? note.userInfo[@"wxid"] : @"";
            if (!wxid.length) return;
            UIViewController *top = [WXUIHelper topViewController];
            if (!top || top.presentedViewController) return;
            WXPointsStore *store = [WXPointsStore sharedStore];
            NSString *resolved = [store resolvedWxidForWxid:wxid] ?: wxid;
            NSString *name = [store aliasForWxid:resolved];
            if (!name.length) name = [WXContactHelper displayNameForWxid:resolved] ?: resolved;
            WXChatQuickDrawerVC *drawer = [WXChatQuickDrawerVC new];
            drawer.rawWxid = wxid;
            NSString *visibleChat = [WXContactHelper accountForChatController:top];
            if (visibleChat.length > 0 && ![WXOrderCoordinator customer:resolved matchesLockedChat:visibleChat]) {
                [WXMemberUI showToast:@"当前聊天与目标客户不匹配，请切换至对应客户单聊"];
                return;
            }
            if (visibleChat.length > 0) {
                drawer.lockedChatWxid = visibleChat;
            } else {
                drawer.openedFromCustomerManagement = YES;
            }
            drawer.resolvedWxid = resolved;
            drawer.customerName = name ?: @"客户";
            drawer.chatPresenter = top;
            drawer.modalPresentationStyle = UIModalPresentationOverFullScreen;
            drawer.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
            [top presentViewController:drawer animated:NO completion:nil];
        }];
    }
    static id wxRepPrefillObs = nil;
    if (!wxRepPrefillObs) {
        wxRepPrefillObs = [[NSNotificationCenter defaultCenter]
            addObserverForName:@"WXRepPrefillChatDraftNotification"
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            NSString *wxid = [note.userInfo[@"wxid"] isKindOfClass:NSString.class] ? note.userInfo[@"wxid"] : @"";
            NSString *text = [note.userInfo[@"text"] isKindOfClass:NSString.class] ? note.userInfo[@"text"] : @"";
            if (!wxid.length || !text.length) return;
            void (^attemptFill)(NSInteger) = ^(NSInteger remaining) {
                UIViewController *top = [WXUIHelper topViewController];
                NSString *cur = [WXContactHelper accountForChatController:top];
                if ([cur isEqualToString:wxid] && [WXInputHelper fillInputWithText:text]) {
                    [WXMemberUI showToast:@"跟进话术已自动填入聊天框"];
                    return;
                }
                if (remaining > 0) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        UIViewController *retryTop = [WXUIHelper topViewController];
                        NSString *retryCur = [WXContactHelper accountForChatController:retryTop];
                        if ([retryCur isEqualToString:wxid] && [WXInputHelper fillInputWithText:text]) {
                            [WXMemberUI showToast:@"跟进话术已自动填入聊天框"];
                        }
                    });
                }
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                attemptFill(1);
            });
        }];
    }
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
