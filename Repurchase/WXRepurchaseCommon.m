//
//  WXRepurchaseCommon.m
//  WeChatRepurchase
//  只用 Foundation/UIKit，纯 Objective-C，不依赖主插件、不依赖 Substrate。
//  v1.1.0：主数据与自有数据均加进程内缓存，避免每刷新一次就重复读盘 N 次。
//

#import "WXRepurchaseCommon.h"
#import "WXRepTheme.h"
#import "../WXLocalRecovery.h"

@implementation WXRepCustomer
@end

#pragma mark - 主数据路径（只读）

// 主插件数据结构（已逐行核对 WXPointsStore.m）：
// NSHomeDirectory()/Library/WeChatPoints/wxpoints_data.plist
// 顶层 wxid -> @{ points, meters, alias, records:[{date,delta,meters,note,raw}] }，records 最新在头部
static NSString *WXRepMainDataPath(void) {
    return [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/WeChatPoints"]
            stringByAppendingPathComponent:@"wxpoints_data.plist"];
}

static NSDictionary *sMainDB = nil;
static NSDictionary *(^sLedgerReader)(void);
static NSUInteger (^sLedgerVersion)(void);
static NSArray *(^sLevelsReader)(void);
static NSString     *sMainStamp = nil;
static NSMutableDictionary *sOwnStore = nil;
static NSUInteger sOwnVersion = 0;
static BOOL sReadBlocked = NO;

static NSString *WXRepMainDataStamp(void) {
    @try {
        NSDictionary *attr = [[NSFileManager defaultManager]
                              attributesOfItemAtPath:WXRepMainDataPath() error:nil];
        NSDate *d = attr[NSFileModificationDate];
        if (d) return [NSString stringWithFormat:@"%.3f", [d timeIntervalSince1970]];
        id sz = attr[NSFileSize];
        return [NSString stringWithFormat:@"%lld", (long long)([sz isKindOfClass:[NSNumber class]] ? [sz longLongValue] : 0)];
    } @catch (NSException *e) { return @"none"; }
}

@implementation WXRepCommon

#pragma mark - 外观（统一由设计系统提供，保证全局一致）

+ (UIColor *)tintColor { return [WXRepTheme accent]; }

+ (NSString *)stateTitle:(WXRepState)s {
    switch (s) {
        case WXRepStateActive:   return @"活跃";
        case WXRepStateNear:     return @"临近";
        case WXRepStateDue:      return @"该跟进";
        case WXRepStateSleeping: return @"沉睡";
        case WXRepStateNewVisit: return @"新客回访";
    }
    return @"";
}

+ (UIColor *)stateColor:(WXRepState)s { return [WXRepTheme stateColor:s]; }

+ (NSString *)stateKey:(WXRepState)s {
    return [NSString stringWithFormat:@"s%ld", (long)s];
}

#pragma mark - 日期

static NSString * const kWXRepDateLock = @"WXRepDateLock";

+ (NSCalendar *)businessCalendar {
    static NSCalendar *cal;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        cal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"] ?: [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
    });
    return cal;
}

+ (NSDateFormatter *)dateFormatter {
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        f.calendar = [self businessCalendar];
        f.timeZone = [self businessCalendar].timeZone;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return f;
}

+ (NSDate *)parseDate:(NSString *)s {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    @synchronized (kWXRepDateLock) {
        return [[self dateFormatter] dateFromString:s];
    }
}

+ (NSString *)dayKey:(NSDate *)d {
    if (!d) return @"";
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.dateFormat = @"yyyyMMdd";
        f.calendar = [self businessCalendar];
        f.timeZone = [self businessCalendar].timeZone;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    @synchronized (kWXRepDateLock) {
        return [f stringFromDate:d];
    }
}

/// yyyyMMdd -> 当天 00:00（业务时区 Asia/Shanghai）。采购日统一用它表示，避免时分秒抖动。
+ (NSDate *)dateFromDayKey:(NSString *)k {
    if (![k isKindOfClass:[NSString class]] || k.length != 8) return nil;
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.dateFormat = @"yyyyMMdd";
        f.calendar = [self businessCalendar];
        f.timeZone = [self businessCalendar].timeZone;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.lenient = NO;
    });
    @synchronized (kWXRepDateLock) {
        return [f dateFromString:k];
    }
}

+ (NSString *)todayKey { return [self dayKey:[NSDate date]]; }

+ (NSString *)formatDate:(NSDate *)d {
    if (!d) return @"—";
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.dateFormat = @"yyyy-MM-dd";
        f.calendar = [self businessCalendar];
        f.timeZone = [self businessCalendar].timeZone;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    @synchronized (kWXRepDateLock) {
        return [f stringFromDate:d];
    }
}

+ (NSString *)shortDate:(NSDate *)d {
    if (!d) return @"—";
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.dateFormat = @"MM-dd";
        f.calendar = [self businessCalendar];
        f.timeZone = [self businessCalendar].timeZone;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    @synchronized (kWXRepDateLock) {
        return [f stringFromDate:d];
    }
}

/// 自然日差：昨天 23:50 到今天 00:10 也算 1 天，绝不受时分秒影响
+ (NSInteger)calendarDaysFrom:(NSDate *)from to:(NSDate *)to {
    if (!from || !to) return 0;
    @synchronized (kWXRepDateLock) {
        NSCalendar *cal = [self businessCalendar];
        NSDate *a = [cal startOfDayForDate:from];
        NSDate *b = [cal startOfDayForDate:to];
        NSDateComponents *c = [cal components:NSCalendarUnitDay fromDate:a toDate:b options:0];
        return c.day < 0 ? 0 : c.day;
    }
}

#pragma mark - 只读主数据（唯一入口，带缓存）

+ (void)setLedgerReader:(NSDictionary *(^)(void))reader version:(NSUInteger (^)(void))version {
    @synchronized (self) {
        sLedgerReader = [reader copy];
        sLedgerVersion = [version copy];
    }
}

+ (void)setLevelsReader:(NSArray *(^)(void))reader {
    @synchronized (self) { sLevelsReader = [reader copy]; }
}

+ (NSArray *)readMemberLevels {
    NSArray *(^reader)(void);
    @synchronized (self) { reader = sLevelsReader; }
    if (reader) return reader();
    NSString *path = [[WXRepMainDataPath() stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"wxsettings.plist"];
    id levels = [NSDictionary dictionaryWithContentsOfFile:path][@"levels"];
    return [levels isKindOfClass:NSArray.class] ? levels : nil;
}

+ (NSUInteger)mainDataVersion {
    NSUInteger (^version)(void);
    @synchronized (self) { version = sLedgerVersion; }
    // 区分磁盘快照与已注册的宿主账本，即使二者的版本号相同。
    return version ? (version() << 1) | 1 : [WXRepMainDataStamp() hash] << 1;
}
+ (NSUInteger)ownDataVersion {
    @synchronized ([WXRepCommon class]) { return sOwnVersion; }
}

+ (void)invalidateCaches {
    @synchronized ([WXRepCommon class]) {
        sMainDB = nil;
        sMainStamp = nil;
        sOwnStore = nil;
        sOwnVersion++;
    }
}

+ (void)invalidateMainDataCache {
    @synchronized ([WXRepCommon class]) {
        sMainDB = nil;
        sMainStamp = nil;
    }
}

+ (NSDictionary *)readMainDatabase {
    NSDictionary *(^reader)(void);
    @synchronized (self) { reader = sLedgerReader; }
    if (reader) return reader();
    NSString *stamp = WXRepMainDataStamp();
    @synchronized ([WXRepCommon class]) {
        if (sMainDB && sMainStamp && [sMainStamp isEqualToString:stamp]) return sMainDB;
    }
    NSDictionary *result = @{};
    @try {
        NSData *data = [NSData dataWithContentsOfFile:WXRepMainDataPath()];
        if (data) {
            id plist = [NSPropertyListSerialization propertyListWithData:data
                                                                 options:NSPropertyListImmutable
                                                                  format:NULL
                                                                   error:nil];
            if ([plist isKindOfClass:[NSDictionary class]]) result = plist;
        }
    } @catch (NSException *e) {
        NSLog(@"[Repurchase] read main db exception: %@", e.reason);
    }
    @synchronized ([WXRepCommon class]) {
        sMainDB = result;
        sMainStamp = stamp;
    }
    return result;
}

#pragma mark - 自有数据（独立目录，绝不写主数据目录）

+ (NSString *)ownDirectory {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/WeChatRepurchase"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return dir;
}

+ (NSString *)followupPath {
    // 独立文件名，绝不与主数据 wxpoints_data.plist 混淆
    return [[self ownDirectory] stringByAppendingPathComponent:@"repurchase_followup.plist"];
}

extern BOOL WXMemberRecoveryBlocked(void) __attribute__((weak_import));

+ (void)refreshRecoveryCopy:(NSDictionary *)store {
    NSMutableDictionary *copy = [store mutableCopy];
    [copy removeObjectsForKeys:@[@"ai", @"aiCache", @"aiDraftCache"]];
    WXWriteRecoveryCopy([self followupPath], copy);
}

+ (NSMutableDictionary *)readOwnStore {
    @synchronized ([WXRepCommon class]) {
        if (sOwnStore) return [sOwnStore mutableCopy];
        NSString *path = [self followupPath];
        NSDictionary *d = WXReadLocalDictionary(path, &sReadBlocked);
        if (WXMemberRecoveryBlocked && WXMemberRecoveryBlocked()) {
            return [d mutableCopy] ?: [NSMutableDictionary dictionary];
        }
        BOOL repair = NO;
        if (!d.count) {
            BOOL copyBlocked = NO;
            NSDictionary *copy = WXReadLocalDictionary(WXRecoveryCopyPath(path), &copyBlocked);
            if (copy && (!sReadBlocked || [NSData dataWithContentsOfFile:path])) {
                d = copy;
                sReadBlocked = NO;
                repair = YES;
            } else if (copyBlocked) sReadBlocked = YES;
        }
        if (sReadBlocked) return [NSMutableDictionary dictionary];
        sOwnStore = [d mutableCopy] ?: [NSMutableDictionary dictionary];
        // Older stores can contain the history but lack its cooldown index.
        NSArray *history = sOwnStore[@"history"];
        if ([history isKindOfClass:NSArray.class] && history.count) {
            NSMutableDictionary *days = [sOwnStore[@"followed"] isKindOfClass:NSDictionary.class]
                ? [sOwnStore[@"followed"] mutableCopy] : [NSMutableDictionary dictionary];
            for (NSDictionary *row in history) {
                if (![row isKindOfClass:NSDictionary.class]) continue;
                NSString *key = row[@"wxid"], *day = row[@"day"];
                if (![key isKindOfClass:NSString.class] || !key.length ||
                    ![day isKindOfClass:NSString.class] || ![self dateFromDayKey:day]) continue;
                if (![days[key] isKindOfClass:NSString.class] || [day compare:days[key]] == NSOrderedDescending) {
                    days[key] = day;
                    repair = YES;
                }
            }
            sOwnStore[@"followed"] = days;
        }
        if (repair) [sOwnStore writeToFile:path atomically:YES];
        if (d) [self refreshRecoveryCopy:sOwnStore];
        return [sOwnStore mutableCopy];
    }
}

+ (BOOL)writeOwnStore:(NSDictionary *)d {
    @synchronized ([WXRepCommon class]) {
        if (sReadBlocked || (WXMemberRecoveryBlocked && WXMemberRecoveryBlocked())) return NO;
        @try {
            if (![d writeToFile:[self followupPath] atomically:YES]) return NO;
            [self refreshRecoveryCopy:d];
            sOwnStore = [d mutableCopy];
            sOwnVersion++;
            return YES;
        } @catch (NSException *e) {
            NSLog(@"[Repurchase] write own store exception: %@", e.reason);
            return NO;
        }
    }
}

#pragma mark - 配置（用户 2026-11-25 拍板）

static double WXRepNumSetting(NSString *key, double def) {
    NSDictionary *s = [WXRepCommon readOwnStore][@"settings"];
    id v = [s isKindOfClass:[NSDictionary class]] ? s[key] : nil;
    if ([v isKindOfClass:[NSNumber class]]) return [v doubleValue];
    return def;
}

+ (NSInteger)advanceDays        { NSInteger v = (NSInteger)WXRepNumSetting(@"advanceDays", 3);   return v < 1 ? 1 : (v > 60 ? 60 : v); }
+ (NSInteger)newVisitDays       { NSInteger v = (NSInteger)WXRepNumSetting(@"newVisitDays", 3);  return v < 1 ? 1 : (v > 30 ? 30 : v); }
+ (NSInteger)newSecondOrderDays { NSInteger v = (NSInteger)WXRepNumSetting(@"newSecondOrderDays", 15); return v < 5 ? 5 : (v > 60 ? 60 : v); }
+ (NSInteger)newSleepDays       { NSInteger v = (NSInteger)WXRepNumSetting(@"newSleepDays", 30); return v < 10 ? 10 : (v > 120 ? 120 : v); }
+ (NSInteger)followCooldownDays { NSInteger v = (NSInteger)WXRepNumSetting(@"followCooldownDays", 5); return v < 1 ? 1 : (v > 30 ? 30 : v); }
+ (NSInteger)sleepCooldownDays  { NSInteger v = (NSInteger)WXRepNumSetting(@"sleepCooldownDays", 14); return v < 3 ? 3 : (v > 60 ? 60 : v); }
+ (NSInteger)redeemHintPoints   { NSInteger v = (NSInteger)WXRepNumSetting(@"redeemHintPoints", 500); return v < 0 ? 0 : (v > 100000 ? 100000 : v); }
+ (double)sleepMultiplier       { double v = WXRepNumSetting(@"sleepMultiplier", 1.5);          return v < 1.1 ? 1.1 : (v > 5 ? 5 : v); }
+ (NSInteger)graceDays          { NSInteger v = (NSInteger)WXRepNumSetting(@"graceDays", 3);     return v < 1 ? 1 : (v > 30 ? 30 : v); }
+ (NSInteger)minCycleDays       { NSInteger v = (NSInteger)WXRepNumSetting(@"minCycleDays", 7);  return v < 3 ? 3 : (v > 60 ? 60 : v); }

+ (NSString *)monthlyPromoHook {
    id v = [self readOwnStore][@"monthlyPromoHook"];
    return [v isKindOfClass:[NSString class]] ? [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}
+ (void)setMonthlyPromoHook:(NSString *)hook {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSString *t = [hook stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (t.length) d[@"monthlyPromoHook"] = t; else [d removeObjectForKey:@"monthlyPromoHook"];
        [self writeOwnStore:d];
    }
}

+ (NSString *)aiPromptRequirement {
    id v = [self readOwnStore][@"aiPromptRequirement"];
    NSString *s = [v isKindOfClass:[NSString class]] ? [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    return s.length ? s : @"请帮我写 3 条适合直接发微信的跟进消息（1 条轻松寒暄、1 条自然衔接拿货或权益、1 条极简熟客口吻），每条不超过 40 字，不要官腔推销感。";
}
+ (void)setAiPromptRequirement:(NSString *)req {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSString *t = [req stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (t.length) d[@"aiPromptRequirement"] = t; else [d removeObjectForKey:@"aiPromptRequirement"];
        [self writeOwnStore:d];
    }
}

+ (NSArray<NSDictionary *> *)defaultAiWebSites {
    return @[
        @{@"name": @"DeepSeek 网页版", @"url": @"https://chat.deepseek.com", @"tag": @"推理强 · 免费"},
        @{@"name": @"豆包 网页版",     @"url": @"https://www.doubao.com/chat/", @"tag": @"中文自然 · 免费"},
        @{@"name": @"Kimi 网页版",     @"url": @"https://kimi.moonshot.cn", @"tag": @"长上下文 · 免费"},
        @{@"name": @"腾讯元宝",        @"url": @"https://yuanbao.tencent.com", @"tag": @"国内直连 · 免费"},
        @{@"name": @"ChatGPT",        @"url": @"https://chatgpt.com", @"tag": @"海外常用"},
        @{@"name": @"Google Gemini",  @"url": @"https://gemini.google.com", @"tag": @"海外免费"}
    ];
}
+ (NSArray<NSDictionary *> *)aiWebSites {
    id v = [self readOwnStore][@"aiWebSites"];
    if ([v isKindOfClass:[NSArray class]] && [(NSArray *)v count] > 0) {
        NSMutableArray *clean = [NSMutableArray array];
        for (id item in (NSArray *)v) {
            if ([item isKindOfClass:[NSDictionary class]] && [item[@"url"] isKindOfClass:[NSString class]] && [item[@"url"] length]) {
                [clean addObject:item];
            }
        }
        if (clean.count) return clean;
    }
    return [self defaultAiWebSites];
}
+ (void)setAiWebSites:(NSArray<NSDictionary *> *)sites {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        d[@"aiWebSites"] = sites.count ? sites : [self defaultAiWebSites];
        [self writeOwnStore:d];
    }
}
+ (NSInteger)defaultAiWebSiteIndex {
    NSArray *sites = [self aiWebSites];
    id v = [self readOwnStore][@"defaultAiWebSiteIndex"];
    NSInteger idx = [v isKindOfClass:[NSNumber class]] ? [v integerValue] : 0;
    return (idx >= 0 && idx < (NSInteger)sites.count) ? idx : 0;
}
+ (void)setDefaultAiWebSiteIndex:(NSInteger)idx {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        d[@"defaultAiWebSiteIndex"] = @(MAX(0, idx));
        [self writeOwnStore:d];
    }
}
+ (NSDictionary *)defaultAiWebSite {
    NSArray *sites = [self aiWebSites];
    NSInteger idx = [self defaultAiWebSiteIndex];
    return sites.count ? sites[(NSUInteger)MIN(idx, (NSInteger)sites.count - 1)] : @{@"name": @"DeepSeek 网页版", @"url": @"https://chat.deepseek.com"};
}

+ (NSString *)customerTagsForWxid:(NSString *)wxid {
    if (!wxid.length) return @"";
    NSDictionary *m = [self readOwnStore][@"customerTags"];
    id v = [m isKindOfClass:[NSDictionary class]] ? m[wxid] : nil;
    return [v isKindOfClass:[NSString class]] ? v : @"";
}
+ (void)setCustomerTags:(NSString *)tags forWxid:(NSString *)wxid {
    if (!wxid.length) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *m = [d[@"customerTags"] isKindOfClass:[NSDictionary class]]
            ? [d[@"customerTags"] mutableCopy] : [NSMutableDictionary dictionary];
        NSString *t = [tags stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (t.length) m[wxid] = t; else [m removeObjectForKey:wxid];
        d[@"customerTags"] = m;
        [self writeOwnStore:d];
    }
}

+ (NSArray<NSString *> *)mutedCustomerWxids {
    NSDictionary *ov = [self readOwnStore][@"overrides"];
    if (![ov isKindOfClass:[NSDictionary class]]) return @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *wxid in ov.allKeys) {
        if ([self muteDaysLeftForWxid:wxid] != 0) [out addObject:wxid];
    }
    return out;
}

+ (void)setNumberSetting:(double)v forKey:(NSString *)key {
    if (!key.length) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *s = [d[@"settings"] isKindOfClass:[NSDictionary class]]
                               ? [d[@"settings"] mutableCopy] : [NSMutableDictionary dictionary];
        s[key] = @(v);
        d[@"settings"] = s;
        [self writeOwnStore:d];
    }
}

+ (BOOL)ballEnabled {
    NSDictionary *s = [self readOwnStore][@"settings"];
    id v = [s isKindOfClass:[NSDictionary class]] ? s[@"floatingShortcutEnabledV2"] : nil;
    return [v isKindOfClass:[NSNumber class]] ? [v boolValue] : YES;
}

+ (void)setBallEnabled:(BOOL)b {
    [self setNumberSetting:(b ? 1 : 0) forKey:@"floatingShortcutEnabledV2"];
}

+ (BOOL)autoCollapseEnabled {
    NSDictionary *s = [self readOwnStore][@"settings"];
    id v = [s isKindOfClass:[NSDictionary class]] ? s[@"autoCollapseEnabled"] : nil;
    return [v isKindOfClass:[NSNumber class]] ? [v boolValue] : YES;   // 默认开
}

+ (void)setAutoCollapseEnabled:(BOOL)b {
    [self setNumberSetting:(b ? 1 : 0) forKey:@"autoCollapseEnabled"];
}

+ (NSString *)customNameForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @"";
    NSDictionary *names = [self readOwnStore][@"names"];
    NSString *n = [names isKindOfClass:[NSDictionary class]] ? names[wxid] : nil;
    return [n isKindOfClass:[NSString class]] ? n : @"";
}

+ (void)setCustomName:(NSString *)n forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *names = [d[@"names"] isKindOfClass:[NSDictionary class]]
                                   ? [d[@"names"] mutableCopy] : [NSMutableDictionary dictionary];
        if (n.length) names[wxid] = n; else [names removeObjectForKey:wxid];
        d[@"names"] = names;
        [self writeOwnStore:d];
    }
}

#pragma mark - 客户级覆盖（只影响本插件的提醒，不改主数据）

+ (NSMutableDictionary *)overrides {
    NSDictionary *o = [self readOwnStore][@"overrides"];
    return [o isKindOfClass:[NSDictionary class]] ? [o mutableCopy] : [NSMutableDictionary dictionary];
}

+ (double)manualCycleForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    id overrides = [self readOwnStore][@"overrides"];
    id one = [overrides isKindOfClass:[NSDictionary class]] ? overrides[wxid] : nil;
    id v = [one isKindOfClass:[NSDictionary class]] ? one[@"cycle"] : nil;
    return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0;
}

+ (void)setManualCycle:(double)d forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d0 = [self readOwnStore];
        NSMutableDictionary *o = [d0[@"overrides"] isKindOfClass:[NSDictionary class]]
                               ? [d0[@"overrides"] mutableCopy] : [NSMutableDictionary dictionary];
        NSMutableDictionary *one = [o[wxid] isKindOfClass:[NSDictionary class]]
                                 ? [o[wxid] mutableCopy] : [NSMutableDictionary dictionary];
        if (d > 0) one[@"cycle"] = @(d); else [one removeObjectForKey:@"cycle"];
        o[wxid] = one;
        d0[@"overrides"] = o;
        [self writeOwnStore:d0];
    }
}

+ (NSInteger)muteDaysLeftForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    id overrides = [self readOwnStore][@"overrides"];
    id one = [overrides isKindOfClass:[NSDictionary class]] ? overrides[wxid] : nil;
    NSString *until = [one isKindOfClass:[NSDictionary class]] ? one[@"muteUntil"] : nil;
    if (![until isKindOfClass:[NSString class]] || until.length == 0) return 0;
    if ([until isEqualToString:@"forever"]) return -1;
    NSString *today = [self todayKey];
    if ([until compare:today] != NSOrderedDescending) return 0;   // 已到期（含今天到点）
    NSDate *u = [self dateFromDayKey:until];
    NSDate *n = [self dateFromDayKey:today];
    if (!u || !n) return 0;
    return [self calendarDaysFrom:n to:u];
}

+ (BOOL)isMutedForWxid:(NSString *)wxid {
    return [self muteDaysLeftForWxid:wxid] != 0;
}

+ (void)setMuteDays:(NSInteger)days forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d0 = [self readOwnStore];
        NSMutableDictionary *o = [d0[@"overrides"] isKindOfClass:[NSDictionary class]]
                               ? [d0[@"overrides"] mutableCopy] : [NSMutableDictionary dictionary];
        NSMutableDictionary *one = [o[wxid] isKindOfClass:[NSDictionary class]]
                                 ? [o[wxid] mutableCopy] : [NSMutableDictionary dictionary];
        if (days >= 999) {
            one[@"muteUntil"] = @"forever";
        } else if (days <= 0) {
            [one removeObjectForKey:@"muteUntil"];
        } else {
            NSDate *base = [self dateFromDayKey:[self todayKey]] ?: [NSDate date];
            NSDate *u = [[self businessCalendar] dateByAddingUnit:NSCalendarUnitDay value:days toDate:base options:0];
            one[@"muteUntil"] = [self dayKey:u];
        }
        o[wxid] = one;
        d0[@"overrides"] = o;
        [self writeOwnStore:d0];
    }
}

+ (void)clearOverrideForWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d0 = [self readOwnStore];
        NSMutableDictionary *o = [d0[@"overrides"] isKindOfClass:[NSDictionary class]]
                               ? [d0[@"overrides"] mutableCopy] : [NSMutableDictionary dictionary];
        [o removeObjectForKey:wxid];
        d0[@"overrides"] = o;
        [self writeOwnStore:d0];
    }
}

#pragma mark - 跟进标记

+ (BOOL)isFollowedToday:(NSString *)wxid {
    NSDictionary *f = [self readOwnStore][@"followed"];
    NSString *day = [f isKindOfClass:[NSDictionary class]] ? f[wxid] : nil;
    return [day isKindOfClass:[NSString class]] && [day isEqualToString:[self todayKey]];
}

+ (BOOL)markFollowed:(NSString *)wxid note:(NSString *)note name:(NSString *)name {
    return [self saveFollowUpForWxid:wxid name:name result:@"已跟进" note:note nextDate:nil];
}

+ (NSDictionary *)latestFollowUpForWxid:(NSString *)wxid {
    for (NSDictionary *entry in [self followHistory]) {
        if ([entry[@"wxid"] isEqualToString:wxid]) return entry;
    }
    return nil;
}

+ (BOOL)saveFollowUpForWxid:(NSString *)wxid name:(NSString *)name result:(NSString *)result
                      note:(NSString *)note nextDate:(NSDate *)nextDate {
    if (!wxid.length || !result.length) return NO;
    NSString *nextDay = nextDate ? [self dayKey:nextDate] : nil;
    if (nextDate && (!nextDay.length || [nextDay compare:[self todayKey]] == NSOrderedAscending)) return NO;
    @synchronized ([WXRepCommon class]) {
    NSMutableDictionary *d = [self readOwnStore];
    NSMutableDictionary *f = [d[@"followed"] isKindOfClass:[NSDictionary class]]
                           ? [d[@"followed"] mutableCopy] : [NSMutableDictionary dictionary];
    f[wxid] = [self todayKey];
    d[@"followed"] = f;
    NSMutableDictionary *dates = [d[@"nextFollowUp"] isKindOfClass:[NSDictionary class]]
        ? [d[@"nextFollowUp"] mutableCopy] : [NSMutableDictionary dictionary];
    if (nextDay.length) dates[wxid] = nextDay;
    else [dates removeObjectForKey:wxid];
    d[@"nextFollowUp"] = dates;

    NSMutableArray *h = [d[@"history"] isKindOfClass:[NSArray class]]
                      ? [d[@"history"] mutableCopy] : [NSMutableArray array];
    // v1.1.5：旧版把 formatDate 与 todayKey 拼起来，显示成 "2026-11-25 20261125"；
    // 这里只写一次完整时间戳（yyyy-MM-dd HH:mm:ss），日期不再重复。
    [h insertObject:@{ @"wxid": wxid ?: @"",
                       @"name": name ?: @"",
                       @"stamp": [[self dateFormatter] stringFromDate:[NSDate date]],
                       @"day":  [self todayKey],
                       @"result":result,
                       @"nextDay":nextDay ?: @"",
                       @"note": note ?: @"" } atIndex:0];
    if (h.count > 300) [h removeObjectsInRange:NSMakeRange(300, h.count - 300)];
    d[@"history"] = h;
    return [self writeOwnStore:d];
    }
}

+ (BOOL)scheduleFollowUpForWxid:(NSString *)wxid on:(NSDate *)date {
    NSString *day = [self dayKey:date];
    if (!wxid.length || !day.length || [day compare:[self todayKey]] != NSOrderedDescending) return NO;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *store = [self readOwnStore];
        NSDictionary *previous = store[@"nextFollowUp"];
        NSMutableDictionary *dates = [previous isKindOfClass:[NSDictionary class]]
            ? [previous mutableCopy] : [NSMutableDictionary dictionary];
        dates[wxid] = day;
        store[@"nextFollowUp"] = dates;
        return [self writeOwnStore:store];
    }
}

+ (NSString *)scheduledFollowUpDayForWxid:(NSString *)wxid {
    NSDictionary *dates = [self readOwnStore][@"nextFollowUp"];
    id day = [dates isKindOfClass:[NSDictionary class]] && wxid.length ? dates[wxid] : nil;
    return [day isKindOfClass:[NSString class]] ? day : nil;
}

+ (BOOL)updateFollowHistoryMatchingWxid:(NSString *)wxid stamp:(NSString *)stamp
                                 result:(NSString *)result note:(NSString *)note {
    if (!wxid.length || !result.length) return NO;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableArray *h = [d[@"history"] isKindOfClass:[NSArray class]]
                          ? [d[@"history"] mutableCopy] : [NSMutableArray array];
        NSInteger target = -1;
        for (NSUInteger i = 0; i < h.count; i++) {
            NSDictionary *row = h[i];
            if (![row isKindOfClass:[NSDictionary class]]) continue;
            if ([row[@"wxid"] isEqualToString:wxid] && (!stamp.length || [row[@"stamp"] isEqualToString:stamp])) {
                target = (NSInteger)i;
                break;
            }
        }
        if (target < 0) return NO;
        NSMutableDictionary *entry = [h[(NSUInteger)target] mutableCopy];
        entry[@"result"] = result;
        entry[@"note"] = note ?: @"";
        h[(NSUInteger)target] = entry;
        d[@"history"] = h;
        return [self writeOwnStore:d];
    }
}

+ (BOOL)deleteFollowHistoryMatchingWxid:(NSString *)wxid stamp:(NSString *)stamp {
    if (!wxid.length) return NO;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableArray *h = [d[@"history"] isKindOfClass:[NSArray class]]
                          ? [d[@"history"] mutableCopy] : [NSMutableArray array];
        NSInteger target = -1;
        for (NSUInteger i = 0; i < h.count; i++) {
            NSDictionary *row = h[i];
            if (![row isKindOfClass:[NSDictionary class]]) continue;
            if ([row[@"wxid"] isEqualToString:wxid] && (!stamp.length || [row[@"stamp"] isEqualToString:stamp])) {
                target = (NSInteger)i;
                break;
            }
        }
        if (target < 0) return NO;
        [h removeObjectAtIndex:(NSUInteger)target];
        d[@"history"] = h;
        NSString *latestDay = nil;
        for (NSDictionary *row in h) {
            if ([row isKindOfClass:[NSDictionary class]] && [row[@"wxid"] isEqualToString:wxid]) {
                NSString *day = [row[@"day"] isKindOfClass:[NSString class]] ? row[@"day"] : nil;
                if (day.length) { latestDay = day; break; }
            }
        }
        NSMutableDictionary *f = [d[@"followed"] isKindOfClass:[NSDictionary class]]
                               ? [d[@"followed"] mutableCopy] : [NSMutableDictionary dictionary];
        if (latestDay.length) f[wxid] = latestDay;
        else [f removeObjectForKey:wxid];
        d[@"followed"] = f;
        return [self writeOwnStore:d];
    }
}

+ (BOOL)clearAllFollowHistory {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        d[@"history"] = @[];
        d[@"followed"] = @{};
        return [self writeOwnStore:d];
    }
}

+ (BOOL)factoryResetAllData {
    @synchronized ([WXRepCommon class]) {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/WeChatRepurchase"];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:WXRecoveryCopyPath([self followupPath]) error:nil];
        sReadBlocked = NO;
        if ([fm fileExistsAtPath:dir]) {
            [fm removeItemAtPath:dir error:nil];
        }
        sOwnStore = [NSMutableDictionary dictionary];
        sMainDB = nil;
        sMainStamp = nil;
        sOwnVersion++;
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *all = [ud dictionaryRepresentation];
        for (NSString *k in all) {
            if ([k hasPrefix:@"WXRep"] || [k hasPrefix:@"wxrep_"] || [k hasPrefix:@"WeChatRepurchase"]) {
                [ud removeObjectForKey:k];
            }
        }
        [ud synchronize];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXRepFollowChangedNotification" object:nil];
    });
    return YES;
}

+ (NSArray<NSDictionary *> *)customPersonas {
    NSArray *raw = [self readOwnStore][@"customPersonas"];
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id item in raw) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [item[@"name"] isKindOfClass:[NSString class]] ? item[@"name"] : @"";
        NSString *focus = [item[@"focus"] isKindOfClass:[NSString class]] ? item[@"focus"] : @"";
        if (name.length && focus.length) [out addObject:@{@"name": name, @"focus": focus}];
    }
    return out;
}

+ (void)setCustomPersonas:(NSArray<NSDictionary *> *)personas {
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        d[@"customPersonas"] = [personas isKindOfClass:[NSArray class]] ? personas : @[];
        [self writeOwnStore:d];
    }
}

+ (NSString *)exportFollowHistoryCSVPath {
    NSArray *h = [self followHistory];
    NSMutableString *csv = [NSMutableString stringWithString:@"\xEF\xBB\xBF时间,客户,wxid,跟进结果,备注,预约下次\n"];
    NSString *(^esc)(NSString *) = ^NSString *(NSString *s) {
        NSString *v = s ?: @"";
        if ([v containsString:@","] || [v containsString:@"\""] || [v containsString:@"\n"]) {
            v = [NSString stringWithFormat:@"\"%@\"", [v stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
        }
        return v;
    };
    for (id item in h) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *r = item;
        NSString *wxid = [r[@"wxid"] isKindOfClass:[NSString class]] ? r[@"wxid"] : @"";
        NSString *name = [r[@"name"] isKindOfClass:[NSString class]] && [r[@"name"] length] ? r[@"name"] : [self nameForHistoryWxid:wxid];
        [csv appendFormat:@"%@,%@,%@,%@,%@,%@\n",
            esc(r[@"stamp"]), esc(name), esc(wxid), esc(r[@"result"]), esc(r[@"note"]), esc(r[@"nextDay"])];
    }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"repurchase_follow_history_%@.csv", [self todayKey]]];
    BOOL ok = [csv writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return ok ? path : nil;
}

+ (NSArray *)followHistory {
    NSArray *h = [self readOwnStore][@"history"];
    return [h isKindOfClass:[NSArray class]] ? h : @[];
}

+ (BOOL)reconcileCustomerAliases:(NSDictionary<NSString *, NSString *> *)aliases {
    if (!aliases.count) return NO;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *store = [self readOwnStore];
        BOOL changed = NO;
        for (NSString *key in @[@"followed", @"nextFollowUp", @"overrides", @"names", @"customerTags"]) {
            if (![store[key] isKindOfClass:[NSDictionary class]]) continue;
            NSMutableDictionary *rows = [store[key] mutableCopy];
            for (NSString *oldId in aliases) {
                NSString *newId = aliases[oldId];
                id oldValue = rows[oldId], newValue = rows[newId];
                if (!oldValue || !newId.length || [oldId isEqualToString:newId]) continue;
                if ([key isEqualToString:@"names"]) {
                    if ([oldValue isKindOfClass:[NSString class]] && [(NSString *)oldValue length] &&
                        (![newValue isKindOfClass:[NSString class]] || ![(NSString *)newValue length])) {
                        rows[newId] = oldValue;
                    }
                } else if (!newValue) {
                    rows[newId] = oldValue;
                } else if ([key isEqualToString:@"nextFollowUp"] &&
                           [oldValue isKindOfClass:[NSString class]] && [newValue isKindOfClass:[NSString class]]) {
                    if ([oldValue compare:newValue] == NSOrderedAscending) rows[newId] = oldValue;
                } else if ([key isEqualToString:@"followed"] &&
                           [oldValue isKindOfClass:[NSString class]] && [newValue isKindOfClass:[NSString class]]) {
                    if ([oldValue compare:newValue] == NSOrderedDescending) rows[newId] = oldValue;
                } else if ([key isEqualToString:@"overrides"] &&
                           [oldValue isKindOfClass:[NSDictionary class]] && [newValue isKindOfClass:[NSDictionary class]]) {
                    NSMutableDictionary *combined = [oldValue mutableCopy];
                    [combined addEntriesFromDictionary:newValue];
                    rows[newId] = combined;
                }
                [rows removeObjectForKey:oldId];
                changed = YES;
            }
            store[key] = rows;
        }
        if ([store[@"aiDraftCache"] isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *cache = [store[@"aiDraftCache"] mutableCopy];
            for (NSString *ck in [cache allKeys]) {
                for (NSString *oldId in aliases) {
                    if ([ck hasPrefix:[oldId stringByAppendingString:@"/"]] ||
                        [ck hasPrefix:[oldId stringByAppendingString:@"|"]]) {
                        [cache removeObjectForKey:ck];
                        changed = YES;
                        break;
                    }
                }
            }
            store[@"aiDraftCache"] = cache;
        }
        if ([store[@"history"] isKindOfClass:[NSArray class]]) {
            NSMutableArray *history = [store[@"history"] mutableCopy];
            for (NSUInteger i = 0; i < history.count; i++) {
                if (![history[i] isKindOfClass:[NSDictionary class]]) continue;
                NSString *oldId = history[i][@"wxid"];
                NSString *newId = oldId.length ? aliases[oldId] : nil;
                if (!newId.length || [oldId isEqualToString:newId]) continue;
                NSMutableDictionary *entry = [history[i] mutableCopy];
                entry[@"wxid"] = newId;
                history[i] = entry;
                changed = YES;
            }
            store[@"history"] = history;
        }
        return changed && [self writeOwnStore:store];
    }
}

+ (NSString *)nameForHistoryWxid:(NSString *)wxid {
    NSString *n = [self customNameForWxid:wxid];
    if (n.length) return n;
    NSDictionary *b = [self readMainDatabase][wxid];
    NSString *a = [b isKindOfClass:[NSDictionary class]] ? b[@"alias"] : nil;
    if ([a isKindOfClass:[NSString class]] && a.length) return a;
    if (wxid.length <= 8) return wxid ?: @"—";
    return [wxid substringFromIndex:wxid.length - 8];
}

#pragma mark - 话术模板库

+ (NSDictionary *)defaultTemplates {
    return @{
        [self stateKey:WXRepStateNear]: @[
            @"哥，上次那批料子快用完了吧？这批和上次同款新到的，先给你留几米？",
            @"姐，估摸着您这边快该补货了，新到的花色我先给您拍两张，看中不中？",
            @"老板，打个招呼，最近这批料子成色不错，您要的规格我给您留意着。"],
        [self stateKey:WXRepStateDue]: @[
            @"姐，好几天没见你了，最近是不是库存还没消完？要补货随时说，老客户价格好商量。",
            @"哥，最近忙吧？上次那款还有货，给您留着呢，需要就言语一声。",
            @"老板，这周新到了一批，按您上次的量先备了点，要不要发您看看？"],
        [self stateKey:WXRepStateSleeping]: @[
            @"总，好久没联系了。你是老客户，这批新货给你留了个老客户价，有空帮我看看？",
            @"姐，好久不见，最近还好吧？店里到了些新花样，想着您可能喜欢，给您报一声。",
            @"哥，一段时间没您消息了，老客户这边一直给您留着价，啥时候需要都行。"],
        [self stateKey:WXRepStateNewVisit]: @[
            @"哥，上次拿的料子用着怎么样？有问题随时找我，下次来给你挑批好的。",
            @"姐，前两天那批货上手还顺吧？有哪儿不合适您直说，我给您处理。",
            @"老板，上次拿的料子裁起来还顺手不？用着好下次我照这个给您配。"],
        [self stateKey:WXRepStateActive]: @[
            @"哥，货卖得顺吧？不用急着补，需要的时候言语一声。",
            @"姐，最近生意忙吧？有需要随时喊我。",
            @"老板，好货到了我先给您想着，不打扰啦。"]
    };
}

+ (NSArray *)templatesForState:(WXRepState)s {
    NSString *key = [self stateKey:s];
    NSDictionary *t = [self readOwnStore][@"templates"];
    NSArray *custom = [t isKindOfClass:[NSDictionary class]] ? t[key] : nil;
    if ([custom isKindOfClass:[NSArray class]] && custom.count) return custom;
    return [self defaultTemplates][key] ?: @[];
}

+ (void)setTemplates:(NSArray *)t forState:(WXRepState)s {
    if (![t isKindOfClass:[NSArray class]]) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *all = [d[@"templates"] isKindOfClass:[NSDictionary class]]
                                 ? [d[@"templates"] mutableCopy] : [[self defaultTemplates] mutableCopy];
        all[[self stateKey:s]] = t;
        d[@"templates"] = all;
        [self writeOwnStore:d];
    }
}

#pragma mark - v1.4.0 话术情形（8 类，独立存储）

+ (NSString *)sceneTitle:(WXRepScene)scene {
    switch (scene) {
        case WXRepSceneJustBought:      return @"刚进货期";
        case WXRepSceneObserving:       return @"观察中";
        case WXRepSceneNewVisitPending: return @"新客待回访";
        case WXRepSceneActive:          return @"活跃";
        case WXRepSceneNear:            return @"临近";
        case WXRepSceneDue:             return @"该跟进";
        case WXRepSceneSleeping:        return @"沉睡";
        case WXRepSceneNewVisit:        return @"新客回访";
    }
    return @"";
}
+ (NSString *)sceneKeyStr:(WXRepScene)scene { return [NSString stringWithFormat:@"sc%ld", (long)scene]; }
+ (NSArray<NSNumber *> *)allScenes {
    return @[@(WXRepSceneDue), @(WXRepSceneNear), @(WXRepSceneSleeping), @(WXRepSceneNewVisit),
             @(WXRepSceneJustBought), @(WXRepSceneNewVisitPending), @(WXRepSceneObserving), @(WXRepSceneActive)];
}

/// 8 类默认话术。刚进货期=售后关怀（解决截图「刚下单显示不用急着补」）；
/// 其余沿用原五状态默认话术的口吻，用户编辑过的旧话术按映射自动带过来。
+ (NSArray *)defaultTemplatesForScene:(WXRepScene)scene {
    NSString *key = [self sceneKeyStr:scene];
    NSDictionary *d = @{
        [self sceneKeyStr:WXRepSceneJustBought]: @[
            @"哥，料子刚到手这两天用着顺吧？有问题随时找我，不着急谈补货。",
            @"姐，前两天那批货上手还顺不？有哪儿不合适您直说，我给您处理。",
            @"老板，刚发的货收到了吧？先安心用，用完这阵我再给您报新花色。"],
        [self sceneKeyStr:WXRepSceneObserving]: @[
            @"哥，最近店里上新了几款，先给您报个价，您有印象就行。",
            @"姐，好货到了先想着您，最近忙不忙？有需要言语一声。",
            @"老板，给您留了两个新花色，方便的时候我发图给您看看。"],
        [self sceneKeyStr:WXRepSceneNewVisitPending]: @[
            @"哥，上次那批料子用着怎么样？有问题随时找我。",
            @"姐，前两天那批货上手还顺吧？用着好下次照这个给您配。",
            @"老板，刚拿的货裁起来顺手不？有需要我这边随时在。"],
    };
    if (d[key]) return d[key];
    // 其余 5 类复用原状态默认话术，保持口吻一致、旧数据兼容
    WXRepState st = WXRepStateActive;
    if (scene == WXRepSceneNear) st = WXRepStateNear;
    else if (scene == WXRepSceneDue) st = WXRepStateDue;
    else if (scene == WXRepSceneSleeping) st = WXRepStateSleeping;
    else if (scene == WXRepSceneNewVisit) st = WXRepStateNewVisit;
    return [self defaultTemplates][[self stateKey:st]] ?: @[];
}

+ (NSArray *)templatesForScene:(WXRepScene)scene {
    NSString *key = [self sceneKeyStr:scene];
    NSDictionary *all = [self readOwnStore][@"sceneTemplates"];
    NSArray *custom = [all isKindOfClass:[NSDictionary class]] ? all[key] : nil;
    if ([custom isKindOfClass:[NSArray class]] && custom.count) return custom;
    return [self defaultTemplatesForScene:scene];
}

+ (void)setTemplates:(NSArray *)t forScene:(WXRepScene)scene {
    if (![t isKindOfClass:[NSArray class]]) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *all = [d[@"sceneTemplates"] isKindOfClass:[NSDictionary class]]
                                 ? [d[@"sceneTemplates"] mutableCopy] : [NSMutableDictionary dictionary];
        all[[self sceneKeyStr:scene]] = t;
        d[@"sceneTemplates"] = all;
        [self writeOwnStore:d];
    }
}

static NSString *WXRepFriendlySalutation(NSString *rawName) {
    NSString *s = [rawName isKindOfClass:[NSString class]] ? rawName : @"";
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) return @"老板";
    // 去掉连续 7 位及以上数字（手机号/固话/编号），避免把备注里的电话直接念出来
    NSRegularExpression *phoneRe = [NSRegularExpression regularExpressionWithPattern:@"(?:\\+?86[-\\s]?)?\\d{7,}"
                                                                           options:0 error:nil];
    if (phoneRe) {
        s = [phoneRe stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@" "];
    }
    s = [s stringByReplacingOccurrencesOfString:@"®" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"™" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"©" withString:@" "];
    NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@" ·•/|-—_()（）[]【】"];
    NSArray<NSString *> *parts = [s componentsSeparatedByCharactersInSet:seps];
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    for (NSString *part in parts) {
        NSString *t = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [clean addObject:t];
    }
    if (!clean.count) return @"老板";
    NSArray<NSString *> *bizWords = @[@"纺织", @"布业", @"布行", @"面料", @"辅料", @"面辅料", @"辅料行",
                                      @"布料", @"丝绸", @"针织", @"毛纺", @"家纺", @"服饰", @"服装",
                                      @"公司", @"商行", @"贸易", @"档口", @"客户", @"工厂", @"制衣", @"印花", @"柯桥"];
    NSMutableArray<NSString *> *personCandidates = [NSMutableArray array];
    for (NSString *part in clean) {
        BOOL looksLikeBiz = NO;
        for (NSString *kw in bizWords) {
            if ([part containsString:kw]) { looksLikeBiz = YES; break; }
        }
        if (!looksLikeBiz) [personCandidates addObject:part];
    }
    if (personCandidates.count) return personCandidates.lastObject;
    return @"老板";
}

/// 变量化：只替换账户级稳定变量，值全部来自传入的客户对象（只读主数据）
+ (NSString *)renderTemplate:(NSString *)tpl forCustomer:(WXRepCustomer *)c {
    if (![tpl isKindOfClass:[NSString class]]) return @"";
    NSString *name = WXRepFriendlySalutation(c.name);
    NSString *days = [NSString stringWithFormat:@"%ld", (long)c.daysSince];
    NSString *meters = [NSString stringWithFormat:@"%ld", (long)c.meters];
    NSString *cycle = c.cycleTrusted
                    ? [NSString stringWithFormat:@"%.0f", c.avgCycleDays] : @"还不稳定";
    NSString *s = tpl;
    s = [s stringByReplacingOccurrencesOfString:@"{称呼}" withString:name];
    s = [s stringByReplacingOccurrencesOfString:@"{距上次}" withString:days];
    s = [s stringByReplacingOccurrencesOfString:@"{累计}" withString:meters];
    s = [s stringByReplacingOccurrencesOfString:@"{周期}" withString:cycle];
    return s;
}

#pragma mark 使用次数（只影响排行显示，不进任何判定）
static NSString *WXRepUsageKey(WXRepScene scene, NSString *text) {
    return [NSString stringWithFormat:@"%@|%@", [WXRepCommon sceneKeyStr:scene], text ?: @""];
}
+ (NSUInteger)useCountForScene:(WXRepScene)scene text:(NSString *)text {
    NSDictionary *u = [self readOwnStore][@"scriptUsage"];
    id v = [u isKindOfClass:[NSDictionary class]] ? u[WXRepUsageKey(scene, text)] : nil;
    return [v isKindOfClass:[NSNumber class]] ? [v unsignedIntegerValue] : 0;
}
+ (void)bumpUseCountForScene:(WXRepScene)scene text:(NSString *)text {
    if (!text.length) return;
    @synchronized ([WXRepCommon class]) {
        NSMutableDictionary *d = [self readOwnStore];
        NSMutableDictionary *u = [d[@"scriptUsage"] isKindOfClass:[NSDictionary class]]
                               ? [d[@"scriptUsage"] mutableCopy] : [NSMutableDictionary dictionary];
        NSString *k = WXRepUsageKey(scene, text);
        NSUInteger n = [u[k] isKindOfClass:[NSNumber class]] ? [u[k] unsignedIntegerValue] : 0;
        u[k] = @(n + 1);
        d[@"scriptUsage"] = u;
        [self writeOwnStore:d];
    }
}

/// AI 采用进库：同情形同内容去重，返回 YES 表示新存入
+ (BOOL)adoptText:(NSString *)text forScene:(WXRepScene)scene {
    NSString *v = [text stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!v.length) return NO;
    @synchronized ([WXRepCommon class]) {
        NSMutableArray *m = [[self templatesForScene:scene] mutableCopy];
        for (NSString *existing in m) {
            if ([existing isEqualToString:v]) return NO;   // 去重
        }
        [m addObject:v];
        [self setTemplates:m forScene:scene];
        return YES;
    }
}

@end
