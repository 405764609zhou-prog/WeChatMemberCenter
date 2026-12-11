//
//  WXPluginRegister.m
//  WeChatPoints
//

#import "WXMemberUI.h"
#import "WXPluginRegister.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXSettingsVC.h"
#import "WXAppLock.h"
#import <objc/runtime.h>

/// 设置面板关闭通知：定义在这里（原来放在已移除的 WXFloatingButton.m，导致链接期符号缺失）。
/// WXSettingsVC 负责 post，本文件负责监听，定义放在监听方最合适。
NSString * const kWXSettingsPanelDidClose = @"WXSettingsPanelDidClose";

static BOOL gWxPluginRegistered = NO;

#pragma mark - 注册进「插件管理」框架

@implementation WXPluginRegister

+ (void)registerIfPossible {
    if (gWxPluginRegistered) return;

    Class mgrCls = NSClassFromString(@"WCPluginsMgr");
    if (!mgrCls) {
        NSLog(@"[WeChatPoints] wcplugins framework not installed, skip register (use #%@ fallback)",
              kWXSettingsCommand);
        return;
    }

    // +[WCPluginsMgr sharedInstance]
    id mgr = nil;
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if ([mgrCls respondsToSelector:shared]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        mgr = [mgrCls performSelector:shared];
#pragma clang diagnostic pop
    }
    if (!mgr) {
        NSLog(@"[WeChatPoints] WCPluginsMgr sharedInstance nil, retry later");
        return;
    }

    // -registerControllerWithTitle:version:controller:  (v40@0:8@16@24@32)
    SEL reg = NSSelectorFromString(@"registerControllerWithTitle:version:controller:");
    if (![mgr respondsToSelector:reg]) {
        NSLog(@"[WeChatPoints] register selector not found on WCPluginsMgr");
        return;
    }

    @try {
        NSString *title   = @"会员工作台";
        NSString *version = [NSString stringWithFormat:@"v%@", kWXPluginVersion];
        NSString *ctrl    = @"WXPluginEntryVC";   // 框架用 NSClassFromString 实例化
        NSMethodSignature *sig = [mgr methodSignatureForSelector:reg];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setSelector:reg];
        [inv setArgument:&title   atIndex:2];
        [inv setArgument:&version atIndex:3];
        [inv setArgument:&ctrl    atIndex:4];
        [inv invokeWithTarget:mgr];

        gWxPluginRegistered = YES;
        NSLog(@"[WeChatPoints] registered into wcplugins list: %@ %@", title, version);
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] register exception: %@", e.reason);
    }
}

+ (BOOL)isRegistered {
    return gWxPluginRegistered;
}

+ (BOOL)frameworkInstalled {
    return NSClassFromString(@"WCPluginsMgr") != nil;
}

@end

#pragma mark - 插件列表点击后进的跳板页

@interface WXPluginEntryVC ()
// 自动弹出一生只做一次（设置后永不重置）。这是防止"点关闭又立刻弹出"的关键：
// 任何竞态下 viewDidAppear 都不会二次触发自动弹出，只有用户手动点文字才重开。
@property (nonatomic, assign) BOOL hasAutoOpened;
@property (nonatomic, assign) BOOL userClosed;       // 用户主动关闭过面板
@property (nonatomic, strong) UILabel *tipLabel;
@end

@implementation WXPluginEntryVC

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        self.title = @"会员工作台";
        _hasAutoOpened = NO;
        _userClosed = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.view.backgroundColor = WXUIBackground();
    self.navigationItem.backBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"插件" style:UIBarButtonItemStylePlain
                                        target:nil action:nil];

    self.tipLabel = WXUILabel(@"正在打开会员工作台…", UIFontTextStyleBody, UIColor.secondaryLabelColor);
    self.tipLabel.font = WXUIFont(15.0, UIFontWeightMedium);
    self.tipLabel.textAlignment = NSTextAlignmentCenter;

    UIImageView *icon = [[UIImageView alloc] initWithImage:WXUISymbol(@"crown.fill", 24.0, UIImageSymbolWeightSemibold)];
    icon.tintColor = WXUIAccent();
    icon.backgroundColor = WXUIAccentSurface();
    icon.contentMode = UIViewContentModeCenter;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.layer.cornerRadius = 16.0;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:52.0].active = YES;
    [icon.heightAnchor constraintEqualToConstant:52.0].active = YES;

    UIStackView *col = WXUIStack(@[icon, self.tipLabel], UILayoutConstraintAxisVertical, 14.0);
    col.alignment = UIStackViewAlignmentCenter;
    UIView *card = WXUICardWithContent(col, nil, 24.0);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    CGFloat inset = WXUIAdaptivePageInset(CGRectGetWidth(UIScreen.mainScreen.bounds));
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:-24.0],
        [card.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:inset],
        [card.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-inset],
        [card.heightAnchor constraintGreaterThanOrEqualToConstant:120.0],
    ]];

    // 若面板关闭后用户又回到这个跳板页，提供手动重试入口，避免卡死
    card.userInteractionEnabled = YES;
    self.tipLabel.userInteractionEnabled = YES;
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tipTapped)];
    [card addGestureRecognizer:tap];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(panelClosed:)
                                                 name:kWXSettingsPanelDidClose
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/// 面板关闭后：不再停留在跳板页，直接返回插件列表（若在此 nav 栈中）。
/// 注意：这里绝不重新打开面板；自动弹出已被 hasAutoOpened 永久关闭。
- (void)panelClosed:(NSNotification *)note {
    self.userClosed = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.userClosed || self.presentedViewController) return;   // 期间又有打开或尚有弹窗，别 pop
        if (self.navigationController && self.navigationController.viewControllers.count > 1) {
            [self.navigationController popViewControllerAnimated:YES];   // 被 push 进插件栈
        } else if (self.navigationController && self.navigationController.presentingViewController) {
            [self.navigationController dismissViewControllerAnimated:YES completion:nil]; // 被 present 的 nav
        } else if (self.presentingViewController) {
            [self dismissViewControllerAnimated:YES completion:nil];
        }
    });
}

- (void)tipTapped {
    // 手动重试：只有用户明确点击文字才重新打开；清掉"已关闭"标记以允许再次弹出
    if (self.presentedViewController) return;
    self.userClosed = NO;
    [self openPanelAnimated];
}

- (void)openPanelAnimated {
    if (self.presentedViewController) return;
    self.hasAutoOpened = YES;   // 关键：先置位，杜绝任何 viewDidAppear 竞态二次弹出
    self.userClosed = NO;
    self.tipLabel.text = @"正在打开会员管理后台…";
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (self.presentedViewController || self.userClosed) return;
        [WXSettingsVC presentVerifiedFrom:self completion:^(BOOL shown) {
            if (!shown && !self.userClosed) {
                self.tipLabel.text = @"已取消密码验证，点击此处重试";
            }
        }];
    });
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // 自动弹出一生只做一次；用户关闭后即使本页再次 appear 也绝不再弹。
    if (self.hasAutoOpened || self.userClosed || self.presentedViewController) return;
    if (self.view.window == nil) return;
    [self openPanelAnimated];
}

@end
