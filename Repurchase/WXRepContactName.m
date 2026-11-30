//
//  WXRepContactName.m
//  WeChatRepurchase
//
//  只读微信通讯录取客户显示名。自包含实现，不 import / 不链接主插件任何代码。
//
//  为什么需要它：主数据 wxpoints_data.plist 里的 alias 默认是空的（记账时不写名字），
//  主插件是在「显示时」才去通讯录取名。复购插件只读 plist，若不去通讯录取名，
//  界面上就只剩 wxid 后 8 位的字母数字，老板认不出是谁。
//
//  安全边界（对齐 v0.13.0 实测通过的 WXContactHelper 结论）：
//  1. 只认精确查询 getContactByName: / getContactByUserName: —— v0.7 起验证过，
//     从不返回「当前登录的老板自己」，这是「周一波先生」的历史元凶，绝不回归。
//  2. 对返回对象做账号一致性校验；读不到账号字段时保守采信（精确查询语义可靠）。
//  3. 全程 NSClassFromString + performSelector + KVC，每步 @try 保护，取不到就 nil。
//  4. 结果只用于界面显示，绝不参与记账、客户识别、分流判断中的任何一个。
//  5. 校验字段里出现 m_nsUsrName 等私有字段名，用途是「通讯录联系人对象的账号
//     一致性校验」（防止把老板自己当成客户），与历史黑名单禁止的「输入阶段猜
//     聊天页私有字段来识别客户」是两回事：只读取、只比对、绝不用于识别或记账。
//

#import "WXRepContactName.h"

static NSMutableDictionary<NSString *, NSString *> *sNameCache = nil;

#pragma mark - 安全调用（每步防御，绝不让插件影响微信）

static id WXRepSafeCall(id obj, SEL sel) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        return [obj performSelector:sel];
#pragma clang diagnostic pop
    } @catch (NSException *e) { return nil; }
}

static id WXRepSafeCall1(id obj, SEL sel, id arg) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        return [obj performSelector:sel withObject:arg];
#pragma clang diagnostic pop
    } @catch (NSException *e) { return nil; }
}

static NSString *WXRepSafeField(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    id v = nil;
    @try { v = [obj valueForKey:key]; }
    @catch (NSException *e) { return nil; }
    return ([v isKindOfClass:[NSString class]] && [v length] > 0) ? v : nil;
}

/// 校验拿到的联系人对象确实是这个 wxid 本人（防止查到老板自己）。
/// 字段只用通讯录对象自带的账号字段，不碰「聊天页私有字段」黑名单。
static BOOL WXRepContactMatchesWxid(id contact, NSString *wxid) {
    if (!contact || wxid.length == 0) return NO;
    NSArray *idKeys = @[@"m_nsUsrName", @"m_nsUserName", @"userName"];
    for (NSString *k in idKeys) {
        NSString *v = WXRepSafeField(contact, k);
        if (v.length > 0) return [v isEqualToString:wxid];
    }
    return YES;   // 读不到账号字段：精确查询本身语义可靠，保守采信（同 v0.7）
}

/// 精确查询联系人对象。严禁 getContact: 这类宽泛查询。
static id WXRepContactObject(NSString *wxid) {
    if (wxid.length == 0) return nil;
    @try {
        NSArray *mgrClasses = @[@"CContactMgr", @"MMContactMgr", @"ContactMgr"];
        NSArray *lookups   = @[@"getContactByName:", @"getContactByUserName:"];

        Class centerCls = NSClassFromString(@"MMServiceCenter");
        id center = nil;
        for (NSString *sn in @[@"defaultCenter", @"sharedInstance", @"sharedCenter"]) {
            center = WXRepSafeCall(centerCls, NSSelectorFromString(sn));
            if (center) break;
        }
        if (center) {
            for (NSString *cn in mgrClasses) {
                Class mc = NSClassFromString(cn);
                if (!mc) continue;
                id mgr = WXRepSafeCall1(center, NSSelectorFromString(@"getService:"), mc);
                if (!mgr) continue;
                for (NSString *ls in lookups) {
                    id c = WXRepSafeCall1(mgr, NSSelectorFromString(ls), wxid);
                    if (WXRepContactMatchesWxid(c, wxid)) return c;
                }
            }
        }

        // 兜底：联系人管理器单例
        for (NSString *cn in mgrClasses) {
            Class mc = NSClassFromString(cn);
            if (!mc) continue;
            id mgr = nil;
            for (NSString *sn in @[@"getInstance", @"sharedInstance", @"defaultManager"]) {
                mgr = WXRepSafeCall(mc, NSSelectorFromString(sn));
                if (mgr) break;
            }
            if (!mgr) continue;
            for (NSString *ls in lookups) {
                id c = WXRepSafeCall1(mgr, NSSelectorFromString(ls), wxid);
                if (WXRepContactMatchesWxid(c, wxid)) return c;
            }
        }
    } @catch (NSException *e) { }
    return nil;
}

/// 从联系人对象里挑一个人类可读的名字
static NSString *WXRepReadableName(id contact, NSString *wxid) {
    if (!contact) return nil;
    NSString *remark  = WXRepSafeField(contact, @"m_nsRemark");
    NSString *display = WXRepSafeCall(contact, NSSelectorFromString(@"getContactDisplayName"));
    if (![display isKindOfClass:[NSString class]]) display = nil;
    NSString *nick = WXRepSafeField(contact, @"m_nsNickName");

    NSString *r = remark.length > 0 ? remark
                : display.length > 0 ? display
                : nick.length   > 0 ? nick : nil;
    if (r.length == 0) return nil;
    if ([r isEqualToString:wxid]) return nil;              // 名字还是 wxid，等于没取到
    if ([r hasSuffix:@"@chatroom"]) return nil;            // 群 id 不是客户名
    return r;
}

#pragma mark - 对外接口

@implementation WXRepContactName

+ (NSString *)nameForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    @synchronized (self) {
        NSString *hit = sNameCache[wxid];
        if (hit.length) return hit;   // 只缓存成功结果
    }
    // 通讯录服务只在主线程查询。非主线程直接返回 nil 且【不写缓存】，
    // 否则会把「暂时取不到」固化下来，之后主线程也永远拿到 wxid 了。
    if (![NSThread isMainThread]) return nil;

    NSString *result = nil;
    @try {
        result = WXRepReadableName(WXRepContactObject(wxid), wxid);
    } @catch (NSException *e) { result = nil; }

    // 微信启动早期 CContactMgr 可能还没就绪：查询失败不缓存，下次刷新继续尝试
    if (result.length) {
        @synchronized (self) {
            if (!sNameCache) sNameCache = [NSMutableDictionary dictionary];
            sNameCache[wxid] = result;
        }
    }
    return result;
}

+ (void)clearCache {
    @synchronized (self) { [sNameCache removeAllObjects]; }
}

+ (NSUInteger)cachedCount {
    @synchronized (self) { return sNameCache.count; }
}

@end
