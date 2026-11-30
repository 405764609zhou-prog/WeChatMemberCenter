//
//  WXFloatingButton.m
//  WeChatPoints
//

#import "WXFloatingButton.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXAppLock.h"
#import "WXSettingsVC.h"
#import "WXUIHelper.h"
#import <UIKit/UIKit.h>

NSString * const kWXSettingsPanelDidClose = @"WXSettingsPanelDidClose";
NSString * const kWXFloatingBallVisibilityChanged = @"WXFloatingBallVisibilityChanged";

static const CGFloat kBallSize = 52.0;
static const CGFloat kEdgeMargin = 6.0;

@interface WXFloatingButton ()
@property (nonatomic, strong) UIWindow *hostWindow;
@property (nonatomic, strong) UIButton *ball;
@property (nonatomic, assign) BOOL didDrag;
@end

@implementation WXFloatingButton

+ (instancetype)shared {
    static WXFloatingButton *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(panelDidClose)
                                                     name:kWXSettingsPanelDidClose
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(refreshVisibility)
                                                     name:kWXFloatingBallVisibilityChanged
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - 生命周期

- (void)start {
    if (self.hostWindow) return;
    CGRect scr = [UIScreen mainScreen].bounds;

    self.hostWindow = [[UIWindow alloc] initWithFrame:scr];
    self.hostWindow.windowLevel = UIWindowLevelNormal + 1;   // 压在微信上，但在系统弹窗之下
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = [UIColor clearColor];
    self.hostWindow.rootViewController = root;
    self.hostWindow.hidden = YES;   // 不抢 keyWindow，避免影响微信输入框

    CGPoint pos = [self savedPosition];
    self.ball = [[UIButton alloc] initWithFrame:CGRectMake(pos.x, pos.y, kBallSize, kBallSize)];
    self.ball.backgroundColor = [[UIColor colorWithRed:0.12 green:0.55 blue:0.95 alpha:1.0]
                                 colorWithAlphaComponent:0.88];
    [self.ball setTitle:@"会员" forState:UIControlStateNormal];
    [self.ball setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.ball.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    self.ball.layer.cornerRadius = kBallSize / 2;
    self.ball.layer.shadowColor = [UIColor blackColor].CGColor;
    self.ball.layer.shadowOpacity = 0.3;
    self.ball.layer.shadowOffset = CGSizeMake(0, 2);
    self.ball.alpha = 0.9;
    [self.ball addTarget:self action:@selector(ballTapped) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self.ball addGestureRecognizer:pan];
    [root.view addSubview:self.ball];

    [self refreshVisibility];
    NSLog(@"[WeChatPoints] floating ball started");
}

- (void)refreshVisibility {
    BOOL enabled = [WXSettings shared].floatingBallEnabled;
    self.hostWindow.hidden = !enabled;
    if (enabled) [self clampBallToScreen];
}

- (void)panelDidClose {
    [self refreshVisibility];
}

#pragma mark - 位置

- (NSString *)positionPath {
    NSString *base = NSHomeDirectory();
    if (kWXAppGroupID.length > 0) {
        NSURL *u = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
        if (u) base = u.path;
    }
    NSString *dir = [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"wxfloat.plist"];
}

- (CGPoint)savedPosition {
    CGRect scr = [UIScreen mainScreen].bounds;
    CGPoint def = CGPointMake(scr.size.width - kBallSize - 12, scr.size.height * 0.55);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self positionPath]];
    if (!d) return def;
    CGFloat x = [d[@"x"] doubleValue], y = [d[@"y"] doubleValue];
    if (x <= 0 && y <= 0) return def;
    return CGPointMake(x, y);
}

- (void)savePosition:(CGPoint)origin {
    NSDictionary *d = @{ @"x":@(origin.x), @"y":@(origin.y) };
    [d writeToFile:[self positionPath] atomically:YES];
}

- (void)clampBallToScreen {
    CGRect scr = self.hostWindow.bounds;
    CGRect f = self.ball.frame;
    CGFloat maxX = scr.size.width - kBallSize - kEdgeMargin;
    CGFloat maxY = scr.size.height - kBallSize - kEdgeMargin - 40;
    f.origin.x = MAX(kEdgeMargin, MIN(f.origin.x, maxX));
    f.origin.y = MAX(kEdgeMargin, MIN(f.origin.y, maxY));
    self.ball.frame = f;
    [self savePosition:f.origin];
    self.ball.alpha = (f.origin.x > scr.size.width - kBallSize - kEdgeMargin - 2) ? 0.55 : 0.9;
}

#pragma mark - 拖动

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *view = self.ball.superview;
    CGPoint t = [pan translationInView:view];
    CGPoint c = self.ball.center;
    c.x += t.x; c.y += t.y;
    CGRect scr = self.hostWindow.bounds;
    c.x = MAX(kBallSize/2 + kEdgeMargin, MIN(c.x, scr.size.width - kBallSize/2 - kEdgeMargin));
    c.y = MAX(kBallSize/2 + kEdgeMargin, MIN(c.y, scr.size.height - kBallSize/2 - kEdgeMargin - 40));
    self.ball.center = c;
    [pan setTranslation:CGPointZero inView:view];

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.didDrag = YES;
        self.ball.alpha = 1.0;
    }
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.2 animations:^{
            [self clampBallToScreen];
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ self.didDrag = NO; });
    }
}

#pragma mark - 点击

- (void)ballTapped {
    if (self.didDrag) return;
    [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) {
        if (!ok) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *host = [WXUIHelper topViewControllerExcludingWindow:self.hostWindow];
            if (!host) return;
            self.hostWindow.hidden = YES;   // 面板打开时先藏起来，避免盖住面板
            [WXSettingsVC presentFrom:host];
        });
    }];
}

@end
