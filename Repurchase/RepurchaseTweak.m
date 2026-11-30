//
//  RepurchaseTweak.m
//  WeChatRepurchase
//  会员工作台启动复购模块，复购通过只读接口消费会员账本。
//
//  v1.0.1：悬浮球必须在 UIWindowScene 就绪后才能创建，因此把启动重试
//  挂到 didFinishLaunching / sceneDidActivate / 阶梯延迟上，直到挂成功为止。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "WXRepurchaseModule.h"
#import "WXRepurchaseVC.h"
#import "WXRepurchaseBall.h"
#import "WXRepurchaseCommon.h"

/// 主插件 v0.14.2+ 在 wxpoints_data.plist 落盘完成后广播（主线程）。
/// 纯字符串监听：不 import 主插件头文件、不引用主插件类，零耦合红线不变。
/// 收不到（主插件未升级）时行为与 v1.1.2 完全一致：仍靠文件 mtime 缓存 +
/// 打开面板 / 回前台刷新兜底，不会倒退。
static NSString * const kWXRepMainDataDidUpdateNotification = @"WeChatPointsDataFileDidUpdateNotification";
static id gRepMainDataObserver = nil;   // 持有 observer token，避免被提前释放

#pragma mark - 启动

static void WXRepStart(void) {
    [WXRepurchaseBall start];           // 幂等：窗口只建一次，未就绪会继续重试
}

void WXStartRepurchaseModule(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [WXRepurchaseRouter install];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSOperationQueue *main = [NSOperationQueue mainQueue];

        // 微信启动完成后：内部类与窗口已就绪
        [nc addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil queue:main
                    usingBlock:^(NSNotification *note) { WXRepStart(); }];

        // 应用回到前台 / scene 激活：iOS 13+ 悬浮球窗口必须挂在 scene 上
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:main
                    usingBlock:^(NSNotification *note) { WXRepStart(); }];
        [nc addObserverForName:@"UISceneDidActivateNotification"
                        object:nil queue:main
                    usingBlock:^(NSNotification *note) { WXRepStart(); }];

        // 主插件 v0.14.2+：主数据落盘完成后广播，收到即让缓存失效并刷新看板 / 角标。
        // 只认通知名字符串，不引用主插件任何类；旧版主插件不发此通知时完全无副作用。
        gRepMainDataObserver = [nc addObserverForName:kWXRepMainDataDidUpdateNotification
                                               object:nil queue:main
                                           usingBlock:^(NSNotification *note) {
            [WXRepurchaseBall onMainDataDidUpdate:note.userInfo];
        }];

        // 悬浮入口在主线程启动。球控制器负责窗口尚未就绪时的重试。
        dispatch_async(dispatch_get_main_queue(), ^{ WXRepStart(); });
    });
}

void WXReconcileRepurchaseCustomerAliases(NSDictionary<NSString *, NSString *> *aliases) {
    if ([WXRepCommon reconcileCustomerAliases:aliases]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRepFollowChangedNotification object:nil];
    }
}
