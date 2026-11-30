//
//  WXFloatingButton.h
//  WeChatPoints
//
//  插件主入口：全局悬浮球，点击后经管理密码验证打开设置面板。
//  放在独立 UIWindow 上，不 hook 微信界面类，微信升级不会失效。
//

#import <Foundation/Foundation.h>

@interface WXFloatingButton : NSObject

+ (instancetype)shared;

/// 启动悬浮球（微信启动完成后调用）
- (void)start;

/// 按当前配置刷新显示/隐藏
- (void)refreshVisibility;

@end
