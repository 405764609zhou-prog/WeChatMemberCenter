//
//  WXMeEntry.h
//  WeChatPoints
//
//  v0.5 主入口：在微信「我」页面插入一行「会员管理」，点击进入后台。
//  替代 v0.4 的悬浮球。保留 #设置 指令作为兜底入口。
//

#import <Foundation/Foundation.h>

@interface WXMeEntry : NSObject

/// 安装「我」页面入口 hook（内部幂等，可多次调用）
+ (void)installHooks;

/// 是否命中了「我」页面（用于后台显示入口状态）
+ (BOOL)isInstalled;

/// 直接从指定控制器打开后台（走密码验证）
+ (void)openPanelFrom:(id)vc;

@end
