//
//  WXRepurchaseBall.h
//  WeChatRepurchase
//  悬浮球：独立窗口、贴边停靠、事件穿透
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern NSString * const WXRepBallTappedNotification;      // 点球 -> 展开今日列表
extern NSString * const WXRepBallSettingsNotification;
extern NSString * const WXRepBallWorkbenchNotification;
extern NSString * const WXRepFollowChangedNotification;   // 跟进标记变化 -> 刷新角标

@interface WXRepurchaseBall : NSObject

/// constructor 里调用：等微信界面就绪后挂悬浮球（内部幂等，可重复重试）
+ (void)start;
+ (void)refresh;
/// v1.1.6：开关切换 / 交互结束后重排自动缩边计时（防止计时被取消后永久失效）
+ (void)rescheduleCollapse;

/// 面板（今日列表 / 作战卡）由 UI 层构建后交给悬浮球窗口承载
+ (void)presentPanel:(UIView *)panel;
+ (void)dismissPanel;

/// 诊断与维护（设置页用）：状态文本 / 强制重新挂载 / 刷新客户名
+ (NSString *)debugStatus;
+ (CGRect)currentBallFrame;
+ (void)reattach;
+ (void)refreshNames;

/// 主插件数据落盘通知（v0.14.2+）：计数 + 合并刷新，只读监听、零耦合
+ (void)onMainDataDidUpdate:(NSDictionary *)userInfo;

@end
