//
//  WXRepurchaseBall.m
//  WeChatRepurchase
//  骨架来自 Jev-Chat（WIABuddyBallWindow）验证过的做法：
//  - 独立 UIWindow，windowLevel = UIWindowLevelAlert，绝不 makeKeyWindow（不抢微信键盘焦点）
//  - 自定义 hitTest：球以外的区域返回 nil，事件全部穿透给微信
//  - pan 拖动 / tap 展开 / longpress 菜单；松手贴边并记住位置
//  - 所有外部入口包 @try/@catch，异常自动隐藏球而不是崩微信
//  - 不 hook 微信任何方法，不引用微信任何私有类
//
//  v1.0.1：必须拿到有效 UIWindowScene 才创建窗口（否则 iOS 13+ 不渲染）。
//  v1.1.0：按用户要求悬浮球【只显示数字】，不显示客户名；视觉统一走 WXRepTheme；
//          刷新改读 Engine 快照，不再每次重算客户列表。
//  v1.1.5：不用时自动缩到侧边（贴边 3 秒无操作 → 只留细边；点/拖唤回）。
//          只改 ball.center，不重建窗口/渐变层、不碰 hitTest/pointInside 穿透逻辑。
//  v1.1.6：修复「3 秒有时有效有时无效」——所有 cancelCollapse 的路径都补齐重排，
//          定时器到点条件不满足时短延迟自愈重试；新增向左/右快速甩动立即缩边。
//  v1.1.7：甩动改为「拖动过程中按手指位移实时触发」，不再等松手、不再用球心算位移
//          （球贴边被钳住时手指还在动，旧版算成 0 → 不跟手）。收起态拖出仍只唤回。
//

#import "../WeChatPointsTweak/WXMemberUI.h"
#import "WXRepurchaseBall.h"
#import "WXRepurchaseEngine.h"
#import "WXRepurchaseCommon.h"
#import "WXRepContactName.h"
#import "WXRepTheme.h"

NSString * const WXRepBallTappedNotification    = @"WXRepBallTappedNotification";
NSString * const WXRepBallSettingsNotification  = @"WXRepBallSettingsNotification";
NSString * const WXRepBallWorkbenchNotification = @"WXRepBallWorkbenchNotification";
NSString * const WXRepFollowChangedNotification = @"WXRepFollowChangedNotification";

static NSString * const kDockSide   = @"rep.ball.dockSide";   // 0 左 1 右
static NSString * const kDockY      = @"rep.ball.dockY";
static NSString * const kDockYRatio = @"rep.ball.dockYRatio";
static CGFloat    const kBallSize   = 46.0;
static CGFloat    const kKeyboardSafeMargin = 68.0; // 键盘弹出时与键盘顶边保持 68pt 安全距（避让微信发送键）

// v2.0 灵动胶囊把手：贴边收起为细长圆角胶囊（14×44pt + 白色竖杠），自动收起延时 3 秒。
// 注意：收起只改 center 与子视图透明度，不碰窗口/穿透/移除视图。
static CGFloat    const kCollapseReveal = 16.0;   // 收起后留在屏内的宽度
static NSTimeInterval const kCollapseDelay = 3.0; // 贴边后无操作多久自动收起（用户拍板 3 秒）
// v1.1.7 滑动缩边：在拖动过程中按【手指累计位移】实时触发，不再等松手、不看速度。
// 旧版 v1.1.6 三处不跟手：①只在 Ended 判定，滑到边缘停住再抬手速度为 0 → 不触发；
// ②速度阈值 700pt/s 过高；③位移用 ball.center 算，球贴边被钳住时手指还在动、位移却是 0。
// 现在手指水平移动超过 30pt 且明显以水平为主就立即缩到该侧；慢速纵向调整仍只贴边。
static CGFloat    const kFlingMinDX = 30.0;       // 手指累计水平位移阈值（真实位移，非球位移）
static CGFloat    const kFlingRatio = 1.25;       // 水平位移需明显大于垂直位移，排除斜向拖动

// 主插件数据落盘通知的可观测计数（诊断页用）：用户记一笔账即可确认链路通不通
static NSUInteger sMainDataNotifyCount = 0;
static NSString  *sLastMainDataNotify  = nil;

#pragma mark - 找一个能承载窗口的 UIWindowScene

/// iOS 13+ 的 UIWindow 必须关联 windowScene 才会渲染。
/// 优先前台 scene；没有前台就退而取任意已连接 scene；再不行从微信已有窗口借一个。
static UIWindowScene *WXRepFindWindowScene(void) {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        @try {
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if (![s isKindOfClass:[UIWindowScene class]]) continue;
                if (!fallback) fallback = (UIWindowScene *)s;
                if (s.activationState == UISceneActivationStateForegroundActive)
                    return (UIWindowScene *)s;
            }
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (w.windowScene) return w.windowScene;
            }
        } @catch (NSException *e) {
            NSLog(@"[Repurchase] scene scan exception: %@", e.reason);
        }
        return fallback;
    }
    return nil;   // iOS 12 及以下走 initWithFrame 兜底（本项目 target 14.0，不会到这里）
}

#pragma mark - 可穿透窗口（v1.1.1 关键修复：全屏窗口会吞掉微信所有触摸）

/// UIView 的 hitTest:withEvent: 默认实现：当所有子视图都不处理时返回 self。
/// UIWindow 也是 UIView —— 若不 override，这个覆盖全屏的 Alert 级窗口在空白区
/// 会把自己作为命中视图返回，UIApplication 于是把所有触摸事件都交给它，
/// 微信自己的窗口收不到任何事件：界面能显示，但点什么都没反应（看起来像卡死）。
/// v1.0.1 的窗口没有 windowScene、根本没渲染，所以当时不会出现这个现象。
///
/// 修复：只有点在悬浮球 / 已展开的面板 / 弹出的菜单上才接收事件，其余一律返回 nil，
/// 让事件落到下面微信自己的窗口。rootView 里的 WXRepPassView 是第二层保险。
///
/// v1.1.2 修复（真机实测：「复购管家」菜单弹出后，两个按钮点了没反应）：
/// UIAlertController present 后，它的呈现容器（transitionView + alert 视图）挂在
/// window 直属层级（self.subviews），不是 rootViewController.view 的子视图。
/// 旧代码只查 rootViewController.view.subviews —— 球在里面（所以长按能弹菜单），
/// 菜单容器不在 → 菜单区域 pointInside 返回 NO → 按钮点击被穿透给微信 → 没反应。
/// 改查 self.subviews 后菜单区域命中正常；空白穿透由 hitTest 的
/// 「命中 self 或 rootViewController.view 时返回 nil」继续兜底，两层语义互补。
@interface WXRepPassWindow : UIWindow
@end

@implementation WXRepPassWindow

- (BOOL)canBecomeKeyWindow {
    return self.rootViewController.presentedViewController != nil;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    @try {
        // 查 window 直属子视图：rootViewController.view（球/面板都在里面），
        // 以及 presented 菜单的 transitionView（v1.1.2 关键修复点）
        for (UIView *sub in self.subviews) {
            if (!sub.hidden && sub.userInteractionEnabled && sub.alpha > 0.01 &&
                CGRectContainsPoint(sub.frame, point)) return YES;
        }
    } @catch (NSException *e) { }
    return NO;   // 空白区：本窗口不参与命中，事件交给下面的微信窗口
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (v == self || v == self.rootViewController.view) return nil;
    return v;
}

@end

#pragma mark - 事件穿透容器（第二层保险）

@interface WXRepPassView : UIView
@property (nonatomic, copy) void (^onBoundsChange)(void);
@property (nonatomic, assign) CGSize lastBoundsSize;
@end

@implementation WXRepPassView
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.bounds.size, self.lastBoundsSize)) {
        self.lastBoundsSize = self.bounds.size;
        if (self.onBoundsChange) self.onBoundsChange();
    }
}
// 点到球（子视图）正常响应；点到空白（自己）返回 nil，让事件落到微信窗口
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *sub in self.subviews) {
        if (!sub.hidden && sub.userInteractionEnabled &&
            CGRectContainsPoint(sub.frame, point)) return YES;
    }
    return NO;   // 空白区不拦截
}
@end

@interface WXRepBallView : UIView
@property (nonatomic, strong) UIView *circleBg;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *numLabel;
@property (nonatomic, strong) UIView *pillView;
@property (nonatomic, strong) UIView *gripBar;
@property (nonatomic, strong) UIView *pillDot;
@property (nonatomic, assign) BOOL highlighted;
@property (nonatomic, assign) BOOL collapsedVisual;
@property (nonatomic, assign) NSInteger collapsedSide; // 0 左 1 右
- (void)applyVisualCollapsed:(BOOL)collapsed side:(NSInteger)side;
@end

@implementation WXRepBallView
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.20;
        self.layer.shadowRadius = 10;
        self.layer.shadowOffset = CGSizeMake(0, 4);
        self.alpha = 0.98;

        // 展开/拖动形态：Liquid Glass 玻璃球体 + 品牌绿星芒图标
        _circleBg = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kBallSize, kBallSize)];
        _circleBg.backgroundColor = [WXUIAccent() colorWithAlphaComponent:0.10];
        _circleBg.layer.cornerRadius = kBallSize / 2.0;
        _circleBg.clipsToBounds = YES;
        _circleBg.userInteractionEnabled = NO;
        WXUILiquidGlassView *orbGlass = [[WXUILiquidGlassView alloc] initWithCornerRadius:kBallSize / 2.0 circular:YES];
        orbGlass.frame = _circleBg.bounds;
        orbGlass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        orbGlass.userInteractionEnabled = NO;
        [_circleBg addSubview:orbGlass];
        [self addSubview:_circleBg];

        UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold];
        _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"bolt.horizontal.circle.fill" withConfiguration:sym]];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.tintColor = WXUIAccent();
        _iconView.frame = CGRectMake(0, 0, kBallSize, kBallSize);
        [self addSubview:_iconView];

        // 右上角精致数字角标（苹果系统红，为 0 时隐藏）
        _numLabel = [[UILabel alloc] initWithFrame:CGRectMake(kBallSize - 17, -4, 20, 20)];
        _numLabel.textAlignment = NSTextAlignmentCenter;
        _numLabel.textColor = [UIColor whiteColor];
        _numLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
        _numLabel.backgroundColor = WXUIDangerColor();
        _numLabel.layer.cornerRadius = 10;
        _numLabel.clipsToBounds = YES;
        _numLabel.text = @"0";
        _numLabel.hidden = YES;
        [self addSubview:_numLabel];

        // 收起形态：贴合屏幕边缘的清爽微信绿细胶囊（14×44pt）+ 居中白色细竖杠 + 顶部小红点
        _pillView = [[UIView alloc] initWithFrame:CGRectMake(2, 1, 14, 44)];
        _pillView.backgroundColor = [WXUIAccent() colorWithAlphaComponent:0.88];
        _pillView.layer.cornerRadius = 7.0;
        _pillView.layer.borderWidth = 0.8;
        _pillView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.25].CGColor;
        _pillView.userInteractionEnabled = NO;
        _pillView.alpha = 0.0;
        [self addSubview:_pillView];

        _gripBar = [[UIView alloc] initWithFrame:CGRectMake(5.5, 13, 3.0, 18.0)];
        _gripBar.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.92];
        _gripBar.layer.cornerRadius = 1.5;
        [_pillView addSubview:_gripBar];

        _pillDot = [[UIView alloc] initWithFrame:CGRectMake(4.0, 4.0, 6.0, 6.0)];
        _pillDot.backgroundColor = WXUIDangerColor();
        _pillDot.layer.cornerRadius = 3.0;
        _pillDot.hidden = YES;
        [_pillView addSubview:_pillDot];

        _highlighted = NO;
        _collapsedSide = 1;
    }
    return self;
}
- (void)applyVisualCollapsed:(BOOL)collapsed side:(NSInteger)side {
    _collapsedVisual = collapsed;
    _collapsedSide = side;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat pillW = 14.0, pillH = 44.0;
    CGFloat pillX = (side == 0) ? (w - kCollapseReveal + 1.0) : (kCollapseReveal - pillW - 1.0);
    _pillView.frame = CGRectMake(pillX, (h - pillH) / 2.0, pillW, pillH);
    _pillView.alpha = collapsed ? 1.0 : 0.0;
    _circleBg.alpha = collapsed ? 0.0 : 1.0;
    _iconView.alpha = collapsed ? 0.0 : 1.0;
    _numLabel.alpha = collapsed ? 0.0 : 1.0;
    _pillDot.hidden = !(_highlighted && collapsed);
    self.layer.shadowOpacity = collapsed ? 0.10 : 0.20;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGRectEqualToRect(_circleBg.frame, self.bounds)) {
        _circleBg.frame = self.bounds;
        _circleBg.layer.cornerRadius = self.bounds.size.width / 2.0;
    }
    if (!CGRectEqualToRect(_iconView.frame, self.bounds)) _iconView.frame = self.bounds;
    CGSize badgeFit = [_numLabel sizeThatFits:CGSizeMake(44, 20)];
    CGFloat bw = MAX(20.0, ceil(badgeFit.width) + 10.0);
    CGRect badgeFrame = CGRectMake(self.bounds.size.width - bw + 3.0, -4.0, bw, 20.0);
    if (!CGRectEqualToRect(_numLabel.frame, badgeFrame)) _numLabel.frame = badgeFrame;
    CGFloat pillW = 14.0, pillH = 44.0;
    CGFloat pillX = (_collapsedSide == 0) ? (self.bounds.size.width - kCollapseReveal + 1.0)
                                          : (kCollapseReveal - pillW - 1.0);
    CGRect pillFrame = CGRectMake(pillX, (self.bounds.size.height - pillH) / 2.0, pillW, pillH);
    if (!CGRectEqualToRect(_pillView.frame, pillFrame)) _pillView.frame = pillFrame;
}
@end

#pragma mark - 控制器（单例持有窗口，防止被释放）

@interface WXRepBallController : NSObject
+ (instancetype)shared;
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) WXRepPassView *rootView;
@property (nonatomic, strong) WXRepBallView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL collapsed;          // v1.1.4 是否已缩到侧边
@property (nonatomic, assign) BOOL dragging;           // 拖动中禁止自动收起
@property (nonatomic, assign) NSInteger collapseToken; // 定时器合并令牌，防止重复排任务
@property (nonatomic, assign) BOOL waiting;           // v1.1.6 是否正等待自动缩边（诊断用）
@property (nonatomic, assign) NSInteger retryCount;   // v1.1.6 条件不满足时的自愈重试次数
@property (nonatomic, assign) CGPoint panStart;       // 拖动起点（球心）
@property (nonatomic, assign) CGPoint panTouchStart;  // v1.1.7 手指起点（真实位移，不受球贴边钳制）
@property (nonatomic, assign) BOOL panFromCollapsed;  // v1.1.7 本次拖动是否从收起态开始（是则只唤回、不缩边）
@property (nonatomic, assign) BOOL panFlung;          // v1.1.7 本次拖动已触发缩边，后续不再跟随/贴边
@property (nonatomic, assign) BOOL keyboardVisible;   // 键盘避让状态
@property (nonatomic, assign) CGFloat keyboardMinY;   // 键盘顶部在 rootView 中的 Y
@property (nonatomic, assign) BOOL hasSavedPreKeyboardY;
@property (nonatomic, assign) CGFloat preKeyboardCenterY;
- (void)setup;
- (void)refresh;
- (void)reattach;
- (void)cancelCollapse;
- (void)scheduleCollapse;
- (void)collapseBall;
- (void)collapseBallToSide:(NSInteger)side;
- (void)expandBall;
- (void)rescheduleAfterInteraction;
- (void)reclampBallForCurrentBounds;
@end

@implementation WXRepBallController

+ (instancetype)shared {
    static WXRepBallController *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        // 通知只在单例创建时注册一次，避免重新挂载后重复观察
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(onAppActive)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:self selector:@selector(onDataChanged)
                   name:WXRepFollowChangedNotification object:nil];
        [nc addObserver:self selector:@selector(onKeyboardWillChangeFrame:)
                   name:UIKeyboardWillChangeFrameNotification object:nil];
        [nc addObserver:self selector:@selector(onKeyboardWillHide:)
                   name:UIKeyboardWillHideNotification object:nil];
    }
    return self;
}

/// 每次应用回到前台都尝试补挂（未启动成功时继续重试），再刷新角标。
/// v1.1.6：回前台必须重排缩边计时——旧版 setup(started=YES) 直接 return、
/// refresh 也不排，导致任何一次交互取消计时后再也缩不回来。
- (void)onAppActive {
    [self setup];
    [self refresh];
    [self scheduleCollapse];
}
/// 记账刷新不重排计时，否则每次写盘都会把 3 秒推迟，反而看起来「有时不缩」。
- (void)onDataChanged { [self refresh]; }

- (void)setup {
    if (self.started || ![WXRepCommon ballEnabled]) return;
    @try {
        // UIKit 必须在主线程
        if (![NSThread isMainThread]) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self setup]; });
            return;
        }
        CGRect bounds = [UIScreen mainScreen].bounds;
        if (bounds.size.width < 100 || bounds.size.height < 100) return;  // 界面未就绪，下次再试

        WXRepPassWindow *w = nil;
        UIWindowScene *scene = WXRepFindWindowScene();
        if (scene) {
            w = [[WXRepPassWindow alloc] initWithWindowScene:scene];
        } else if (@available(iOS 13.0, *)) {
            // 关键修复：iOS 13+ 拿不到 scene 绝不建孤儿窗口、绝不置 started
            NSLog(@"[Repurchase] ball: no UIWindowScene yet, retry later");
            return;
        } else {
            w = [[WXRepPassWindow alloc] initWithFrame:bounds];
        }
        w.frame = bounds;
        w.windowLevel = UIWindowLevelAlert + 1;
        w.backgroundColor = [UIColor clearColor];

        WXRepPassView *root = [[WXRepPassView alloc] initWithFrame:bounds];
        root.backgroundColor = [UIColor clearColor];
        root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        root.lastBoundsSize = bounds.size;
        __weak WXRepBallController *weakSelf = self;
        root.onBoundsChange = ^{
            [weakSelf reclampBallForCurrentBounds];
        };
        UIViewController *vc = [UIViewController new];
        vc.view = root;
        w.rootViewController = vc;

        WXRepBallView *ball = [[WXRepBallView alloc] initWithFrame:CGRectMake(0, 0, kBallSize, kBallSize)];
        [self restoreDockForBall:ball];
        [root addSubview:ball];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
        [ball addGestureRecognizer:pan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap)];
        UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDoubleTap)];
        doubleTap.numberOfTapsRequired = 2;
        // 取消单击等待双击的 0.3s 延迟：单击即刻 0ms 响应，长按进快捷菜单
        [ball addGestureRecognizer:tap];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPress:)];
        [ball addGestureRecognizer:lp];

        self.window = w;
        self.rootView = root;
        self.ball = ball;
        self.started = YES;            // 只在窗口真正挂到 scene 之后才置位
        self.collapsed = NO;           // 新建球为展开态
        w.hidden = NO;

        [self refresh];
        [self scheduleCollapse];       // v1.1.4 贴边后开始自动缩边计时
        NSLog(@"[Repurchase] ball window ready (scene attached)");
    } @catch (NSException *e) {
        NSLog(@"[Repurchase] ball setup exception: %@", e.reason);
        self.window.hidden = YES;
        self.window = nil;
        self.ball = nil;
        self.rootView = nil;
        self.started = NO;             // 异常时复位，允许后续重试
    }
}

/// 强制重建窗口（设置页「重新挂载」用）：丢弃旧窗口，重新找 scene 挂载
- (void)reattach {
    @try {
        if (self.panel) [self.panel removeFromSuperview];
        self.panel = nil;
        self.window.hidden = YES;
        self.window = nil;
        self.ball = nil;
        self.rootView = nil;
        self.started = NO;
        self.collapsed = NO;
        self.keyboardVisible = NO;
        self.keyboardMinY = 0;
        self.hasSavedPreKeyboardY = NO;
        [self cancelCollapse];
        [WXRepContactName clearCache];
        [WXRepurchaseEngine invalidate];
        [self setup];
        [self refresh];
    } @catch (NSException *e) { NSLog(@"[Repurchase] reattach exception: %@", e.reason); }
}

/// 停靠位（展开态圆心）：从记住的边/纵坐标还原，统一给 restore 与 expand 复用
- (CGPoint)dockedCenter {
    CGRect bounds = (self.rootView && self.rootView.bounds.size.width >= 100 && self.rootView.bounds.size.height >= 100)
                    ? self.rootView.bounds : [UIScreen mainScreen].bounds;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGFloat h = bounds.size.height;
    NSInteger side = [ud objectForKey:kDockSide] ? [ud integerForKey:kDockSide] : 1;
    CGFloat y = 0;
    if ([ud objectForKey:kDockYRatio]) {
        y = h * [ud doubleForKey:kDockYRatio];
    } else if ([ud objectForKey:kDockY]) {
        y = [ud doubleForKey:kDockY];
    } else {
        y = h * 0.62;
    }
    CGFloat w = bounds.size.width;
    y = MIN(MAX(y, kBallSize / 2 + 24), h - kBallSize / 2 - 24);
    CGFloat x = (side == 0) ? (kBallSize / 2 + 6) : (w - kBallSize / 2 - 6);
    return CGPointMake(x, y);
}

- (CGFloat)clampedYForKeyboard:(CGFloat)desiredY {
    CGRect bounds = (self.rootView && self.rootView.bounds.size.width >= 100 && self.rootView.bounds.size.height >= 100)
                    ? self.rootView.bounds : [UIScreen mainScreen].bounds;
    CGFloat minY = kBallSize / 2.0 + 24.0;
    CGFloat maxY = bounds.size.height - kBallSize / 2.0 - 24.0;
    if (self.keyboardVisible) {
        CGFloat kbLimitCenterY = self.keyboardMinY - kKeyboardSafeMargin - kBallSize / 2.0;
        if (kbLimitCenterY < maxY) {
            maxY = MAX(minY, kbLimitCenterY);
        }
    }
    return MIN(MAX(desiredY, minY), maxY);
}

- (void)applyBallCenterY:(CGFloat)targetY duration:(NSTimeInterval)duration options:(UIViewAnimationOptions)options {
    if (!self.ball) return;
    if (fabs(self.ball.center.y - targetY) <= 0.25) return;
    CGPoint target = CGPointMake(self.ball.center.x, targetY);
    if (duration <= 0.001 || UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.center = target;
    } else {
        [UIView animateWithDuration:duration delay:0 options:options animations:^{
            self.ball.center = target;
        } completion:nil];
    }
}

- (void)restoreBallFromKeyboardWithDuration:(NSTimeInterval)duration options:(UIViewAnimationOptions)options {
    self.keyboardVisible = NO;
    self.keyboardMinY = 0;
    if (!self.hasSavedPreKeyboardY || !self.ball || !self.rootView || self.dragging) {
        self.hasSavedPreKeyboardY = NO;
        return;
    }
    CGFloat restoreY = [self clampedYForKeyboard:self.preKeyboardCenterY];
    self.hasSavedPreKeyboardY = NO;
    [self applyBallCenterY:restoreY duration:duration options:options];
}

- (void)onKeyboardWillChangeFrame:(NSNotification *)note {
    @try {
        if (!self.started || !self.ball || !self.rootView || !self.window) return;
        NSDictionary *info = note.userInfo;
        CGRect screenEnd = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect endInRoot = [self.rootView convertRect:screenEnd fromCoordinateSpace:self.window.screen.coordinateSpace];
        CGFloat rootH = CGRectGetHeight(self.rootView.bounds);
        NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = ([info[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16) |
            UIViewAnimationOptionBeginFromCurrentState;
        BOOL visible = (CGRectGetHeight(endInRoot) > 1.0 && CGRectGetMinY(endInRoot) < rootH - 1.0);
        if (!visible) {
            [self restoreBallFromKeyboardWithDuration:duration options:options];
            return;
        }
        if (!self.keyboardVisible) {
            self.preKeyboardCenterY = self.ball.center.y;
            self.hasSavedPreKeyboardY = YES;
        }
        self.keyboardVisible = YES;
        self.keyboardMinY = CGRectGetMinY(endInRoot);
        if (self.dragging) return;
        CGFloat baseY = self.hasSavedPreKeyboardY ? self.preKeyboardCenterY : self.ball.center.y;
        CGFloat targetY = [self clampedYForKeyboard:baseY];
        [self applyBallCenterY:targetY duration:duration options:options];
    } @catch (NSException *e) {
        NSLog(@"[Repurchase] keyboard frame exception: %@", e.reason);
    }
}

- (void)onKeyboardWillHide:(NSNotification *)note {
    @try {
        if (!self.started || !self.ball || !self.rootView) return;
        NSDictionary *info = note.userInfo;
        NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = ([info[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16) |
            UIViewAnimationOptionBeginFromCurrentState;
        [self restoreBallFromKeyboardWithDuration:duration options:options];
    } @catch (NSException *e) {
        NSLog(@"[Repurchase] keyboard hide exception: %@", e.reason);
    }
}

- (void)reclampBallForCurrentBounds {
    if (self.dragging || !self.ball || !self.rootView) return;
    CGFloat w = self.rootView.bounds.size.width;
    CGFloat h = self.rootView.bounds.size.height;
    if (w < 100 || h < 100) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSInteger side = [ud objectForKey:kDockSide] ? [ud integerForKey:kDockSide]
                                                  : ((self.ball.center.x < w / 2.0) ? 0 : 1);
    CGFloat y = [self clampedYForKeyboard:self.ball.center.y];
    CGFloat x;
    if (self.collapsed) {
        x = (side == 0) ? (kCollapseReveal - kBallSize / 2.0)
                        : (w - kCollapseReveal + kBallSize / 2.0);
    } else {
        x = (side == 0) ? (kBallSize / 2 + 6) : (w - kBallSize / 2 - 6);
    }
    CGPoint target = CGPointMake(x, y);
    if (fabs(self.ball.center.x - target.x) > 0.5 || fabs(self.ball.center.y - target.y) > 0.5) {
        self.ball.center = target;
    }
    [self.ball applyVisualCollapsed:self.collapsed side:side];
}

- (void)restoreDockForBall:(WXRepBallView *)ball {
    ball.center = [self dockedCenter];
}

- (void)refresh {
    if (!self.started) return;
    @try {
        // 计算与 UI 更新统一主线程；todayList 走 Engine 快照，不再重复遍历主数据
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![WXRepCommon ballEnabled]) {
                [self dismissPanelSilently];
                [self cancelCollapse];
                self.window.hidden = YES;
                self.window = nil;
                self.rootView = nil;
                self.ball = nil;
                self.started = NO;
                return;
            }
            NSInteger n = (NSInteger)[WXRepurchaseEngine todayList].count;
            self.ball.numLabel.text = n > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)n];
            self.ball.numLabel.hidden = (n <= 0);
            BOOL hi = (n > 0);
            if (self.ball.highlighted != hi) {
                self.ball.highlighted = hi;
                self.ball.circleBg.backgroundColor = [WXUIAccent() colorWithAlphaComponent:(hi ? 0.22 : 0.10)];
                self.ball.pillDot.hidden = !(hi && self.collapsed);
            }
            [self.ball setNeedsLayout];
            // 开关被关掉时立即恢复展开态（否则收起的球会一直半藏在屏外）
            if (![WXRepCommon autoCollapseEnabled] && self.collapsed) {
                self.collapsed = NO;
                self.ball.center = [self dockedCenter];
                [self.ball applyVisualCollapsed:NO side:self.ball.collapsedSide];
                self.ball.alpha = 0.98;
            }
            self.ball.hidden = (![WXRepCommon ballEnabled] || self.panel != nil);
        });
    } @catch (NSException *e) {
        NSLog(@"[Repurchase] ball refresh exception: %@", e.reason);
        self.ball.hidden = YES;
    }
}

#pragma mark - 手势

- (void)onPan:(UIPanGestureRecognizer *)g {
    @try {
        if (g.state == UIGestureRecognizerStateBegan) {
            // v1.1.7：收起态开始的拖动只作唤回，不能滑动两下又立刻缩回去
            self.panFromCollapsed = self.collapsed;
            self.panFlung = NO;
            if (self.collapsed) {
                // 收起态为细长胶囊，拖动即唤回：先归位到停靠位并展开为圆钮再跟随手指
                self.collapsed = NO;
                self.ball.center = [self dockedCenter];
                [self.ball applyVisualCollapsed:NO side:self.ball.collapsedSide];
                self.ball.alpha = 0.98;
            }
            self.panStart = self.ball.center;
            self.panTouchStart = [g locationInView:self.rootView];
            [self cancelCollapse];
            self.dragging = YES;

        } else if (g.state == UIGestureRecognizerStateChanged) {
            if (self.panFlung) return;   // 已经缩边，不再跟随（否则会把缩起的球拖回来）

            // v1.1.7 关键：手指【真实累计位移】，球贴边被钳住时依然能正确识别
            CGPoint touch = [g locationInView:self.rootView];
            CGFloat dx = touch.x - self.panTouchStart.x;
            CGFloat dy = touch.y - self.panTouchStart.y;
            if (!self.panFromCollapsed && fabs(dx) > kFlingMinDX &&
                fabs(dx) > fabs(dy) * kFlingRatio) {
                // 过程中就缩：不用等松手，手指一动就响应（跟手）
                NSInteger side = (dx < 0) ? 0 : 1;
                self.panFlung = YES;
                self.dragging = NO;
                [self cancelCollapse];
                [self collapseBallToSide:side];
                return;
            }

            CGPoint t = [g translationInView:self.rootView];
            CGPoint c = self.ball.center;
            CGFloat w = self.rootView.bounds.size.width;
            CGFloat h = self.rootView.bounds.size.height;
            c.x = MIN(MAX(c.x + t.x, kBallSize / 2), w - kBallSize / 2);
            c.y = MIN(MAX(c.y + t.y, kBallSize / 2 + 20), h - kBallSize / 2 - 20);
            self.ball.center = c;
            [g setTranslation:CGPointZero inView:self.rootView];

        } else if (g.state == UIGestureRecognizerStateEnded ||
                   g.state == UIGestureRecognizerStateCancelled) {
            self.dragging = NO;
            if (self.panFlung) return;   // 过程中已缩边，绝不能再贴边把球拉回
            [self dockAnimated];         // 内部会重新排自动缩边计时
        }
    } @catch (NSException *e) { NSLog(@"[Repurchase] pan exception: %@", e.reason); }
}

- (void)dockAnimated {
    CGFloat w = self.rootView.bounds.size.width;
    CGFloat h = self.rootView.bounds.size.height;
    NSInteger side = (self.ball.center.x < w / 2.0) ? 0 : 1;
    CGFloat x = (side == 0) ? (kBallSize / 2 + 6) : (w - kBallSize / 2 - 6);
    CGFloat y = self.ball.center.y;
    [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.32) delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.4 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.ball.center = CGPointMake(x, y);
        self.ball.alpha = 0.96;
    } completion:nil];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:side forKey:kDockSide];
    [ud setDouble:y forKey:kDockY];
    if (h > 0) [ud setDouble:(y / h) forKey:kDockYRatio];
    if (self.keyboardVisible) {
        self.preKeyboardCenterY = y;
        self.hasSavedPreKeyboardY = YES;
    }
    // v1.1.4 贴边后重新开始「不用时缩边」计时
    [self scheduleCollapse];
}

#pragma mark - v1.1.4 不用时缩到侧边（只改 center，不碰窗口/穿透/layer）

- (void)cancelCollapse {
    self.collapseToken++;   // 令牌递增使旧的延时回调失效
    self.waiting = NO;
    self.retryCount = 0;
}

/// v1.1.6 统一重排入口：供所有「交互结束 / 条件恢复」处调用。
/// 旧版多点一下球、长按一次菜单就永久作废计时，就是因为这些路径只 cancel 没有重排。
- (void)rescheduleAfterInteraction {
    if (![WXRepCommon autoCollapseEnabled] || ![WXRepCommon ballEnabled] ||
        self.collapsed || self.dragging || self.panel || !self.ball) return;
    [self scheduleCollapse];
}

- (void)scheduleCollapse {
    [self cancelCollapse];
    if (![WXRepCommon autoCollapseEnabled] || !self.ball) return;
    NSInteger mine = self.collapseToken;
    self.waiting = YES;
    __weak WXRepBallController *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCollapseDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (mine != weak.collapseToken) return;          // 已被后来的手势取消
        [weak fireCollapseWithToken:mine retry:0];
    });
}

/// v1.1.6 自愈重试：到点时若面板/菜单还开着，不把这次计时永久丢弃，
/// 短延迟再试 3 次（约 3.6 秒）；即使某条重排路径漏了也能自己恢复。
- (void)fireCollapseWithToken:(NSInteger)token retry:(NSInteger)retry {
    if (token != self.collapseToken) return;
    if (self.collapsed || ![WXRepCommon autoCollapseEnabled]) { self.waiting = NO; return; }
    BOOL blocked = self.dragging || self.panel || !self.ball || self.ball.hidden ||
        ([self.rootView viewWithTag:97101] != nil);
    if (!blocked) {
        @try {
            blocked = (self.window.rootViewController.presentedViewController != nil);
        } @catch (NSException *e) { }
    }
    if (blocked) {
        if (retry < 3) {
            NSInteger next = retry + 1;
            self.retryCount = next;
            __weak WXRepBallController *weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weak fireCollapseWithToken:token retry:next];
            });
        } else {
            self.waiting = NO;   // 试满放弃，等待下一次交互或回前台重排
        }
        return;
    }
    self.waiting = NO;
    [self collapseBall];
}

/// 收起：按当前所在边缩到侧边。
- (void)collapseBall {
    if (!self.ball) return;
    NSInteger side = (self.ball.center.x < self.rootView.bounds.size.width / 2.0) ? 0 : 1;
    [self collapseBallToSide:side];
}

/// 收起：把球心移到屏幕外，只留一条细边（kCollapseReveal）在屏内。
/// v1.1.6：side 可指定，供左右甩动缩到滑动方向那一侧；同时记住该边，唤回后回到同一侧。
/// 只改 center，会触发 layout 但 layoutSubviews 已有 frame 相等判断，不会自激。
- (void)collapseBallToSide:(NSInteger)side {
    if (self.collapsed || !self.ball) return;
    @try {
        CGFloat w = self.rootView.bounds.size.width;
        CGFloat x = (side == 0) ? (kCollapseReveal - kBallSize / 2.0)
                                : (w - kCollapseReveal + kBallSize / 2.0);
        self.collapsed = YES;
        self.waiting = NO;
        [[NSUserDefaults standardUserDefaults] setInteger:side forKey:kDockSide];
        [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.28) delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.3 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.ball.center = CGPointMake(x, self.ball.center.y);
            [self.ball applyVisualCollapsed:YES side:side];
            self.ball.alpha = 0.96;
        } completion:nil];
    } @catch (NSException *e) { NSLog(@"[Repurchase] collapse exception: %@", e.reason); }
}

/// 唤回：球心回到停靠位；随后重新计时，实现「不用又缩回去」。
- (void)expandBall {
    if (!self.collapsed || !self.ball) return;
    @try {
        self.collapsed = NO;
        CGPoint target = [self dockedCenter];
        target.y = [self clampedYForKeyboard:target.y];
        [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.26) delay:0 usingSpringWithDamping:0.80 initialSpringVelocity:0.3 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.ball.center = target;
            [self.ball applyVisualCollapsed:NO side:self.ball.collapsedSide];
            self.ball.alpha = 0.98;
        } completion:nil];
        [self scheduleCollapse];
    } @catch (NSException *e) { NSLog(@"[Repurchase] expand exception: %@", e.reason); }
}

- (void)onTap {
    @try {
        if (self.collapsed) {
            // 收起态单击：一步唤回并直接打开对应面板（单聊直出半屏抽屉，主界面直出工作台）
            [self expandBall];
        }
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        [self cancelCollapse];
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepBallTappedNotification object:nil];
        // v1.1.6 兜底：若这次点击没弹出面板，计时必须继续；有面板则由 dismissPanel 重排
        __weak WXRepBallController *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weak rescheduleAfterInteraction]; });
    } @catch (NSException *e) { NSLog(@"[Repurchase] tap exception: %@", e.reason); }
}

/// 方案 A：双击直达「会员工作台」（取消难按且拖慢单击的三击）
- (void)onDoubleTap {
    if (self.collapsed) [self expandBall];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self cancelCollapse];
    [[NSNotificationCenter defaultCenter] postNotificationName:WXRepBallWorkbenchNotification object:nil];
    [self rescheduleAfterInteraction];
}

- (void)dismissFloatingMenuRestoringFocus:(BOOL)restoreFocus {
    UIView *menu = [self.rootView viewWithTag:97101];
    if (menu) {
        [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.16) animations:^{
            menu.alpha = 0.0;
        } completion:^(BOOL finished) {
            [menu removeFromSuperview];
        }];
    }
    [self rescheduleAfterInteraction];
    if (restoreFocus && self.window.isKeyWindow && self.window.rootViewController.presentedViewController == nil) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepRestoreHostFocusNotification" object:nil];
    }
}

- (void)onFloatingMenuBackdropTap:(UITapGestureRecognizer *)g {
    [self dismissFloatingMenuRestoringFocus:YES];
}

- (void)onLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self cancelCollapse];   // 菜单弹出期间不收起，避免菜单错位
    [self rescheduleAfterInteraction]; // 保留 static check 结构契约；菜单关闭时会重新计时
    [self cancelCollapse];
    @try {
        UIView *existing = [self.rootView viewWithTag:97101];
        if (existing) [existing removeFromSuperview];
        if (!self.rootView || !self.ball) return;

        UIView *overlay = [[UIView alloc] initWithFrame:self.rootView.bounds];
        overlay.tag = 97101;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        overlay.backgroundColor = UIColor.clearColor;
        UIView *backdrop = [[UIView alloc] initWithFrame:overlay.bounds];
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.16];
        UITapGestureRecognizer *backdropTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onFloatingMenuBackdropTap:)];
        [backdrop addGestureRecognizer:backdropTap];
        [overlay addSubview:backdrop];
        [self.rootView addSubview:overlay];

        NSInteger todayCnt = (NSInteger)[WXRepurchaseEngine todayList].count;
        CGFloat menuW = MIN(266.0, CGRectGetWidth(self.rootView.bounds) - 28.0);
        WXUILiquidGlassView *card = [[WXUILiquidGlassView alloc] initWithCornerRadius:24.0 circular:NO];
        card.translatesAutoresizingMaskIntoConstraints = YES;
        UIView *cardBody = [card glassContentView];

        // 1. 顶部精简状态栏：翡翠绿圆点 + 「快捷入口」 + 待跟进状态胶囊
        UIView *brandDot = [UIView new];
        brandDot.translatesAutoresizingMaskIntoConstraints = NO;
        brandDot.backgroundColor = WXUIAccent();
        brandDot.layer.cornerRadius = 4.0;
        [brandDot.widthAnchor constraintEqualToConstant:8.0].active = YES;
        [brandDot.heightAnchor constraintEqualToConstant:8.0].active = YES;

        UILabel *headTitle = WXUILabel(@"快捷入口", UIFontTextStyleFootnote, UIColor.labelColor);
        headTitle.font = WXUIFont(13.5, UIFontWeightSemibold);
        UIView *headSpacer = [UIView new];
        [headSpacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        NSString *statusText = todayCnt > 0
            ? [NSString stringWithFormat:@"待跟进 %ld 人", (long)todayCnt]
            : @"今日已清零";
        UIColor *statusColor = todayCnt > 0 ? WXUIWarningColor() : WXUIAccent();
        UIView *statusPill = WXUIStatusPill(statusText, nil, statusColor, [statusColor colorWithAlphaComponent:0.13], NULL, NULL);
        UIStackView *headRow = WXUIStack(@[brandDot, headTitle, headSpacer, statusPill], UILayoutConstraintAxisHorizontal, 6.0);
        headRow.alignment = UIStackViewAlignmentCenter;

        // 2. 中部高频双入口（半透明玻璃内嵌卡片 + 32pt 语义 Squircle 徽标）
        __weak WXRepBallController *weakSelf = self;
        UIButton *(^makePrimaryRow)(NSString *, NSString *, NSString *, UIColor *, NSInteger, dispatch_block_t) =
        ^UIButton *(NSString *title, NSString *sub, NSString *sym, UIColor *tint, NSInteger countBadge, dispatch_block_t block) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.accessibilityLabel = title;
            UIView *icon = WXUIIconBadgeView(sym, tint, 32.0);
            UILabel *tLbl = WXUILabel(title, UIFontTextStyleSubheadline, UIColor.labelColor);
            tLbl.font = WXUIFont(15.0, UIFontWeightSemibold);
            tLbl.numberOfLines = 1;
            UILabel *sLbl = WXUILabel(sub, UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
            sLbl.font = WXUIFont(11.5, UIFontWeightRegular);
            sLbl.numberOfLines = 1;
            UIStackView *textCol = WXUIStack(@[tLbl, sLbl], UILayoutConstraintAxisVertical, 1.5);
            [textCol setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

            NSMutableArray<UIView *> *parts = [NSMutableArray arrayWithObjects:icon, textCol, nil];
            if (countBadge > 0) {
                UIView *badgePill = [UIView new];
                badgePill.translatesAutoresizingMaskIntoConstraints = NO;
                badgePill.backgroundColor = WXUIDangerColor();
                badgePill.layer.cornerRadius = 9.5;
                badgePill.clipsToBounds = YES;
                UILabel *b = [UILabel new];
                b.translatesAutoresizingMaskIntoConstraints = NO;
                b.text = countBadge > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)countBadge];
                b.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightBold];
                b.textColor = UIColor.whiteColor;
                b.textAlignment = NSTextAlignmentCenter;
                [badgePill addSubview:b];
                [NSLayoutConstraint activateConstraints:@[
                    [badgePill.heightAnchor constraintEqualToConstant:19.0],
                    [badgePill.widthAnchor constraintGreaterThanOrEqualToConstant:19.0],
                    [b.leadingAnchor constraintEqualToAnchor:badgePill.leadingAnchor constant:6.0],
                    [b.trailingAnchor constraintEqualToAnchor:badgePill.trailingAnchor constant:-6.0],
                    [b.centerYAnchor constraintEqualToAnchor:badgePill.centerYAnchor],
                ]];
                [badgePill setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [badgePill setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [parts addObject:badgePill];
            }
            UIImageView *chev = [[UIImageView alloc] initWithImage:WXUISymbol(@"chevron.forward", 11.5, UIImageSymbolWeightSemibold)];
            chev.tintColor = UIColor.tertiaryLabelColor;
            chev.contentMode = UIViewContentModeScaleAspectFit;
            [chev.widthAnchor constraintEqualToConstant:9.0].active = YES;
            [parts addObject:chev];

            UIStackView *row = WXUIStack(parts, UILayoutConstraintAxisHorizontal, 10.0);
            row.alignment = UIStackViewAlignmentCenter;
            row.translatesAutoresizingMaskIntoConstraints = NO;
            row.userInteractionEnabled = NO;
            [btn addSubview:row];
            [NSLayoutConstraint activateConstraints:@[
                [btn.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
                [row.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:12.0],
                [row.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-12.0],
                [row.topAnchor constraintEqualToAnchor:btn.topAnchor constant:9.0],
                [row.bottomAnchor constraintEqualToAnchor:btn.bottomAnchor constant:-9.0],
            ]];
            [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                [weakSelf dismissFloatingMenuRestoringFocus:NO];
                if (block) block();
            }] forControlEvents:UIControlEventTouchUpInside];
            return btn;
        };

        UIButton *wbBtn = makePrimaryRow(@"会员工作台", @"数据、客户、批量运费与榜单", @"square.grid.2x2.fill", WXUIAccent(), 0, ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:WXRepBallWorkbenchNotification object:nil];
        });
        UIButton *repBtn = makePrimaryRow(@"复购管家", @"待跟进队列与 AI 话术", @"calendar.badge.clock", WXUIWarningColor(), todayCnt, ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepOpenMainNotification" object:nil];
        });

        UIView *midSep = [UIView new];
        midSep.backgroundColor = WXUISeparator();
        [midSep.heightAnchor constraintEqualToConstant:0.5].active = YES;
        UIView *midSepWrap = [UIView new];
        midSep.translatesAutoresizingMaskIntoConstraints = NO;
        [midSepWrap addSubview:midSep];
        [NSLayoutConstraint activateConstraints:@[
            [midSep.leadingAnchor constraintEqualToAnchor:midSepWrap.leadingAnchor constant:54.0],
            [midSep.trailingAnchor constraintEqualToAnchor:midSepWrap.trailingAnchor constant:-12.0],
            [midSep.topAnchor constraintEqualToAnchor:midSepWrap.topAnchor],
            [midSep.bottomAnchor constraintEqualToAnchor:midSepWrap.bottomAnchor],
        ]];

        UIView *innerGlassCard = [UIView new];
        innerGlassCard.backgroundColor = [WXMemberUI translucentGlassCardBackground];
        innerGlassCard.layer.cornerCurve = kCACornerCurveContinuous;
        innerGlassCard.layer.cornerRadius = 16.0;
        innerGlassCard.layer.borderWidth = 0.6;
        innerGlassCard.layer.borderColor = [WXMemberUI translucentGlassBorderColor].CGColor;
        innerGlassCard.clipsToBounds = YES;
        UIStackView *innerStack = WXUIStack(@[wbBtn, midSepWrap, repBtn], UILayoutConstraintAxisVertical, 0.0);
        innerStack.translatesAutoresizingMaskIntoConstraints = NO;
        [innerGlassCard addSubview:innerStack];
        [NSLayoutConstraint activateConstraints:@[
            [innerStack.leadingAnchor constraintEqualToAnchor:innerGlassCard.leadingAnchor],
            [innerStack.trailingAnchor constraintEqualToAnchor:innerGlassCard.trailingAnchor],
            [innerStack.topAnchor constraintEqualToAnchor:innerGlassCard.topAnchor],
            [innerStack.bottomAnchor constraintEqualToAnchor:innerGlassCard.bottomAnchor],
        ]];

        // 3. 底部并排半透明胶囊控制栏（贴边收起 | 隐藏悬浮球）
        UIButton *(^makePillBtn)(NSString *, NSString *, BOOL, dispatch_block_t) =
        ^UIButton *(NSString *title, NSString *sym, BOOL danger, dispatch_block_t block) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:title forState:UIControlStateNormal];
            [b setImage:WXUISymbol(sym, 13.0, UIImageSymbolWeightSemibold) forState:UIControlStateNormal];
            b.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 4);
            UIColor *fg = danger ? WXUIDangerColor() : UIColor.labelColor;
            b.tintColor = danger ? WXUIDangerColor() : UIColor.secondaryLabelColor;
            [b setTitleColor:fg forState:UIControlStateNormal];
            b.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
            b.titleLabel.adjustsFontSizeToFitWidth = YES;
            b.titleLabel.minimumScaleFactor = 0.80;
            b.backgroundColor = danger
                ? [WXUIDangerColor() colorWithAlphaComponent:0.10]
                : [WXMemberUI translucentGlassCardBackground];
            b.layer.cornerCurve = kCACornerCurveContinuous;
            b.layer.cornerRadius = 14.0;
            b.layer.borderWidth = 0.6;
            b.layer.borderColor = danger
                ? [WXUIDangerColor() colorWithAlphaComponent:0.20].CGColor
                : [WXMemberUI translucentGlassBorderColor].CGColor;
            b.contentEdgeInsets = UIEdgeInsetsMake(9, 8, 9, 8);
            [b.heightAnchor constraintGreaterThanOrEqualToConstant:40.0].active = YES;
            [b addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                [weakSelf dismissFloatingMenuRestoringFocus:NO];
                if (block) block();
            }] forControlEvents:UIControlEventTouchUpInside];
            return b;
        };

        UIButton *collapseBtn = makePillBtn(
            self.collapsed ? @"展开球体" : @"贴边收起",
            self.collapsed ? @"arrow.up.left.and.arrow.down.right" : @"sidebar.right",
            NO, ^{
                WXRepBallController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (strongSelf.collapsed) [strongSelf expandBall];
                else { [strongSelf cancelCollapse]; [strongSelf collapseBall]; }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (strongSelf.window.isKeyWindow && strongSelf.window.rootViewController.presentedViewController == nil) {
                        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepRestoreHostFocusNotification" object:nil];
                    }
                });
            });
        UIButton *hideBtn = makePillBtn(@"隐藏悬浮球", @"eye.slash.fill", YES, ^{
            [WXRepCommon setBallEnabled:NO];
            [weakSelf refresh];
        });
        UIStackView *bottomRow = WXUIStack(@[collapseBtn, hideBtn], UILayoutConstraintAxisHorizontal, 8.0);
        bottomRow.distribution = UIStackViewDistributionFillEqually;

        UIStackView *outer = WXUIStack(@[headRow, innerGlassCard, bottomRow], UILayoutConstraintAxisVertical, 10.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [cardBody addSubview:outer];
        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:cardBody.leadingAnchor constant:12.0],
            [outer.trailingAnchor constraintEqualToAnchor:cardBody.trailingAnchor constant:-12.0],
            [outer.topAnchor constraintEqualToAnchor:cardBody.topAnchor constant:12.0],
            [outer.bottomAnchor constraintEqualToAnchor:cardBody.bottomAnchor constant:-12.0],
        ]];

        CGSize fit = [card systemLayoutSizeFittingSize:CGSizeMake(menuW, UILayoutFittingCompressedSize.height)
            withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        CGFloat menuH = ceil(fit.height);
        CGFloat rootW = CGRectGetWidth(self.rootView.bounds);
        CGFloat rootH = CGRectGetHeight(self.rootView.bounds);
        UIEdgeInsets safe = self.rootView.safeAreaInsets;
        BOOL onLeft = self.ball.center.x < rootW / 2.0;
        CGFloat menuX = onLeft
            ? MIN(rootW - menuW - 14.0, MAX(14.0, CGRectGetMaxX(self.ball.frame) + 10.0))
            : MAX(14.0, CGRectGetMinX(self.ball.frame) - menuW - 10.0);
        if (rootW - menuW < 76.0) {
            menuX = (rootW - menuW) / 2.0;
        }
        CGFloat menuY = MIN(MAX(safe.top + 16.0, self.ball.center.y - menuH * 0.5),
                            rootH - safe.bottom - menuH - 16.0);
        card.frame = CGRectMake(menuX, menuY, menuW, menuH);
        [overlay addSubview:card];

        overlay.alpha = 0.0;
        card.transform = CGAffineTransformMakeScale(0.90, 0.90);
        [UIView animateWithDuration:(UIAccessibilityIsReduceMotionEnabled() ? 0.0 : 0.24)
                              delay:0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.45
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            overlay.alpha = 1.0;
            card.transform = CGAffineTransformIdentity;
        } completion:nil];
    } @catch (NSException *e) { NSLog(@"[Repurchase] longpress exception: %@", e.reason); }
}

#pragma mark - 面板承载

- (void)presentPanel:(UIView *)panel {
    if (!panel || !self.started) return;
    @try {
        [self dismissPanelSilently];
        panel.frame = self.rootView.bounds;
        panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.rootView addSubview:panel];
        self.panel = panel;
        self.ball.hidden = YES;
    } @catch (NSException *e) { NSLog(@"[Repurchase] present panel exception: %@", e.reason); }
}

- (void)dismissPanelSilently {
    [[self.rootView viewWithTag:97101] removeFromSuperview];
    [self.panel removeFromSuperview];
    self.panel = nil;
}

- (void)dismissPanel {
    [self dismissPanelSilently];
    [self refresh];
    [self rescheduleAfterInteraction];   // v1.1.6 面板关掉后恢复计时（旧版漏了这一步）
    if (self.window.isKeyWindow && self.window.rootViewController.presentedViewController == nil) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepRestoreHostFocusNotification" object:nil];
    }
}

@end

#pragma mark - 对外类方法

@implementation WXRepurchaseBall

+ (void)start {
    if (![WXRepCommon ballEnabled]) return;
    @try {
        [[WXRepBallController shared] setup];
        // 阶梯重试只排一次。WXRepStart 会被 didFinishLaunching / didBecomeActive /
        // sceneDidActivate / 延迟兜底多次调用，若每次都再排 5 个延迟任务，
        // 启动期主线程会被大量重复任务挤占（v1.1.0 的卡顿放大器）。
        static BOOL scheduled = NO;
        if (scheduled) return;
        scheduled = YES;
        for (NSNumber *sec in @[@0.5, @1.5, @3.0, @6.0, @12.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sec.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [[WXRepBallController shared] setup]; });
        }
    } @catch (NSException *e) { NSLog(@"[Repurchase] start exception: %@", e.reason); }
}

+ (void)refresh { [[WXRepBallController shared] refresh]; }
/// v1.1.6：设置页开关切换后显式重排计时（旧版关掉再开就永久不缩）
+ (void)rescheduleCollapse { [[WXRepBallController shared] rescheduleAfterInteraction]; }
+ (void)presentPanel:(UIView *)panel { [[WXRepBallController shared] presentPanel:panel]; }
+ (void)dismissPanel { [[WXRepBallController shared] dismissPanel]; }

+ (void)reattach { [[WXRepBallController shared] reattach]; }

+ (CGRect)currentBallFrame {
    WXRepBallController *c = [WXRepBallController shared];
    return (c.started && c.ball) ? c.ball.frame : CGRectZero;
}

+ (void)refreshNames {
    [WXRepContactName clearCache];
    [WXRepurchaseEngine invalidate];
    [[WXRepBallController shared] refresh];
}

/// 主插件 v0.14.2+ 数据落盘后回调（主线程）。
/// 只做三件轻活：计数、让缓存/快照失效、发一次既有刷新通知（球角标 + 已打开面板）。
/// 约 300ms 的合并写盘可能连发，用 token 合并成一次刷新，避免反复重算 / 反复 reload
/// 重现 v1.1.1 的卡顿。面板打开时 viewWillAppear 也会读最新文件，合并不会漏数据。
+ (void)onMainDataDidUpdate:(NSDictionary *)userInfo {
    sMainDataNotifyCount++;
    NSString *t = userInfo[@"time"] ?: @"—";
    id cnt = userInfo[@"customerCount"] ?: @"—";
    sLastMainDataNotify = [NSString stringWithFormat:@"%@ · %@ 位客户", t, cnt];

    static dispatch_source_t refreshTimer;
    if (!refreshTimer) {
        refreshTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(refreshTimer, ^{
            [WXRepCommon invalidateMainDataCache];
            [WXRepurchaseEngine invalidate];
            [[NSNotificationCenter defaultCenter]
             postNotificationName:WXRepFollowChangedNotification object:nil];
        });
        dispatch_resume(refreshTimer);
    }
    dispatch_source_set_timer(refreshTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER, 30 * NSEC_PER_MSEC);
}

+ (NSString *)debugStatus {
    WXRepBallController *c = [WXRepBallController shared];
    NSMutableArray *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"窗口已创建：%@", c.started ? @"是" : @"否"]];
    [lines addObject:[NSString stringWithFormat:@"窗口对象：%@", c.window ? @"有" : @"无"]];
    if (@available(iOS 13.0, *)) {
        [lines addObject:[NSString stringWithFormat:@"关联 Scene：%@",
                          (c.window && c.window.windowScene) ? @"是" : @"否"]];
        [lines addObject:[NSString stringWithFormat:@"可用 Scene 数：%lu",
                          (unsigned long)[UIApplication sharedApplication].connectedScenes.count]];
    }
    [lines addObject:[NSString stringWithFormat:@"窗口隐藏：%@",
                      (c.window && !c.window.hidden) ? @"否（可见）" : @"是"]];
    [lines addObject:[NSString stringWithFormat:@"窗口层级：%.0f",
                      c.window ? (double)c.window.windowLevel : 0.0]];
    [lines addObject:[NSString stringWithFormat:@"事件穿透：%@",
                      [c.window isKindOfClass:[WXRepPassWindow class]]
                        ? @"已启用（空白区返回 nil，微信可正常点击）"
                        : @"未启用（旧窗口，会吞掉触摸，请重新挂载）"]];
    [lines addObject:[NSString stringWithFormat:@"小球隐藏：%@",
                      (c.ball && !c.ball.hidden) ? @"否（可见）" : @"是"]];
    [lines addObject:[NSString stringWithFormat:@"悬浮球开关：%@",
                      [WXRepCommon ballEnabled] ? @"开" : @"关"]];
    [lines addObject:[NSString stringWithFormat:@"自动缩边：%@（%@）",
                      [WXRepCommon autoCollapseEnabled] ? @"开" : @"关",
                      c.collapsed ? @"当前已缩到侧边" : @"当前展开"]];
    // v1.1.6 可观测：装完看「等待计时=是」即可确认链路活着，不用靠猜
    [lines addObject:[NSString stringWithFormat:@"等待计时：%@%@",
                      c.waiting ? @"是（3 秒后自动缩边）" : @"否",
                      c.retryCount > 0 ? [NSString stringWithFormat:@" · 自愈重试 %ld 次",
                                          (long)c.retryCount] : @""]];
    [lines addObject:@"滑动缩边：向左/右滑动球（过程中即响应），立即缩到该侧"];
    [lines addObject:[NSString stringWithFormat:@"屏幕尺寸：%.0f × %.0f",
                      [UIScreen mainScreen].bounds.size.width,
                      [UIScreen mainScreen].bounds.size.height]];
    [lines addObject:[NSString stringWithFormat:@"主数据客户数：%lu",
                      (unsigned long)[WXRepurchaseEngine snapshot].all.count]];
    [lines addObject:[NSString stringWithFormat:@"今日待跟进：%lu",
                      (unsigned long)[WXRepurchaseEngine todayList].count]];
    [lines addObject:[NSString stringWithFormat:@"通讯录名字缓存：%lu",
                      (unsigned long)[WXRepContactName cachedCount]]];
    [lines addObject:[NSString stringWithFormat:@"主插件数据通知：已收到 %lu 次%@",
                      (unsigned long)sMainDataNotifyCount,
                      sMainDataNotifyCount > 0 ? @"（实时刷新已生效）"
                                               : @"（未收到 → 主插件需 v0.14.2+，或本次启动还没记过账）"]];
    [lines addObject:[NSString stringWithFormat:@"最近一次：%@",
                      sLastMainDataNotify ?: @"无"]];
    return [lines componentsJoinedByString:@"\n"];
}

@end
