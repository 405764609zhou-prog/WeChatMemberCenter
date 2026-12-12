//
//  WXRepurchaseVC.m
//  WeChatRepurchase
//  v1.1.0：全部界面统一走 WXRepTheme，自适应布局，信息层级清晰。
//  今日跟进浮层 / 作战卡 / 主页看板 / 设置 / 话术编辑 / 算法自检
//  全部用插件自带容器呈现，不 hook 微信任何页面、不引用微信私有类。
//

#import "../WeChatPointsTweak/WXMemberUI.h"
#import "WXRepurchaseVC.h"
#import "WXRepurchaseBall.h"
#import "WXRepurchaseEngine.h"
#import "WXRepurchaseCommon.h"
#import "WXRepTheme.h"
#import "WXRepAI.h"
#include <math.h>
#import "../WeChatPointsTweak/WXMemberCustomerVC.h"
#import "../WeChatPointsTweak/WXSettingsHubVC.h"
#import "../WeChatPointsTweak/WXContactHelper.h"

/// v1.3.0 话术库：此处给出完整接口声明（不能只用 @class，否则使用前编译器
/// 不知道父类是 UIViewController、也不认识 focusScene 属性）。实现在本文件后段。
@interface WXRepLibraryVC : UIViewController
@property (nonatomic, assign) WXRepScene focusScene;   // 从作战卡进入时高亮该情形（v1.4.0 8 类）
@property (nonatomic, assign) BOOL pickingDraft;
@end

/// v1.4.0 AI 模型管理页（完整接口声明，使用前编译器需知道父类）。实现在本文件后段。
@interface WXRepModelVC : UIViewController
@end

// v1.4.0 模型管理页的轻量取值工具（文件内静态，不依赖 AI 层内部函数）
static NSString *WXRepVCStr(id v) {
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : @"";
}
static NSDictionary *WXRepVCDict(id v) {
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : @{};
}

typedef NS_ENUM(NSInteger, WXRepQueuePage) {
    WXRepQueuePageToday = 0,
    WXRepQueuePageUpgrade = 1,
    WXRepQueuePageVIP = 2,
    WXRepQueuePageAll = 3,
    WXRepQueuePageHistory = 4,
};

#pragma mark - 窗口与提示小工具

static BOOL WXRepIsPassWindow(UIWindow *w) {
    Class cls = NSClassFromString(@"WXRepPassWindow");
    return cls && [w isKindOfClass:cls];
}

// 取当前前台窗口：iOS 13+ 已废弃 keyWindow（-Werror 会直接编译失败）
static UIWindow *WXRepForegroundWindow(void) {
    if (@available(iOS 13.0, *)) {
        UIWindow *fallback = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.hidden || WXRepIsPassWindow(w)) continue;
                    if (w.isKeyWindow) return w;
                    if (!fallback && w.windowLevel == UIWindowLevelNormal) fallback = w;
                    else if (!fallback) fallback = w;
                }
                if (fallback) return fallback;
            }
        }
    }
    UIWindow *fallback = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden || WXRepIsPassWindow(w)) continue;
        if (w.isKeyWindow) return w;
        if (!fallback) fallback = w;
    }
    return fallback;
}

static void WXRepRestoreHostKeyWindow(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *host = WXRepForegroundWindow();
        if (host && !host.isKeyWindow) {
            [host makeKeyWindow];
        }
    });
}

/// 最上层可见窗口：面板浮在 Alert 级窗口，提示必须盖在它上面（跳过系统键盘/特效窗）
static UIWindow *WXRepTopWindow(void) {
    UIWindow *best = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden) continue;
        NSString *cls = NSStringFromClass([w class]);
        if ([cls hasPrefix:@"UIRemoteKeyboard"] || [cls hasPrefix:@"UITextEffects"]) continue;
        if (!best || w.windowLevel > best.windowLevel) best = w;
    }
    return best ?: WXRepForegroundWindow();
}

static void WXRepDismissWorkspaceBeforeChat(dispatch_block_t route) {
    UIViewController *root = WXRepForegroundWindow().rootViewController;
    for (UIViewController *page = root.presentedViewController; page; page = page.presentedViewController) {
        if (![page isKindOfClass:UINavigationController.class]) continue;
        UIViewController *first = ((UINavigationController *)page).viewControllers.firstObject;
        BOOL isPluginWorkspace = [first isKindOfClass:NSClassFromString(@"WXMemberWorkbenchVC")] ||
            [first isKindOfClass:WXRepurchaseMainVC.class] ||
            [page.view.accessibilityIdentifier isEqualToString:@"repurchase-settings-modal"];
        if (isPluginWorkspace) {
            [[NSNotificationCenter defaultCenter] postNotificationName:@"WXSettingsPanelDidClose" object:nil];
            [page dismissViewControllerAnimated:NO completion:route];
            return;
        }
    }
    route();
}

static UIViewController *WXRepVisibleChatHost(void) {
    UIViewController *page = WXRepForegroundWindow().rootViewController;
    while (page) {
        UIViewController *next = page.presentedViewController;
        if (!next && [page isKindOfClass:UITabBarController.class])
            next = ((UITabBarController *)page).selectedViewController;
        if (!next && [page isKindOfClass:UINavigationController.class])
            next = ((UINavigationController *)page).visibleViewController;
        if (!next || next == page) return page;
        page = next;
    }
    return nil;
}

/// 取最上层可承载模态的宿主 VC（供话术库等二级页面弹出用）
static UIViewController *WXRepPresenterForView(UIView *view) {
    UIWindow *w = view.window ?: WXRepTopWindow();
    UIViewController *vc = w.rootViewController;
    if (!vc) vc = WXRepForegroundWindow().rootViewController;
    while (vc && vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static void WXRepToast(NSString *msg) {
    @try {
        UIWindow *w = WXRepTopWindow();
        if (!w) return;
        UILabel *l = [[UILabel alloc] init];
        l.text = msg;
        l.textAlignment = NSTextAlignmentCenter;
        l.numberOfLines = 0;
        l.textColor = [UIColor whiteColor];
        l.font = [WXRepTheme f13];
        l.backgroundColor = [[WXRepTheme ink] colorWithAlphaComponent:0.92];
        l.layer.cornerRadius = 12;
        l.clipsToBounds = YES;
        CGFloat wd = MIN(w.bounds.size.width - 48, 300);
        CGRect f = CGRectMake((w.bounds.size.width - wd) / 2.0,
                              w.bounds.size.height - 150, wd, 42);
        l.frame = f;
        l.alpha = 0;
        [w addSubview:l];
        [UIView animateWithDuration:0.18 animations:^{ l.alpha = 1; }
                         completion:^(BOOL fin) {
            [UIView animateWithDuration:0.28 delay:1.3 options:0 animations:^{ l.alpha = 0; }
                             completion:^(BOOL fin2) { [l removeFromSuperview]; }];
        }];
    } @catch (NSException *e) { /* 提示失败不影响主流程 */ }
}

/// v1.1.5：历史时间戳兼容。旧版写入了 "yyyy-MM-dd yyyyMMdd" 两段日期
/// （显示成 2026-11-25 20261125），新版只写一段。展示时统一压成单个日期，
/// 老数据无需迁移也能正确显示。
static NSString *WXRepHistoryStampText(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) return @"";
    NSArray *parts = [raw componentsSeparatedByString:@" "];
    NSMutableArray *seen = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length == 0) continue;
        BOOL dup = NO;
        for (NSString *s in seen) {
            if ([p isEqualToString:s]) { dup = YES; break; }
            // 带横线与不带横线的同一天（2026-11-25 / 20261125）
            if (p.length == 8 && s.length == 10 &&
                [[s stringByReplacingOccurrencesOfString:@"-" withString:@""] isEqualToString:p]) {
                dup = YES; break;
            }
        }
        if (!dup) [seen addObject:p];
    }
    return [seen componentsJoinedByString:@" "];
}

static NSString *WXRepTodayEmptyReason(void) {
    @try {
        WXRepSnapshot *s = [WXRepurchaseEngine snapshot];
        NSInteger total = [s.board[@"total"] integerValue];
        if (total <= 0) return @"主数据里还没有客户，先在积分插件里记一笔账";

        NSInteger observingBoard = [s.board[@"observing"] integerValue];
        NSInteger grace = [WXRepCommon graceDays];
        NSString *today = [WXRepCommon todayKey];
        NSMutableSet *todayWxids = [NSMutableSet set];
        for (WXRepCustomer *c in s.today) {
            if (c.wxid.length) [todayWxids addObject:c.wxid];
        }
        NSMutableSet *followedToday = [NSMutableSet set];
        for (NSDictionary *h in [WXRepCommon followHistory]) {
            NSString *d = h[@"day"];
            NSString *customer = WXRepVCStr(h[@"wxid"]);
            if ([d isKindOfClass:[NSString class]] && [d isEqualToString:today] && customer.length) {
                [followedToday addObject:customer];
            }
        }

        NSInteger recentlyFollowed = 0, futureScheduled = 0, inActiveCycle = 0;
        NSInteger waitingFirstVisit = 0, muted = 0, noPurchaseOrders = 0;
        NSInteger observing = 0, recentlyPurchased = 0;
        for (WXRepCustomer *c in s.all) {
            if (c.wxid.length && [todayWxids containsObject:c.wxid]) continue;
            if (c.state != WXRepStateActive) {
                if (c.scheduledFollowUp) futureScheduled++;
                else recentlyFollowed++;
                continue;
            }
            if ([WXRepCommon muteDaysLeftForWxid:c.wxid] != 0) {
                muted++;
            } else if (c.purchaseCount == 0) {
                noPurchaseOrders++;
            } else if (c.lastPurchase && c.daysSince < grace) {
                recentlyPurchased++;
            } else if (c.purchaseCount == 1) {
                waitingFirstVisit++;
            } else if (!c.cycleTrusted) {
                observing++;
            } else {
                inActiveCycle++;
            }
        }
        NSInteger followedCount = MAX((NSInteger)followedToday.count, recentlyFollowed);
        if (observing == 0 && observingBoard > 0 && recentlyPurchased == 0 &&
            waitingFirstVisit == 0 && muted == 0 && noPurchaseOrders == 0 &&
            inActiveCycle == 0 && futureScheduled == 0 && followedCount == 0) {
            observing = observingBoard;
        }

        NSMutableArray *parts = [NSMutableArray array];
        if (recentlyPurchased > 0) [parts addObject:[NSString stringWithFormat:@"%ld 位在采购免打扰期", (long)recentlyPurchased]];
        if (observing > 0)         [parts addObject:[NSString stringWithFormat:@"%ld 位观察中", (long)observing]];
        if (waitingFirstVisit > 0) [parts addObject:[NSString stringWithFormat:@"%ld 位待新客回访", (long)waitingFirstVisit]];
        if (inActiveCycle > 0)     [parts addObject:[NSString stringWithFormat:@"%ld 位周期未到", (long)inActiveCycle]];
        if (futureScheduled > 0)   [parts addObject:[NSString stringWithFormat:@"%ld 位已预约后续", (long)futureScheduled]];
        if (followedCount > 0)     [parts addObject:[NSString stringWithFormat:@"%ld 位近期已跟进", (long)followedCount]];
        if (muted > 0)             [parts addObject:[NSString stringWithFormat:@"%ld 位已延后/免打扰", (long)muted]];
        if (noPurchaseOrders > 0)  [parts addObject:[NSString stringWithFormat:@"%ld 位暂无下单记录", (long)noPurchaseOrders]];
        return parts.count ? [parts componentsJoinedByString:@" · "] : @"可在全部客户中查看各自的采购节奏和判断依据";
    } @catch (NSException *e) {
        return @"暂时无法读取客户数据";
    }
}

/// 统一弹窗宿主：优先用面板所在的 Alert 级窗口，否则用最前窗口
static void WXRepPresentAlert(UIView *from, UIAlertController *ac) {
    @try {
        UIViewController *vc = WXRepPresenterForView(from);
        if (!vc) return;
        if (ac.popoverPresentationController) {
            ac.popoverPresentationController.sourceView = from;
            ac.popoverPresentationController.sourceRect = from.bounds;
        }
        [vc presentViewController:ac animated:YES completion:nil];
    } @catch (NSException *e) { NSLog(@"[Repurchase] alert exception: %@", e.reason); }
}

#pragma mark - 垂直堆叠容器（自适应宽度，支持任意屏尺寸/旋转）

@interface WXRepStack : UIScrollView
@property (nonatomic, strong) NSMutableArray *items;
- (void)add:(UIView *)v height:(CGFloat)h gap:(CGFloat)g;
- (void)setHeight:(CGFloat)h forView:(UIView *)v;
- (CGFloat)totalHeight;
@end

@implementation WXRepStack
- (instancetype)initWithFrame:(CGRect)f {
    if (self = [super initWithFrame:f]) {
        _items = [NSMutableArray array];
        self.showsVerticalScrollIndicator = YES;
        self.alwaysBounceVertical = YES;
        self.backgroundColor = [UIColor clearColor];
    }
    return self;
}
- (void)add:(UIView *)v height:(CGFloat)h gap:(CGFloat)g {
    if (!v) return;
    [_items addObject:@[v, @(h), @(g)]];
    [self addSubview:v];
    [self setNeedsLayout];
}
- (void)setHeight:(CGFloat)h forView:(UIView *)v {
    if (!v) return;
    for (NSUInteger i = 0; i < _items.count; i++) {
        NSArray *it = _items[i];
        if (it[0] == v) {
            if (fabs([it[1] doubleValue] - h) > 0.5) {
                _items[i] = @[v, @(h), it[2]];
                [self setNeedsLayout];
            }
            return;
        }
    }
}
- (CGFloat)totalHeight {
    CGFloat y = 6;
    for (NSArray *it in _items) {
        UIView *v = it[0];
        if (v.hidden) continue;
        y += [it[1] doubleValue] + [it[2] doubleValue];
    }
    return y + 16;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat pad = [WXRepTheme pad];
    CGFloat y = 6;
    CGFloat w = self.bounds.size.width - 2 * pad;
    for (NSArray *it in _items) {
        UIView *v = it[0];
        if (v.hidden) continue;
        CGFloat h = [it[1] doubleValue];
        CGFloat g = [it[2] doubleValue];
        // 只在尺寸真的变化时赋值。layoutSubviews 里无条件 setNeedsLayout /
        // 改 contentSize 会让 UIScrollView 每轮都重新排版，占满主线程。
        CGRect f = CGRectMake(pad, y, w, h);
        if (!CGRectEqualToRect(v.frame, f)) v.frame = f;
        y += h + g;
    }
    CGSize sz = CGSizeMake(self.bounds.size.width, y + 16);
    if (!CGSizeEqualToSize(self.contentSize, sz)) self.contentSize = sz;
}
@end

#pragma mark - 带内边距的内容盒（子视图自动填满，宽度自适应）

@interface WXRepPaddedBox : UIView
@end

@implementation WXRepPaddedBox
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect f = CGRectMake(12, 8, MAX(0, self.bounds.size.width - 24), MAX(0, self.bounds.size.height - 16));
    for (UIView *v in self.subviews) {
        if (!CGRectEqualToRect(v.frame, f)) v.frame = f;
        if ([v isKindOfClass:[UIButton class]]) {
            UILabel *tl = ((UIButton *)v).titleLabel;
            if (tl && fabs(tl.preferredMaxLayoutWidth - f.size.width) > 0.5) {
                tl.preferredMaxLayoutWidth = f.size.width;
            }
        }
    }
}
@end

#pragma mark - 客户列表单元格（统一视觉）

static NSString *WXRepQueueAction(WXRepState state) {
    switch (state) {
        case WXRepStateDue: return @"询问库存或用料进度";
        case WXRepStateNear: return @"了解近期采购计划";
        case WXRepStateNewVisit: return @"回访上次采购的使用情况";
        case WXRepStateSleeping: return @"问候并了解近况";
        case WXRepStateActive: return nil;
    }
    return nil;
}

@interface WXRepListStatusLabel : UILabel
@end

@implementation WXRepListStatusLabel
- (CGSize)intrinsicContentSize {
    CGSize size = [super intrinsicContentSize];
    return CGSizeMake(MAX(56, ceil(size.width) + 24), MAX(28, ceil(size.height) + 8));
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = CGRectGetHeight(self.bounds) / 2;
}
@end

@interface WXRepCustomerCell : UITableViewCell
@property (nonatomic, strong) UILabel *nameL;
@property (nonatomic, strong) UILabel *stateL;
@property (nonatomic, strong) UILabel *infoL;
@property (nonatomic, strong) UILabel *tagsL;
@property (nonatomic, strong) UILabel *actionL;
- (void)configure:(WXRepCustomer *)c;
@end

@implementation WXRepCustomerCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (self = [super initWithStyle:style reuseIdentifier:rid]) {
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _nameL = [WXRepTheme label:@"" font:[[UIFontMetrics metricsForTextStyle:UIFontTextStyleHeadline]
            scaledFontForFont:[WXRepTheme f15b]] color:[WXRepTheme ink]];
        _nameL.adjustsFontForContentSizeCategory = YES;
        _nameL.numberOfLines = 2;
        _nameL.lineBreakMode = NSLineBreakByTruncatingTail;
        _stateL = [WXRepListStatusLabel new];
        _stateL.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption1] scaledFontForFont:[WXRepTheme f12]];
        _stateL.adjustsFontForContentSizeCategory = YES;
        _stateL.numberOfLines = 1;
        _stateL.textAlignment = NSTextAlignmentCenter;
        _stateL.layer.borderWidth = 1;
        _stateL.clipsToBounds = YES;
        UIFontMetrics *detailMetrics = [UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline];
        _infoL = [WXRepTheme label:@"" font:[detailMetrics scaledFontForFont:[WXRepTheme f12]] color:[WXRepTheme ink2]];
        _infoL.numberOfLines = 0;
        _infoL.adjustsFontForContentSizeCategory = YES;
        _tagsL = [WXRepTheme label:@"" font:[detailMetrics scaledFontForFont:[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]] color:[WXRepTheme brand]];
        _tagsL.numberOfLines = 0;
        _tagsL.adjustsFontForContentSizeCategory = YES;
        _actionL = [WXRepTheme label:@"" font:[detailMetrics scaledFontForFont:[WXRepTheme f13]] color:[WXRepTheme ink]];
        _actionL.numberOfLines = 2;
        _actionL.adjustsFontForContentSizeCategory = YES;
        [_stateL setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_stateL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        chevron.contentMode = UIViewContentModeScaleAspectFit;
        chevron.tintColor = UIColor.tertiaryLabelColor;
        chevron.accessibilityIdentifier = @"repurchase-customer-chevron";
        _stateL.accessibilityIdentifier = @"repurchase-customer-status";
        [chevron.widthAnchor constraintEqualToConstant:12].active = YES;
        [chevron.heightAnchor constraintEqualToConstant:16].active = YES;
        UIStackView *accessory = [[UIStackView alloc] initWithArrangedSubviews:@[_stateL, chevron]];
        accessory.alignment = UIStackViewAlignmentCenter;
        accessory.spacing = 10;
        accessory.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:accessory];
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_nameL, _infoL, _tagsL, _actionL]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 6;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [stack.trailingAnchor constraintEqualToAnchor:accessory.leadingAnchor constant:-12],
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13],
            [accessory.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [accessory.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [accessory.topAnchor constraintGreaterThanOrEqualToAnchor:self.contentView.topAnchor constant:8],
            [accessory.bottomAnchor constraintLessThanOrEqualToAnchor:self.contentView.bottomAnchor constant:-8]
        ]];
    }
    return self;
}
static NSString *WXRepBuildWebPrompt(WXRepCustomer *c, NSString *extra) {
    if (!c) return @"";
    NSDictionary *own = [WXRepCommon readOwnStore];
    NSString *roleName = [own[@"draftRole"] isKindOfClass:[NSString class]] && [own[@"draftRole"] length]
        ? own[@"draftRole"] : [WXRepAIService defaultRoleName];
    NSString *roleFocus = [own[@"draftRoleFocus"] isKindOfClass:[NSString class]] && [own[@"draftRoleFocus"] length]
        ? own[@"draftRoleFocus"] : [WXRepAIService defaultRoleFocus];
    NSString *sal = [WXRepCommon renderTemplate:@"{称呼}" forCustomer:c];
    if (!sal.length) sal = @"老板";
    NSString *stateTitle = [WXRepCommon stateTitle:c.state];
    NSString *cycStr = c.cycleTrusted
        ? [NSString stringWithFormat:@"平时大约每 %.0f 天拿一次货", c.avgCycleDays]
        : (c.purchaseCount == 1 ? @"刚拿过首单的新客" : @"采购周期观察中");
    NSString *lastDateStr = c.lastPurchase ? [WXRepCommon shortDate:c.lastPurchase] : @"未知";
    NSDictionary *latest = [WXRepCommon latestFollowUpForWxid:c.wxid];
    NSString *lastFollowRes = [latest[@"result"] isKindOfClass:[NSString class]] ? latest[@"result"] : @"";
    NSString *lastFollowNote = [latest[@"note"] isKindOfClass:[NSString class]] ? latest[@"note"] : @"";
    NSString *tags = [WXRepCommon customerTagsForWxid:c.wxid];
    NSString *hook = [WXRepCommon monthlyPromoHook];
    NSString *req = [WXRepCommon aiPromptRequirement];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"【我的身份与风格】%@：%@", roleName, roleFocus]];
    NSMutableString *cust = [NSMutableString stringWithFormat:@"【客户情况】称呼：%@（%@），累计采购 %ld 米（共 %ld 次），当前积分 %ld 分；上次拿货 %@（距今 %ld 天），%@；当前跟进阶段：%@。",
        sal, c.currentLevelName.length ? c.currentLevelName : @"普通会员",
        (long)c.meters, (long)c.purchaseCount, (long)c.points,
        lastDateStr, (long)c.daysSince, cycStr, stateTitle];
    if (c.nearUpgradeGap > 0 && c.nearUpgradeTarget.length) {
        [cust appendFormat:@" 🔥临门一脚：再拿 %ld 米即可升至「%@」%@。",
            (long)c.nearUpgradeGap, c.nearUpgradeTarget,
            c.nearUpgradeBenefit.length ? [NSString stringWithFormat:@"（可享：%@）", c.nearUpgradeBenefit] : @""];
    }
    if (c.redeemReady) {
        [cust appendFormat:@" 🎁积分达标：当前 %ld 分已够在会员商城免费换礼。", (long)c.points];
    }
    if (tags.length) [cust appendFormat:@" 常拿面料/偏好：%@。", tags];
    if (lastFollowRes.length || lastFollowNote.length) {
        [cust appendFormat:@" 上次跟进：%@%@。", lastFollowRes,
            lastFollowNote.length ? [NSString stringWithFormat:@"（%@）", lastFollowNote] : @""];
    }
    [parts addObject:cust];
    if (hook.length) [parts addObject:[NSString stringWithFormat:@"【本月活动/复购钩子】%@", hook]];
    if (extra.length) [parts addObject:[NSString stringWithFormat:@"【补充背景】%@", extra]];
    [parts addObject:[NSString stringWithFormat:@"【输出要求】%@", req]];
    return [parts componentsJoinedByString:@"\n"];
}

- (void)configure:(WXRepCustomer *)c {
    UIColor *col = [WXRepTheme stateColor:c.state];
    _nameL.text = c.name.length ? c.name : @"未命名客户";
    NSString *state = [WXRepCommon stateTitle:c.state];
    _stateL.text = state;
    _stateL.textColor = [WXRepTheme ink];
    _stateL.backgroundColor = [col colorWithAlphaComponent:0.12];
    _stateL.layer.borderColor = [col colorWithAlphaComponent:0.44].CGColor;

    NSString *cycle = c.cycleTrusted ? [NSString stringWithFormat:@"周期 %.0f 天", c.avgCycleDays] : @"周期待确认";
    NSString *dayTxt = c.lastPurchase ? (c.daysSince == 0 ? @"今天采购" : [NSString stringWithFormat:@"距上次 %ld 天", (long)c.daysSince]) : @"暂无采购";
    _infoL.text = [NSString stringWithFormat:@"%@  ·  %@  ·  累计 %ld 米", dayTxt, cycle, (long)c.meters];

    NSMutableAttributedString *tagAttr = [NSMutableAttributedString new];
    void (^appendTag)(NSString *, UIColor *) = ^(NSString *text, UIColor *tint) {
        if (tagAttr.length > 0) {
            [tagAttr appendAttributedString:[[NSAttributedString alloc] initWithString:@"   " attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]
            }]];
        }
        [tagAttr appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: tint
        }]];
    };
    if ([c.valueTier isEqualToString:@"高价值"]) {
        appendTag(@"⭐ 高价值大客", WXUIHonor());
    }
    if (c.nearUpgradeGap > 0 && c.nearUpgradeTarget.length) {
        appendTag([NSString stringWithFormat:@"🔥 差 %ld 米升%@", (long)c.nearUpgradeGap, c.nearUpgradeTarget],
                  WXUIWarningColor());
    }
    if (c.redeemReady) {
        appendTag([NSString stringWithFormat:@"🎁 %ld分够换礼", (long)c.points],
                  WXUIAccent());
    }
    if (tagAttr.length > 0) {
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.lineSpacing = 3;
        [tagAttr addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, tagAttr.length)];
        _tagsL.attributedText = tagAttr;
        _tagsL.hidden = NO;
    } else {
        _tagsL.attributedText = nil;
        _tagsL.hidden = YES;
    }

    _actionL.text = WXRepQueueAction(c.state);
    _actionL.hidden = _actionL.text.length == 0;
}
@end

#pragma mark - 作战卡（先声明，供今日列表与主页引用）

@interface WXRepDetailPanel : UIView
@property (nonatomic, strong) WXRepCustomer *customer;
@property (nonatomic, assign) NSInteger batch;
@property (nonatomic, strong) NSArray<UIButton *> *draftButtons;
@property (nonatomic, strong) NSString *aiText;          // v1.2.0 AI 生成的话术（兼容旧逻辑）
@property (nonatomic, strong) NSString *aiSource;        // 来源标注：AI 主通道 / 缓存 / 本地模板
@property (nonatomic, assign) BOOL aiLoading;
@property (nonatomic, assign) NSUInteger aiVariationSeed;
@property (nonatomic, copy) NSString *selectedLocalScript;
@property (nonatomic, strong) NSArray<NSString *> *shownScripts; // 当前三条已渲染话术（复制/采用用原文）
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSString *> *editedDrafts;
@property (nonatomic, weak) UIViewController *hostController;
+ (void)showForCustomer:(WXRepCustomer *)c inView:(UIView *)parent;
+ (void)showForCustomer:(WXRepCustomer *)c from:(UIViewController *)presenter;
- (instancetype)initWithFrame:(CGRect)frame customer:(WXRepCustomer *)c;
- (void)reload;
@end

#pragma mark - 今日跟进浮层

@interface WXRepTodayPanel : UIView <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSArray<WXRepCustomer *> *data;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UILabel *titleL;
@property (nonatomic, strong) UILabel *subL;
@property (nonatomic, strong) UITableView *table;
@end

@implementation WXRepTodayPanel

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.28];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onMaskTap:)];
        tap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:tap];

        _card = [UIView new];
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.layer.cornerRadius = WXUICardRadius;
        _card.clipsToBounds = NO;
        WXUILiquidGlassView *glassBg = [[WXUILiquidGlassView alloc] initWithCornerRadius:WXUICardRadius circular:NO];
        glassBg.tag = 8100;
        glassBg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glassBg.userInteractionEnabled = NO;
        [_card addSubview:glassBg];
        [self addSubview:_card];

        UIView *grabber = [UIView new];
        grabber.tag = 8101;
        grabber.backgroundColor = WXUISeparator();
        grabber.layer.cornerRadius = 2.5;
        [_card addSubview:grabber];

        _titleL = [WXRepTheme label:@"今日待跟进" font:WXUIFont(20.0, UIFontWeightBold) color:[WXRepTheme ink]];
        [_card addSubview:_titleL];

        _subL = [WXRepTheme label:@"按跟进优先级排序" font:WXUIFont(13.0, UIFontWeightRegular) color:[WXRepTheme ink3]];
        [_card addSubview:_subL];

        UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
        close.tag = 8102;
        [close setTitle:@"关闭" forState:UIControlStateNormal];
        close.tintColor = WXUIAccent();
        close.titleLabel.font = WXUIFont(15.0, UIFontWeightSemibold);
        [close addTarget:self action:@selector(closeAll) forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:close];

        UIButton *allBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        allBtn.tag = 8103;
        [allBtn setTitle:@"全部客户 ›" forState:UIControlStateNormal];
        allBtn.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
        allBtn.tintColor = WXUIAccent();
        allBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [allBtn addTarget:self action:@selector(openAllCustomers) forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:allBtn];

        _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _table.dataSource = self;
        _table.delegate = self;
        _table.rowHeight = UITableViewAutomaticDimension;
        _table.estimatedRowHeight = 82;
        _table.backgroundColor = [UIColor clearColor];
        _table.tableFooterView = [UIView new];
        [_card addSubview:_table];
        [self reload];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat cardH = MIN(h * 0.72, 620);
    _card.frame = CGRectMake(12, h - cardH - 16, w - 24, cardH);
    [_card viewWithTag:8100].frame = _card.bounds;
    CGFloat cw = _card.bounds.size.width;
    UIView *grabber = [_card viewWithTag:8101];
    grabber.frame = CGRectMake(cw / 2.0 - 20, 8, 40, 4);
    UIButton *close = (UIButton *)[_card viewWithTag:8102];
    close.frame = CGRectMake(cw - 66, 10, 54, 44);
    UIButton *allBtn = (UIButton *)[_card viewWithTag:8103];
    allBtn.frame = CGRectMake(cw - 118, 52, 106, 44);
    _titleL.frame = CGRectMake([WXRepTheme pad], 18, cw - 100, 26);
    _subL.frame = CGRectMake([WXRepTheme pad], 48, MAX(0, cw - 142), 18);
    _table.frame = CGRectMake(8, 98, cw - 16, cardH - 106);
}

- (void)reload {
    @try {
        self.data = [WXRepurchaseEngine todayList];
        self.titleL.text = [NSString stringWithFormat:@"今日待跟进 · %lu 人",
                            (unsigned long)self.data.count];
        [self.table reloadData];
    } @catch (NSException *e) { self.data = @[]; }
}

- (void)onMaskTap:(UITapGestureRecognizer *)g {
    for (UIView *v in self.subviews) {
        if ([v isKindOfClass:[WXRepDetailPanel class]]) return;
    }
    CGPoint p = [g locationInView:self];
    if (!CGRectContainsPoint(_card.frame, p)) [self closeAll];
}
- (void)closeAll {
    [WXRepurchaseBall dismissPanel];
    WXRepRestoreHostKeyWindow();
}
- (void)openAllCustomers {
    [self closeAll];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepOpenMainNotification"
                                                            object:nil
                                                          userInfo:@{@"page": @(WXRepQueuePageAll)}];
    });
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return self.data.count ?: 1;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.data.count ? UITableViewAutomaticDimension : 180;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.data.count == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [UIColor clearColor];
        UIView *empty = [WXRepTheme emptyStateWithFrame:CGRectMake(0, 0, t.bounds.size.width, 180)
                                                  title:@"今天没有要跟进的客户"
                                               subtitle:WXRepTodayEmptyReason()];
        [c.contentView addSubview:empty];
        return c;
    }
    WXRepCustomerCell *c = [t dequeueReusableCellWithIdentifier:@"repCustomer"];
    if (!c) c = [[WXRepCustomerCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:@"repCustomer"];
    [c configure:self.data[ip.row]];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (self.data.count == 0) return;
    @try { [WXRepDetailPanel showForCustomer:self.data[ip.row] inView:self]; }
    @catch (NSException *e) { NSLog(@"[Repurchase] detail exception: %@", e.reason); }
}
@end

#pragma mark - 作战卡

@interface WXRepDraftEditorVC : UIViewController
@property (nonatomic, copy) NSString *draft;
@property (nonatomic, copy) void (^onCopy)(NSString *text);
@property (nonatomic, strong) UITextView *editor;
@property (nonatomic, strong) NSLayoutConstraint *editorBottom;
@end

@implementation WXRepDraftEditorVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.view.backgroundColor = WXUIBackground();
    self.title = @"编辑跟进草稿";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"取消"
        style:UIBarButtonItemStylePlain target:self action:@selector(closeEditor)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"复制"
        style:UIBarButtonItemStyleDone target:self action:@selector(copyDraft)];

    UILabel *instruction = [UILabel new];
    instruction.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    instruction.adjustsFontForContentSizeCategory = YES;
    instruction.textColor = [UIColor secondaryLabelColor];
    instruction.numberOfLines = 0;
    instruction.text = @"复制后，在聊天框粘贴并确认发送。";
    instruction.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:instruction];

    self.editor = [UITextView new];
    self.editor.translatesAutoresizingMaskIntoConstraints = NO;
    self.editor.accessibilityLabel = @"跟进草稿";
    self.editor.text = self.draft;
    self.editor.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.editor.adjustsFontForContentSizeCategory = YES;
    self.editor.backgroundColor = WXUISurface();
    self.editor.layer.cornerCurve = kCACornerCurveContinuous;
    self.editor.layer.cornerRadius = WXUICardRadius;
    [WXMemberUI applyHairlineBorderToLayer:self.editor.layer traitCollection:self.traitCollection];
    self.editor.textContainerInset = UIEdgeInsetsMake(14, 14, 14, 14);
    [self.view addSubview:self.editor];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.editorBottom = [self.editor.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16];
    [NSLayoutConstraint activateConstraints:@[
        [instruction.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [instruction.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [instruction.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.editor.topAnchor constraintEqualToAnchor:instruction.bottomAnchor constant:12],
        [self.editor.leadingAnchor constraintEqualToAnchor:instruction.leadingAnchor],
        [self.editor.trailingAnchor constraintEqualToAnchor:instruction.trailingAnchor],
        self.editorBottom
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoved:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)keyboardMoved:(NSNotification *)notice {
    UIWindow *window = self.view.window;
    if (!window) return;
    CGRect screenFrame = [notice.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect keyboard = [self.view convertRect:screenFrame fromCoordinateSpace:window.screen.coordinateSpace];
    CGFloat overlap = CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(keyboard) - self.view.safeAreaInsets.bottom;
    BOOL bottomDocked = CGRectGetMaxY(keyboard) >= CGRectGetMaxY(self.view.bounds);
    self.editorBottom.constant = -16 - (bottomDocked ? MAX(0, overlap) : 0);
    [self.view layoutIfNeeded];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) {
        WXRepRestoreHostKeyWindow();
    }
}

- (void)closeEditor {
    [self dismissViewControllerAnimated:YES completion:^{
        WXRepRestoreHostKeyWindow();
    }];
}

- (void)copyDraft {
    NSString *text = [self.editor.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length) {
        self.editor.accessibilityHint = @"请先填写草稿";
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, @"请先填写草稿");
        WXRepToast(@"请先填写草稿");
        return;
    }
    void (^copy)(NSString *) = self.onCopy;
    [self dismissViewControllerAnimated:YES completion:^{
        if (copy) copy(text);
        WXRepRestoreHostKeyWindow();
    }];
}
@end

@implementation WXRepDetailPanel

+ (void)showForCustomer:(WXRepCustomer *)c inView:(UIView *)parent {
    WXRepDetailPanel *p = [[WXRepDetailPanel alloc] initWithFrame:parent.bounds customer:c];
    p.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [parent addSubview:p];
}

+ (void)showForCustomer:(WXRepCustomer *)c from:(UIViewController *)presenter {
    if (!presenter || !c) return;
    UIViewController *host = [UIViewController new];
    host.modalPresentationStyle = UIModalPresentationFullScreen;
    host.view.backgroundColor = WXUIBackground();
    WXRepDetailPanel *panel = [[WXRepDetailPanel alloc] initWithFrame:host.view.bounds customer:c];
    panel.hostController = host;
    panel.backgroundColor = WXUIBackground();
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host.view addSubview:panel];
    [presenter presentViewController:host animated:YES completion:nil];
}

- (instancetype)initWithFrame:(CGRect)frame customer:(WXRepCustomer *)c {
    if (self = [super initWithFrame:frame]) {
        self.customer = c;
        self.batch = 0;
        self.editedDrafts = [NSMutableDictionary dictionary];
        self.backgroundColor = [[WXRepTheme ink] colorWithAlphaComponent:0.48];

        self.aiText = @"";
        self.aiSource = @"";
        // v1.3.0：监听话术库选中，回填到作战卡
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onScriptPicked:)
                                                     name:@"WXRepScriptPickedNotification"
                                                   object:nil];

        UIView *card = [WXRepTheme cardWithFrame:CGRectZero];
        card.tag = 8201;
        [self addSubview:card];

        UILabel *name = [WXRepTheme label:c.name font:[WXRepTheme f20b] color:[WXRepTheme ink]];
        name.tag = 8202;
        name.numberOfLines = 2;
        name.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleHeadline]
            scaledFontForFont:[UIFont systemFontOfSize:19 weight:UIFontWeightSemibold]];
        name.adjustsFontForContentSizeCategory = YES;
        [card addSubview:name];
        UIButton *chat = [UIButton buttonWithType:UIButtonTypeSystem];
        chat.tag = 8205;
        chat.accessibilityLabel = @"去客户聊天";
        chat.accessibilityIdentifier = @"follow-up-open-chat";
        [chat addTarget:self action:@selector(onOpenChat) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:chat];
        name.isAccessibilityElement = NO;
        UIButton *chatHint = [UIButton buttonWithType:UIButtonTypeSystem];
        [chatHint setTitle:@"去聊天 ›" forState:UIControlStateNormal];
        chatHint.tintColor = WXUIAccent();
        chatHint.backgroundColor = WXUIAccentSurface();
        chatHint.layer.cornerRadius = 10;
        chatHint.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
        chatHint.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        [chatHint addTarget:self action:@selector(onOpenChat) forControlEvents:UIControlEventTouchUpInside];
        chatHint.tag = 8208;
        [card addSubview:chatHint];

        UILabel *pill = [UILabel new];
        pill.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        pill.adjustsFontForContentSizeCategory = YES;
        pill.textAlignment = NSTextAlignmentCenter;
        pill.layer.masksToBounds = YES;
        pill.layer.borderWidth = 1;
        pill.accessibilityIdentifier = @"follow-up-status";
        pill.tag = 8203;
        [card addSubview:pill];

        UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
        close.tag = 8204;
        close.tintColor = [WXRepTheme ink2];
        [close setTitle:@"关闭" forState:UIControlStateNormal];
        close.titleLabel.font = [WXRepTheme f15];
        [close addTarget:self action:@selector(closeSelf) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:close];

        WXRepStack *stack = [[WXRepStack alloc] initWithFrame:CGRectZero];
        stack.tag = 8206;
        [card addSubview:stack];

        UIView *summaryCard = [UIView new];
        summaryCard.tag = 8452;
        summaryCard.backgroundColor = WXUISecondarySurface();
        summaryCard.layer.cornerCurve = kCACornerCurveContinuous;
        summaryCard.layer.cornerRadius = 18;
        [WXMemberUI applyHairlineBorderToLayer:summaryCard.layer traitCollection:self.traitCollection];
        summaryCard.clipsToBounds = YES;

        UIStackView *kpiRow = [UIStackView new];
        kpiRow.tag = 8461;
        kpiRow.axis = UILayoutConstraintAxisHorizontal;
        kpiRow.distribution = UIStackViewDistributionFillEqually;
        kpiRow.spacing = 4;
        NSArray<NSString *> *kpiTitles = @[@"累计拿货", @"当前积分", @"距上次", @"参考周期"];
        for (NSInteger k = 0; k < 4; k++) {
            UIStackView *col = [UIStackView new];
            col.axis = UILayoutConstraintAxisVertical;
            col.alignment = UIStackViewAlignmentCenter;
            col.spacing = 2;
            UILabel *valL = [WXRepTheme label:@"—" font:[UIFont systemFontOfSize:14 weight:UIFontWeightBold] color:[WXRepTheme ink]];
            valL.tag = 8470 + k;
            valL.adjustsFontSizeToFitWidth = YES;
            valL.minimumScaleFactor = 0.78;
            UILabel *capL = [WXRepTheme label:kpiTitles[k] font:[UIFont systemFontOfSize:11 weight:UIFontWeightRegular] color:[WXRepTheme ink2]];
            [col addArrangedSubview:valL];
            [col addArrangedSubview:capL];
            [kpiRow addArrangedSubview:col];
        }
        [summaryCard addSubview:kpiRow];

        UILabel *oppLabel = [WXRepTheme label:@"" font:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold] color:[UIColor colorWithRed:0.75 green:0.32 blue:0.08 alpha:1]];
        oppLabel.tag = 8462;
        oppLabel.numberOfLines = 0;
        oppLabel.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.10];
        oppLabel.layer.cornerRadius = 8;
        oppLabel.clipsToBounds = YES;
        [summaryCard addSubview:oppLabel];

        UILabel *metaLabel = [WXRepTheme label:@"" font:[UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular] color:[WXRepTheme ink2]];
        metaLabel.tag = 8463;
        metaLabel.numberOfLines = 0;
        [summaryCard addSubview:metaLabel];

        [stack add:summaryCard height:104 gap:8];
        UIView *aiHeader = [UIView new];
        aiHeader.tag = 8456;
        UILabel *aiTitle = [WXRepTheme label:@"AI 网页提示词（点可编辑）" font:[WXRepTheme f15b] color:[WXRepTheme ink]];
        aiTitle.tag = 8457;
        [aiHeader addSubview:aiTitle];
        UIButton *aiAction = [UIButton buttonWithType:UIButtonTypeSystem];
        aiAction.tag = 8454;
        aiAction.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        aiAction.accessibilityIdentifier = @"follow-up-ai-action";
        aiAction.tintColor = WXUIAccent();
        aiAction.titleLabel.adjustsFontForContentSizeCategory = YES;
        aiAction.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        [aiAction addTarget:self action:@selector(onAIAction) forControlEvents:UIControlEventTouchUpInside];
        [aiHeader addSubview:aiAction];
        [stack add:aiHeader height:44 gap:2];
        UILabel *source = [WXRepTheme label:@"本地话术（长按直接复制）" font:[WXRepTheme f15b] color:[WXRepTheme ink]];
        source.tag = 8453;

        NSMutableArray<UIButton *> *draftButtons = [NSMutableArray array];
        for (NSInteger i = 1; i >= 0; i--) {
            if (i == 0) [stack add:source height:24 gap:4];
            UIButton *draft = [UIButton buttonWithType:UIButtonTypeSystem];
            draft.tag = i;
            draft.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
            draft.titleLabel.adjustsFontForContentSizeCategory = YES;
            draft.titleLabel.numberOfLines = 0;
            draft.titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
            draft.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            draft.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
            draft.accessibilityHint = @"轻点编辑，长按直接复制";
            draft.accessibilityIdentifier = i == 0 ? @"follow-up-draft" : @"follow-up-ai-draft";
            [draft setTitleColor:[WXRepTheme ink] forState:UIControlStateNormal];
            [draft setTitleColor:[WXRepTheme ink2] forState:UIControlStateDisabled];
            [draft addTarget:self action:@selector(onEditDraft:) forControlEvents:UIControlEventTouchUpInside];

            UIView *box = [WXRepPaddedBox new];
            box.tag = 8410 + i;
            box.accessibilityIdentifier = i == 1 ? @"follow-up-ai-box" : @"follow-up-local-box";
            box.backgroundColor = [WXRepTheme cardAlt];
            box.layer.cornerRadius = [WXRepTheme smallRadius];
            box.layer.borderColor = [WXRepTheme line].CGColor;
            box.layer.borderWidth = 1.0;
            [box addSubview:draft];
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc]
                initWithTarget:self action:@selector(onLongPressDraft:)];
            longPress.minimumPressDuration = 0.35;
            longPress.cancelsTouchesInView = YES;
            [box addGestureRecognizer:longPress];
            [stack add:box height:(i == 1 ? 82 : 94) gap:10];
            [draftButtons insertObject:draft atIndex:0];
            UIView *controls = [UIView new];
            controls.tag = i == 1 ? 8458 : 8455;
            UIButton *swap = [WXRepTheme ghostButton:@"换一句"];
            swap.tag = i == 1 ? 8502 : 8501;
            swap.accessibilityIdentifier = i == 1 ? @"follow-up-ai-swap" : @"follow-up-local-swap";
            [swap addTarget:self action:i == 1 ? @selector(onAISwap) : @selector(onSwap) forControlEvents:UIControlEventTouchUpInside];
            [controls addSubview:swap];
            UIButton *more = [WXRepTheme ghostButton:@"更多"];
            more.accessibilityIdentifier = i == 1 ? @"follow-up-ai-tools" : @"follow-up-tools";
            more.tag = i == 1 ? 8603 : 8602;
            more.showsMenuAsPrimaryAction = YES;
            [controls addSubview:more];
            [stack add:controls height:44 gap:12];
        }
        self.draftButtons = draftButtons;

        UIButton *done = [WXRepTheme primaryButton:@"记录跟进结果"];
        [done setTitleColor:[UIColor colorWithWhite:1 alpha:0.80] forState:UIControlStateHighlighted];
        done.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        done.titleLabel.adjustsFontForContentSizeCategory = YES;
        done.backgroundColor = WXUIDeepGreen();
        done.layer.cornerCurve = kCACornerCurveContinuous;
        done.layer.cornerRadius = 16;
        done.accessibilityIdentifier = @"follow-up-complete";
        done.tag = 8601;
        [done addTarget:self action:@selector(onFollow) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:done];

        [self reload];
    }
    return self;
}

- (void)updateDraftBoxHeightsForCardWidth:(CGFloat)cardW {
    CGFloat pad = [WXRepTheme pad];
    CGFloat rowWidth = cardW - 2 * pad;
    CGFloat textWidth = MAX(120, rowWidth - 24);
    WXRepStack *stack = (WXRepStack *)[[self viewWithTag:8201] viewWithTag:8206];
    for (NSUInteger idx = 0; idx < self.draftButtons.count; idx++) {
        UIButton *btn = self.draftButtons[idx];
        UIView *box = [stack viewWithTag:8410 + (NSInteger)idx];
        NSString *title = btn.enabled ? [btn titleForState:UIControlStateNormal]
                                      : ([btn titleForState:UIControlStateDisabled] ?: [btn titleForState:UIControlStateNormal]);
        UIFont *font = btn.titleLabel.font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        CGRect measured = [(title ?: @"") boundingRectWithSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                                       options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                    attributes:@{NSFontAttributeName: font}
                                                       context:nil];
        CGFloat minH = (idx == 1 ? 82.0 : 94.0);
        CGFloat rawH = MAX(minH, ceil(measured.size.height) + 26.0);
        CGFloat targetH = (idx == 1) ? MIN(132.0, rawH) : rawH;
        if (idx == 1) {
            btn.titleLabel.numberOfLines = 5;
            btn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        }
        [stack setHeight:targetH forView:box];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat pad = [WXRepTheme pad];
    CGFloat cardW = MIN(w - 28, 440);
    CGFloat inset = MAX(16, MAX(self.safeAreaInsets.top, self.safeAreaInsets.bottom));
    UIView *card = [self viewWithTag:8201];
    UILabel *name = (UILabel *)[card viewWithTag:8202];
    WXRepStack *stack = (WXRepStack *)[card viewWithTag:8206];
    CGFloat nameWidth = MAX(0, cardW - pad - 76);
    CGFloat nameHeight = MAX(32, MIN(84, [name sizeThatFits:CGSizeMake(nameWidth, 84)].height));
    // 自适应顶部客户数据分段卡片高度
    UIView *summaryCard = [stack viewWithTag:8452];
    if (summaryCard) {
        CGFloat cardInnerW = MAX(0, cardW - 2 * pad);
        CGFloat innerW = MAX(0, cardInnerW - 24);
        CGFloat y = 10;
        UIView *kpiRow = [summaryCard viewWithTag:8461];
        kpiRow.frame = CGRectMake(8, y, MAX(0, cardInnerW - 16), 38);
        y += 44;
        UILabel *oppL = (UILabel *)[summaryCard viewWithTag:8462];
        if (!oppL.hidden && oppL.text.length > 0) {
            CGFloat oppH = ceil([oppL sizeThatFits:CGSizeMake(MAX(0, innerW - 16), 120)].height) + 12;
            oppL.frame = CGRectMake(12, y, innerW, MAX(28, oppH));
            y += oppL.frame.size.height + 8;
        }
        UILabel *metaL = (UILabel *)[summaryCard viewWithTag:8463];
        if (metaL && metaL.attributedText.length > 0) {
            CGFloat metaH = ceil([metaL sizeThatFits:CGSizeMake(innerW, 180)].height);
            metaL.frame = CGRectMake(12, y, innerW, MAX(18, metaH));
            y += metaL.frame.size.height + 10;
        } else {
            y += 2;
        }
        [stack setHeight:MAX(74, y) forView:summaryCard];
    }
    [self updateDraftBoxHeightsForCardWidth:cardW];
    CGFloat contentTop = 68 + nameHeight;
    CGFloat desiredHeight = contentTop + [stack totalHeight] + 68;
    CGFloat availableHeight = self.hostController ? h - self.safeAreaInsets.top - self.safeAreaInsets.bottom - 28
                                                  : h - 2 * inset;
    CGFloat cardH = MAX(0, MIN(availableHeight, desiredHeight));
    CGFloat top = self.hostController ? self.safeAreaInsets.top + 14 : (h - cardH) / 2.0;
    card.frame = CGRectMake((w - cardW) / 2.0, top, cardW, cardH);
    name.frame = CGRectMake(pad, 16, nameWidth, nameHeight);
    CGFloat rowWidth = MAX(0, cardW - 2 * pad);
    CGFloat headerGap = 8.0;
    UILabel *pill = (UILabel *)[card viewWithTag:8203];
    pill.adjustsFontSizeToFitWidth = YES;
    pill.minimumScaleFactor = 0.85;
    CGSize labelSize = [pill sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGFloat maxPillWidth = MAX(56.0, rowWidth * 0.52);
    CGFloat pillWidth = MIN(maxPillWidth, MAX(56.0, ceil(labelSize.width) + 24.0));
    CGFloat pillHeight = MAX(28.0, ceil(labelSize.height) + 8.0);

    UIButton *chat = (UIButton *)[card viewWithTag:8208];
    chat.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    chat.titleLabel.adjustsFontSizeToFitWidth = YES;
    chat.titleLabel.minimumScaleFactor = 0.85;
    CGFloat maxChatWidth = MAX(0.0, rowWidth - pillWidth - headerGap);
    CGFloat chatWidth = MIN(maxChatWidth, MAX(MIN(86.0, maxChatWidth), ceil([chat sizeThatFits:CGSizeMake(maxChatWidth, 44)].width)));
    CGFloat actionsTop = 20 + nameHeight;
    chat.frame = CGRectMake(pad, actionsTop, chatWidth, 44);
    [card viewWithTag:8205].frame = CGRectMake(pad, 12, nameWidth, MAX(nameHeight, 44));
    pill.frame = CGRectMake(cardW - pad - pillWidth, CGRectGetMidY(chat.frame) - pillHeight / 2.0, pillWidth, pillHeight);
    pill.layer.cornerRadius = pillHeight / 2.0;
    UIButton *close = (UIButton *)[card viewWithTag:8204];
    close.frame = CGRectMake(cardW - 66, 12, 54, 44);

    stack.frame = CGRectMake(0, contentTop, cardW, MAX(0, cardH - contentTop - 68));
    CGFloat half = (rowWidth - 8) / 2.0;
    CGFloat aiButtonW = 92.0;
    UIView *aiHeader = [stack viewWithTag:8456];
    [aiHeader viewWithTag:8457].frame = CGRectMake(0, 0, MAX(0, rowWidth - aiButtonW), 44);
    [aiHeader viewWithTag:8454].frame = CGRectMake(MAX(0, rowWidth - aiButtonW), 0, aiButtonW, 44);

    for (NSNumber *tag in @[@8455, @8458]) {
        UIView *row = [stack viewWithTag:tag.integerValue];
        row.subviews.firstObject.frame = CGRectMake(0, 0, half, 44);
        row.subviews.lastObject.frame = CGRectMake(half + 8, 0, half, 44);
    }
    [card viewWithTag:8601].frame = CGRectMake(pad, cardH - 58, rowWidth, 46);
    [stack layoutIfNeeded];
}

- (void)reload {
    WXRepCustomer *fresh = [WXRepurchaseEngine customerForWxid:self.customer.wxid];
    if (fresh) self.customer = fresh;
    UIView *card = [self viewWithTag:8201];
    UILabel *name = (UILabel *)[card viewWithTag:8202];
    name.text = self.customer.name;
    [card viewWithTag:8205].accessibilityLabel = [NSString stringWithFormat:@"去 %@ 的聊天", name.text ?: @"客户"];
    UILabel *pill = (UILabel *)[card viewWithTag:8203];
    UIColor *stateColor = [WXRepTheme stateColor:self.customer.state];
    pill.text = [WXRepCommon stateTitle:self.customer.state];
    pill.textColor = [WXRepTheme ink];
    pill.backgroundColor = [stateColor colorWithAlphaComponent:0.12];
    pill.layer.borderColor = [stateColor colorWithAlphaComponent:0.44].CGColor;
    NSDictionary *latest = [WXRepCommon latestFollowUpForWxid:self.customer.wxid];
    NSString *result = latest[@"result"] ?: (latest ? @"已跟进" : @"暂无跟进记录");
    NSString *cycShort = self.customer.cycleTrusted
        ? [NSString stringWithFormat:@"%.0f天", self.customer.avgCycleDays]
        : (self.customer.purchaseCount == 1 ? @"首单" : @"观察中");
    NSString *daysVal = self.customer.lastPurchase
        ? (self.customer.daysSince == 0 ? @"今天" : [NSString stringWithFormat:@"%ld天", (long)self.customer.daysSince])
        : @"—";
    UIView *summaryCard = [[card viewWithTag:8206] viewWithTag:8452];
    if (summaryCard) {
        [(UILabel *)[summaryCard viewWithTag:8470] setText:[NSString stringWithFormat:@"%ld米", (long)self.customer.meters]];
        [(UILabel *)[summaryCard viewWithTag:8471] setText:[NSString stringWithFormat:@"%ld分", (long)self.customer.points]];
        [(UILabel *)[summaryCard viewWithTag:8472] setText:daysVal];
        [(UILabel *)[summaryCard viewWithTag:8473] setText:cycShort];

        NSMutableArray<NSString *> *opps = [NSMutableArray array];
        if (self.customer.nearUpgradeGap > 0 && self.customer.nearUpgradeTarget.length) {
            [opps addObject:[NSString stringWithFormat:@" 🔥 临门冲级：再拿 %ld 米升至「%@」",
                (long)self.customer.nearUpgradeGap, self.customer.nearUpgradeTarget]];
        }
        if (self.customer.redeemReady) {
            [opps addObject:[NSString stringWithFormat:@" 🎁 积分够换礼：当前 %ld 分可去商城免费换礼",
                (long)self.customer.points]];
        }
        UILabel *oppL = (UILabel *)[summaryCard viewWithTag:8462];
        if (opps.count > 0) {
            oppL.text = [opps componentsJoinedByString:@"\n"];
            oppL.hidden = NO;
        } else {
            oppL.text = @"";
            oppL.hidden = YES;
        }

        NSMutableArray<NSString *> *metaLines = [NSMutableArray array];
        NSString *noteStr = [latest[@"note"] isKindOfClass:[NSString class]] ? latest[@"note"] : @"";
        if (noteStr.length) {
            [metaLines addObject:[NSString stringWithFormat:@"上次跟进：%@（%@）", result, noteStr]];
        } else {
            [metaLines addObject:[NSString stringWithFormat:@"上次跟进：%@", result]];
        }
        NSString *tags = [WXRepCommon customerTagsForWxid:self.customer.wxid];
        if (tags.length) {
            [metaLines addObject:[NSString stringWithFormat:@"常拿面料：%@", tags]];
        }
        NSMutableParagraphStyle *mps = [NSMutableParagraphStyle new];
        mps.lineSpacing = 4;
        UILabel *metaL = (UILabel *)[summaryCard viewWithTag:8463];
        metaL.attributedText = [[NSAttributedString alloc] initWithString:[metaLines componentsJoinedByString:@"\n"] attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular],
            NSForegroundColorAttributeName: [WXRepTheme ink2],
            NSParagraphStyleAttributeName: mps
        }];
    }
    UIButton *action = (UIButton *)[card viewWithTag:8601];
    [action setTitle:latest ? @"更新跟进结果" : @"记录跟进结果" forState:UIControlStateNormal];
    [self setNeedsLayout];
    [self refreshTemplates];
}

- (BOOL)hasAIConfiguration {
    NSInteger provider = [WXRepAIService aiProvider];
    return provider == 0 && ([WXRepAIService aiKey].length > 0 || [WXRepAIService aiBackupKey].length > 0 ||
        [WXRepAIService backupModelIndex] >= 0);
}

- (void)refreshTemplates {
    UIView *card = [self viewWithTag:8201];
    WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:self.customer];
    NSMutableArray<NSString *> *scripts = [[WXRepCommon templatesForScene:scene] mutableCopy];
    [scripts sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger first = [WXRepCommon useCountForScene:scene text:a];
        NSUInteger second = [WXRepCommon useCountForScene:scene text:b];
        return first == second ? [a compare:b] : (first > second ? NSOrderedAscending : NSOrderedDescending);
    }];
    NSString *local = self.selectedLocalScript ?: (scripts.count ? scripts[self.batch % scripts.count] :
        [WXRepAIService localTemplateFor:self.customer]);
    NSString *webPrompt = self.aiText.length ? self.aiText : WXRepBuildWebPrompt(self.customer, nil);
    self.shownScripts = @[local ?: @"", webPrompt ?: @""];
    for (NSUInteger index = 0; index < self.draftButtons.count; index++) {
        NSString *original = self.shownScripts[index];
        UIButton *button = self.draftButtons[index];
        NSString *draft = self.editedDrafts[@(index)] ?: (index == 0 ? [WXRepCommon renderTemplate:original forCustomer:self.customer] : original);
        [button setTitle:draft forState:UIControlStateNormal];
        [button setTitle:draft forState:UIControlStateDisabled];
        button.accessibilityLabel = original.length ? nil : draft;
        button.enabled = original.length > 0;
    }
    NSDictionary *webSite = [WXRepCommon defaultAiWebSite];
    NSString *siteName = [webSite[@"name"] isKindOfClass:[NSString class]] && [webSite[@"name"] length] ? webSite[@"name"] : @"AI 网页";
    UIButton *ai = (UIButton *)[card viewWithTag:8454];
    [ai setTitle:@"网页设置" forState:UIControlStateNormal];
    ai.enabled = YES;
    [(UILabel *)[card viewWithTag:8453] setText:@"本地话术（长按直接复制）"];
    UIButton *aiSwap = (UIButton *)[card viewWithTag:8502];
    UIButton *aiMore = (UIButton *)[card viewWithTag:8603];
    [aiSwap setTitle:@"复制提示词" forState:UIControlStateNormal];
    aiSwap.enabled = YES;
    aiSwap.alpha = 1.0;
    [aiMore setTitle:[NSString stringWithFormat:@"复制并去 %@", siteName] forState:UIControlStateNormal];
    aiMore.enabled = YES;
    aiMore.alpha = 1.0;
    aiMore.menu = [self webAISiteMenu];
    aiMore.showsMenuAsPrimaryAction = NO;
    [aiMore removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    [aiMore addTarget:self action:@selector(onCopyAndOpenWebAI) forControlEvents:UIControlEventTouchUpInside];
    ((UIButton *)[card viewWithTag:8602]).menu = [self followUpMenuForDraft:0];
    CGFloat cardW = MIN(self.bounds.size.width - 28, 440);
    if (cardW > 40) [self updateDraftBoxHeightsForCardWidth:cardW];
    [[card viewWithTag:8206] setNeedsLayout];
    [self setNeedsLayout];
}

- (UIMenu *)webAISiteMenu {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (NSDictionary *site in [WXRepCommon aiWebSites]) {
        NSString *name = [site[@"name"] isKindOfClass:[NSString class]] ? site[@"name"] : @"AI 网页";
        NSString *url = [site[@"url"] isKindOfClass:[NSString class]] ? site[@"url"] : @"";
        if (!url.length) continue;
        [actions addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"复制并打开 %@", name] image:nil identifier:nil handler:^(__kindof UIAction *act) {
            [self copyPromptAndOpenURL:url siteName:name];
        }]];
    }
    return [UIMenu menuWithTitle:@"选择要打开的 AI 网页" children:actions];
}

static void WXRepOpenURLInSafari(NSString *urlStr);

- (void)copyPromptAndOpenURL:(NSString *)urlStr siteName:(NSString *)siteName {
    NSString *prompt = self.editedDrafts[@1] ?: (self.shownScripts.count > 1 ? self.shownScripts[1] : WXRepBuildWebPrompt(self.customer, nil));
    if (prompt.length) [UIPasteboard generalPasteboard].string = prompt;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    WXRepToast([NSString stringWithFormat:@"已复制提示词，正在打开 %@", siteName ?: @"AI 网页"]);
    WXRepOpenURLInSafari(urlStr);
}

- (void)onCopyAndOpenWebAI {
    NSDictionary *site = [WXRepCommon defaultAiWebSite];
    [self copyPromptAndOpenURL:(site[@"url"] ?: @"https://chat.deepseek.com") siteName:(site[@"name"] ?: @"DeepSeek")];
}

- (void)copyDraftAtIndex:(NSUInteger)index {
    if (index >= self.shownScripts.count) return;
    NSString *original = self.shownScripts[index];
    if (!original.length) return;
    NSString *text = self.editedDrafts[@(index)] ?: [WXRepCommon renderTemplate:original forCustomer:self.customer];
    if (!text.length) return;
    [UIPasteboard generalPasteboard].string = text;
    if (index == 0) {
        self.selectedLocalScript = original;
        WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:self.customer];
        [WXRepCommon bumpUseCountForScene:scene text:original];
    }
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [haptic impactOccurred];
    UIView *box = [[self viewWithTag:8201] viewWithTag:8410 + (NSInteger)index];
    if (box) {
        box.layer.borderColor = [WXRepTheme accent].CGColor;
        box.layer.borderWidth = 2.0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            box.layer.borderColor = [WXRepTheme line].CGColor;
            box.layer.borderWidth = 1.0;
        });
    }
    WXRepToast(@"已复制话术，去聊天框粘贴即可");
}

- (void)onLongPressDraft:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    NSInteger index = gr.view.tag - 8410;
    if (index >= 0) [self copyDraftAtIndex:(NSUInteger)index];
}

@class WXRepWebAIVC;

- (void)onAIAction {
    if (self.hostController) {
        UIViewController *webVC = (UIViewController *)[[NSClassFromString(@"WXRepWebAIVC") alloc] init];
        if (webVC) {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:webVC];
            nav.modalPresentationStyle = UIModalPresentationPageSheet;
            nav.navigationBar.tintColor = [WXRepTheme brand];
            __weak typeof(self) weakSelf = self;
            __weak UINavigationController *weakNav = nav;
            webVC.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
                [UIAction actionWithTitle:@"关闭" image:nil identifier:nil handler:^(__kindof UIAction *action) {
                    [weakNav dismissViewControllerAnimated:YES completion:^{
                        [weakSelf reload];
                    }];
                }]];
            [self.hostController presentViewController:nav animated:YES completion:nil];
            return;
        }
    }
    [self exitFollowUpThen:^{
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepBallSettingsNotification object:nil userInfo:@{@"AI":@YES}];
    }];
}

- (void)onAISwap {
    [self copyDraftAtIndex:1];
}

- (void)exitFollowUpThen:(void (^)(void))completion {
    if (self.hostController) {
        [self.hostController dismissViewControllerAnimated:YES completion:completion];
    } else {
        [self closeSelf];
        [WXRepurchaseBall dismissPanel];
        dispatch_async(dispatch_get_main_queue(), completion);
    }
}

- (void)onOpenChat {
    NSString *wxid = [self.customer.wxid copy];
    if (!wxid.length || [wxid hasPrefix:@"__"] || [wxid hasSuffix:@"@chatroom"]) {
        WXRepToast(@"暂时无法打开此客户聊天，已复制的话术仍可粘贴");
        return;
    }
    [self exitFollowUpThen:^{
        WXRepDismissWorkspaceBeforeChat(^{
            UIViewController *visible = [WXContactHelper activeChatNavigationController].visibleViewController
                ?: WXRepVisibleChatHost();
            if ([WXContactHelper isChatForWxid:wxid controller:visible]) return;
            BOOL requested = [WXContactHelper openChatForWxid:wxid inNavigationController:visible.navigationController];
            void (^verify)(void) = ^{
                UIViewController *destination = [WXContactHelper activeChatNavigationController].visibleViewController
                    ?: WXRepVisibleChatHost();
                NSString *account = [WXContactHelper accountForChatController:destination];
                if ([account isEqualToString:wxid]) return;
                if (!requested) {
                    WXRepToast(@"未能打开指定客户聊天，已复制的话术仍可粘贴");
                } else {
                    NSLog(@"[WeChatRepurchase] Direct chat accepted; destination not confirmed (%@)",
                        NSStringFromClass(destination.class));
                }
            };
            if (requested) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), verify);
            } else {
                verify();
            }
        });
    }];
}
- (void)onEditDraft:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.shownScripts.count) return;
    NSString *original = self.shownScripts[index];
    if (!original.length) return;

    WXRepDraftEditorVC *editor = [WXRepDraftEditorVC new];
    editor.draft = self.editedDrafts[@(index)] ?: [WXRepCommon renderTemplate:original forCustomer:self.customer];
    __weak WXRepDetailPanel *weakSelf = self;
    editor.onCopy = ^(NSString *text) {
        WXRepDetailPanel *strong = weakSelf;
        [UIPasteboard generalPasteboard].string = text;
        if (strong && index < (NSInteger)strong.shownScripts.count &&
            [strong.shownScripts[index] isEqualToString:original]) {
            strong.editedDrafts[@(index)] = text;
            if (index == 0) {
                strong.selectedLocalScript = original;
                WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:strong.customer];
                [WXRepCommon bumpUseCountForScene:scene text:original];
            }
            [strong refreshTemplates];
        }
        WXRepToast(@"草稿已复制，可粘贴到聊天框");
    };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:editor];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    UIViewController *presenter = WXRepPresenterForView(self);
    [presenter presentViewController:navigation animated:YES completion:nil];
}

- (void)generateDraftsUsingCache:(BOOL)useCache {
    if (self.aiLoading || ![self hasAIConfiguration]) return;
    self.aiLoading = YES;
    if (!useCache) self.aiVariationSeed += 1;
    NSString *previousDraft = useCache ? nil : (self.editedDrafts[@1] ?: self.aiText);
    [self refreshTemplates];

    __weak WXRepDetailPanel *weakSelf = self;
    [WXRepAIService generateForCustomer:self.customer
                             avoidDraft:previousDraft
                          variationSeed:self.aiVariationSeed
                               useCache:useCache
                             completion:^(NSString *draft, NSString *source) {
        WXRepDetailPanel *strong = weakSelf;
        if (!strong) return;
        strong.aiLoading = NO;
        BOOL generated = draft.length && ([source hasPrefix:@"AI"] || (useCache && [source hasPrefix:@"缓存"]));
        if (generated) {
            if ([draft isEqualToString:strong.aiText]) {
                strong.aiSource = source;
                [strong refreshTemplates];
                WXRepToast(@"这次生成的内容相同，可以再换一句");
                return;
            }
            strong.aiText = draft;
            strong.aiSource = source;
            [strong.editedDrafts removeObjectForKey:@1];
        } else {
            strong.aiSource = @"failed";
            NSString *err = [WXRepAIService lastErrorMessage];
            if (strong.aiText.length) {
                WXRepToast(err.length ? [NSString stringWithFormat:@"%@（已保留原草稿）", err] : @"换一句失败，已保留原草稿");
            } else if (err.length) {
                WXRepToast(err);
            }
        }
        [strong refreshTemplates];
    }];
}

- (void)onOpenLibrary {
    @try {
        WXRepLibraryVC *lib = [[WXRepLibraryVC alloc] init];
        lib.pickingDraft = YES;
        lib.focusScene = [WXRepurchaseEngine sceneForCustomer:self.customer];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:lib];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        UIViewController *host = WXRepPresenterForView(self);
        if (!host) { WXRepToast(@"暂时无法打开话术库"); return; }
        [host presentViewController:nav animated:YES completion:nil];
    } @catch (NSException *e) { WXRepToast(@"打开话术库失败"); }
}

/// v1.3.0：接收话术库选中的一条，填到作战卡第一条。
- (void)onScriptPicked:(NSNotification *)n {
    NSString *text = n.userInfo[@"text"];
    if (![text isKindOfClass:[NSString class]] || ![(NSString *)text length]) return;
    self.selectedLocalScript = text;
    [self.editedDrafts removeObjectForKey:@0];
    [self refreshTemplates];
    WXRepToast(@"已选用话术，点草稿即可编辑");
}

- (void)onSwap {
    WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:self.customer];
    NSUInteger count = [WXRepCommon templatesForScene:scene].count;
    self.batch = count ? (self.batch + 1) % count : 0;
    self.selectedLocalScript = nil;
    [self.editedDrafts removeObjectForKey:@0];
    [self refreshTemplates];
}

- (UIMenu *)followUpMenuForDraft:(NSUInteger)index {
    __weak typeof(self) weakSelf = self;
    UIAction *favorite = [UIAction actionWithTitle:@"收藏当前草稿" image:[UIImage systemImageNamed:@"bookmark"]
        identifier:nil handler:^(UIAction *action) { [weakSelf adoptDraftAtIndex:index]; }];
    UIAction *copyAction = [UIAction actionWithTitle:@"复制当前草稿" image:[UIImage systemImageNamed:@"doc.on.doc"]
        identifier:nil handler:^(UIAction *action) { [weakSelf copyDraftAtIndex:index]; }];
    if (index == 1) return [UIMenu menuWithTitle:@"AI 草稿" children:@[favorite, copyAction]];
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    [actions addObject:copyAction];
    [actions addObject:[UIAction actionWithTitle:@"打开话术库" image:[UIImage systemImageNamed:@"text.book.closed"]
        identifier:nil handler:^(UIAction *action) { [weakSelf onOpenLibrary]; }]];
    [actions addObject:favorite];
    [actions addObject:[UIAction actionWithTitle:@"查看判断依据" image:[UIImage systemImageNamed:@"info.circle"]
        identifier:nil handler:^(UIAction *action) { [weakSelf showFollowUpEvidence]; }]];
    [actions addObject:[UIAction actionWithTitle:@"客户跟进设置" image:[UIImage systemImageNamed:@"slider.horizontal.3"]
        identifier:nil handler:^(UIAction *action) { [weakSelf onCustom]; }]];
    return [UIMenu menuWithTitle:@"跟进工具" children:actions];
}

- (void)showFollowUpEvidence {
    NSString *message = [NSString stringWithFormat:@"%@\n\n%@", self.customer.reason ?: @"", self.customer.basis ?: @""];
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"判断依据"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    WXRepPresentAlert(self, alert);
}

- (void)adoptDraftAtIndex:(NSUInteger)draftIndex {
    @try {
        NSString *original = draftIndex < self.shownScripts.count ? self.shownScripts[draftIndex] : nil;
        NSString *draft = self.editedDrafts[@(draftIndex)] ?: original;
        if (!draft.length) { WXRepToast(@"还没有可收藏的草稿"); return; }
        WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:self.customer];
        BOOL added = [WXRepCommon adoptText:draft forScene:scene];
        WXRepToast(added ? [NSString stringWithFormat:@"已收藏到「%@」话术库", [WXRepCommon sceneTitle:scene]]
                         : @"这条已经在话术库里了");
    } @catch (NSException *e) { WXRepToast(@"采用失败"); }
}

- (void)onRename {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"给客户改个称呼"
                                                                message:@"只影响复购管家的显示，不改积分插件数据"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = self.customer.name; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) {
        NSString *n = ac.textFields.firstObject.text;
        [WXRepCommon setCustomName:n forWxid:self.customer.wxid];
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        WXRepToast(@"已改名");
        [self closeSelf];
        WXRepRestoreHostKeyWindow();
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        WXRepRestoreHostKeyWindow();
    }]];
    WXRepPresentAlert(self, ac);
}

- (void)onFollow {
    NSDictionary *latest = [WXRepCommon latestFollowUpForWxid:self.customer.wxid];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.calendar = [WXRepCommon businessCalendar];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyy-MM-dd";
    formatter.lenient = NO;
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:latest ? @"更新跟进结果" : @"记录跟进结果"
                                                                message:@"结果可自填。预约日期可留空，填写时使用年-月-日。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"例如 等客户回复";
        tf.text = latest[@"result"];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"备注（可不填）";
        tf.text = latest[@"note"];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"预约日期（可不填）";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        NSDate *scheduled = self.customer.scheduledFollowUp;
        if (scheduled && [[WXRepCommon dayKey:scheduled] compare:[WXRepCommon todayKey]] == NSOrderedDescending) {
            tf.text = [formatter stringFromDate:scheduled];
        }
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"已跟进（7 天后提醒）" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) {
        NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        NSString *result = [ac.textFields[0].text stringByTrimmingCharactersInSet:spaces];
        if (!result.length) result = @"已跟进";
        NSDate *next7 = [[WXRepCommon businessCalendar] dateByAddingUnit:NSCalendarUnitDay value:7 toDate:[NSDate date] options:0];
        if (![WXRepCommon saveFollowUpForWxid:self.customer.wxid name:self.customer.name
            result:result note:ac.textFields[1].text nextDate:next7]) {
            WXRepToast(@"跟进记录保存失败，请重试");
            return;
        }
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        WXRepToast(@"已记录跟进，7 天后再提醒");
        [self closeSelf];
        WXRepRestoreHostKeyWindow();
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) {
        NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        NSString *result = [ac.textFields[0].text stringByTrimmingCharactersInSet:spaces];
        NSString *input = [ac.textFields[2].text stringByTrimmingCharactersInSet:spaces];
        NSDate *date = input.length ? [formatter dateFromString:input] : nil;
        if (!result.length || (input.length && (!date || ![[formatter stringFromDate:date] isEqualToString:input]))) {
            WXRepToast(@"请填跟进结果，预约日期格式为年-月-日");
            return;
        }
        if (date && [[WXRepCommon dayKey:date] compare:[WXRepCommon todayKey]] == NSOrderedAscending) {
            WXRepToast(@"预约日期不能早于今天");
            return;
        }
        if (![WXRepCommon saveFollowUpForWxid:self.customer.wxid name:self.customer.name
            result:result note:ac.textFields[1].text nextDate:date]) {
            WXRepToast(@"跟进记录保存失败，请重试");
            return;
        }
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        WXRepToast(@"已记录本次跟进");
        [self closeSelf];
        WXRepRestoreHostKeyWindow();
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        WXRepRestoreHostKeyWindow();
    }]];
    WXRepPresentAlert(self, ac);
}

- (void)onCustom {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"这个客户单独设置"
                                                                message:@"只影响本插件的提醒判断，不改积分数据"
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"手动指定进货周期（天）"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self askManualCycle]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"延后 7 天再提醒"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [WXRepCommon setMuteDays:7 forWxid:self.customer.wxid];
        [self afterOverride:@"已延后 7 天"];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"这个客户永不提醒"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [WXRepCommon setMuteDays:999 forWxid:self.customer.wxid];
        [self afterOverride:@"已设为永不提醒"];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复自动判断"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [WXRepCommon clearOverrideForWxid:self.customer.wxid];
        [self afterOverride:@"已恢复自动判断"];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    WXRepPresentAlert(self, ac);
}

- (void)askManualCycle {
    NSInteger minCycle = [WXRepCommon minCycleDays];
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"手动进货周期"
                                                                message:[NSString stringWithFormat:@"填这个客户大约多少天进一次货（%ld ～ 180 天），例如 30。填 0 恢复自动计算。", (long)minCycle]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeNumberPad;
        double cur = [WXRepCommon manualCycleForWxid:self.customer.wxid];
        tf.text = cur > 0 ? [NSString stringWithFormat:@"%.0f", cur] : @"";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) {
        NSString *raw = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        double v = raw.length ? [raw doubleValue] : 0;
        if (v < 0 || (v > 0 && (v < (double)minCycle || v > 180.0))) {
            WXRepToast([NSString stringWithFormat:@"周期需在 %ld ～ 180 天之间，或填 0 恢复自动", (long)minCycle]);
            WXRepRestoreHostKeyWindow();
            return;
        }
        [WXRepCommon setManualCycle:v forWxid:self.customer.wxid];
        [self afterOverride:v > 0 ? @"周期已更新" : @"已恢复自动周期"];
        WXRepRestoreHostKeyWindow();
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        WXRepRestoreHostKeyWindow();
    }]];
    WXRepPresentAlert(self, ac);
}

- (void)afterOverride:(NSString *)msg {
    [WXRepurchaseEngine invalidate];
    [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
    WXRepToast(msg);
    [self closeSelf];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)closeSelf {
    if (self.hostController) {
        [self.hostController dismissViewControllerAnimated:YES completion:^{
            WXRepRestoreHostKeyWindow();
        }];
        return;
    }
    UIView *parent = self.superview;
    [self removeFromSuperview];
    for (UIView *v in parent.subviews) {
        if ([v isKindOfClass:[WXRepTodayPanel class]]) [(WXRepTodayPanel *)v reload];
    }
    WXRepRestoreHostKeyWindow();
}
@end

#pragma mark - 话术模板编辑

@interface WXRepTemplateEditVC : UIViewController
@property (nonatomic, assign) WXRepState state;
@property (nonatomic, strong) NSArray<UITextView *> *fields;
@end

@implementation WXRepTemplateEditVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = [NSString stringWithFormat:@"%@话术", [WXRepCommon stateTitle:self.state]];
    self.view.backgroundColor = [WXRepTheme pageBg];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self action:@selector(save)];
    NSArray *tpl = [WXRepCommon templatesForState:self.state];
    WXRepStack *stack = [[WXRepStack alloc] initWithFrame:self.view.bounds];
    stack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:stack];

    UILabel *tip = [WXRepTheme label:@"写下你自己的口吻，插件会按状态自动选用。留空的行不会保存。"
                                font:[WXRepTheme f12] color:[WXRepTheme ink3]];
    [stack add:tip height:34 gap:8];

    NSMutableArray *fs = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UILabel *tag = [WXRepTheme label:[NSString stringWithFormat:@"第 %ld 条", (long)(i + 1)]
                                    font:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]
                                   color:[WXRepTheme ink2]];
        [stack add:tag height:18 gap:4];
        UIView *box = [WXRepTheme cardWithFrame:CGRectZero];
        UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(8, 6, 100, 66)];
        tv.font = [WXRepTheme f13];
        tv.textColor = [WXRepTheme ink];
        tv.backgroundColor = [UIColor clearColor];
        tv.text = (i < (NSInteger)tpl.count) ? tpl[i] : @"";
        tv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [box addSubview:tv];
        [stack add:box height:80 gap:14];
        [fs addObject:tv];
    }
    self.fields = fs;
}
- (void)save {
    NSMutableArray *out = [NSMutableArray array];
    for (UITextView *tv in self.fields) {
        NSString *s = [tv.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (s.length) [out addObject:s];
    }
    if (out.count == 0) { WXRepToast(@"至少留一条话术"); return; }
    [WXRepCommon setTemplates:out forState:self.state];
    WXRepToast(@"已保存");
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - 通用大号自适应多行文本编辑器

@interface WXRepTextEditorVC : UIViewController <UITextViewDelegate>
@property (nonatomic, copy) NSString *editorTitle;
@property (nonatomic, copy) NSString *editorHint;
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic, copy) NSArray<NSString *> *insertTokens;
@property (nonatomic, assign) BOOL allowEmpty;
@property (nonatomic, assign) BOOL showClearButton;
@property (nonatomic, copy) void (^onSave)(NSString *text);
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *placeholderLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) NSLayoutConstraint *tvHeightConstraint;
@end

@implementation WXRepTextEditorVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.editorTitle ?: @"编辑内容";
    self.view.backgroundColor = WXUIBackground();
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(onSaveTap)];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    self.scrollView = scroll;

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    if (self.editorHint.length) {
        UILabel *hintL = [WXRepTheme label:self.editorHint font:[UIFont systemFontOfSize:13] color:[WXRepTheme ink2]];
        hintL.numberOfLines = 0;
        [stack addArrangedSubview:hintL];
    }

    if (self.insertTokens.count) {
        UIScrollView *chipBar = [UIScrollView new];
        chipBar.showsHorizontalScrollIndicator = NO;
        [chipBar.heightAnchor constraintEqualToConstant:34].active = YES;
        UIStackView *chips = [UIStackView new];
        chips.axis = UILayoutConstraintAxisHorizontal;
        chips.spacing = 8;
        chips.translatesAutoresizingMaskIntoConstraints = NO;
        [chipBar addSubview:chips];
        [NSLayoutConstraint activateConstraints:@[
            [chips.leadingAnchor constraintEqualToAnchor:chipBar.leadingAnchor],
            [chips.trailingAnchor constraintEqualToAnchor:chipBar.trailingAnchor],
            [chips.topAnchor constraintEqualToAnchor:chipBar.topAnchor],
            [chips.bottomAnchor constraintEqualToAnchor:chipBar.bottomAnchor],
            [chips.heightAnchor constraintEqualToAnchor:chipBar.heightAnchor]
        ]];
        for (NSString *tok in self.insertTokens) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:[NSString stringWithFormat:@"+ %@", tok] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
            b.tintColor = [WXRepTheme brand];
            b.backgroundColor = [WXRepTheme brandSoft];
            b.layer.cornerRadius = 8;
            b.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
            __weak typeof(self) weakSelf = self;
            [b addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                [weakSelf insertToken:tok];
            }] forControlEvents:UIControlEventTouchUpInside];
            [chips addArrangedSubview:b];
        }
        [stack addArrangedSubview:chipBar];
    }

    UIView *box = [UIView new];
    box.backgroundColor = WXUISurface();
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.cornerRadius = WXUICardRadius;
    [WXMemberUI applyHairlineBorderToLayer:box.layer traitCollection:self.traitCollection];

    UITextView *tv = [UITextView new];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.font = [UIFont systemFontOfSize:16];
    tv.textColor = [WXRepTheme ink];
    tv.backgroundColor = [UIColor clearColor];
    tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    tv.scrollEnabled = NO;
    tv.delegate = self;
    tv.text = self.initialText ?: @"";
    [box addSubview:tv];
    self.textView = tv;

    UILabel *ph = [WXRepTheme label:self.placeholder ?: @"请输入内容…" font:[UIFont systemFontOfSize:16] color:[UIColor placeholderTextColor]];
    ph.translatesAutoresizingMaskIntoConstraints = NO;
    ph.numberOfLines = 0;
    ph.hidden = tv.text.length > 0;
    [box addSubview:ph];
    self.placeholderLabel = ph;

    self.tvHeightConstraint = [tv.heightAnchor constraintEqualToConstant:150];
    self.tvHeightConstraint.active = YES;
    [NSLayoutConstraint activateConstraints:@[
        [tv.topAnchor constraintEqualToAnchor:box.topAnchor],
        [tv.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
        [ph.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],
        [ph.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:15],
        [ph.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-15],
    ]];
    [stack addArrangedSubview:box];

    UIStackView *footRow = [UIStackView new];
    footRow.axis = UILayoutConstraintAxisHorizontal;
    footRow.distribution = UIStackViewDistributionEqualSpacing;
    UILabel *cnt = [WXRepTheme label:@"" font:[UIFont systemFontOfSize:12] color:[WXRepTheme ink2]];
    self.countLabel = cnt;
    [footRow addArrangedSubview:cnt];
    if (self.showClearButton) {
        UIButton *clr = [UIButton buttonWithType:UIButtonTypeSystem];
        [clr setTitle:@"清空内容" forState:UIControlStateNormal];
        clr.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        clr.tintColor = [UIColor systemRedColor];
        __weak typeof(self) weakSelf = self;
        [clr addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakSelf.textView.text = @"";
            [weakSelf updateEditorLayout];
        }] forControlEvents:UIControlEventTouchUpInside];
        [footRow addArrangedSubview:clr];
    }
    [stack addArrangedSubview:footRow];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-280]
    ]];
    [self updateEditorLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateEditorLayout];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.textView becomeFirstResponder];
}

- (void)insertToken:(NSString *)tok {
    [self.textView insertText:tok];
    [self updateEditorLayout];
}

- (void)textViewDidChange:(UITextView *)textView {
    [self updateEditorLayout];
}

- (void)updateEditorLayout {
    self.placeholderLabel.hidden = self.textView.text.length > 0;
    self.countLabel.text = [NSString stringWithFormat:@"当前 %lu 字 · 随字数自动增高", (unsigned long)self.textView.text.length];
    CGFloat width = self.textView.bounds.size.width;
    if (width <= 20) width = MAX(280, self.view.bounds.size.width - 32);
    CGSize fit = [self.textView sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat maxH = MAX(220, self.view.bounds.size.height * 0.44);
    CGFloat target = MAX(150, ceil(fit.height) + 12);
    if (target > maxH) {
        self.textView.scrollEnabled = YES;
        self.tvHeightConstraint.constant = maxH;
    } else {
        self.textView.scrollEnabled = NO;
        self.tvHeightConstraint.constant = target;
    }
}

- (void)onSaveTap {
    NSString *val = [self.textView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if (!self.allowEmpty && !val.length) {
        WXRepToast(@"内容不能为空");
        return;
    }
    if (self.onSave) self.onSave(val);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - 话术库（v1.4.0：8 类情形 + 使用次数排行 + 变量 + 一键回填作战卡）

@interface WXRepLibraryVC () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSArray<NSNumber *> *groups;   // 情形顺序（WXRepScene）
@property (nonatomic, assign) NSInteger selectedRow;
@property (nonatomic, assign) NSInteger selectedSection;
@property (nonatomic, assign) NSInteger expandedSection;
@property (nonatomic, weak) UITableView *libraryTable;
@end

@implementation WXRepLibraryVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"话术库";
    self.view.backgroundColor = [WXRepTheme pageBg];
    self.groups = [WXRepCommon allScenes];
    self.selectedRow = -1;
    self.selectedSection = -1;
    self.expandedSection = -1;
    if (self.pickingDraft) {
        NSUInteger focus = [self.groups indexOfObject:@(self.focusScene)];
        if (focus != NSNotFound) self.expandedSection = (NSInteger)focus;
    }

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                             target:self action:@selector(closeLib)];

    // 话术库导语做成工作台风格的卡片（之前是裸文本，视觉上很素）
    UIView *introCard = [WXRepTheme cardWithFrame:CGRectZero];
    introCard.tag = 9100;
    UILabel *intro = [WXRepTheme label:@"点开分类查看话术，也可在分类内新增。"
                                  font:[WXRepTheme f13] color:[WXRepTheme ink2]];
    intro.tag = 9101;
    intro.numberOfLines = 0;
    [introCard addSubview:intro];

    UITableView *t = [[UITableView alloc]
        initWithFrame:CGRectZero
                style:UITableViewStyleGrouped];
    t.translatesAutoresizingMaskIntoConstraints = NO;
    t.dataSource = self;
    t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 68;
    t.backgroundColor = [WXRepTheme pageBg];

    t.separatorStyle = UITableViewCellSeparatorStyleNone;  // 脚本行已是卡片，不再画分割线
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    [header addSubview:introCard];
    t.tableHeaderView = header;

    [self.view addSubview:t];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [t.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [t.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [t.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.libraryTable = t;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *t = self.libraryTable;
    UIView *header = t.tableHeaderView;
    UIView *introCard = [header viewWithTag:9100];
    UILabel *intro = (UILabel *)[header viewWithTag:9101];
    CGFloat w = t.bounds.size.width;
    if (header && introCard && intro && w > 0) {
        CGFloat pad = [WXRepTheme pad];
        CGFloat textW = MAX(0, w - 2 * pad - 32);
        CGSize fit = [intro sizeThatFits:CGSizeMake(textW, CGFLOAT_MAX)];
        CGFloat cardH = ceil(fit.height) + 32.0;
        CGRect cf = CGRectMake(pad, 8, w - 2 * pad, cardH);
        if (!CGRectEqualToRect(introCard.frame, cf)) introCard.frame = cf;
        CGRect lf = CGRectMake(16, 16, textW, ceil(fit.height));
        if (!CGRectEqualToRect(intro.frame, lf)) intro.frame = lf;
        CGFloat h = cardH + 16.0;
        if (fabs(header.frame.size.width - w) > 0.5 || fabs(header.frame.size.height - h) > 0.5) {
            header.frame = CGRectMake(0, 0, w, h);
            t.tableHeaderView = header;
        }
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) {
        WXRepRestoreHostKeyWindow();
    }
}

- (void)closeLib {
    if (self.navigationController.viewControllers.firstObject == self) {
        [self.navigationController dismissViewControllerAnimated:YES completion:^{
            WXRepRestoreHostKeyWindow();
        }];
    } else if (self.navigationController) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:^{
            WXRepRestoreHostKeyWindow();
        }];
    }
}

- (WXRepScene)sceneForSection:(NSInteger)s {
    if (s < 0 || s >= (NSInteger)self.groups.count) return WXRepSceneActive;
    return (WXRepScene)[self.groups[s] integerValue];
}

/// 该情形的话术，按使用次数从高到低（排行只影响显示顺序）
- (NSArray *)sortedScriptsForScene:(WXRepScene)sc {
    NSMutableArray *sorted = [[WXRepCommon templatesForScene:sc] mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger ca = [WXRepCommon useCountForScene:sc text:a];
        NSUInteger cb = [WXRepCommon useCountForScene:sc text:b];
        if (ca != cb) return ca > cb ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    return sorted;
}

#pragma mark 表格数据
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == self.expandedSection ? [WXRepCommon templatesForScene:[self sceneForSection:s]].count : 0;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    WXRepScene sc = [self sceneForSection:s];
    NSUInteger n = [WXRepCommon templatesForScene:sc].count;
    NSString *mark = (self.pickingDraft && sc == self.focusScene) ? @"  当前客户" : @"";
    return [NSString stringWithFormat:@"%@（%lu 条）%@", [WXRepCommon sceneTitle:sc], (unsigned long)n, mark];
}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    BOOL expanded = self.expandedSection == s;
    WXRepScene sc = [self sceneForSection:s];
    NSUInteger n = [WXRepCommon templatesForScene:sc].count;
    CGFloat w = t.bounds.size.width;
    // 分区头做成工作台风格的卡片：16pt 加粗标题 + 条数徽标，整卡点按区 48pt；
    // 展开时右侧是 ghost 风格的“＋ 新增”按钮（之前是裸文本按钮）。
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 56)];
    UIView *card = [WXRepTheme cardWithFrame:CGRectMake([WXRepTheme pad], 4, w - 2 * [WXRepTheme pad], 48)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [v addSubview:card];
    UILabel *countPill = [WXRepTheme pill:[NSString stringWithFormat:@"%lu 条", (unsigned long)n]
                                    color:expanded ? [WXRepTheme accent] : [WXRepTheme ink3]];
    CGFloat pillW = countPill.bounds.size.width;
    CGFloat cardW = card.bounds.size.width;
    CGFloat rightReserve = expanded ? pillW + 108 : pillW + 24;  // 新增按钮 76 + 两处 8pt 间距
    UIButton *toggle = [UIButton buttonWithType:UIButtonTypeSystem];
    NSString *mark = (self.pickingDraft && sc == self.focusScene) ? @" · 当前客户" : @"";
    [toggle setTitle:[NSString stringWithFormat:@"%@  %@%@", expanded ? @"▾" : @"▸",
        [WXRepCommon sceneTitle:sc], mark] forState:UIControlStateNormal];
    [toggle setTitleColor:[WXRepTheme ink] forState:UIControlStateNormal];
    toggle.titleLabel.font = [WXRepTheme f15b];
    toggle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    toggle.frame = CGRectMake(16, 0, MAX(0, cardW - 16 - rightReserve), 48);
    toggle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    toggle.accessibilityValue = expanded ? @"已展开" : @"已收起";
    toggle.tag = s;
    [toggle addTarget:self action:@selector(toggleLibrarySection:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:toggle];
    countPill.frame = CGRectMake(cardW - 16 - (expanded ? 76 + 8 : 0) - pillW, 14, pillW, 20);
    countPill.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [card addSubview:countPill];
    if (!expanded) return v;
    UIButton *add = [WXRepTheme ghostButton:@"＋ 新增"];
    add.tag = 9000 + s;
    [add addTarget:self action:@selector(onAddInSection:) forControlEvents:UIControlEventTouchUpInside];
    add.frame = CGRectMake(cardW - 16 - 76, 8, 76, 32);
    add.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [card addSubview:add];
    return v;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return 56; }

- (void)toggleLibrarySection:(UIButton *)sender {
    self.expandedSection = self.expandedSection == sender.tag ? -1 : sender.tag;
    [self.libraryTable reloadData];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *rid = @"libCell";
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:rid];
    if (!c) {
        // 脚本行做成卡片（之前是默认 subtitle 单元格、13pt 裸文本）。卡片与正文
        // 用 Auto Layout 约束，保证自动行高仍按话术长度自适应。
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
        c.backgroundColor = [UIColor clearColor];
        c.contentView.backgroundColor = [UIColor clearColor];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UIView *card = [WXRepTheme cardWithFrame:CGRectZero];
        card.tag = 9201;
        card.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:card];
        [NSLayoutConstraint activateConstraints:@[
            [card.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:6],
            [card.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],
            [card.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],
            [card.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-6],
        ]];
        UILabel *body = [WXRepTheme label:@"" font:[WXRepTheme f15] color:[WXRepTheme ink]];
        body.tag = 9202;
        body.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:body];
        UILabel *badge = [WXRepTheme pill:@"" color:[WXRepTheme ink3]];
        badge.tag = 9203;
        badge.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:badge];
        [NSLayoutConstraint activateConstraints:@[
            [body.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
            [body.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
            [body.trailingAnchor constraintEqualToAnchor:badge.leadingAnchor constant:-8],
            [body.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
            [badge.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
            [badge.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
            [badge.heightAnchor constraintEqualToConstant:20],
        ]];
    }
    WXRepScene sc = [self sceneForSection:ip.section];
    NSArray *tpl = [self sortedScriptsForScene:sc];
    NSString *text = (ip.row < (NSInteger)tpl.count) ? tpl[ip.row] : @"";
    UIView *card = [c.contentView viewWithTag:9201];
    UILabel *body = (UILabel *)[card viewWithTag:9202];
    UILabel *badge = (UILabel *)[card viewWithTag:9203];
    body.text = text;
    BOOL selected = (ip.section == self.selectedSection && ip.row == self.selectedRow);
    NSUInteger used = [WXRepCommon useCountForScene:sc text:text];
    // 选中态用主题色：描边 + 浅底 +“已选”徽标；未选中显示使用次数徽标。
    if (selected) {
        card.layer.borderWidth = 2;
        card.layer.borderColor = [WXRepTheme accent].CGColor;
        card.backgroundColor = [[WXRepTheme accent] colorWithAlphaComponent:0.08];
        badge.text = @"  ✓ 已选  ";
        badge.backgroundColor = [WXRepTheme accent];
    } else {
        card.layer.borderWidth = 0;
        card.backgroundColor = [WXRepTheme card];
        if (used > 0) {
            badge.text = [NSString stringWithFormat:@"  已用 %lu 次  ", (unsigned long)used];
            badge.backgroundColor = [WXRepTheme ink3];
        } else {
            badge.text = @"";
            badge.backgroundColor = [UIColor clearColor];
        }
    }
    c.accessoryType = UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    WXRepScene sc = [self sceneForSection:ip.section];
    NSArray *tpl = [self sortedScriptsForScene:sc];
    if (ip.row >= (NSInteger)tpl.count) return;
    NSString *text = tpl[ip.row];
    if (!self.pickingDraft) {
        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"话术操作"
            message:text preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"编辑这条话术" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
                ed.editorTitle = @"编辑话术";
                ed.editorHint = [NSString stringWithFormat:@"情形：%@ · 点下方变量可直接插入", [WXRepCommon sceneTitle:sc]];
                ed.initialText = text;
                ed.placeholder = @"输入话术内容…";
                ed.insertTokens = @[@"{称呼}", @"{距上次}", @"{累计}", @"{周期}"];
                ed.allowEmpty = NO;
                __weak typeof(self) weakSelf = self;
                ed.onSave = ^(NSString *updated) {
                    NSMutableArray *m = [[WXRepCommon templatesForScene:sc] mutableCopy];
                    NSUInteger idx = [m indexOfObject:text];
                    if (idx != NSNotFound) m[idx] = updated;
                    else [m addObject:updated];
                    [WXRepCommon setTemplates:m forScene:sc];
                    [weakSelf.tableView reloadData];
                    WXRepToast(@"已保存修改");
                };
                [self.navigationController pushViewController:ed animated:YES];
            }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"复制模板" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                [UIPasteboard generalPasteboard].string = text;
                WXRepToast(@"已复制话术模板");
            }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = self.view.bounds;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    self.selectedSection = ip.section;
    self.selectedRow = ip.row;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepScriptPickedNotification"
                                                        object:nil userInfo:@{@"text": text}];
    [self closeLib];
}

/// 左滑删除
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    WXRepScene sc = [self sceneForSection:ip.section];
    // 按显示顺序（次数排序）定位到原始存储里的那一条再删
    NSArray *tpl = [self sortedScriptsForScene:sc];
    if (ip.row < 0 || ip.row >= (NSInteger)tpl.count) return;
    NSString *target = tpl[ip.row];
    NSMutableArray *m = [[WXRepCommon templatesForScene:sc] mutableCopy];
    NSUInteger idx = [m indexOfObject:target];
    if (idx == NSNotFound) return;
    if (m.count <= 1) {
        WXRepToast(@"每个情形至少保留一条话术");
        return;
    }
    [m removeObjectAtIndex:idx];
    [WXRepCommon setTemplates:m forScene:sc];
    self.selectedRow = -1; self.selectedSection = -1;
    [t reloadData];
    WXRepToast(@"已删除");
}

- (void)onAddInSection:(UIButton *)btn {
    NSInteger s = btn.tag - 9000;
    WXRepScene sc = [self sceneForSection:s];
    WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
    ed.editorTitle = @"新增话术";
    ed.editorHint = [NSString stringWithFormat:@"情形：%@ · 点下方变量可直接插入", [WXRepCommon sceneTitle:sc]];
    ed.initialText = @"";
    ed.placeholder = @"输入一条你自己的复购话术…";
    ed.insertTokens = @[@"{称呼}", @"{距上次}", @"{累计}", @"{周期}"];
    ed.allowEmpty = NO;
    __weak typeof(self) weakSelf = self;
    ed.onSave = ^(NSString *val) {
        NSMutableArray *m = [[WXRepCommon templatesForScene:sc] mutableCopy];
        [m addObject:val];
        [WXRepCommon setTemplates:m forScene:sc];
        [weakSelf.tableView reloadData];
        WXRepToast(@"已新增话术");
    };
    [self.navigationController pushViewController:ed animated:YES];
}

/// 拿到表格（viewDidLoad 里未存属性，按 tag 找不到时遍历子视图）
- (UITableView *)tableView {
    for (UIView *v in self.view.subviews) {
        if ([v isKindOfClass:[UITableView class]]) return (UITableView *)v;
    }
    return nil;
}
@end

#pragma mark - 小白保姆级 AI 配置指南 & 单配置独立表单页

static void WXRepOpenURLInSafari(NSString *urlString) {
    NSURL *url = [NSURL URLWithString:urlString ?: @""];
    if (!url) { WXRepToast(@"网址无效"); return; }
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
        if (!success) {
            [UIPasteboard generalPasteboard].string = urlString;
            WXRepToast(@"已复制注册网址，请到浏览器粘贴打开");
        }
    }];
}

@interface WXRepModelFormVC : UITableViewController
@property (nonatomic, assign) NSInteger editIndex;
@property (nonatomic, copy) NSDictionary *initialPreset;
@property (nonatomic, copy) void (^onSaved)(void);
@property (nonatomic, copy) NSString *savedURL;
@property (nonatomic, copy) NSString *savedKey;
@property (nonatomic, copy) NSString *presetTip;
@property (nonatomic, copy) NSString *registerURL;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *urlField;
@property (nonatomic, strong) UITextField *keyField;
@property (nonatomic, strong) UITextField *modelField;
- (instancetype)initWithEditIndex:(NSInteger)index onSaved:(void (^)(void))onSaved;
- (instancetype)initWithPreset:(NSDictionary *)preset onSaved:(void (^)(void))onSaved;
@end

@interface WXRepAIHelpVC : UITableViewController
@end

@implementation WXRepAIHelpVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"小白 3 步配好 AI";
    self.tableView.backgroundColor = [WXRepTheme pageBg];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72;
}

- (NSArray<NSArray<NSDictionary *> *> *)groupedPresets {
    NSArray *all = [WXRepAIService presetTemplates];
    NSMutableArray *free = [NSMutableArray array], *paid = [NSMutableArray array], *overseas = [NSMutableArray array];
    for (NSDictionary *p in all) {
        NSString *g = p[@"group"] ?: @"";
        if ([g containsString:@"免费"] && [g containsString:@"国内"]) [free addObject:p];
        else if ([g containsString:@"海外"]) [overseas addObject:p];
        else [paid addObject:p];
    }
    return @[free, paid, overseas];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 3;
    return [self groupedPresets][s - 1].count;
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"手把手 3 步流程", @"第一步：选个永久免费平台点开注册（零成本推荐）",
             @"付费主力 / 新人免费额度平台", @"海外高免费额度（需可访问外网）"][s];
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"点击下方任意平台，可直接打开官网注册领 API Key，也能一键跳转到配置填表页。";
    if (s == 1) return @"建议至少配 2 家免费平台，其中一家偶发 429 限流时会自动切到备用。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.numberOfLines = 0;
    c.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    c.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    c.detailTextLabel.textColor = [WXRepTheme ink2];
    if (ip.section == 0) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.accessoryType = UITableViewCellAccessoryNone;
        NSArray *titles = @[@"第 1 步：打开下面任意平台官网，注册并复制 API Key",
                            @"第 2 步：点该平台「直接去新建配置」，粘贴刚复制的 Key",
                            @"第 3 步：点「测试连通性」显示通过 → 点右上角「保存」"];
        NSArray *details = @[@"强烈建议新手先选「硅基流动」或「智谱」，有永久免费模型，不用花钱",
                             @"平台名称、接口地址和模型名会自动填好，完全不用手动打字",
                             @"保存后即可在客户跟进页一键让 AI 写回复草稿（遇限流可配备用）"];
        c.textLabel.text = titles[ip.row];
        c.textLabel.textColor = [WXRepTheme accent];
        c.detailTextLabel.text = details[ip.row];
        return c;
    }
    NSDictionary *p = [self groupedPresets][ip.section - 1][ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"%@  ·  %@", p[@"name"], p[@"tag"]];
    c.detailTextLabel.text = [NSString stringWithFormat:@"注册网址：%@\n%@", p[@"registerURL"], p[@"steps"]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) return;
    NSDictionary *p = [self groupedPresets][ip.section - 1][ip.row];
    NSString *regURL = p[@"registerURL"] ?: @"";
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:p[@"name"]
        message:[NSString stringWithFormat:@"注册网址：\n%@\n\n%@", regURL, p[@"steps"]]
        preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"在浏览器打开注册页面" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        WXRepOpenURLInSafari(regURL);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"复制注册网址" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = regURL;
        WXRepToast(@"已复制注册网址");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"已拿到 Key，直接去新建配置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        WXRepModelFormVC *form = [[WXRepModelFormVC alloc] initWithPreset:p onSaved:nil];
        [self.navigationController pushViewController:form animated:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = t;
    ac.popoverPresentationController.sourceRect = [t rectForRowAtIndexPath:ip];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

@implementation WXRepModelFormVC

- (instancetype)initWithEditIndex:(NSInteger)index onSaved:(void (^)(void))onSaved {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _editIndex = index;
        _onSaved = [onSaved copy];
        self.title = index < 0 ? @"新增 AI 配置" : @"编辑 AI 配置";
    }
    return self;
}

- (instancetype)initWithPreset:(NSDictionary *)preset onSaved:(void (^)(void))onSaved {
    if (self = [self initWithEditIndex:-1 onSaved:onSaved]) {
        _initialPreset = [preset copy];
    }
    return self;
}

- (UITextField *)makeField:(NSString *)text placeholder:(NSString *)ph secure:(BOOL)secure url:(BOOL)url {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectZero];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.text = text ?: @"";
    tf.placeholder = ph;
    tf.secureTextEntry = secure;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    if (url) tf.keyboardType = UIKeyboardTypeURL;
    tf.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    return tf;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.backgroundColor = [WXRepTheme pageBg];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 54;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    NSDictionary *cur = self.editIndex >= 0 ? [WXRepAIService modelAt:self.editIndex] : (self.initialPreset ?: @{});
    self.savedURL = self.editIndex >= 0 ? WXRepVCStr(cur[@"baseURL"]) : @"";
    self.savedKey = self.editIndex >= 0 ? WXRepVCStr(cur[@"key"]) : @"";
    self.registerURL = WXRepVCStr(cur[@"registerURL"]);
    self.presetTip = WXRepVCStr(cur[@"tip"]);
    NSString *keyHint = self.savedKey.length
        ? [NSString stringWithFormat:@"当前 %@（同地址留空沿用）", [WXRepAIService maskedKey:self.savedKey]]
        : @"在这里粘贴刚申请的 API Key";
    self.nameField = [self makeField:WXRepVCStr(cur[@"name"]) placeholder:@"配置名称（如：硅基流动-免费）" secure:NO url:NO];
    self.urlField = [self makeField:WXRepVCStr(cur[@"baseURL"]) placeholder:@"Base URL（选预设自动填入，不用手敲）" secure:NO url:YES];
    self.keyField = [self makeField:@"" placeholder:keyHint secure:YES url:NO];
    self.modelField = [self makeField:WXRepVCStr(cur[@"model"]) placeholder:@"模型名称（选预设自动填入）" secure:NO url:NO];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(saveModel)];
}

- (NSString *)resolvedKey {
    return [WXRepAIService keyForEndpoint:(self.urlField.text ?: @"")
                                  entered:(self.keyField.text ?: @"")
                                 savedKey:self.savedKey
                            savedEndpoint:self.savedURL];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.savedKey.length ? 4 : 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return self.registerURL.length ? 2 : 1;
    if (s == 1) return 4;
    if (s == 2) return 2;
    return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"第 1 步：选平台并去官网领 Key", @"第 2 步：核对字段并粘贴 API Key",
             @"第 3 步：测试通不通，再点右上角保存", @"密钥管理"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return self.presetTip.length ? self.presetTip : @"先点上方选一个免费/付费平台预设，地址和模型名会自动填好；还没注册可点「打开注册页面」。";
    if (s == 1) return @"URL 会自动去尾斜杠并智能拼接 /chat/completions（兼容 /v1、/api/paas/v4、/api/v3 等）。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UITextField *tf = @[self.nameField, self.urlField, self.keyField, self.modelField][ip.row];
        [c.contentView addSubview:tf];
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],
            [tf.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],
            [tf.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:12],
            [tf.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-12],
        ]];
        if (ip.row == 2) {
            UIButton *eye = [UIButton buttonWithType:UIButtonTypeSystem];
            eye.frame = CGRectMake(0, 0, 34, 34);
            [eye setImage:[UIImage systemImageNamed:@"eye"] forState:UIControlStateNormal];
            [eye addTarget:self action:@selector(toggleKeyVisibility:) forControlEvents:UIControlEventTouchUpInside];
            c.accessoryView = eye;
        }
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.numberOfLines = 0;
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"一键套用平台预设（免费 / 付费）";
            c.textLabel.textColor = [WXRepTheme accent];
            c.detailTextLabel.text = @"硅基流动 / 智谱 / 混元 / DeepSeek / 百炼 / 火山 / Kimi / Gemini / OpenRouter";
        } else {
            c.textLabel.text = @"没有 Key？点此去该平台官网注册领取";
            c.textLabel.textColor = [UIColor systemBlueColor];
            c.detailTextLabel.text = self.registerURL;
        }
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 2) {
        c.textLabel.text = ip.row == 0 ? @"测试连通性" : @"获取模型列表";
        c.textLabel.textColor = [UIColor systemBlueColor];
        c.detailTextLabel.text = ip.row == 0 ? @"发送极简测试消息，直接反馈成功或 401/402/404/429 原因" : @"从服务端拉取可用模型并填入";
    } else {
        c.textLabel.text = @"清除已保存 API Key";
        c.textLabel.textColor = [UIColor systemRedColor];
    }
    return c;
}

- (void)toggleKeyVisibility:(UIButton *)btn {
    self.keyField.secureTextEntry = !self.keyField.secureTextEntry;
    NSString *img = self.keyField.secureTextEntry ? @"eye" : @"eye.slash";
    [btn setImage:[UIImage systemImageNamed:img] forState:UIControlStateNormal];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        if (ip.row == 1 && self.registerURL.length) {
            UIAlertController *reg = [WXMemberUI alertControllerWithTitle:@"去官网注册并复制 API Key"
                message:self.registerURL preferredStyle:UIAlertControllerStyleActionSheet];
            [reg addAction:[UIAlertAction actionWithTitle:@"在浏览器打开注册页" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                WXRepOpenURLInSafari(self.registerURL);
            }]];
            [reg addAction:[UIAlertAction actionWithTitle:@"复制注册网址" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [UIPasteboard generalPasteboard].string = self.registerURL;
                WXRepToast(@"已复制注册网址");
            }]];
            [reg addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            reg.popoverPresentationController.sourceView = t;
            reg.popoverPresentationController.sourceRect = [t rectForRowAtIndexPath:ip];
            [self presentViewController:reg animated:YES completion:nil];
            return;
        }
        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"选择平台预设"
            message:@"选中后自动填入名称、Base URL 和推荐模型" preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSDictionary *p in [WXRepAIService presetTemplates]) {
            NSString *title = [NSString stringWithFormat:@"[%@] %@（%@）", p[@"group"], p[@"name"], p[@"tag"]];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                self.nameField.text = p[@"name"];
                self.urlField.text = p[@"baseURL"];
                self.modelField.text = p[@"model"];
                self.registerURL = p[@"registerURL"] ?: @"";
                self.presetTip = p[@"tip"];
                [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.tableView;
        sheet.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:ip];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (ip.section == 2) {
        NSString *u = self.urlField.text ?: @"";
        NSString *k = [self resolvedKey];
        if (ip.row == 0) {
            WXRepToast(@"正在测试连通性…");
            [WXRepAIService testConnectionWithBaseURL:u key:k model:(self.modelField.text ?: @"")
                completion:^(BOOL ok, NSString *message) {
                UIAlertController *res = [WXMemberUI alertControllerWithTitle:(ok ? @"连通性测试通过" : @"连通性测试失败")
                    message:(ok ? [message stringByAppendingString:@"\n\n请点右上角「保存」让配置生效！"] : message)
                    preferredStyle:UIAlertControllerStyleAlert];
                [res addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:res animated:YES completion:nil];
            }];
        } else {
            WXRepToast(@"正在拉取模型列表…");
            [WXRepAIService fetchModelsWithBaseURL:u key:k completion:^(NSArray<NSString *> *models, NSString *err) {
                if (err) { WXRepToast(err); return; }
                NSArray<NSString *> *sorted = [models sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
                if (sorted.count <= 10) {
                    UIAlertController *pick = [WXMemberUI alertControllerWithTitle:@"选择模型"
                        message:@"选中后填入 Model 字段" preferredStyle:UIAlertControllerStyleActionSheet];
                    for (NSString *mid in sorted) {
                        [pick addAction:[UIAlertAction actionWithTitle:mid style:UIAlertActionStyleDefault
                            handler:^(UIAlertAction *pa) { self.modelField.text = mid; }]];
                    }
                    [pick addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                    pick.popoverPresentationController.sourceView = self.tableView;
                    pick.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:ip];
                    [self presentViewController:pick animated:YES completion:nil];
                } else {
                    UIAlertController *pick = [WXMemberUI alertControllerWithTitle:@"已获取模型列表"
                        message:[NSString stringWithFormat:@"共 %lu 个模型（展示前 10 个），若需其他模型请手动输入或复制名称。", (unsigned long)sorted.count]
                        preferredStyle:UIAlertControllerStyleActionSheet];
                    NSUInteger cap = MIN((NSUInteger)10, sorted.count);
                    for (NSUInteger idx = 0; idx < cap; idx++) {
                        NSString *mid = sorted[idx];
                        [pick addAction:[UIAlertAction actionWithTitle:mid style:UIAlertActionStyleDefault
                            handler:^(UIAlertAction *pa) { self.modelField.text = mid; }]];
                    }
                    [pick addAction:[UIAlertAction actionWithTitle:@"复制全部模型名" style:UIAlertActionStyleDefault handler:^(UIAlertAction *pa) {
                        [UIPasteboard generalPasteboard].string = [sorted componentsJoinedByString:@"\n"];
                        WXRepToast(@"已复制完整模型列表");
                    }]];
                    [pick addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                    pick.popoverPresentationController.sourceView = self.tableView;
                    pick.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:ip];
                    [self presentViewController:pick animated:YES completion:nil];
                }
            }];
        }
        return;
    }
    if (ip.section == 3) {
        NSMutableArray *models = [[WXRepAIService models] mutableCopy];
        if (self.editIndex >= 0 && self.editIndex < (NSInteger)models.count) {
            NSMutableDictionary *entry = [WXRepVCDict(models[self.editIndex]) mutableCopy];
            entry[@"key"] = @"";
            models[self.editIndex] = entry;
            [WXRepAIService setModels:models];
        }
        self.savedKey = @"";
        self.keyField.text = @"";
        self.keyField.placeholder = @"在这里粘贴刚申请的 API Key";
        [self.tableView reloadData];
        WXRepToast(@"已清除密钥");
    }
}

- (void)saveModel {
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString *baseURL = [self.urlField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    NSString *model = [self.modelField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    NSURL *parsed = [NSURL URLWithString:baseURL];
    NSString *scheme = parsed.scheme.lowercaseString ?: @"";
    NSString *host = parsed.host.lowercaseString ?: @"";
    BOOL loopback = [@[@"localhost", @"127.0.0.1", @"::1", @"[::1]"] containsObject:host];
    if (!host.length || (![scheme isEqualToString:@"https"] && !([scheme isEqualToString:@"http"] && loopback))) {
        WXRepToast(@"请填写有效的 HTTPS 接口地址");
        return;
    }
    if ([model isEqualToString:@"ep-请替换为你的接入点ID"]) {
        WXRepToast(@"请先将 Model 替换为真实的接入点 ID（ep-xxxx）");
        return;
    }
    NSMutableArray *ms = [[WXRepAIService models] mutableCopy];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSString *nm = [self.nameField.text stringByTrimmingCharactersInSet:ws];
    d[@"name"] = nm.length ? nm : @"未命名配置";
    d[@"baseURL"] = baseURL;
    d[@"key"] = [self resolvedKey];
    d[@"model"] = model;
    if (self.editIndex < 0) {
        [ms addObject:d];
        if (ms.count == 1) {
            [WXRepAIService setModels:ms];
            [WXRepAIService setActiveModelIndex:0];
            if ([d[@"key"] length] > 0) [WXRepAIService setAiProvider:0];
        } else {
            [WXRepAIService setModels:ms];
        }
    } else if (self.editIndex < (NSInteger)ms.count) {
        ms[self.editIndex] = d;
        [WXRepAIService setModels:ms];
        if ([d[@"key"] length] > 0 && [WXRepAIService aiProvider] < 0 && self.editIndex == [WXRepAIService activeModelIndex]) {
            [WXRepAIService setAiProvider:0];
        }
    }
    if (self.onSaved) self.onSaved();
    WXRepToast(@"AI 配置已保存");
    [self.navigationController popViewControllerAnimated:YES];
}

@end

#pragma mark - v1.4.0 AI 模型管理（可管理条目 + 主备槽位 + 测试 + 获取模型 + 剪贴板导入导出）

@interface WXRepModelVC () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, weak) UITableView *modelTable;
@end

@implementation WXRepModelVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"AI 配置管理";
    self.view.backgroundColor = [WXRepTheme pageBg];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(onAdd)];

    UILabel *tip = [WXRepTheme label:@"支持新增多套免费/付费模型配置并一键切换。主配置失败或遇 429 限流时自动切备用。"
                                font:[WXRepTheme f12] color:[WXRepTheme ink3]];
    tip.tag = 9201;
    tip.numberOfLines = 0;

    UITableView *t = [[UITableView alloc]
        initWithFrame:CGRectZero
                style:UITableViewStyleInsetGrouped];
    t.translatesAutoresizingMaskIntoConstraints = NO;
    t.dataSource = self; t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 64;
    t.backgroundColor = [WXRepTheme pageBg];
    t.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
    if (@available(iOS 15.0, *)) t.sectionHeaderTopPadding = 12;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    [header addSubview:tip];
    t.tableHeaderView = header;

    [self.view addSubview:t];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [t.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [t.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [t.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.modelTable = t;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *t = self.modelTable;
    UIView *header = t.tableHeaderView;
    UILabel *tip = (UILabel *)[header viewWithTag:9201];
    CGFloat w = t.bounds.size.width;
    if (header && tip && w > 0) {
        CGFloat pad = 20.0;
        CGFloat textW = MAX(0, w - 2 * pad);
        CGSize fit = [tip sizeThatFits:CGSizeMake(textW, CGFLOAT_MAX)];
        CGFloat h = ceil(fit.height) + 16.0;
        CGRect lf = CGRectMake(pad, 8, textW, ceil(fit.height));
        if (!CGRectEqualToRect(tip.frame, lf)) tip.frame = lf;
        if (fabs(header.frame.size.width - w) > 0.5 || fabs(header.frame.size.height - h) > 0.5) {
            header.frame = CGRectMake(0, 0, w, h);
            t.tableHeaderView = header;
        }
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }   // 0 模型 1 主备槽位 2 导入导出 3 帮助
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return MAX(1, (NSInteger)[WXRepAIService models].count);
    if (s == 1) return 2;
    if (s == 2) return 2;
    return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"已保存的 AI 配置（左滑删除）", @"一键切换主备配置", @"配置分享（剪贴板）", @"快速上手"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"点击一条可编辑配置、套用免费/付费预设或测试连通性。";
    if (s == 2) return @"导出包含模型设置；API Key 脱敏保护，不会随配置文本导出。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        NSArray *ms = [WXRepAIService models];
        static NSString *rid = @"modelCell";
        UITableViewCell *c = [t dequeueReusableCellWithIdentifier:rid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:rid];
        if (!ms.count) {
            c.textLabel.text = @"还没有配置，点右上 ＋ 新增（支持免费模型预设）";
            c.textLabel.numberOfLines = 0;
            c.detailTextLabel.text = @"推荐：硅基流动 / 智谱 glm-4-flash / 腾讯混元";
            c.detailTextLabel.numberOfLines = 0;
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        NSDictionary *d = WXRepVCDict(ms[ip.row]);
        NSString *name = WXRepVCStr(d[@"name"]);
        NSString *tags = @"";
        if (ip.row == [WXRepAIService activeModelIndex]) tags = [tags stringByAppendingString:@"[当前主用] "];
        if (ip.row == [WXRepAIService backupModelIndex]) tags = [tags stringByAppendingString:@"[备用] "];
        c.textLabel.text = [NSString stringWithFormat:@"%@%@", tags, name.length ? name : @"未命名"];
        c.textLabel.font = [WXRepTheme f15b];
        c.textLabel.textColor = [WXRepTheme ink];
        c.textLabel.numberOfLines = 0;
        NSString *host = [NSURL URLWithString:WXRepVCStr(d[@"baseURL"])].host ?: @"未填地址";
        NSString *masked = [WXRepAIService maskedKey:WXRepVCStr(d[@"key"])];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · Key %@",
            WXRepVCStr(d[@"model"]).length ? WXRepVCStr(d[@"model"]) : @"未填模型", host, masked];
        c.detailTextLabel.font = [WXRepTheme f11];
        c.detailTextLabel.textColor = [WXRepTheme ink2];
        c.detailTextLabel.numberOfLines = 0;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    static NSString *rid2 = @"slotCell";
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:rid2];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:rid2];
    c.textLabel.font = [WXRepTheme f15];
    c.textLabel.textColor = [WXRepTheme ink];
    c.detailTextLabel.font = [WXRepTheme f13];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (ip.section == 1) {
        NSArray *ms = [WXRepAIService models];
        if (ip.row == 0) {
            c.textLabel.text = @"当前启用（主用）";
            c.imageView.image = [WXRepTheme badgeIcon:@"checkmark.seal.fill" tint:[WXRepTheme brand]];
            NSInteger ai = [WXRepAIService activeModelIndex];
            c.detailTextLabel.text = ai < (NSInteger)ms.count
                ? WXRepVCStr(WXRepVCDict(ms[ai])[@"name"]) : @"未设置";
        } else {
            c.textLabel.text = @"备用配置（限流兜底）";
            c.imageView.image = [WXRepTheme badgeIcon:@"arrow.triangle.branch" tint:[UIColor systemOrangeColor]];
            NSInteger bi = [WXRepAIService backupModelIndex];
            c.detailTextLabel.text = bi >= 0 && bi < (NSInteger)ms.count
                ? WXRepVCStr(WXRepVCDict(ms[bi])[@"name"]) : @"未启用";
        }
    } else if (ip.section == 2) {
        c.textLabel.text = ip.row == 0 ? @"导出配置（复制文本）" : @"导入配置（从剪贴板）";
        c.imageView.image = [WXRepTheme badgeIcon:(ip.row == 0 ? @"square.and.arrow.up" : @"square.and.arrow.down") tint:[UIColor systemBlueColor]];
        c.detailTextLabel.text = @"";
    } else {
        c.textLabel.text = @"免费 / 付费平台配置指南";
        c.imageView.image = [WXRepTheme badgeIcon:@"book.fill" tint:[UIColor systemIndigoColor]];
        c.detailTextLabel.text = @"含获取 Key 指引";
    }
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        NSArray *ms = [WXRepAIService models];
        if (ip.row >= (NSInteger)ms.count) { [self onAdd]; return; }
        [self editModelAt:ip.row];
        return;
    }
    if (ip.section == 1) {
        NSArray *ms = [WXRepAIService models];
        if (!ms.count) { WXRepToast(@"请先新增一条配置"); return; }
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:(ip.row == 0 ? @"切换当前启用配置" : @"选择备用配置")
            message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = 0; i < (NSInteger)ms.count; i++) {
            NSString *nm = WXRepVCStr(WXRepVCDict(ms[i])[@"name"]);
            [ac addAction:[UIAlertAction actionWithTitle:(nm.length ? nm : @"未命名")
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                if (ip.row == 0) {
                    [WXRepAIService setActiveModelIndex:i];
                    [WXRepAIService setAiProvider:0];
                } else {
                    [WXRepAIService setBackupModelIndex:i];
                }
                [t reloadData];
            }]];
        }
        if (ip.row == 1) {
            [ac addAction:[UIAlertAction actionWithTitle:@"不启用备用" style:UIAlertActionStyleDestructive
                handler:^(UIAlertAction *a) { [WXRepAIService setBackupModelIndex:-1]; [t reloadData]; }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = t;
        ac.popoverPresentationController.sourceRect = [t rectForRowAtIndexPath:ip];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (ip.section == 3) {
        [self.navigationController pushViewController:[WXRepAIHelpVC new] animated:YES];
        return;
    }
    // section 2 导入导出
    if (ip.row == 0) {
        NSString *txt = [WXRepAIService exportConfigText];
        if (!txt.length) { WXRepToast(@"导出失败，先配置模型"); return; }
        [UIPasteboard generalPasteboard].string = txt;
        WXRepToast(@"已复制模型设置");
    } else {
        NSString *txt = [UIPasteboard generalPasteboard].string;
        if (![WXRepAIService importConfigText:txt]) { WXRepToast(@"剪贴板里没有有效配置"); return; }
        [t reloadData];
        WXRepToast(@"配置已导入");
    }
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 && [WXRepAIService models].count > 0;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 0) return;
    NSMutableArray *ms = [[WXRepAIService models] mutableCopy];
    if (ip.row >= (NSInteger)ms.count) return;
    NSInteger oldActive = [WXRepAIService activeModelIndex];
    NSInteger oldBackup = [WXRepAIService backupModelIndex];
    [ms removeObjectAtIndex:ip.row];
    [WXRepAIService setModels:ms];
    if (!ms.count) {
        [WXRepAIService setActiveModelIndex:0];
        [WXRepAIService setBackupModelIndex:-1];
        [WXRepAIService setAiProvider:-1];
    } else {
        if (oldActive == ip.row) [WXRepAIService setActiveModelIndex:0];
        else if (oldActive > ip.row) [WXRepAIService setActiveModelIndex:oldActive - 1];
        if (oldBackup == ip.row) [WXRepAIService setBackupModelIndex:-1];
        else if (oldBackup > ip.row) [WXRepAIService setBackupModelIndex:oldBackup - 1];
    }
    [t reloadData];
}

- (void)onAdd {
    [self editModelAt:-1];
}

/// 编辑（index=-1 新增）：跳转独立分组表单页（支持 9 大平台预设 + 脱敏 Key + 连通性测试）
- (void)editModelAt:(NSInteger)index {
    __weak typeof(self) weakSelf = self;
    WXRepModelFormVC *form = [[WXRepModelFormVC alloc] initWithEditIndex:index onSaved:^{
        [[weakSelf tableView] reloadData];
    }];
    [self.navigationController pushViewController:form animated:YES];
}

- (UITableView *)tableView {
    for (UIView *v in self.view.subviews) {
        if ([v isKindOfClass:[UITableView class]]) return (UITableView *)v;
    }
    return nil;
}
@end

#pragma mark - 算法自检

@interface WXRepAuditVC : UIViewController
@end

@implementation WXRepAuditVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"算法自检";
    self.view.backgroundColor = [WXRepTheme pageBg];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"复制"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(copyAll)];
    UITextView *tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.font = [UIFont fontWithName:@"Menlo" size:11] ?: [WXRepTheme f12];
    tv.textColor = [WXRepTheme ink];
    tv.backgroundColor = [UIColor clearColor];
    tv.text = [WXRepurchaseEngine auditReport];
    tv.contentInset = UIEdgeInsetsMake(12, 12, 24, 12);
    [self.view addSubview:tv];
}
- (void)copyAll {
    [UIPasteboard generalPasteboard].string = [WXRepurchaseEngine auditReport];
    WXRepToast(@"自检报告已复制");
}
@end

#pragma mark - 设置

@interface WXRepRoleEditorVC : UIViewController <UITextViewDelegate>
@property (nonatomic, copy) NSArray<NSString *> *role;
@property (nonatomic, copy) void (^didSave)(void);
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextView *focusField;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) NSLayoutConstraint *keyboardBottom;
@end

@implementation WXRepRoleEditorVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"编辑跟进角色";
    self.view.backgroundColor = WXUIBackground();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(saveRole)];
    self.nameField = [UITextField new];
    self.nameField.text = self.role[0];
    self.nameField.borderStyle = UITextBorderStyleRoundedRect;
    self.nameField.accessibilityLabel = @"角色名称";
    self.nameField.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.nameField.adjustsFontForContentSizeCategory = YES;
    [self.nameField.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    self.focusField = [UITextView new];
    self.focusField.text = self.role[1];
    self.focusField.backgroundColor = WXUISurface();
    self.focusField.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    self.focusField.layer.cornerRadius = 12;
    self.focusField.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.focusField.adjustsFontForContentSizeCategory = YES;
    self.focusField.accessibilityLabel = @"跟进重点";
    self.focusField.accessibilityIdentifier = @"repurchase-role-focus";
    self.focusField.delegate = self;
    [self.focusField.heightAnchor constraintEqualToConstant:248].active = YES;

    UILabel *name = [WXRepTheme label:@"我的角色名称" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline] color:UIColor.labelColor];
    UILabel *focus = [WXRepTheme label:@"说话风格与忌讳词" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline] color:UIColor.labelColor];
    UILabel *guide = [WXRepTheme label:@"只需写清：① 你的身份与主营 ② 平时说话习惯 ③ 不想说的话。新客/临近/沉睡等阶段策略由系统自动匹配。"
                                  font:[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]
                                 color:UIColor.secondaryLabelColor];
    guide.numberOfLines = 0;
    for (UILabel *label in @[name, focus, guide]) label.adjustsFontForContentSizeCategory = YES;
    UIButton *resetPreset = [UIButton buttonWithType:UIButtonTypeSystem];
    [resetPreset setTitle:@"恢复默认「实诚档口老板」风格" forState:UIControlStateNormal];
    [resetPreset setTitleColor:[WXRepTheme brand] forState:UIControlStateNormal];
    resetPreset.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    [resetPreset addTarget:self action:@selector(applyDefaultPlaybook) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[name, self.nameField, focus, guide, self.focusField, resetPreset]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    [stack setCustomSpacing:20 afterView:self.nameField];
    [stack setCustomSpacing:12 afterView:self.focusField];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll = [UIScrollView new];
    self.scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.scroll];
    [self.scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *viewport = self.scroll.frameLayoutGuide;
    UILayoutGuide *content = self.scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [content.widthAnchor constraintEqualToAnchor:viewport.widthAnchor]
    ]];
    if (@available(iOS 15.0, *)) {
        [self.scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor].active = YES;
    } else {
        self.keyboardBottom = [self.scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
        self.keyboardBottom.active = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(roleKeyboardMoved:)
            name:UIKeyboardWillChangeFrameNotification object:nil];
    }
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)roleKeyboardMoved:(NSNotification *)notification {
    UIWindow *window = self.view.window;
    if (!window) return;
    CGRect keyboard = [self.view convertRect:[notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]
        fromCoordinateSpace:window.screen.coordinateSpace];
    self.keyboardBottom.constant = -MAX(0, CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom - CGRectGetMinY(keyboard));
    [self.view layoutIfNeeded];
}
- (void)textViewDidChangeSelection:(UITextView *)field {
    if (!field.isFirstResponder || !field.selectedTextRange) return;
    CGRect caret = [field caretRectForPosition:field.selectedTextRange.end];
    [self.scroll scrollRectToVisible:CGRectInset([field convertRect:caret toView:self.scroll], 0, -16) animated:NO];
}
- (void)applyDefaultPlaybook {
    self.nameField.text = [WXRepAIService defaultRoleName];
    self.focusField.text = [WXRepAIService defaultRoleFocus];
    WXRepToast(@"已填入内置全阶段破冰模板，点右上角保存即可生效");
}
- (void)saveRole {
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString *name = [self.nameField.text stringByTrimmingCharactersInSet:spaces];
    NSString *focus = [self.focusField.text stringByTrimmingCharactersInSet:spaces];
    if (!name.length || !focus.length) { WXRepToast(@"请填写角色名称和跟进重点"); return; }
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *store = [WXRepCommon readOwnStore];
        store[@"draftRole"] = name;
        store[@"draftRoleFocus"] = focus;
        if (![WXRepCommon writeOwnStore:store]) { WXRepToast(@"角色保存失败，请重试"); return; }
    }
    if (self.didSave) self.didSave();
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - 多套说话人设管理

@interface WXRepPersonaListVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@end

@implementation WXRepPersonaListVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"我的说话人设";
    self.view.backgroundColor = WXUIBackground();
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
        target:self action:@selector(onAddPersona)];
    UITableView *t = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.dataSource = self;
    t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 64;
    t.backgroundColor = WXUIBackground();
    if (@available(iOS 15.0, *)) t.sectionHeaderTopPadding = 12;
    [self.view addSubview:t];
    self.table = t;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.table reloadData];
}

- (NSArray<NSDictionary *> *)builtinPersonas {
    return @[
        @{@"name": [WXRepAIService defaultRoleName], @"focus": [WXRepAIService defaultRoleFocus]},
        @{@"name": @"老熟人朋友型（轻松家常）", @"focus": @"【我的身份】配合多年的老熟人档口，和客户处得像朋友，聊天轻松不端着。\n【说话习惯】多用日常口语（如“对了”“顺手问一嘴”），像随手发微信拉家常，自然不尴尬。\n【忌讳词】不用书面语，不说“您好”“如有疑问”“祝您生意兴隆”。"},
        @{@"name": @"专业面料顾问（稳重细心）", @"focus": @"【我的身份】懂面料克重、手感、缩水与打版排期的专业顾问，帮服装客户省心选料。\n【说话习惯】稳重实在、言简意赅，给对方好接话的小切入点，从不催单。\n【忌讳词】不说“亲”“宝子”“很高兴为您服务”等客服套话。"},
        @{@"name": @"热情贴心店主（暖心熟络）", @"focus": @"【我的身份】细心靠谱的档口店主，惦记老客户近况与用料体验。\n【说话习惯】语气热情真诚、有分寸不油腻，简短 1～2 句为主。\n【忌讳词】避免推销压迫感和千篇一律的机器人套话。"}
    ];
}

- (void)activatePersonaName:(NSString *)name focus:(NSString *)focus {
    NSMutableDictionary *d = [WXRepCommon readOwnStore];
    d[@"draftRole"] = name;
    d[@"draftRoleFocus"] = focus;
    [WXRepCommon writeOwnStore:d];
    [self.table reloadData];
    WXRepToast([NSString stringWithFormat:@"已切换为「%@」", name]);
}

- (void)onAddPersona {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"新增自定义人设"
        message:@"先给这套人设起个名字，下一步填写说话风格与忌讳词"
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"如：清仓直爽风 / 客服小妹亲切风";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"下一步" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (!name.length) { WXRepToast(@"请先输入人设名称"); return; }
        WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
        ed.editorTitle = name;
        ed.editorHint = @"描述你的身份、说话习惯和忌讳词（写完自动保存并设为当前人设）";
        ed.initialText = @"【我的身份】\n【说话习惯】\n【忌讳词】";
        ed.placeholder = @"输入人设风格描述…";
        ed.allowEmpty = NO;
        __weak typeof(self) weakSelf = self;
        ed.onSave = ^(NSString *focus) {
            NSMutableArray *list = [[WXRepCommon customPersonas] mutableCopy];
            [list addObject:@{@"name": name, @"focus": focus}];
            [WXRepCommon setCustomPersonas:list];
            [weakSelf activatePersonaName:name focus:focus];
        };
        [self.navigationController pushViewController:ed animated:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? (NSInteger)[WXRepCommon customPersonas].count + 1 : (NSInteger)[self builtinPersonas].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"我的自定义人设（可新增多套随时切换）" : @"内置预设人设";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? @"点击任意人设可一键切换启用，或编辑/删除自定义人设。" : @"内置人设选中后也可直接微调。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"PersonaCell"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"PersonaCell"];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.numberOfLines = 2;
    c.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    c.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    c.textLabel.textColor = [UIColor labelColor];
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.tintColor = [WXRepTheme brand];
    NSString *activeName = [WXRepCommon readOwnStore][@"draftRole"] ?: [WXRepAIService defaultRoleName];

    if (ip.section == 0) {
        NSArray<NSDictionary *> *custom = [WXRepCommon customPersonas];
        if (ip.row == (NSInteger)custom.count) {
            c.textLabel.text = @"+ 新增自定义人设";
            c.textLabel.textColor = [WXRepTheme brand];
            c.detailTextLabel.text = @"按不同客户群体建立专属说话风格与忌讳词";
            c.imageView.image = [WXRepTheme badgeIcon:@"plus.circle" tint:[WXRepTheme brand]];
            c.accessoryType = UITableViewCellAccessoryNone;
            return c;
        }
        NSDictionary *p = custom[ip.row];
        NSString *name = WXRepVCStr(p[@"name"]);
        BOOL isAct = [activeName isEqualToString:name];
        c.textLabel.text = isAct ? [NSString stringWithFormat:@"%@（当前使用）", name] : name;
        c.detailTextLabel.text = WXRepVCStr(p[@"focus"]);
        c.imageView.image = [WXRepTheme badgeIcon:isAct ? @"person.crop.circle.badge.checkmark" : @"person.text.rectangle"
                                             tint:isAct ? [WXRepTheme brand] : [UIColor systemIndigoColor]];
        c.accessoryType = isAct ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    NSDictionary *p = [self builtinPersonas][ip.row];
    NSString *name = WXRepVCStr(p[@"name"]);
    BOOL isAct = [activeName isEqualToString:name];
    c.textLabel.text = isAct ? [NSString stringWithFormat:@"%@（当前使用）", name] : name;
    c.detailTextLabel.text = WXRepVCStr(p[@"focus"]);
    c.imageView.image = [WXRepTheme badgeIcon:isAct ? @"sparkles" : @"person.text.rectangle"
                                         tint:isAct ? [WXRepTheme brand] : [UIColor systemTealColor]];
    c.accessoryType = isAct ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tableView deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        NSArray<NSDictionary *> *custom = [WXRepCommon customPersonas];
        if (ip.row == (NSInteger)custom.count) {
            [self onAddPersona];
            return;
        }
        NSDictionary *p = custom[ip.row];
        NSString *name = WXRepVCStr(p[@"name"]);
        NSString *focus = WXRepVCStr(p[@"focus"]);
        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"设为当前使用人设" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self activatePersonaName:name focus:focus];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"编辑风格与忌讳词" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
            ed.editorTitle = name;
            ed.editorHint = @"修改这套自定义人设的风格描述与忌讳词";
            ed.initialText = focus;
            ed.allowEmpty = NO;
            __weak typeof(self) weakSelf = self;
            ed.onSave = ^(NSString *nextFocus) {
                NSMutableArray *list = [[WXRepCommon customPersonas] mutableCopy];
                if (ip.row < (NSInteger)list.count) list[ip.row] = @{@"name": name, @"focus": nextFocus};
                [WXRepCommon setCustomPersonas:list];
                if ([[WXRepCommon readOwnStore][@"draftRole"] isEqualToString:name]) {
                    [weakSelf activatePersonaName:name focus:nextFocus];
                } else {
                    [weakSelf.table reloadData];
                    WXRepToast(@"已保存修改");
                }
            };
            [self.navigationController pushViewController:ed animated:YES];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"删除此人设" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            NSMutableArray *list = [[WXRepCommon customPersonas] mutableCopy];
            if (ip.row < (NSInteger)list.count) [list removeObjectAtIndex:ip.row];
            [WXRepCommon setCustomPersonas:list];
            [self.table reloadData];
            WXRepToast(@"已删除");
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = self.view.bounds;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }

    NSDictionary *p = [self builtinPersonas][ip.row];
    NSString *name = WXRepVCStr(p[@"name"]);
    NSString *focus = WXRepVCStr(p[@"focus"]);
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"启用这套人设" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self activatePersonaName:name focus:focus];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"微调内容后启用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
        ed.editorTitle = name;
        ed.editorHint = @"微调这套人设的说话风格和忌讳词后立即生效";
        ed.initialText = [[WXRepCommon readOwnStore][@"draftRole"] isEqualToString:name]
            ? ([WXRepCommon readOwnStore][@"draftRoleFocus"] ?: focus) : focus;
        ed.allowEmpty = NO;
        __weak typeof(self) weakSelf = self;
        ed.onSave = ^(NSString *nextFocus) {
            [weakSelf activatePersonaName:name focus:nextFocus];
        };
        [self.navigationController pushViewController:ed animated:YES];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

#pragma mark - 网页 AI 助手设置与免打扰名单

@interface WXRepWebAIVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@end

@implementation WXRepWebAIVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"AI 网页助手";
    self.view.backgroundColor = WXUIBackground();
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
        target:self action:@selector(addCustomSite)];
    UITableView *t = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.dataSource = self;
    t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 58;
    t.backgroundColor = WXUIBackground();
    if (@available(iOS 15.0, *)) t.sectionHeaderTopPadding = 12;
    [self.view addSubview:t];
    self.table = t;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.table reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? (NSInteger)[WXRepCommon aiWebSites].count + 1 : 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"常用 AI 网页（点按设默认 / 打开 / 编辑）" : @"提示词自动填入内容";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"无需 API Key。小技巧：在浏览器新建一个专属复购对话并复制地址栏链接，点对应 AI 选择「从剪贴板更新为固定对话链接」，以后每次跳转都会回到同一对话，AI 会持续记住你的风格！";
    }
    return @"系统会自动把你的说话人设、默认生成要求、本月活动钩子，连同客户的等级、拿货天数、临近冲级与偏好标签拼进提示词。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"WebAISite"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"WebAISite"];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.numberOfLines = 0;
    c.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    c.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    c.textLabel.textColor = [UIColor labelColor];
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.tintColor = [WXRepTheme brand];
    c.imageView.image = nil;

    if (indexPath.section == 0) {
        NSArray<NSDictionary *> *sites = [WXRepCommon aiWebSites];
        if (indexPath.row == (NSInteger)sites.count) {
            c.textLabel.text = @"+ 添加自定义 AI 网页";
            c.textLabel.textColor = [WXRepTheme brand];
            c.detailTextLabel.text = @"支持任意可打开的网页版 AI 地址（https://...）";
            c.imageView.image = [WXRepTheme badgeIcon:@"plus.circle" tint:[WXRepTheme brand]];
            c.accessoryType = UITableViewCellAccessoryNone;
            return c;
        }
        NSDictionary *site = sites[indexPath.row];
        NSInteger defIdx = [WXRepCommon defaultAiWebSiteIndex];
        BOOL isDef = (indexPath.row == defIdx);
        NSString *name = WXRepVCStr(site[@"name"]);
        NSString *url = WXRepVCStr(site[@"url"]);
        c.textLabel.text = isDef ? [NSString stringWithFormat:@"%@（默认）", name] : name;
        c.detailTextLabel.text = url;
        c.imageView.image = [WXRepTheme badgeIcon:isDef ? @"sparkles" : @"globe"
                                             tint:isDef ? [WXRepTheme brand] : [UIColor systemBlueColor]];
        c.accessoryType = isDef ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.row == 0) {
        c.textLabel.text = @"我的说话人设";
        c.detailTextLabel.text = [WXRepCommon readOwnStore][@"draftRole"] ?: [WXRepAIService defaultRoleName];
        c.imageView.image = [WXRepTheme badgeIcon:@"person.text.rectangle" tint:[WXRepTheme brand]];
    } else if (indexPath.row == 1) {
        c.textLabel.text = @"默认生成要求";
        c.detailTextLabel.text = [WXRepCommon aiPromptRequirement];
        c.imageView.image = [WXRepTheme badgeIcon:@"text.quote" tint:[UIColor systemIndigoColor]];
    } else {
        c.textLabel.text = @"本月复购活动 / 钩子";
        NSString *hook = [WXRepCommon monthlyPromoHook];
        c.detailTextLabel.text = hook.length ? hook : @"未设置（可填满赠/上新/样卡活动，自动写进提示词）";
        c.imageView.image = [WXRepTheme badgeIcon:@"megaphone" tint:[UIColor systemOrangeColor]];
    }
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        NSArray<NSDictionary *> *sites = [WXRepCommon aiWebSites];
        if (indexPath.row == (NSInteger)sites.count) {
            [self addCustomSite];
            return;
        }
        NSDictionary *site = sites[indexPath.row];
        NSString *name = WXRepVCStr(site[@"name"]);
        NSString *urlStr = WXRepVCStr(site[@"url"]);
        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:name
            message:urlStr preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"设为默认 AI 网页" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXRepCommon setDefaultAiWebSiteIndex:indexPath.row];
            [self.table reloadData];
            WXRepToast([NSString stringWithFormat:@"已将「%@」设为默认", name]);
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"立即在浏览器打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSURL *u = [NSURL URLWithString:urlStr];
            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"从剪贴板更新为固定对话链接" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *clip = [[UIPasteboard generalPasteboard].string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
            if (!([clip hasPrefix:@"http://"] || [clip hasPrefix:@"https://"]) || ![NSURL URLWithString:clip]) {
                WXRepToast(@"剪贴板不是有效网址，请先在浏览器复制具体对话链接");
                return;
            }
            NSMutableArray *next = [sites mutableCopy];
            next[indexPath.row] = @{@"name": name, @"url": clip};
            [WXRepCommon setAiWebSites:next];
            [WXRepCommon setDefaultAiWebSiteIndex:indexPath.row];
            [self.table reloadData];
            WXRepToast([NSString stringWithFormat:@"已将「%@」绑定为固定对话链接", name]);
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"编辑名称或网址" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self editSiteAtIndex:indexPath.row];
        }]];
        if (sites.count > 1) {
            [sheet addAction:[UIAlertAction actionWithTitle:@"删除此网址" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                NSMutableArray *next = [sites mutableCopy];
                [next removeObjectAtIndex:indexPath.row];
                [WXRepCommon setAiWebSites:next];
                NSInteger def = [WXRepCommon defaultAiWebSiteIndex];
                if (def >= (NSInteger)next.count) [WXRepCommon setDefaultAiWebSiteIndex:0];
                else if (indexPath.row < def) [WXRepCommon setDefaultAiWebSiteIndex:def - 1];
                [self.table reloadData];
                WXRepToast(@"已删除");
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = self.view.bounds;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }

    if (indexPath.row == 0) {
        [self.navigationController pushViewController:[WXRepPersonaListVC new] animated:YES];
    } else if (indexPath.row == 1) {
        WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
        ed.editorTitle = @"默认生成要求";
        ed.editorHint = @"每次拼装提示词时会自动附在末尾；清空保存可恢复系统默认要求。";
        ed.initialText = [WXRepCommon aiPromptRequirement];
        ed.placeholder = @"如：请写 2 条自然简短的微信跟进话术…";
        ed.allowEmpty = YES;
        ed.showClearButton = YES;
        __weak typeof(self) weakSelf = self;
        ed.onSave = ^(NSString *val) {
            [WXRepCommon setAiPromptRequirement:val];
            [weakSelf.table reloadData];
            WXRepToast(@"已保存默认生成要求");
        };
        [self.navigationController pushViewController:ed animated:YES];
    } else {
        WXRepTextEditorVC *ed = [WXRepTextEditorVC new];
        ed.editorTitle = @"本月复购活动 / 钩子";
        ed.editorHint = @"预设本月上新、满赠或特价活动，生成话术时自动带入；不需要时点清空即可。";
        ed.initialText = [WXRepCommon monthlyPromoHook];
        ed.placeholder = @"如：本月上新 20 款秋冬窗纱，老客满 500 米送新版色卡，另有一批特价清仓布先到先得";
        ed.allowEmpty = YES;
        ed.showClearButton = YES;
        __weak typeof(self) weakSelf = self;
        ed.onSave = ^(NSString *val) {
            [WXRepCommon setMonthlyPromoHook:val];
            [weakSelf.table reloadData];
            WXRepToast(val.length ? @"已保存本月活动" : @"已清空本月活动");
        };
        [self.navigationController pushViewController:ed animated:YES];
    }
}

- (void)addCustomSite {
    [self editSiteAtIndex:-1];
}

- (void)editSiteAtIndex:(NSInteger)index {
    NSArray<NSDictionary *> *sites = [WXRepCommon aiWebSites];
    NSDictionary *existing = (index >= 0 && index < (NSInteger)sites.count) ? sites[index] : nil;
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:existing ? @"编辑 AI 网页" : @"添加自定义 AI 网页"
        message:@"请输入名称和完整网址（以 https:// 开头）" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"名称（如：通义千问 / Claude）";
        tf.text = WXRepVCStr(existing[@"name"]);
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://...";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.text = WXRepVCStr(existing[@"url"]);
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        NSString *name = [ac.textFields[0].text stringByTrimmingCharactersInSet:ws] ?: @"";
        NSString *url = [ac.textFields[1].text stringByTrimmingCharactersInSet:ws] ?: @"";
        if (!name.length) { WXRepToast(@"请输入名称"); return; }
        if (![url hasPrefix:@"http://"] && ![url hasPrefix:@"https://"]) {
            if (url.length) url = [@"https://" stringByAppendingString:url];
        }
        if (![NSURL URLWithString:url] || url.length < 10) {
            WXRepToast(@"请输入有效的网址");
            return;
        }
        NSMutableArray *next = [sites mutableCopy];
        NSDictionary *entry = @{@"name": name, @"url": url};
        if (existing) {
            next[index] = entry;
        } else {
            [next addObject:entry];
            [WXRepCommon setDefaultAiWebSiteIndex:(NSInteger)next.count - 1];
        }
        [WXRepCommon setAiWebSites:next];
        [self.table reloadData];
        WXRepToast(existing ? @"已更新" : @"已添加并设为默认");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}
@end

@interface WXRepMutedListVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, copy) NSArray<NSString *> *wxids;
@end

@implementation WXRepMutedListVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"免打扰 / 延后客户";
    self.view.backgroundColor = WXUIBackground();
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    UITableView *t = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.dataSource = self;
    t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 56;
    t.backgroundColor = WXUIBackground();
    [self.view addSubview:t];
    self.table = t;
    [self reloadList];
}

- (void)reloadList {
    self.wxids = [WXRepCommon mutedCustomerWxids];
    [self.table reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.wxids.count ?: 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"MutedRow"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"MutedRow"];
    if (!self.wxids.count) {
        c.textLabel.text = @"当前没有免打扰或延后的客户";
        c.detailTextLabel.text = @"在客户卡片点「延后/免打扰」后会汇总显示在这里";
        c.textLabel.textColor = [UIColor secondaryLabelColor];
        c.detailTextLabel.textColor = [UIColor tertiaryLabelColor];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.accessoryType = UITableViewCellAccessoryNone;
        return c;
    }
    NSString *wxid = self.wxids[indexPath.row];
    NSString *name = [WXRepCommon nameForHistoryWxid:wxid];
    NSInteger left = [WXRepCommon muteDaysLeftForWxid:wxid];
    c.textLabel.text = name.length ? name : wxid;
    c.textLabel.textColor = [UIColor labelColor];
    c.detailTextLabel.text = left < 0 ? @"永久免打扰 · 点此恢复提醒"
        : [NSString stringWithFormat:@"剩余 %ld 天免打扰 · 点此立即恢复", (long)left];
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.wxids.count || indexPath.row >= (NSInteger)self.wxids.count) return;
    NSString *wxid = self.wxids[indexPath.row];
    NSString *name = [WXRepCommon nameForHistoryWxid:wxid];
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"恢复跟进提醒"
        message:[NSString stringWithFormat:@"要取消「%@」的免打扰/延后设置吗？", name.length ? name : wxid]
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"立即恢复" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [WXRepCommon setMuteDays:0 forWxid:wxid];
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        [self reloadList];
        WXRepToast(@"已恢复提醒");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}
@end

@interface WXRepurchaseSettingsVC () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSArray<NSNumber *> *visibleSections;
@property (nonatomic, assign) BOOL AIConnections;
+ (UIViewController *)editorWithTitle:(NSString *)title sections:(NSArray<NSNumber *> *)sections
                      AIConnections:(BOOL)AIConnections;
@end

@interface WXRepReviewCardView : UIView
@property (nonatomic, assign) WXRepReviewScope scope;
@property (nonatomic, strong) UISegmentedControl *periodSeg;
@property (nonatomic, strong) NSArray<UILabel *> *valueLabels;
@property (nonatomic, strong) UILabel *insightLabel;
- (void)refreshStats;
@end

@implementation WXRepReviewCardView
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.scope = WXRepReviewScopeThisMonth;
        WXUIStyleCard(self, nil);
        self.clipsToBounds = YES;

        UILabel *titleL = [UILabel new];
        titleL.text = @"复购效果复盘";
        titleL.font = WXUIFont(15.5, UIFontWeightSemibold);
        titleL.textColor = UIColor.labelColor;

        UISegmentedControl *seg = [WXMemberUI styledSegmentedControlWithItems:@[@"本月", @"上月", @"累计"]];
        seg.selectedSegmentIndex = 0;
        [seg addTarget:self action:@selector(onTogglePeriod:) forControlEvents:UIControlEventValueChanged];
        [seg.widthAnchor constraintGreaterThanOrEqualToConstant:156].active = YES;
        self.periodSeg = seg;

        UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[titleL, seg]];
        topRow.axis = UILayoutConstraintAxisHorizontal;
        topRow.alignment = UIStackViewAlignmentCenter;
        topRow.distribution = UIStackViewDistributionEqualSpacing;

        NSArray<NSString *> *caps = @[@"已跟进", @"7日回单", @"转化率", @"拉回米数"];
        NSArray<NSString *> *syms = @[@"person.2.fill", @"bag.fill", @"chart.line.uptrend.xyaxis", @"shippingbox.fill"];
        NSArray<UIColor *> *tints = @[WXUIBlueColor(), WXUIAccent(), WXUIWarningColor(), WXUIHonor()];
        NSMutableArray<UILabel *> *vals = [NSMutableArray array];
        NSMutableArray<UIView *> *tiles = [NSMutableArray array];
        for (NSInteger i = 0; i < 4; i++) {
            UIView *tile = [UIView new];
            tile.backgroundColor = UIColor.clearColor;

            UIImageView *iv = [[UIImageView alloc] initWithImage:WXUISymbol(syms[i], 12.5, UIImageSymbolWeightMedium)];
            iv.tintColor = tints[i];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            [iv.widthAnchor constraintEqualToConstant:15.0].active = YES;
            [iv.heightAnchor constraintEqualToConstant:15.0].active = YES;

            UILabel *cl = [UILabel new];
            cl.text = caps[i];
            cl.font = WXUIFont(12.5, UIFontWeightMedium);
            cl.textColor = UIColor.secondaryLabelColor;

            UIStackView *head = WXUIStack(@[iv, cl], UILayoutConstraintAxisHorizontal, 4.0);
            head.alignment = UIStackViewAlignmentCenter;

            UILabel *vl = [UILabel new];
            vl.font = [UIFont monospacedDigitSystemFontOfSize:21 weight:UIFontWeightBold];
            vl.textColor = UIColor.labelColor;
            vl.numberOfLines = 1;
            vl.adjustsFontSizeToFitWidth = YES;
            vl.minimumScaleFactor = 0.60;
            vl.lineBreakMode = NSLineBreakByClipping;

            UIStackView *col = WXUIStack(@[head, vl], UILayoutConstraintAxisVertical, 5.0);
            col.alignment = UIStackViewAlignmentLeading;
            col.translatesAutoresizingMaskIntoConstraints = NO;
            [tile addSubview:col];
            [NSLayoutConstraint activateConstraints:@[
                [col.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:6],
                [col.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-6],
                [col.topAnchor constraintEqualToAnchor:tile.topAnchor constant:8],
                [col.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor constant:-8],
            ]];
            [tiles addObject:tile];
            [vals addObject:vl];
        }
        self.valueLabels = vals;

        UIView *(^makePairRow)(UIView *, UIView *) = ^UIView *(UIView *left, UIView *right) {
            UIView *box = [UIView new];
            UIStackView *row = WXUIStack(@[left, right], UILayoutConstraintAxisHorizontal, 16.0);
            row.distribution = UIStackViewDistributionFillEqually;
            row.translatesAutoresizingMaskIntoConstraints = NO;
            [box addSubview:row];
            UIView *vSep = [UIView new];
            vSep.translatesAutoresizingMaskIntoConstraints = NO;
            vSep.backgroundColor = WXUISeparator();
            [box addSubview:vSep];
            [NSLayoutConstraint activateConstraints:@[
                [row.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
                [row.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
                [row.topAnchor constraintEqualToAnchor:box.topAnchor],
                [row.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
                [vSep.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
                [vSep.widthAnchor constraintEqualToConstant:0.5],
                [vSep.topAnchor constraintEqualToAnchor:box.topAnchor constant:8.0],
                [vSep.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8.0],
            ]];
            return box;
        };

        UIView *midSep = [UIView new];
        midSep.backgroundColor = WXUISeparator();
        [midSep.heightAnchor constraintEqualToConstant:0.5].active = YES;
        UIStackView *kpiGrid = WXUIStack(@[makePairRow(tiles[0], tiles[1]), midSep, makePairRow(tiles[2], tiles[3])],
                                         UILayoutConstraintAxisVertical, 4.0);

        UIView *sep = [UIView new];
        sep.backgroundColor = WXUISeparator();
        [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;

        UILabel *ins = [UILabel new];
        ins.font = WXUIFont(12.5, UIFontWeightRegular);
        ins.textColor = UIColor.secondaryLabelColor;
        ins.numberOfLines = 0;
        self.insightLabel = ins;

        UIStackView *root = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, kpiGrid, sep, ins]];
        root.translatesAutoresizingMaskIntoConstraints = NO;
        root.axis = UILayoutConstraintAxisVertical;
        root.spacing = 10;
        [self addSubview:root];
        [NSLayoutConstraint activateConstraints:@[
            [root.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
            [root.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
            [root.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
            [root.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],
        ]];
        [self refreshStats];
    }
    return self;
}

- (void)onTogglePeriod:(UISegmentedControl *)seg {
    self.scope = (WXRepReviewScope)seg.selectedSegmentIndex;
    [self refreshStats];
}

- (void)refreshStats {
    NSDictionary *st = [WXRepurchaseEngine recoveryStatsForScope:self.scope];
    NSInteger followed = [st[@"followedCount"] integerValue];
    NSInteger convCust = [st[@"convertedCustomers"] integerValue];
    NSInteger orders = [st[@"convertedOrders"] integerValue];
    NSInteger meters = [st[@"convertedMeters"] integerValue];
    NSInteger avgM = [st[@"avgOrderMeters"] integerValue];
    double avgDays = [st[@"avgDays"] doubleValue];
    NSInteger sleepers = [st[@"awakenedSleepers"] integerValue];
    NSInteger rate = followed > 0 ? (NSInteger)llround((double)convCust * 100.0 / (double)followed) : 0;

    static NSNumberFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSNumberFormatter new];
        fmt.numberStyle = NSNumberFormatterDecimalStyle;
    });
    self.valueLabels[0].text = [NSString stringWithFormat:@"%ld 人", (long)followed];
    self.valueLabels[1].text = [NSString stringWithFormat:@"%ld 单", (long)orders];
    self.valueLabels[2].text = followed > 0 ? [NSString stringWithFormat:@"%ld%%", (long)rate] : @"—";
    self.valueLabels[3].text = [NSString stringWithFormat:@"%@ 米", [fmt stringFromNumber:@(meters)] ?: @"0"];
    self.valueLabels[3].textColor = meters > 0 ? WXUIAccent() : UIColor.labelColor;

    NSString *scopeName = self.scope == WXRepReviewScopeLastMonth ? @"上月"
        : (self.scope == WXRepReviewScopeAllTime ? @"累计" : @"本月");
    if (followed == 0) {
        self.insightLabel.text = [NSString stringWithFormat:@"%@暂无跟进记录，联系客户后点「记录跟进结果」将自动统计回单与拉回米数。", scopeName];
    } else if (orders == 0) {
        self.insightLabel.text = [NSString stringWithFormat:@"%@已跟进 %ld 位客户，7 天内下单会自动计入回单与拉回米数。", scopeName, (long)followed];
    } else {
        self.insightLabel.text = [NSString stringWithFormat:@"均单 %@ 米 · 平均 %.1f 天回单 · 唤醒沉睡老客 %ld 位",
            [fmt stringFromNumber:@(avgM)] ?: @"0", avgDays, (long)sleepers];
    }
}
@end

@implementation WXRepurchaseSettingsVC
+ (UIViewController *)settingsHome {
    NSArray *primary = @[
        [WXSettingsHubItem item:@"跟进规则" detailProvider:^NSString *{
            return [NSString stringWithFormat:@"提前 %ld 天 · 新客 %ld 天回访 · 沉睡 %.1f 倍",
                    (long)[WXRepCommon advanceDays], (long)[WXRepCommon newVisitDays], [WXRepCommon sleepMultiplier]];
        } icon:@"calendar.badge.clock" open:^{
            return [self editorWithTitle:@"跟进规则" sections:@[@0] AIConnections:NO];
        }],
        [WXSettingsHubItem item:@"话术库" detailProvider:^NSString *{
            NSUInteger total = 0;
            for (NSNumber *n in [WXRepCommon allScenes]) {
                total += [WXRepCommon templatesForScene:(WXRepScene)[n integerValue]].count;
            }
            return [NSString stringWithFormat:@"8 类客户情形 · 共 %lu 条话术，支持增删", (unsigned long)total];
        } icon:@"text.book.closed" open:^{
            return [WXRepLibraryVC new];
        }],
        [WXSettingsHubItem item:@"AI 话术与人设" detailProvider:^NSString *{
            NSDictionary *st = [WXRepCommon readOwnStore];
            NSString *role = [st[@"draftRole"] isKindOfClass:[NSString class]] && [st[@"draftRole"] length]
                ? st[@"draftRole"] : [WXRepAIService defaultRoleName];
            NSString *promo = [st[@"monthPromo"] isKindOfClass:[NSString class]] && [st[@"monthPromo"] length]
                ? @" · 已设本月活动" : @"";
            return [NSString stringWithFormat:@"人设：%@%@", role, promo];
        } icon:@"sparkles" open:^{
            return [WXRepWebAIVC new];
        }],
        [WXSettingsHubItem item:@"免打扰名单" detailProvider:^NSString *{
            NSUInteger cnt = [WXRepCommon mutedCustomerWxids].count;
            return cnt > 0
                ? [NSString stringWithFormat:@"当前 %lu 位客户已静音 · 点击随时恢复", (unsigned long)cnt]
                : @"当前无人免打扰 · 全部正常提醒";
        } icon:@"bell.slash" open:^{
            return [WXRepMutedListVC new];
        }]
    ];
    NSArray *support = @[
        [WXSettingsHubItem item:@"悬浮球与系统维护" detailProvider:^NSString *{
            BOOL ballOn = [WXRepCommon ballEnabled];
            BOOL autoCol = [WXRepCommon autoCollapseEnabled];
            return ballOn
                ? (autoCol ? @"悬浮球已开 · 3 秒自动贴边 · 自检与导出" : @"悬浮球已开 · 常驻展开 · 自检与导出")
                : @"悬浮球已隐藏 · 算法自检与记录导出";
        } icon:@"slider.horizontal.3" open:^{
            return [self editorWithTitle:@"悬浮球与系统维护" sections:@[@3, @4] AIConnections:NO];
        }]
    ];
    WXSettingsHubVC *hub = [[WXSettingsHubVC alloc] initWithTitle:@"复购设置" primary:primary support:support];
    WXRepReviewCardView *reviewCard = [WXRepReviewCardView new];
    hub.customHeaderView = reviewCard;
    __weak WXRepReviewCardView *weakReview = reviewCard;
    hub.onWillAppear = ^{
        [weakReview refreshStats];
    };
    hub.primaryHeaderTitle = @"核心配置";
    hub.supportHeaderTitle = @"入口与维护";
    hub.supportFooterText = @"复购规则全部在本地计算；提示词在本地组装，不上传聊天记录。";
    return hub;
}

+ (UIViewController *)editorWithTitle:(NSString *)title sections:(NSArray<NSNumber *> *)sections
                      AIConnections:(BOOL)AIConnections {
    WXRepurchaseSettingsVC *editor = [self new];
    editor.title = title;
    editor.visibleSections = sections;
    editor.AIConnections = AIConnections;
    return editor;
}

- (void)chooseDraftRole {
    NSString *friendFocus = @"【我的身份】配合多年的老熟人档口，和客户处得像朋友，聊天轻松不端着。\n【说话习惯】多用日常口语（如“对了”“顺手问一嘴”），像随手发微信拉家常，自然不尴尬。\n【忌讳词】不用书面语，不说“您好”“如有疑问”“祝您生意兴隆”。";
    NSString *advisorFocus = @"【我的身份】懂面料克重、手感、缩水与打版排期的专业顾问，帮服装客户省心选料。\n【说话习惯】稳重实在、言简意赅，给对方好接话的小切入点，从不催单。\n【忌讳词】不说“亲”“宝子”“很高兴为您服务”等客服套话。";
    NSString *warmFocus = @"【我的身份】细心靠谱的档口店主，惦记老客户近况与用料体验。\n【说话习惯】语气热情真诚、有分寸不油腻，简短 1～2 句为主。\n【忌讳词】避免推销压迫感和千篇一律的机器人套话。";
    NSArray *roles = @[
        @[[WXRepAIService defaultRoleName], [WXRepAIService defaultRoleFocus]],
        @[@"老熟人朋友型（轻松家常）", friendFocus],
        @[@"专业面料顾问（稳重细心）", advisorFocus],
        @[@"热情贴心店主（暖心熟络）", warmFocus]
    ];
    NSDictionary *store = [WXRepCommon readOwnStore];
    NSString *activeName = store[@"draftRole"] ?: roles[0][0];
    UIAlertController *picker = [WXMemberUI alertControllerWithTitle:@"我的 AI 说话人设"
        message:@"人设只决定“你是谁、怎么说话”；新客/临近/沉睡等阶段策略由系统自动匹配。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *role in roles) {
        BOOL selected = [activeName isEqualToString:role[0]];
        NSString *title = selected ? [NSString stringWithFormat:@"✓ %@", role[0]] : role[0];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self editDraftRole:role]; });
        }]];
    }
    NSArray *current = @[activeName, store[@"draftRoleFocus"] ?: roles[0][1]];
    [picker addAction:[UIAlertAction actionWithTitle:@"微调当前人设与忌讳词" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self editDraftRole:current]; });
    }]];
    [picker addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = self.view;
    picker.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)editDraftRole:(NSArray *)role {
    WXRepRoleEditorVC *editor = [WXRepRoleEditorVC new];
    editor.role = role;
    __weak typeof(self) weakSelf = self;
    editor.didSave = ^{
        for (UIView *view in weakSelf.view.subviews) {
            if ([view isKindOfClass:UITableView.class]) [(UITableView *)view reloadData];
        }
    };
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    if (!self.title.length) self.title = @"复购设置";
    self.view.backgroundColor = WXUIBackground();
    UITableView *t = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.dataSource = self; t.delegate = self;
    t.rowHeight = UITableViewAutomaticDimension;
    t.estimatedRowHeight = 60;
    t.backgroundColor = WXUIBackground();
    t.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
    if (@available(iOS 15.0, *)) t.sectionHeaderTopPadding = 12;
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    [self.view addSubview:t];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    for (UIView *v in self.view.subviews) {
        if ([v isKindOfClass:[UITableView class]]) { [(UITableView *)v reloadData]; break; }
    }
}

- (BOOL)isGroupedRulesMode {
    return !self.AIConnections && self.visibleSections.count == 1 && self.visibleSections.firstObject.integerValue == 0;
}
- (NSArray<NSArray<NSNumber *> *> *)groupedRuleMap {
    return @[@[@0, @5, @6], @[@1, @2, @3, @4], @[@7, @8, @9, @10]];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    if (self.AIConnections) return 2;
    if ([self isGroupedRulesMode]) return 3;
    return self.visibleSections.count ?: 5;
}
- (NSInteger)settingsSectionForDisplay:(NSInteger)section {
    if (self.AIConnections) return section == 0 ? 2 : 4;
    if ([self isGroupedRulesMode]) return 0;
    return self.visibleSections.count ? self.visibleSections[section].integerValue : section;
}
- (BOOL)showsConnectionMaintenance {
    return [self.title isEqualToString:@"AI 高级设置"];
}
- (NSIndexPath *)settingsIndexForDisplay:(NSIndexPath *)index {
    if ([self isGroupedRulesMode]) {
        NSArray<NSArray<NSNumber *> *> *map = [self groupedRuleMap];
        NSInteger sec = MIN(MAX(0, index.section), (NSInteger)map.count - 1);
        NSArray<NSNumber *> *rows = map[(NSUInteger)sec];
        NSInteger r = MIN(MAX(0, index.row), (NSInteger)rows.count - 1);
        return [NSIndexPath indexPathForRow:rows[(NSUInteger)r].integerValue inSection:0];
    }
    NSInteger section = [self settingsSectionForDisplay:index.section];
    NSInteger row = index.row + ([self showsConnectionMaintenance] && section == 4 ? 8 : 0);
    return [NSIndexPath indexPathForRow:row inSection:section];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (self.AIConnections) return 3;
    if ([self isGroupedRulesMode]) {
        return (NSInteger)[self groupedRuleMap][(NSUInteger)MIN(MAX(0, s), 2)].count;
    }
    s = [self settingsSectionForDisplay:s];
    if (s == 4 && self.visibleSections.count) return [self showsConnectionMaintenance] ? 2 : 8;
    // v1.4.0：话术库统一为 8 情形单入口；v0.20.1 规则细化为 10 项 + 恢复默认
    return s == 0 ? 11 : (s == 1 ? 1 : (s == 2 ? 4 : (s == 3 ? 2 : 10)));
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (self.AIConnections) return s == 0 ? @"AI 服务与上手指引（新手先点第 1 项）" : @"话术风格与缓存";
    if ([self isGroupedRulesMode]) {
        return @[@"核心提醒时机", @"新客与沉睡判定", @"防骚扰与换礼"][MIN(MAX(0, s), 2)];
    }
    s = [self settingsSectionForDisplay:s];
    if ([self showsConnectionMaintenance] && s == 4) return @"连接与缓存";
    return @[@"提醒规则", @"话术库", @"生成方式", @"悬浮快捷入口", @"诊断与维护"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if ([self isGroupedRulesMode]) {
        if (s == 0) return @"刚采购的客户会进入免打扰期，样本不足时自动进入观察中。";
        if (s == 2) return @"你手动安排的跟进预约日期始终优先于自动节奏。";
        return nil;
    }
    s = [self settingsSectionForDisplay:s];
    if (s == 0) return @"刚采购的客户会进入免打扰期。样本不足时继续观察。你手动安排的跟进日期以预约为准。";
    if (s == 2) return @"复购分析在本地完成。开启 AI 后，仅用脱敏会员摘要（价值分层、当前积分、情形、状态、距上次进货天数、可信周期与上次跟进）生成草稿。称呼在本机填入，客户姓名、手机号与聊天记录留在设备上。";
    if (s == 3) return @"默认开启。开启后在微信里显示待跟进人数。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    ip = [self settingsIndexForDisplay:ip];
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"FollowUpSetting"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"FollowUpSetting"];
    c.textLabel.text = nil;
    c.detailTextLabel.text = nil;
    c.imageView.image = nil;
    c.accessoryView = nil;
    c.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    c.textLabel.adjustsFontForContentSizeCategory = YES;
    c.textLabel.numberOfLines = 0;
    c.textLabel.textColor = [UIColor labelColor];
    c.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    c.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    if (ip.section == 0) {
        UITableViewCell *kv = [t dequeueReusableCellWithIdentifier:@"FollowUpRuleKV"];
        if (!kv) kv = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"FollowUpRuleKV"];
        kv.backgroundColor = WXUISurface();
        kv.textLabel.font = WXUIFont(15.5, UIFontWeightMedium);
        kv.textLabel.textColor = UIColor.labelColor;
        kv.detailTextLabel.font = [UIFont monospacedDigitSystemFontOfSize:14.5 weight:UIFontWeightSemibold];
        kv.detailTextLabel.textColor = WXUIAccent();
        kv.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        kv.accessoryView = nil;
        NSString *val = @"";
        switch (ip.row) {
            case 0: kv.textLabel.text = @"补货前提前提醒"; val = [NSString stringWithFormat:@"提前 %ld 天", (long)[WXRepCommon advanceDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"bell.badge.fill" tint:WXUIAccent()]; break;
            case 1: kv.textLabel.text = @"首次采购后回访"; val = [NSString stringWithFormat:@"第 %ld 天", (long)[WXRepCommon newVisitDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"person.badge.clock.fill" tint:WXUIBlueColor()]; break;
            case 2: kv.textLabel.text = @"新客促二单提醒"; val = [NSString stringWithFormat:@"满 %ld 天", (long)[WXRepCommon newSecondOrderDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"repeat" tint:WXUIAccent()]; break;
            case 3: kv.textLabel.text = @"新客转沉睡天数"; val = [NSString stringWithFormat:@"满 %ld 天", (long)[WXRepCommon newSleepDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"moon.stars.fill" tint:WXUIWarningColor()]; break;
            case 4: kv.textLabel.text = @"老客沉睡判定";   val = [NSString stringWithFormat:@"%.1f 倍周期", [WXRepCommon sleepMultiplier]]; kv.imageView.image = [WXRepTheme badgeIcon:@"moon.zzz.fill" tint:WXUIWarningColor()]; break;
            case 5: kv.textLabel.text = @"采购后免打扰期"; val = [NSString stringWithFormat:@"%ld 天内", (long)[WXRepCommon graceDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"hand.raised.fill" tint:WXUIBlueColor()]; break;
            case 6: kv.textLabel.text = @"最短可信周期";   val = [NSString stringWithFormat:@"%ld 天", (long)[WXRepCommon minCycleDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"calendar" tint:WXUIBlueColor()]; break;
            case 7: kv.textLabel.text = @"跟进防骚扰冷却"; val = [NSString stringWithFormat:@"%ld 天", (long)[WXRepCommon followCooldownDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"hourglass" tint:WXUIWarningColor()]; break;
            case 8: kv.textLabel.text = @"沉睡唤醒冷却";   val = [NSString stringWithFormat:@"%ld 天", (long)[WXRepCommon sleepCooldownDays]]; kv.imageView.image = [WXRepTheme badgeIcon:@"timer" tint:WXUIWarningColor()]; break;
            case 9: {
                kv.textLabel.text = @"够换礼提醒门槛";
                NSInteger rp = [WXRepCommon redeemHintPoints];
                val = rp > 0 ? [NSString stringWithFormat:@"满 %ld 分", (long)rp] : @"已关闭";
                if (rp <= 0) kv.detailTextLabel.textColor = UIColor.secondaryLabelColor;
                kv.imageView.image = [WXRepTheme badgeIcon:@"gift.fill" tint:WXUIHonor()];
                break;
            }
            case 10:
                kv.textLabel.text = @"恢复全部默认参数";
                kv.textLabel.textColor = WXUIDangerColor();
                val = @"";
                kv.accessoryType = UITableViewCellAccessoryNone;
                kv.imageView.image = [WXRepTheme badgeIcon:@"arrow.counterclockwise" tint:WXUINeutralColor()];
                break;
        }
        kv.detailTextLabel.text = val;
        return kv;
    }
    if (ip.section == 1) {
        NSUInteger total = 0;
        for (NSNumber *n in [WXRepCommon allScenes])
            total += [WXRepCommon templatesForScene:(WXRepScene)[n integerValue]].count;
        c.textLabel.text = @"话术库（按情形分类，可增删）";
        c.detailTextLabel.text = [NSString stringWithFormat:@"8 类 · %lu 条", (unsigned long)total];
        return c;
    }
    if (self.AIConnections) {
        if (ip.section == 2) {
            if (ip.row == 0) {
                c.textLabel.text = @"小白 3 步配好 AI（含注册网址）";
                c.textLabel.textColor = [WXRepTheme brand];
                c.imageView.image = [WXRepTheme badgeIcon:@"wand.and.stars" tint:[WXRepTheme brand]];
                c.detailTextLabel.text = @"硅基流动 / 智谱 / Gemini 免费起步 · 点开领 Key";
            } else if (ip.row == 1) {
                c.textLabel.text = @"当前 AI 服务";
                c.imageView.image = [WXRepTheme badgeIcon:@"cpu" tint:[UIColor systemPurpleColor]];
                NSArray *ms = [WXRepAIService models];
                NSInteger ai = [WXRepAIService activeModelIndex];
                if ([WXRepAIService aiProvider] == 0 && ai >= 0 && ai < (NSInteger)ms.count) {
                    NSDictionary *active = WXRepVCDict(ms[ai]);
                    c.detailTextLabel.text = [NSString stringWithFormat:@"已启用：%@（%@）",
                        WXRepVCStr(active[@"name"]).length ? WXRepVCStr(active[@"name"]) : @"未命名",
                        WXRepVCStr(active[@"model"]).length ? WXRepVCStr(active[@"model"]) : @"未填模型"];
                } else {
                    c.detailTextLabel.text = @"仅本地话术（点此一键切换已配好的模型）";
                }
            } else {
                c.textLabel.text = @"管理 AI 配置（新增 / 测连通 / 切主备）";
                c.imageView.image = [WXRepTheme badgeIcon:@"slider.horizontal.3" tint:[UIColor systemIndigoColor]];
                c.detailTextLabel.text = [NSString stringWithFormat:@"已保存 %lu 套配置 · 主失败或遇 429 自动切备用",
                    (unsigned long)[WXRepAIService models].count];
            }
            return c;
        }
        // section 4 mapped from display section 1
        if (ip.row == 0) {
            c.textLabel.text = @"我的说话人设";
            c.imageView.image = [WXRepTheme badgeIcon:@"person.text.rectangle" tint:[WXRepTheme brand]];
            c.detailTextLabel.text = [WXRepCommon readOwnStore][@"draftRole"] ?: [WXRepAIService defaultRoleName];
        } else if (ip.row == 1) {
            c.textLabel.text = @"表达口吻";
            c.imageView.image = [WXRepTheme badgeIcon:@"bubble.left.and.bubble.right" tint:[UIColor systemBlueColor]];
            c.detailTextLabel.text = [WXRepAIService aiToneTitle];
        } else {
            c.textLabel.text = @"清空 AI 缓存";
            c.imageView.image = [WXRepTheme badgeIcon:@"trash" tint:[UIColor systemGrayColor]];
            c.detailTextLabel.text = [WXRepAIService cacheInfo];
        }
        return c;
    }
    if (ip.section == 2) {
        // v1.4.0：模型管理统一入口 + 通道 + 口吻 + 快捷预设（地址/Key 在模型管理页填）
        switch (ip.row) {
            case 0: c.textLabel.text = @"模型管理";     c.detailTextLabel.text = [NSString stringWithFormat:@"%lu 条 · 可测试/拉列表", (unsigned long)[WXRepAIService models].count]; break;
            case 1: c.textLabel.text = @"AI 通道";     c.detailTextLabel.text = [WXRepAIService aiProviderTitle]; break;
            case 2: c.textLabel.text = @"表达口吻";     c.detailTextLabel.text = [WXRepAIService aiToneTitle]; break;
            case 3: c.textLabel.text = @"服务商预设";   c.detailTextLabel.text = @"一键填地址与模型"; break;
        }
        return c;
    }
    if (ip.section == 3) {
        c.accessoryType = UITableViewCellAccessoryNone;
        UISwitch *s = [[UISwitch alloc] init];
        s.onTintColor = [WXRepTheme brand];
        if (ip.row == 0) {
            c.textLabel.text = @"显示悬浮球";
            c.detailTextLabel.text = @"单聊点一下记账 · 主界面点一下进工作台 · 长按快捷菜单";
            c.imageView.image = [WXRepTheme badgeIcon:@"circle.circle" tint:[WXRepTheme brand]];
            s.on = [WXRepCommon ballEnabled];
            [s addTarget:self action:@selector(onBallSwitch:) forControlEvents:UIControlEventValueChanged];
        } else {
            c.textLabel.text = @"不用时缩到侧边";
            c.detailTextLabel.text = @"贴边 3 秒自动缩边，左右滑动可立刻缩起";
            c.imageView.image = [WXRepTheme badgeIcon:@"sidebar.right" tint:[UIColor systemBlueColor]];
            s.on = [WXRepCommon autoCollapseEnabled];
            [s addTarget:self action:@selector(onAutoCollapseSwitch:) forControlEvents:UIControlEventValueChanged];
        }
        c.accessoryView = s;
        return c;
    }
    // 诊断与维护（section 4）
    if (ip.row == 8) { c.textLabel.text = @"备用转链接（地址 + Key）"; c.detailTextLabel.text = [WXRepAIService aiBackupKey].length ? @"已填写" : @"未填写"; c.imageView.image = [WXRepTheme badgeIcon:@"link" tint:[UIColor systemOrangeColor]]; return c; }
    if (ip.row == 9) { c.textLabel.text = @"清空 AI 缓存"; c.detailTextLabel.text = [WXRepAIService cacheInfo]; c.imageView.image = [WXRepTheme badgeIcon:@"trash" tint:[UIColor systemGrayColor]]; return c; }
    switch (ip.row) {
        case 0: c.textLabel.text = @"算法自检（看每个客户为什么被提醒）"; c.imageView.image = [WXRepTheme badgeIcon:@"stethoscope" tint:[WXRepTheme brand]]; break;
        case 1: {
            c.textLabel.text = @"免打扰 / 延后客户名单";
            NSUInteger mc = [WXRepCommon mutedCustomerWxids].count;
            c.detailTextLabel.text = mc ? [NSString stringWithFormat:@"当前 %lu 人 · 点此随时恢复提醒", (unsigned long)mc] : @"当前无人免打扰";
            c.imageView.image = [WXRepTheme badgeIcon:@"bell.slash" tint:[UIColor systemOrangeColor]];
            break;
        }
        case 2:
            c.textLabel.text = @"导出跟进记录（CSV）";
            c.detailTextLabel.text = [NSString stringWithFormat:@"共 %lu 条记录 · 可用表格打开复盘", (unsigned long)[WXRepCommon followHistory].count];
            c.imageView.image = [WXRepTheme badgeIcon:@"square.and.arrow.up" tint:[WXRepTheme brand]];
            break;
        case 3:
            c.textLabel.text = @"清空全部跟进记录";
            c.textLabel.textColor = [UIColor systemRedColor];
            c.detailTextLabel.text = @"仅清空本机跟进记录与历史，不影响客户账本与积分";
            c.imageView.image = [WXRepTheme badgeIcon:@"trash" tint:[UIColor systemRedColor]];
            break;
        case 4: c.textLabel.text = @"查看悬浮球状态"; c.imageView.image = [WXRepTheme badgeIcon:@"info.circle" tint:[UIColor systemBlueColor]]; break;
        case 5: c.textLabel.text = @"重新挂载悬浮球"; c.imageView.image = [WXRepTheme badgeIcon:@"arrow.triangle.2.circlepath" tint:[UIColor systemOrangeColor]]; break;
        case 6: c.textLabel.text = @"刷新客户名（改了微信备注后用）"; c.imageView.image = [WXRepTheme badgeIcon:@"person.crop.circle.badge.checkmark" tint:[UIColor systemTealColor]]; break;
        case 7: c.textLabel.text = @"刷新全部数据"; c.imageView.image = [WXRepTheme badgeIcon:@"arrow.clockwise" tint:[UIColor systemIndigoColor]]; break;
    }
    return c;
}

- (void)onBallSwitch:(UISwitch *)s {
    [WXRepCommon setBallEnabled:s.on];
    if (s.on) [WXRepurchaseBall start];
    [WXRepurchaseBall refresh];
    [WXRepurchaseBall rescheduleCollapse];   // v1.1.6 关掉再开后计时立即恢复
    WXRepToast(s.on ? @"悬浮球已开启" : @"悬浮球已隐藏");
}

- (void)onAutoCollapseSwitch:(UISwitch *)s {
    [WXRepCommon setAutoCollapseEnabled:s.on];
    [WXRepurchaseBall refresh];   // 关掉时 refresh 会立即恢复展开态
    [WXRepurchaseBall rescheduleCollapse];   // v1.1.6 重新开启后 3 秒计时重新开始
    WXRepToast(s.on ? @"自动缩边已开启：贴边 3 秒自动缩，左右滑动也能缩" : @"自动缩边已关闭");
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    ip = [self settingsIndexForDisplay:ip];
    if (ip.section == 1) {
        WXRepLibraryVC *lib = [WXRepLibraryVC new];
        lib.focusScene = WXRepSceneActive;
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:lib];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self presentViewController:nav animated:YES completion:nil];
        return;
    }
    if (self.AIConnections) {
        if (ip.section == 2) {
            if (ip.row == 0) [self.navigationController pushViewController:[WXRepAIHelpVC new] animated:YES];
            else if (ip.row == 1) [self chooseSimpleAIService:t];
            else [self.navigationController pushViewController:[WXRepModelVC new] animated:YES];
        } else {
            if (ip.row == 0) [self chooseDraftRole];
            else if (ip.row == 1) [self handleAISetting:2 inSection:2 table:t];
            else [self handleAISetting:6 inSection:4 table:t];
        }
        return;
    }
    if (ip.section == 2) {
        if (ip.row == 0) {
            WXRepModelVC *vc = [WXRepModelVC new];
            [self.navigationController pushViewController:vc animated:YES];
            return;
        }
        [self handleAISetting:ip.row inSection:2 table:t];
        return;
    }
    if (ip.section == 3) return;
    if (ip.section == 4) {
        if (ip.row >= 8) { [self handleAISetting:ip.row - 3 inSection:4 table:t]; return; }
        [self handleMaintenance:ip.row];
        return;
    }
    if (ip.row == 10) {
        [WXRepCommon setNumberSetting:3 forKey:@"advanceDays"];
        [WXRepCommon setNumberSetting:3 forKey:@"newVisitDays"];
        [WXRepCommon setNumberSetting:15 forKey:@"newSecondOrderDays"];
        [WXRepCommon setNumberSetting:30 forKey:@"newSleepDays"];
        [WXRepCommon setNumberSetting:1.5 forKey:@"sleepMultiplier"];
        [WXRepCommon setNumberSetting:3 forKey:@"graceDays"];
        [WXRepCommon setNumberSetting:7 forKey:@"minCycleDays"];
        [WXRepCommon setNumberSetting:5 forKey:@"followCooldownDays"];
        [WXRepCommon setNumberSetting:14 forKey:@"sleepCooldownDays"];
        [WXRepCommon setNumberSetting:500 forKey:@"redeemHintPoints"];
        [WXRepurchaseEngine invalidate];
        [t reloadData];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        WXRepToast(@"已恢复全部默认参数");
        return;
    }
    NSArray *titles = @[
        @"补货前提前提醒（天）", @"首次采购后回访（天）", @"新客促二单天数",
        @"新客转沉睡天数", @"老客沉睡线（倍）", @"采购后免打扰（天）",
        @"最短可信周期（天）", @"跟进后防骚扰冷却（天）", @"沉睡唤醒冷却（天）",
        @"积分够换礼提醒线（分）"
    ];
    NSArray *keys = @[
        @"advanceDays", @"newVisitDays", @"newSecondOrderDays",
        @"newSleepDays", @"sleepMultiplier", @"graceDays",
        @"minCycleDays", @"followCooldownDays", @"sleepCooldownDays",
        @"redeemHintPoints"
    ];
    NSArray *notes = @[
        @"进入复购周期前多少天开始提前铺垫（默认 3 天）",
        @"新客首次进货后第几天做售后回访（默认 3 天）",
        @"新客首次拿货后满多少天未下二单触发促二单提醒（默认 15 天）",
        @"新客首单后满多少天仍未复购归入沉睡（默认 30 天）",
        @"老客超过平均周期多少倍算沉睡（默认 1.5 倍，保底 +10 天）",
        @"刚拿货后多少天内一律不打扰（默认 3 天）",
        @"算出的复购周期若短于此天数，视为补记噪声：客户进入观察中、不自动提醒，最低 3 天（默认 7 天）",
        @"普通客户标记跟进后几天内不再重复提醒（默认 5 天）",
        @"沉睡客户唤醒后几天内不再重复提醒（默认 14 天）",
        @"积分达到此分数在列表标「🎁够换礼」，填 0 关闭（默认 500）"
    ];
    double cur = 0;
    double minVal = 1, maxVal = 60;
    BOOL isInt = YES;
    switch (ip.row) {
        case 0: cur = [WXRepCommon advanceDays]; minVal = 1; maxVal = 60; isInt = YES; break;
        case 1: cur = [WXRepCommon newVisitDays]; minVal = 1; maxVal = 30; isInt = YES; break;
        case 2: cur = [WXRepCommon newSecondOrderDays]; minVal = 5; maxVal = 60; isInt = YES; break;
        case 3: cur = [WXRepCommon newSleepDays]; minVal = 15; maxVal = 120; isInt = YES; break;
        case 4: cur = [WXRepCommon sleepMultiplier]; minVal = 1.1; maxVal = 5.0; isInt = NO; break;
        case 5: cur = [WXRepCommon graceDays]; minVal = 1; maxVal = 30; isInt = YES; break;
        case 6: cur = [WXRepCommon minCycleDays]; minVal = 3; maxVal = 60; isInt = YES; break;
        case 7: cur = [WXRepCommon followCooldownDays]; minVal = 1; maxVal = 30; isInt = YES; break;
        case 8: cur = [WXRepCommon sleepCooldownDays]; minVal = 3; maxVal = 60; isInt = YES; break;
        case 9: cur = [WXRepCommon redeemHintPoints]; minVal = 0; maxVal = 100000; isInt = YES; break;
    }
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:titles[ip.row]
                                                                message:notes[ip.row]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = isInt ? UIKeyboardTypeNumberPad : UIKeyboardTypeDecimalPad;
        tf.text = [NSString stringWithFormat:@"%g", cur];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *raw = [ac.textFields.firstObject.text
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSScanner *scanner = [NSScanner scannerWithString:raw ?: @""];
        double v = 0;
        BOOL ok = raw.length > 0 && [scanner scanDouble:&v] && [scanner isAtEnd] && isfinite(v);
        if (!ok || (isInt && floor(v) != v) || v < minVal || v > maxVal) {
            WXRepToast(isInt
                ? [NSString stringWithFormat:@"请输入 %ld 到 %ld 之间的整数", (long)minVal, (long)maxVal]
                : [NSString stringWithFormat:@"请输入 %.1f 到 %.1f 之间的数字", minVal, maxVal]);
            return;
        }
        [WXRepCommon setNumberSetting:(isInt ? round(v) : v) forKey:keys[ip.row]];
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
        [t reloadData];
        WXRepToast(@"已保存");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)chooseSimpleAIService:(UITableView *)table {
    NSArray *models = [WXRepAIService models];
    UIAlertController *choice = [WXMemberUI alertControllerWithTitle:@"AI 服务"
        message:@"支持标准 OpenAI 兼容协议（免费与付费大模型通用），可保存多套配置一键切换。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    [choice addAction:[UIAlertAction actionWithTitle:@"仅本地话术（不联网）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [WXRepAIService setAiProvider:-1];
        [table reloadData];
    }]];
    for (NSInteger i = 0; i < (NSInteger)models.count; i++) {
        NSDictionary *m = WXRepVCDict(models[i]);
        NSString *name = WXRepVCStr(m[@"name"]);
        BOOL active = ([WXRepAIService aiProvider] == 0 && [WXRepAIService activeModelIndex] == i);
        NSString *label = [NSString stringWithFormat:@"%@%@（%@）",
            active ? @"✓ " : @"", name.length ? name : @"未命名配置",
            WXRepVCStr(m[@"model"]).length ? WXRepVCStr(m[@"model"]) : @"未填模型"];
        [choice addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [WXRepAIService setActiveModelIndex:i];
            [WXRepAIService setAiProvider:0];
            [table reloadData];
        }]];
    }
    [choice addAction:[UIAlertAction actionWithTitle:@"配置 / 管理 AI 模型…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self.navigationController pushViewController:[WXRepModelVC new] animated:YES];
    }]];
    [choice addAction:[UIAlertAction actionWithTitle:@"小白 3 步配置指南（含注册网址）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self.navigationController pushViewController:[WXRepAIHelpVC new] animated:YES];
    }]];
    [choice addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    choice.popoverPresentationController.sourceView = table;
    choice.popoverPresentationController.sourceRect = table.bounds;
    [self presentViewController:choice animated:YES completion:nil];
}

/// v1.2.0 AI 配置：section2 行 0-5 / section4 行 5-6
- (void)handleAISetting:(NSInteger)row inSection:(NSInteger)section table:(UITableView *)t {
    // section4：5=备用转链接 6=清缓存
    if (section == 4) {
        if (row == 6) {
            [WXRepAIService clearCache];
            [t reloadData];
            WXRepToast(@"AI 缓存已清空");
            return;
        }
        NSString *savedURL = [WXRepAIService aiBackupBaseURL];
        NSString *savedKey = [WXRepAIService aiBackupKey];
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"备用转链接（地址 + Key）"
            message:@"主配置失败或 429 限流时使用。更换服务商时请重新填写 API Key。"
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = savedURL;
            tf.placeholder = @"https://.../v1";
        }];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = savedKey.length ? @"同服务地址留空可沿用原 Key" : @"备用通道 Key";
            tf.secureTextEntry = YES;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *a) {
            NSString *v = ac.textFields.firstObject.text ?: @"";
            NSString *key = [WXRepAIService keyForEndpoint:v entered:ac.textFields[1].text
                savedKey:savedKey savedEndpoint:savedURL];
            [WXRepAIService setAiBackupBaseURL:v];
            [WXRepAIService setAiBackupKey:key];
            [t reloadData];
            WXRepToast(@"已保存");
        }]];
        if (savedKey.length) {
            [ac addAction:[UIAlertAction actionWithTitle:@"清除已保存 Key" style:UIAlertActionStyleDestructive
                handler:^(UIAlertAction *a) {
                [WXRepAIService setAiBackupKey:@""];
                [t reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    // section2（v1.4.0）：1=通道 2=口吻 3=预设；地址/Key/模型已并入「模型管理」页
    if (row == 1) {
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"AI 通道"
            message:@"没配模型时选哪个都只会用本地话术，不影响记账"
            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *names = @[@"仅本地模板（不联网）", @"OpenAI 兼容 API（免费 / 付费通用）"];
        for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
            [ac addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *a) {
                [WXRepAIService setAiProvider:i - 1];
                [t reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = t;
        ac.popoverPresentationController.sourceRect = t.bounds;
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (row == 2) {
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"表达口吻"
            message:@"只影响生成话术的语气，也写进 AI 提示词"
            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *tones = @[@"热情", @"稳重", @"简短"];
        for (NSInteger i = 0; i < 3; i++) {
            [ac addAction:[UIAlertAction actionWithTitle:tones[i] style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *a) { [WXRepAIService setAiTone:i]; [t reloadData]; }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (row == 3) {
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"服务商预设"
            message:@"选中后新建/更新主用模型的地址与模型名，Key 到模型管理里填"
            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *names = [WXRepAIService presets];
        for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
            [ac addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *a) {
                [WXRepAIService applyPreset:i];
                [t reloadData];
                WXRepToast(@"已套用预设，请到「模型管理」填 Key");
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
}

- (void)handleMaintenance:(NSInteger)row {
    @try {
        if (row == 0) {
            [self.navigationController pushViewController:[WXRepAuditVC new] animated:YES];
        } else if (row == 1) {
            [self.navigationController pushViewController:[WXRepMutedListVC new] animated:YES];
        } else if (row == 2) {
            NSString *path = [WXRepCommon exportFollowHistoryCSVPath];
            if (!path.length) { WXRepToast(@"暂无跟进记录可导出"); return; }
            NSURL *url = [NSURL fileURLWithPath:path];
            UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
            avc.popoverPresentationController.sourceView = self.view;
            avc.popoverPresentationController.sourceRect = self.view.bounds;
            [self presentViewController:avc animated:YES completion:nil];
        } else if (row == 3) {
            NSUInteger cnt = [WXRepCommon followHistory].count;
            if (cnt == 0) { WXRepToast(@"当前没有跟进记录"); return; }
            UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"清空全部跟进记录？"
                message:[NSString stringWithFormat:@"将删除全部 %lu 条本机跟进记录，操作不可撤销（不会影响客户账本、米数与积分）。", (unsigned long)cnt]
                preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"确认清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                if ([WXRepCommon clearAllFollowHistory]) {
                    [WXRepurchaseEngine invalidate];
                    [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
                    for (UIView *v in self.view.subviews) {
                        if ([v isKindOfClass:[UITableView class]]) { [(UITableView *)v reloadData]; break; }
                    }
                    WXRepToast(@"已清空全部跟进记录");
                }
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else if (row == 4) {
            UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"悬浮球状态"
                                                                       message:[WXRepurchaseBall debugStatus]
                                                                preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else if (row == 5) {
            [WXRepurchaseBall reattach];
            WXRepToast(@"已重新挂载，请返回微信主界面查看");
        } else if (row == 6) {
            [WXRepurchaseBall refreshNames];
            WXRepToast(@"客户名缓存已清空，重开列表即重新读取");
        } else {
            [WXRepCommon invalidateCaches];
            [WXRepurchaseEngine invalidate];
            [WXRepurchaseBall refresh];
            WXRepToast(@"数据已重新读取");
        }
    } @catch (NSException *e) { WXRepToast(@"操作失败"); }
}
@end

#pragma mark - 复购工作队列

@protocol WXRepMemberWorkbenchRouting <NSObject>
+ (void)presentVerifiedFrom:(UIViewController *)presenter;
@end

@interface WXRepurchaseMainVC () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, assign) BOOL opensMemberCustomer;
@property (nonatomic, assign) WXRepQueuePage initialPage;
@property (nonatomic, strong) WXRepSnapshot *snapshot;
@property (nonatomic, strong) NSArray *history;
@property (nonatomic, assign) WXRepQueuePage page;
@property (nonatomic, strong) UISegmentedControl *segment;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UILabel *queueTitle;
@property (nonatomic, strong) UILabel *queueDetail;
@property (nonatomic, strong) UIButton *sleepingFilter;
@property (nonatomic, strong) UIButton *allCustomersButton;
@property (nonatomic, assign) NSInteger allFilterMode; // 0=全部 1=沉睡 2=冲级
@property (nonatomic, strong) NSArray<WXRepCustomer *> *shown;
@property (nonatomic, strong) NSArray<WXRepCustomer *> *todayOtherCustomers;
- (void)onSegment:(UISegmentedControl *)sender;
- (void)addMemberWorkbenchShortcut;
- (void)closeSelf;
@end

@implementation WXRepurchaseMainVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"复购管家";
    self.view.backgroundColor = [WXRepTheme pageBg];
    self.navigationController.navigationBar.tintColor = [WXRepTheme brand];
    UIBarButtonItem *settingsItem = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"gearshape"]
                style:UIBarButtonItemStylePlain
               target:self action:@selector(openSettings)];
    settingsItem.accessibilityLabel = @"设置";
    self.navigationItem.rightBarButtonItem = settingsItem;

    self.page = self.initialPage;
    UISegmentedControl *segment = [WXMemberUI styledSegmentedControlWithItems:@[@"今日", @"冲级", @"大客", @"全部", @"记录"]];
    segment.selectedSegmentIndex = self.initialPage;
    [segment addTarget:self action:@selector(onSegment:) forControlEvents:UIControlEventValueChanged];
    [segment.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    self.segment = segment;

    self.queueTitle = [WXRepTheme label:@"" font:[UIFont preferredFontForTextStyle:UIFontTextStyleTitle2]
                                  color:[WXRepTheme ink]];
    self.queueTitle.adjustsFontForContentSizeCategory = YES;
    self.queueTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.queueDetail = [WXRepTheme label:@"" font:[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]
                                   color:[WXRepTheme ink2]];
    self.queueDetail.adjustsFontForContentSizeCategory = YES;
    self.sleepingFilter = [WXRepTheme ghostButton:@"筛选沉睡客户"];
    self.sleepingFilter.hidden = YES;
    self.sleepingFilter.titleLabel.adjustsFontForContentSizeCategory = YES;
    [self.sleepingFilter.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.sleepingFilter addTarget:self action:@selector(toggleSleepingFilter) forControlEvents:UIControlEventTouchUpInside];
    self.allCustomersButton = [WXRepTheme ghostButton:@"查看全部客户 ›"];
    self.allCustomersButton.hidden = YES;
    self.allCustomersButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    [self.allCustomersButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.allCustomersButton addTarget:self action:@selector(jumpToAllCustomers) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[segment, self.queueTitle, self.queueDetail,
        self.sleepingFilter, self.allCustomersButton]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 5;
    [header setCustomSpacing:15 afterView:segment];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:header];

    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = UITableViewAutomaticDimension;
    self.table.estimatedRowHeight = 82;
    self.table.separatorColor = [WXRepTheme line];
    self.table.backgroundColor = [UIColor clearColor];
    self.table.tableFooterView = [UIView new];
    self.table.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.table];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [header.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [header.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [header.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [self.table.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:10],
        [self.table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.table.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onDataChanged)
                                                 name:WXRepFollowChangedNotification object:nil];
    [self reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }
- (void)onDataChanged {
    if (self.viewIfLoaded.window && self.navigationController.topViewController == self) [self reload];
}

- (void)reload {
    @try {
        self.snapshot = [WXRepurchaseEngine snapshot];
        self.history = [WXRepCommon followHistory];
    } @catch (NSException *e) {
        self.queueTitle.text = @"暂时无法读取跟进";
        self.queueDetail.text = @"返回后重新打开可重试";
        return;
    }
    [self applySegment];
}

- (void)applySegment {
    self.sleepingFilter.hidden = self.page != WXRepQueuePageAll;
    self.allCustomersButton.hidden = (self.page != WXRepQueuePageToday || self.snapshot.all.count == 0);
    switch (self.page) {
        case WXRepQueuePageToday: {
            self.shown = self.snapshot.today;
            NSMutableSet *todayIds = [NSMutableSet set];
            for (WXRepCustomer *c in self.snapshot.today) {
                if (c.wxid.length) [todayIds addObject:c.wxid];
            }
            NSMutableArray<WXRepCustomer *> *others = [NSMutableArray array];
            for (WXRepCustomer *c in self.snapshot.all) {
                if (c.wxid.length && [todayIds containsObject:c.wxid]) continue;
                if (c.purchaseCount > 0) [others addObject:c];
            }
            self.todayOtherCustomers = others;
            self.queueTitle.text = [NSString stringWithFormat:@"今日待跟进 · %lu 人", (unsigned long)self.shown.count];
            self.queueDetail.text = @"到期、临近、新客回访、沉睡唤醒";
            break;
        }
        case WXRepQueuePageUpgrade: {
            self.todayOtherCustomers = @[];
            NSMutableArray<WXRepCustomer *> *upgrades = [NSMutableArray array];
            for (WXRepCustomer *customer in self.snapshot.all) {
                if (customer.nearUpgradeGap > 0) [upgrades addObject:customer];
            }
            [upgrades sortUsingComparator:^NSComparisonResult(WXRepCustomer *a, WXRepCustomer *b) {
                if (a.nearUpgradeGap != b.nearUpgradeGap) return a.nearUpgradeGap < b.nearUpgradeGap ? NSOrderedAscending : NSOrderedDescending;
                return a.meters > b.meters ? NSOrderedAscending : NSOrderedDescending;
            }];
            self.shown = upgrades;
            self.queueTitle.text = [NSString stringWithFormat:@"临门冲级 · %lu 人", (unsigned long)self.shown.count];
            self.queueDetail.text = @"距下一会员等级只差一点，按差额从小到大排列，最容易撬动加单";
            break;
        }
        case WXRepQueuePageVIP: {
            self.todayOtherCustomers = @[];
            NSMutableArray<WXRepCustomer *> *vips = [NSMutableArray array];
            for (WXRepCustomer *customer in self.snapshot.all) {
                if ([customer.valueTier isEqualToString:@"高价值"] || customer.meters >= 2000) {
                    [vips addObject:customer];
                }
            }
            if (!vips.count) {
                for (WXRepCustomer *customer in self.snapshot.all) {
                    if (customer.meters > 0) [vips addObject:customer];
                }
            }
            [vips sortUsingComparator:^NSComparisonResult(WXRepCustomer *a, WXRepCustomer *b) {
                if (a.meters != b.meters) return a.meters > b.meters ? NSOrderedAscending : NSOrderedDescending;
                return [a.wxid compare:b.wxid];
            }];
            self.shown = vips;
            self.queueTitle.text = [NSString stringWithFormat:@"重点大客 · %lu 人", (unsigned long)self.shown.count];
            self.queueDetail.text = @"高价值核心老客，按累计采购米数从高到低排列";
            break;
        }
        case WXRepQueuePageAll:
            self.todayOtherCustomers = @[];
            if (self.allFilterMode == 1) {
                self.shown = [self.snapshot.all filteredArrayUsingPredicate:
                    [NSPredicate predicateWithBlock:^BOOL(WXRepCustomer *customer, NSDictionary *bindings) {
                        return customer.state == WXRepStateSleeping;
                    }]];
                self.queueTitle.text = [NSString stringWithFormat:@"沉睡客户 · %lu 人", (unsigned long)self.shown.count];
                self.queueDetail.text = @"久未下单的老客户，可先了解近况、发新款唤醒";
                [self.sleepingFilter setTitle:@"仅看沉睡客户 · 点此看全部" forState:UIControlStateNormal];
            } else {
                self.shown = self.snapshot.all;
                self.queueTitle.text = [NSString stringWithFormat:@"采购客户 · %lu 人", (unsigned long)self.shown.count];
                self.queueDetail.text = @"查看全部客户采购节奏与跟进记录";
                [self.sleepingFilter setTitle:@"筛选：全部客户（点此仅看沉睡）" forState:UIControlStateNormal];
            }
            break;
        case WXRepQueuePageHistory: {
            self.todayOtherCustomers = @[];
            self.shown = @[];
            self.queueTitle.text = @"跟进记录";
            NSDictionary *stats = [WXRepurchaseEngine recoveryStats];
            NSInteger fc = [stats[@"followedCount"] integerValue];
            NSInteger co = [stats[@"convertedOrders"] integerValue];
            NSInteger cm = [stats[@"convertedMeters"] integerValue];
            self.queueDetail.text = [NSString stringWithFormat:@"近30天跟进 %ld 人 · 7天内复购 %ld 单（%ld 米）· 点记录可改删",
                (long)fc, (long)co, (long)cm];
            break;
        }
    }
    self.table.separatorStyle = (self.page == WXRepQueuePageHistory ? self.history.count : (self.shown.count + self.todayOtherCustomers.count))
        ? UITableViewCellSeparatorStyleSingleLine : UITableViewCellSeparatorStyleNone;
    [self.table reloadData];
}

- (void)jumpToAllCustomers {
    self.segment.selectedSegmentIndex = WXRepQueuePageAll;
    [self onSegment:self.segment];
}

- (void)toggleSleepingFilter {
    self.allFilterMode = (self.allFilterMode + 1) % 2;
    [self applySegment];
    [self.table setContentOffset:CGPointZero animated:NO];
}

- (void)onSegment:(UISegmentedControl *)sender {
    self.page = (WXRepQueuePage)sender.selectedSegmentIndex;
    [self applySegment];
    [self.table setContentOffset:CGPointZero animated:NO];
}

- (void)openSettings {
    [self.navigationController pushViewController:[WXRepurchaseSettingsVC settingsHome] animated:YES];
}

- (void)addMemberWorkbenchShortcut {
    Class<WXRepMemberWorkbenchRouting> workbench = NSClassFromString(@"WXSettingsVC");
    if (![workbench respondsToSelector:@selector(presentVerifiedFrom:)]) return;
    UIBarButtonItem *shortcut = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"square.grid.2x2"]
                style:UIBarButtonItemStylePlain
               target:self action:@selector(openMemberWorkbench)];
    shortcut.accessibilityLabel = @"会员工作台";
    if (self.navigationItem.rightBarButtonItem) {
        self.navigationItem.rightBarButtonItems = @[self.navigationItem.rightBarButtonItem, shortcut];
    } else {
        self.navigationItem.rightBarButtonItem = shortcut;
    }
}

- (void)openMemberWorkbench {
    Class<WXRepMemberWorkbenchRouting> workbench = NSClassFromString(@"WXSettingsVC");
    [workbench presentVerifiedFrom:self];
}

- (void)closeSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return (self.page == WXRepQueuePageToday && self.todayOtherCustomers.count > 0) ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (self.page == WXRepQueuePageToday && section == 1) return self.todayOtherCustomers.count;
    NSUInteger count = self.page == WXRepQueuePageHistory ? self.history.count : self.shown.count;
    return count ?: 1;
}

- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if (self.page == WXRepQueuePageToday && section == 1) {
        return [NSString stringWithFormat:@"近期下单 · 免打扰/观察中（%lu 人）", (unsigned long)self.todayOtherCustomers.count];
    }
    return nil;
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.page == WXRepQueuePageToday && indexPath.section == 1) return UITableViewAutomaticDimension;
    NSUInteger count = self.page == WXRepQueuePageHistory ? self.history.count : self.shown.count;
    if (!count) return 184;
    return UITableViewAutomaticDimension;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.page == WXRepQueuePageHistory) {
        if (!self.history.count) {
            return [self emptyCell:table text:@"还没有跟进记录" sub:@"手动标记后，备注与日期会显示在这里"];
        }
        NSDictionary *record = self.history[indexPath.row];
        NSString *name = WXRepVCStr(record[@"name"]);
        if (!name.length) name = [WXRepCommon nameForHistoryWxid:record[@"wxid"]];
        UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"repHistory"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"repHistory"];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = [NSString stringWithFormat:@"%@ · %@", name, WXRepHistoryStampText(record[@"stamp"])];
        cell.textLabel.font = [WXRepTheme f15];
        cell.textLabel.textColor = [WXRepTheme ink];
        NSString *result = WXRepVCStr(record[@"result"]);
        NSString *note = WXRepVCStr(record[@"note"]);
        cell.detailTextLabel.text = result.length && note.length ? [NSString stringWithFormat:@"%@ · %@", result, note]
            : (result.length ? result : (note.length ? note : @"已跟进"));
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.textColor = [WXRepTheme ink2];
        cell.backgroundColor = [UIColor clearColor];
        return cell;
    }
    if (self.page == WXRepQueuePageToday && indexPath.section == 1) {
        WXRepCustomerCell *cell = [table dequeueReusableCellWithIdentifier:@"repCustomer"];
        if (!cell) {
            cell = [[WXRepCustomerCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"repCustomer"];
        }
        if (indexPath.row < (NSInteger)self.todayOtherCustomers.count) {
            [cell configure:self.todayOtherCustomers[indexPath.row]];
        }
        return cell;
    }
    if (!self.shown.count) {
        if (self.page == WXRepQueuePageToday) {
            return [self emptyCell:table text:@"今天没有待跟进客户" sub:WXRepTodayEmptyReason()];
        } else if (self.page == WXRepQueuePageUpgrade) {
            return [self emptyCell:table text:@"暂无临门冲级客户" sub:@"客户距下一会员等级 ≤ 300 米或进度 ≥ 80% 时自动出现"];
        } else if (self.page == WXRepQueuePageVIP) {
            return [self emptyCell:table text:@"暂无重点大客" sub:@"累计采购达高价值档位的老客户会自动汇总在这里"];
        }
        return [self emptyCell:table text:@"这里暂时没有客户" sub:@""];
    }
    WXRepCustomerCell *cell = [table dequeueReusableCellWithIdentifier:@"repCustomer"];
    if (!cell) {
        cell = [[WXRepCustomerCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"repCustomer"];
    }
    [cell configure:self.shown[indexPath.row]];
    return cell;
}

- (UITableViewCell *)emptyCell:(UITableView *)table text:(NSString *)text sub:(NSString *)sub {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = [UIColor clearColor];
    UIView *empty = [WXRepTheme emptyStateWithFrame:CGRectMake(0, 0, table.bounds.size.width, 184)
                                             title:text subtitle:sub];
    empty.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [cell.contentView addSubview:empty];
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [table deselectRowAtIndexPath:indexPath animated:YES];
    if (self.page == WXRepQueuePageToday && indexPath.section == 1) {
        if (indexPath.row < (NSInteger)self.todayOtherCustomers.count) {
            @try { [WXRepDetailPanel showForCustomer:self.todayOtherCustomers[indexPath.row] from:self]; }
            @catch (NSException *e) { NSLog(@"[Repurchase] main detail exception: %@", e.reason); }
        }
        return;
    }
    if (self.page == WXRepQueuePageHistory) {
        if (indexPath.row < (NSInteger)self.history.count) {
            [self editOrDeleteHistoryRecord:self.history[indexPath.row]];
        }
        return;
    }
    if (indexPath.row >= (NSInteger)self.shown.count) return;
    if (self.opensMemberCustomer && self.navigationController) {
        WXMemberCustomerVC *customer = [[WXMemberCustomerVC alloc] initWithWxid:self.shown[indexPath.row].wxid];
        [self.navigationController pushViewController:customer animated:YES];
        return;
    }
    @try { [WXRepDetailPanel showForCustomer:self.shown[indexPath.row] from:self]; }
    @catch (NSException *e) { NSLog(@"[Repurchase] main detail exception: %@", e.reason); }
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.page != WXRepQueuePageHistory || indexPath.row >= (NSInteger)self.history.count) return nil;
    NSDictionary *record = self.history[indexPath.row];
    NSString *wxid = WXRepVCStr(record[@"wxid"]);
    NSString *stamp = WXRepVCStr(record[@"stamp"]);
    __weak typeof(self) weakSelf = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"删除" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
            BOOL ok = [WXRepCommon deleteFollowHistoryMatchingWxid:wxid stamp:stamp];
            if (ok) {
                WXRepToast(@"已删除该条跟进记录");
                [weakSelf reload];
            }
            completionHandler(ok);
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

- (void)editOrDeleteHistoryRecord:(NSDictionary *)record {
    NSString *wxid = WXRepVCStr(record[@"wxid"]);
    NSString *stamp = WXRepVCStr(record[@"stamp"]);
    NSString *name = WXRepVCStr(record[@"name"]);
    if (!name.length) name = [WXRepCommon nameForHistoryWxid:wxid];
    NSString *curResult = WXRepVCStr(record[@"result"]);
    NSString *curNote = WXRepVCStr(record[@"note"]);
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:
        [NSString stringWithFormat:@"%@ · %@", name, WXRepHistoryStampText(stamp)]
        message:@"可修改本次跟进结果与备注，或删除误记记录"
        preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"修改结果与备注" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *ed = [WXMemberUI alertControllerWithTitle:@"修改跟进记录"
            message:nil preferredStyle:UIAlertControllerStyleAlert];
        [ed addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"跟进结果（如：已发消息 / 约下周补货）";
            tf.text = curResult;
        }];
        [ed addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"详细备注";
            tf.text = curNote;
        }];
        [ed addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
            BOOL ok = [WXRepCommon updateFollowHistoryMatchingWxid:wxid stamp:stamp
                result:ed.textFields[0].text ?: @"" note:ed.textFields[1].text ?: @""];
            if (ok) {
                [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
                [self reload];
                WXRepToast(@"已更新跟进记录");
            } else {
                WXRepToast(@"更新失败");
            }
        }]];
        [ed addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ed animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"删除此条记录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        BOOL ok = [WXRepCommon deleteFollowHistoryMatchingWxid:wxid stamp:stamp];
        if (ok) {
            [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
            [self reload];
            WXRepToast(@"已删除跟进记录");
        } else {
            WXRepToast(@"删除失败");
        }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

#pragma mark - 通知路由

@interface WXRepurchaseRouter ()
+ (void)onOpenMain:(NSNotification *)notification;
+ (void)onRestoreHostFocus;
+ (void)presentFollowUpFrom:(UIViewController *)presenter;
+ (void)presentFollowUpFrom:(UIViewController *)presenter initialPage:(WXRepQueuePage)initialPage;
@end

@implementation WXRepurchaseRouter

+ (void)install {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(onBallTap) name:WXRepBallTappedNotification object:nil];
    [nc addObserver:self selector:@selector(onBallSettings:) name:WXRepBallSettingsNotification object:nil];
    [nc addObserver:self selector:@selector(onBallWorkbench) name:WXRepBallWorkbenchNotification object:nil];
    [nc addObserver:self selector:@selector(onOpenMain:) name:@"WXRepOpenMainNotification" object:nil];
    [nc addObserver:self selector:@selector(onRestoreHostFocus) name:@"WXRepRestoreHostFocusNotification" object:nil];
}

+ (void)onRestoreHostFocus {
    WXRepRestoreHostKeyWindow();
}

static BOOL (^sWXRepBallTapHandler)(void) = nil;

+ (void)setBallTapHandler:(BOOL (^)(void))handler {
    sWXRepBallTapHandler = [handler copy];
}

+ (void)onBallTap {
    @try {
        if (sWXRepBallTapHandler && sWXRepBallTapHandler()) return;
        [self onOpenMain:nil];
    } @catch (NSException *e) { NSLog(@"[Repurchase] router tap exception: %@", e.reason); }
}

+ (void)onOpenMain:(NSNotification *)notification {
    @try {
        UIViewController *presenter = WXRepForegroundWindow().rootViewController;
        while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed)
            presenter = presenter.presentedViewController;
        if (!presenter.viewIfLoaded.window || presenter.isBeingPresented || presenter.isBeingDismissed ||
            [presenter isKindOfClass:[UIAlertController class]]) return;
        NSNumber *pageObj = notification.userInfo[@"page"];
        WXRepQueuePage page = pageObj ? (WXRepQueuePage)[pageObj integerValue] : WXRepQueuePageAll;
        if ([presenter.view.accessibilityIdentifier isEqualToString:@"repurchase-main-modal"]) {
            if ([presenter isKindOfClass:[UINavigationController class]]) {
                UINavigationController *nav = (UINavigationController *)presenter;
                [nav popToRootViewControllerAnimated:YES];
                UIViewController *first = nav.viewControllers.firstObject;
                if ([first isKindOfClass:[WXRepurchaseMainVC class]]) {
                    WXRepurchaseMainVC *mainVC = (WXRepurchaseMainVC *)first;
                    mainVC.segment.selectedSegmentIndex = page;
                    [mainVC onSegment:mainVC.segment];
                }
            }
            return;
        }
        [self presentFollowUpFrom:presenter initialPage:page];
    } @catch (NSException *e) { NSLog(@"[Repurchase] router main exception: %@", e.reason); }
}

+ (void)onBallSettings:(NSNotification *)notification {
    UIViewController *presenter = WXRepForegroundWindow().rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed)
        presenter = presenter.presentedViewController;
    if (!presenter.viewIfLoaded.window || presenter.isBeingPresented || presenter.isBeingDismissed ||
        [presenter isKindOfClass:[UIAlertController class]]) return;
    if ([presenter.view.accessibilityIdentifier isEqualToString:@"repurchase-settings-modal"]) return;
    BOOL openAI = [notification.userInfo[@"AI"] boolValue];
    UIViewController *root = openAI ? (UIViewController *)[WXRepWebAIVC new] : [WXRepurchaseSettingsVC settingsHome];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    navigation.view.accessibilityIdentifier = @"repurchase-settings-modal";
    navigation.navigationBar.tintColor = [WXRepTheme brand];
    root.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
        style:UIBarButtonItemStylePlain target:self action:@selector(closeBallSettings)];
    [presenter presentViewController:navigation animated:YES completion:nil];
}

+ (void)onBallWorkbench {
    UIViewController *presenter = WXRepForegroundWindow().rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed)
        presenter = presenter.presentedViewController;
    if (!presenter.viewIfLoaded.window || presenter.isBeingPresented || presenter.isBeingDismissed ||
        [presenter isKindOfClass:UIAlertController.class]) return;
    UIViewController *first = [presenter isKindOfClass:UINavigationController.class]
        ? ((UINavigationController *)presenter).viewControllers.firstObject : presenter;
    if ([first isKindOfClass:NSClassFromString(@"WXMemberWorkbenchVC")]) {
        if ([presenter isKindOfClass:UINavigationController.class])
            [(UINavigationController *)presenter popToRootViewControllerAnimated:YES];
        return;
    }
    Class<WXRepMemberWorkbenchRouting> workbench = NSClassFromString(@"WXSettingsVC");
    if ([workbench respondsToSelector:@selector(presentVerifiedFrom:)]) [workbench presentVerifiedFrom:presenter];
}

+ (void)closeBallSettings {
    UIViewController *presenter = WXRepForegroundWindow().rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if ([presenter.view.accessibilityIdentifier isEqualToString:@"repurchase-settings-modal"])
        [presenter dismissViewControllerAnimated:YES completion:nil];
}

+ (NSUInteger)currentFollowUpCount {
    return [WXRepurchaseEngine todayList].count;
}

+ (void)openComposerForWxid:(NSString *)wxid from:(UIViewController *)presenter {
    [self openComposerForCustomer:[WXRepurchaseEngine customerForWxid:wxid] from:presenter];
}

+ (BOOL)openComposerForCustomer:(WXRepCustomer *)customer from:(UIViewController *)presenter {
    if (!customer.wxid.length || !presenter.viewIfLoaded.window || presenter.presentedViewController) return NO;
    [WXRepDetailPanel showForCustomer:customer from:presenter];
    return YES;
}

+ (void)openFollowUpFrom:(UIViewController *)presenter {
    if (!presenter) return;
    if (presenter.navigationController) {
        WXRepurchaseMainVC *followUp = [WXRepurchaseMainVC new];
        followUp.opensMemberCustomer = YES;
        [presenter.navigationController pushViewController:followUp animated:YES];
    } else {
        [self presentFollowUpFrom:presenter];
    }
}

+ (void)presentFollowUpFrom:(UIViewController *)presenter {
    [self presentFollowUpFrom:presenter initialPage:WXRepQueuePageToday];
}

+ (void)presentFollowUpFrom:(UIViewController *)presenter initialPage:(WXRepQueuePage)initialPage {
    WXRepurchaseMainVC *main = [WXRepurchaseMainVC new];
    main.initialPage = initialPage;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:main];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    nav.navigationBar.tintColor = [WXRepTheme brand];
    nav.view.accessibilityIdentifier = @"repurchase-main-modal";
    [main loadViewIfNeeded];
    main.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
        style:UIBarButtonItemStylePlain target:main action:@selector(closeSelf)];
    // 已移除与悬浮球重复的「会员工作台」导航栏图标，右上角仅保留复购设置按钮
    [presenter presentViewController:nav animated:YES completion:nil];
}

@end
