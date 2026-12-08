//
//  WXContactHelper.h
//  WeChatPoints
//
//  读取微信通讯录里客户的显示名（备注名 > 昵称 > wxid 后 8 位）。
//  纯 Runtime 调用，不 hook、不依赖越狱库；所有调用都有异常保护，
//  微信版本变化时最坏情况只是回退到 wxid，不会导致崩溃。
//

#import <Foundation/Foundation.h>
@class UIViewController, UINavigationController;

typedef NS_OPTIONS(NSUInteger, WXNoticeSalutationOptions) {
    WXNoticeSalutationGender = 1 << 0,
    WXNoticeSalutationRemark = 1 << 1,
    WXNoticeSalutationNickname = 1 << 2
};

@interface WXContactHelper : NSObject

/// 根据 wxid 取显示名：优先备注，其次昵称，都没有返回 wxid 后 8 位。
+ (NSString *)displayNameForWxid:(NSString *)wxid;
/// 根据 wxid 取真实显示名（未识别到返回空字符串，不回退 wxid 尾号）。
+ (NSString *)resolvedDisplayNameForWxid:(NSString *)wxid;
+ (BOOL)openChatForWxid:(NSString *)wxid inNavigationController:(UINavigationController *)navigation;
+ (BOOL)isChatForWxid:(NSString *)wxid controller:(UIViewController *)controller;
+ (NSString *)accountForChatController:(UIViewController *)controller;
+ (UINavigationController *)activeChatNavigationController;

/// 根据微信资料读取性别：1=男，2=女，0=未知。读不到返回 0，不猜测。
+ (NSInteger)genderForWxid:(NSString *)wxid;

/// 使用微信昵称、通讯录备注或性别称呼，资料缺失时使用回退称呼。
+ (NSString *)salutationForWxid:(NSString *)wxid
                        options:(WXNoticeSalutationOptions)options
                       fallback:(NSString *)fallback;

@end
