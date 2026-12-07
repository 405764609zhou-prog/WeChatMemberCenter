//
//  WXContactHelper.m
//
//  微信 iOS 通讯录读取（多年稳定的类名/方法）：
//    MMServiceCenter -> defaultCenter
//    [center getService:[CContactMgr class]]
//    [mgr getContactByName:wxid] -> CContact
//    CContact 字段：m_nsRemark / m_nsNickName / m_uiSex / m_nsSex
//  每一步都做 nil 判断 + @try 保护，取不到就回退，不让插件影响微信。
//

#import "WXContactHelper.h"
#import <objc/runtime.h>
#import <UIKit/UIKit.h>
#import "WXConfig.h"
#import "WXUIHelper.h"

@implementation WXContactHelper

/// 安全地给对象发消息（仅限返回对象的方法），带异常保护
static id WXSafeCall(id obj, SEL sel) {
    if (!obj || !sel) return nil;
    if (![obj respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.methodReturnType[0] != '@') return nil;
    id result = nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        result = [obj performSelector:sel];
#pragma clang diagnostic pop
    } @catch (NSException *e) {
        return nil;
    }
    return result;
}

/// 安全 KVC 取字符串字段
static NSString *WXSafeField(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    id v = nil;
    @try { v = [obj valueForKey:key]; }
    @catch (NSException *e) { return nil; }
    return [v isKindOfClass:[NSString class]] && [v length] > 0 ? v : nil;
}

/// 安全 KVC 取数字字段（兼容 NSNumber / NSString）
static NSInteger WXSafeNumberField(id obj, NSArray<NSString *> *keys) {
    if (!obj) return 0;
    for (NSString *key in keys) {
        id v = nil;
        @try { v = [obj valueForKey:key]; }
        @catch (NSException *e) { continue; }
        NSInteger value = 0;
        if ([v isKindOfClass:[NSNumber class]]) {
            value = [v integerValue];
        } else if ([v isKindOfClass:[NSString class]]) {
            value = [v integerValue];
        }
        if (value == 1 || value == 2) return value;
    }
    return 0;
}

/// 回退：wxid 后 8 位
static NSString *WXFallbackName(NSString *wxid) {
    if (wxid.length == 0) return @"客户";
    if (wxid.length <= 8) return wxid;
    return [wxid substringFromIndex:wxid.length - 8];
}

/// 带一个参数的消息发送（仅限返回对象的方法，异常保护 + ARC 泄漏警告抑制）
static id WXCall1(id obj, SEL sel, id arg) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.methodReturnType[0] != '@') return nil;
    id r = nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        r = [obj performSelector:sel withObject:arg];
#pragma clang diagnostic pop
    } @catch (NSException *e) { return nil; }
    return r;
}

/// 校验取到的联系人对象，确实是 wxid 对应的那个人。
/// 微信在查不到客户时会把"当前登录用户自己"返回出来——那样客户通知的称呼
/// 就会变成老板自己的名字（周一波先生）。对象自带的账号字段必须与传入 wxid 一致。
static NSString *WXShortWxidForLog(NSString *wxid) {
    if (!wxid.length) return @"-";
    return wxid.length > 6 ? [@"…" stringByAppendingString:[wxid substringFromIndex:wxid.length - 6]] : wxid;
}

static BOOL WXContactMatchesWxid(id contact, NSString *wxid) {
    if (!contact || wxid.length == 0) return NO;
    NSArray *idKeys = @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"m_nsToUsr"];
    for (NSString *k in idKeys) {
        NSString *v = WXSafeField(contact, k);
        if (v.length > 0) {
            // 读到了对象自带账号：必须与要查的客户一致，否则就是查错了人（查到自己）
            BOOL ok = [v isEqualToString:wxid];
            if (!ok) NSLog(@"[WeChatPoints] contact reject: %@ mismatched (want %@)", k, WXShortWxidForLog(wxid));
            return ok;
        }
    }
    // 读不到账号字段：精确查询方法本身语义可靠，保守采信
    return YES;
}

/// 读取微信联系人对象。
/// 【v0.12.2 修复】v0.9.1 为"防止名字退回字母"加入了 getContact:/contactWithUserName:
/// 等宽泛查询；微信在查不到该客户（客服号/企业号尤其常见）时会返回"当前登录用户自己"，
/// 导致客户通知称呼变成老板名字。v0.7 只认 getContactByName:，从不会取到自己——恢复该
/// 精确查询策略，并对返回对象加账号校验双保险。
static id WXContactObject(NSString *wxid) {
    if (wxid.length == 0) return nil;
    @try {
        NSArray *mgrClasses = @[@"CContactMgr", @"MMContactMgr", @"ContactMgr"];
        // 只保留"按账号精确查"的方法；严禁 getContact: 这类会返回自己的宽泛方法
        NSArray *lookupSels = @[@"getContactByName:", @"getContactByUserName:"];

        // 路径一：MMServiceCenter -> getService:CContactMgr
        id center = nil;
        Class centerCls = NSClassFromString(@"MMServiceCenter");
        for (NSString *sn in @[@"defaultCenter", @"sharedInstance", @"sharedCenter", @"shareInstance"]) {
            center = WXSafeCall(centerCls, NSSelectorFromString(sn));
            if (center) break;
        }
        if (center) {
            for (NSString *cn in mgrClasses) {
                Class mc = NSClassFromString(cn);
                if (!mc) continue;
                id mgr = WXCall1(center, NSSelectorFromString(@"getService:"), mc);
                if (!mgr) continue;
                for (NSString *ls in lookupSels) {
                    id c = WXCall1(mgr, NSSelectorFromString(ls), wxid);
                    if (WXContactMatchesWxid(c, wxid)) return c;
                }
            }
        }

        // 路径二：联系人管理器单例
        for (NSString *cn in mgrClasses) {
            Class mc = NSClassFromString(cn);
            if (!mc) continue;
            id mgr = nil;
            for (NSString *sn in @[@"getInstance", @"sharedInstance", @"sharedManager", @"defaultManager"]) {
                mgr = WXSafeCall(mc, NSSelectorFromString(sn));
                if (mgr) break;
            }
            if (!mgr) continue;
            for (NSString *ls in lookupSels) {
                id c = WXCall1(mgr, NSSelectorFromString(ls), wxid);
                if (WXContactMatchesWxid(c, wxid)) return c;
            }
        }
    } @catch (NSException *e) { }
    return nil;
}

/// 安全 KVC 取对象
static id WXSafeObj(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    id v = nil;
    @try { v = [obj valueForKey:key]; }
    @catch (NSException *e) { return nil; }
    return v;
}

static BOOL WXHasExactContactID(id contact, NSString *wxid) {
    for (NSString *key in @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"m_nsToUsr"]) {
        NSString *account = WXSafeField(contact, key);
        if (account.length) return [account isEqualToString:wxid];
    }
    return NO;
}

+ (UINavigationController *)activeChatNavigationController {
    id hostNavigation = WXSafeCall(NSClassFromString(@"CAppViewControllerManager"),
        NSSelectorFromString(@"getCurrentNavigationController"));
    if ([hostNavigation isKindOfClass:UINavigationController.class] &&
        ((UINavigationController *)hostNavigation).viewIfLoaded.window &&
        !((UINavigationController *)hostNavigation).viewIfLoaded.window.hidden) return hostNavigation;
    return nil;
}

+ (BOOL)openChatForWxid:(NSString *)wxid inNavigationController:(UINavigationController *)navigation {
    if (!NSThread.isMainThread || !wxid.length) return NO;
    navigation = [self activeChatNavigationController] ?: navigation;
    if (!navigation) return NO;
    id contact = WXContactObject(wxid);
    if (!WXHasExactContactID(contact, wxid)) return NO;
    Class router = NSClassFromString(@"MMMsgLogicManager");
    SEL open = NSSelectorFromString(@"PushOtherBaseMsgControllerByContact:navigationController:animated:");
    if (!router) return NO;
    @try {
        id target = nil;
        Class serviceCenter = NSClassFromString(@"MMServiceCenter");
        for (NSString *name in @[@"defaultCenter", @"sharedInstance", @"sharedCenter", @"shareInstance"]) {
            id center = WXSafeCall(serviceCenter, NSSelectorFromString(name));
            id service = WXCall1(center, NSSelectorFromString(@"getService:"), router);
            if ([service respondsToSelector:open]) { target = service; break; }
        }
        if (!target) target = router;
        if (![target respondsToSelector:open]) return NO;
        NSMethodSignature *signature = [target methodSignatureForSelector:open];
        if (signature.numberOfArguments != 5 ||
            [signature getArgumentTypeAtIndex:2][0] != '@' ||
            [signature getArgumentTypeAtIndex:3][0] != '@') return NO;
        char animationType = [signature getArgumentTypeAtIndex:4][0];
        if (animationType != 'B' && animationType != 'c') return NO;
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.selector = open;
        invocation.target = target;
        BOOL animated = NO;
        [invocation setArgument:&contact atIndex:2];
        [invocation setArgument:&navigation atIndex:3];
        [invocation setArgument:&animated atIndex:4];
        [invocation invoke];
        return YES;
    } @catch (NSException *e) { return NO; }
}

+ (BOOL)isChatForWxid:(NSString *)wxid controller:(UIViewController *)controller {
    return wxid.length && [[self accountForChatController:controller] isEqualToString:wxid];
}

+ (NSString *)accountForChatController:(UIViewController *)controller {
    if (!controller) return nil;
    id currentChatName = WXSafeCall(controller, NSSelectorFromString(@"getCurrentChatName"));
    if ([currentChatName isKindOfClass:[NSString class]] && [currentChatName length]) return currentChatName;
    Class conversation = NSClassFromString(@"BaseMsgContentViewController");
    if (!conversation || ![controller isKindOfClass:conversation]) return nil;
    for (NSString *key in @[@"m_contact", @"m_chatContact", @"contact", @"m_currentChatContact"]) {
        id contact = WXSafeObj(controller, key);
        for (NSString *field in @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"m_nsToUsr"]) {
            NSString *account = WXSafeField(contact, field);
            if (account.length) return account;
        }
    }
    for (NSString *key in @[@"m_nsToUsr", @"m_nsToUser", @"m_chatUserName", @"m_contactUserName", @"m_nsChatRoomUserName"]) {
        NSString *account = WXSafeField(controller, key);
        if (account.length) return account;
    }
    return nil;
}

/// 通讯录 API 失效时的兜底：从当前聊天页的会话/联系人对象里找这个 wxid 对应的对象。
/// 只有对象自身 wxid 字段与传入一致才采信，避免把别的会话名字安到客户头上。
static NSArray *WXChatObjectsForWxid(NSString *wxid) {
    if (![NSThread isMainThread] || wxid.length == 0) return @[];
    UIViewController *vc = [WXUIHelper topViewController];
    if (!vc) return @[];
    NSArray *idKeys = @[@"m_nsUsrName", @"m_nsUserName", @"m_nsToUsr",
                        @"m_nsToUser", @"userName", @"toUser", @"m_chatUserName"];
    NSArray *objKeys = @[@"m_contact", @"m_chatContact", @"m_conversation", @"m_chatInfo",
                         @"m_currentChatContact", @"m_contactInfo", @"m_session", @"m_chatSession"];
    NSMutableArray *candidates = [NSMutableArray arrayWithObject:vc];
    for (NSString *ok in objKeys) {
        id sub = WXSafeObj(vc, ok);
        if (sub) [candidates addObject:sub];
        for (NSString *ok2 in objKeys) {
            id sub2 = WXSafeObj(sub, ok2);
            if (sub2) [candidates addObject:sub2];
        }
    }
    NSMutableArray *matched = [NSMutableArray array];
    for (id obj in candidates) {
        for (NSString *k in idKeys) {
            NSString *v = WXSafeField(obj, k);
            if (v.length > 0 && [v isEqualToString:wxid]) {
                [matched addObject:obj];
                break;
            }
        }
    }
    return matched;
}

+ (NSString *)resolvedDisplayNameForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @"";

    if (kWXMyWxid.length > 0 && [wxid isEqualToString:kWXMyWxid]) {
        return @"我自己";
    }

    NSString *remark = nil;
    NSString *nick = nil;
    NSString *display = nil;
    NSString *chatName = nil;

    @try {
        id contact = WXContactObject(wxid);
        remark  = WXSafeField(contact, @"m_nsRemark");
        nick    = WXSafeField(contact, @"m_nsNickName");
        if (!nick.length) nick = WXSafeField(contact, @"nickName");
        display = WXSafeCall(contact, NSSelectorFromString(@"getContactDisplayName"));
        if (![display isKindOfClass:[NSString class]]) display = nil;

        // 通讯录没读到：再从当前聊天页的会话对象兜底（老板正在跟该客户对话时命中率高）
        if (remark.length == 0 && nick.length == 0 && display.length == 0) {
            NSArray *objs = WXChatObjectsForWxid(wxid);
            NSArray *nameKeys = @[@"m_nsRemark", @"m_nsNickName", @"m_nsDisplayName",
                                  @"m_nsAliasName", @"m_nickName", @"nickName",
                                  @"remark", @"displayName"];
            for (id obj in objs) {
                for (NSString *k in nameKeys) {
                    NSString *v = WXSafeField(obj, k);
                    if (v.length > 0) { chatName = v; break; }
                }
                if (chatName.length == 0) {
                    id d = WXSafeCall(obj, NSSelectorFromString(@"getContactDisplayName"));
                    if ([d isKindOfClass:[NSString class]] && [d length] > 0) chatName = d;
                }
                if (chatName.length > 0) break;
            }

            // v0.12.2 最后兜底：直接取当前聊天页顶部显示的标题（老板肉眼看到的客户名，
            // 如"顾舍布艺（柯桥客服6号）"）。仅当该会话对象确实是此 wxid 时才采信，
            // 绝不把别的会话/自己的名字安到客户头上。
            if (chatName.length == 0 && objs.count > 0 && [NSThread isMainThread]) {
                UIViewController *vc = [WXUIHelper topViewController];
                NSString *title = nil;
                if (vc.navigationItem.title.length > 0) title = vc.navigationItem.title;
                if (title.length == 0 && vc.title.length > 0) title = vc.title;
                // 只认当前聊天页会话对象 wxid 匹配的标题
                if (title.length > 0) {
                    BOOL titleBelongsToWxid = NO;
                    for (id obj in objs) {
                        for (NSString *k in @[@"m_nsUsrName", @"m_nsUserName", @"m_nsToUsr"]) {
                            NSString *v = WXSafeField(obj, k);
                            if (v.length > 0 && [v isEqualToString:wxid]) { titleBelongsToWxid = YES; break; }
                        }
                        if (titleBelongsToWxid) break;
                    }
                    if (titleBelongsToWxid) chatName = title;
                }
            }
        }
    } @catch (NSException *e) {
        // 整体兜底
    }

    NSString *result = remark.length > 0 ? remark
                     : display.length > 0 ? display
                     : nick.length > 0 ? nick
                     : chatName ?: @"";

    NSLog(@"[WeChatPoints] contact resolved %@ -> hasName=%d (remark=%d, nick=%d, chat=%d)",
          WXShortWxidForLog(wxid), result.length > 0, remark.length > 0, nick.length > 0, chatName.length > 0);
    return result;
}

+ (NSString *)displayNameForWxid:(NSString *)wxid {
    NSString *name = [self resolvedDisplayNameForWxid:wxid];
    return name.length ? name : (wxid.length ? WXFallbackName(wxid) : @"客户");
}

+ (NSInteger)genderForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    NSInteger gender = WXSafeNumberField(WXContactObject(wxid),
                                         @[@"m_uiSex", @"m_nsSex", @"sex", @"gender"]);
    // 通讯录读不到时，同样从当前聊天页对象兜底
    if (gender == 0) {
        NSArray *objs = WXChatObjectsForWxid(wxid);
        for (id obj in objs) {
            NSInteger g = WXSafeNumberField(obj, @[@"m_uiSex", @"m_nsSex", @"sex", @"gender"]);
            if (g == 1 || g == 2) { gender = g; break; }
        }
    }
    NSLog(@"[WeChatPoints] gender for %@ -> %ld", WXShortWxidForLog(wxid), (long)gender);
    return gender;
}

+ (NSString *)salutationForWxid:(NSString *)wxid
                        options:(WXNoticeSalutationOptions)options
                       fallback:(NSString *)fallback {
    NSString *trimmedFallback = [fallback stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *safeFallback = trimmedFallback.length ? trimmedFallback : kWXDefaultSalutationFallback;
    if (!wxid.length) return safeFallback;
    NSString *suffix = @"";
    if (options & WXNoticeSalutationGender) {
        NSInteger gender = [self genderForWxid:wxid];
        if (gender == 1) suffix = @"老板";
        if (gender == 2) suffix = @"老板娘";
    }
    if (!(options & (WXNoticeSalutationRemark | WXNoticeSalutationNickname)))
        return suffix.length ? suffix : safeFallback;

    id contact = WXContactObject(wxid);
    NSMutableArray *contacts = [NSMutableArray array];
    if (WXHasExactContactID(contact, wxid)) [contacts addObject:contact];
    [contacts addObjectsFromArray:WXChatObjectsForWxid(wxid)];
    NSMutableArray<NSArray<NSString *> *> *fieldGroups = [NSMutableArray array];
    if (options & WXNoticeSalutationRemark) [fieldGroups addObject:@[@"m_nsRemark", @"remark"]];
    if (options & WXNoticeSalutationNickname) [fieldGroups addObject:@[@"m_nsNickName", @"m_nickName", @"nickName", @"nickname"]];
    for (NSArray<NSString *> *fields in fieldGroups) {
        for (id candidate in contacts) {
            for (NSString *field in fields) {
                NSString *name = [WXSafeField(candidate, field)
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (!name.length || [name isEqualToString:wxid]) continue;
                if (!suffix.length || [name hasSuffix:@"老板"] || [name hasSuffix:@"老板娘"]) return name;
                return [name stringByAppendingString:suffix];
            }
        }
    }
    return suffix.length ? suffix : safeFallback;
}

@end
