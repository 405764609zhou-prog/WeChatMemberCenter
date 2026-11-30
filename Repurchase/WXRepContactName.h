//
//  WXRepContactName.h
//  WeChatRepurchase
//  只读微信通讯录取客户显示名（自包含，不依赖主插件任何代码/类）
//

#import <Foundation/Foundation.h>

@interface WXRepContactName : NSObject

/// 已知 wxid -> 备注名/昵称；取不到返回 nil（由调用方回退）
/// 仅用于界面显示，绝不参与记账、客户识别或任何分流判断
+ (NSString *)nameForWxid:(NSString *)wxid;

/// 清空进程内名字缓存（用户改了微信备注后可手动刷新）
+ (void)clearCache;
+ (NSUInteger)cachedCount;

@end
