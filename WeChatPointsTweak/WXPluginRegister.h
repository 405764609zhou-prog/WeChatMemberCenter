//
//  WXPluginRegister.h
//  WeChatPoints
//
//  把会员插件注册进「微信插件管理」框架(com.25mao.wcplugins)的「我」→「插件」列表。
//  框架提供官方注册 API：+[WCPluginsMgr sharedInstance] ->
//  registerControllerWithTitle:version:controller: （controller 为类名字符串，框架用
//  NSClassFromString 实例化后 push）。若用户未装该框架，则不影响， #设置 指令仍可作兜底入口。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface WXPluginRegister : NSObject

/// 尝试注册；内部幂等，且会判断框架是否存在，可重复调用
+ (void)registerIfPossible;

/// 是否已成功注册进插件框架
+ (BOOL)isRegistered;

/// 是否检测到插件管理框架已安装
+ (BOOL)frameworkInstalled;

@end

/// 插件列表里点击后进入的跳板页：验证管理密码 -> present 会员后台。
/// 必须是一个可被 NSClassFromString 找到的 UIViewController 类。
@interface WXPluginEntryVC : UIViewController
@end
