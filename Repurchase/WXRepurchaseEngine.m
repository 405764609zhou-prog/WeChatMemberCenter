//
//  WXRepurchaseEngine.m
//  WeChatRepurchase
//
//  【v1.1.0 判断逻辑，全部规则写在这里，不再散落到界面层】
//
//  1) 采购日：同一自然日的多笔流水合并为「一次采购」。当日净增量 <= 0 视为
//     退货/纠错/纯扣分，不算采购日。这样「昨天加了两次」「一天记两笔」不会
//     把周期算成 1 天（v1.0.x 误判「昨天订货今天就跟进」的根因）。
//  2) 有效间隔：相邻采购日相差 >= 3 天（补记保护）、<= 180 天（异常样本剔除）。
//  3) 可信周期：最近 5 个有效间隔取中位数；不足 2 个或周期低于下限 → 不可信，客户归
//     「观察中」，绝不自动提醒。支持按客户手动指定周期。
//  4) 刚成交免打扰：距上次采购 < graceDays(默认 3) 一律不提醒，优先级最高。
//  5) 提前提醒：临近线 = max(免打扰期, 周期 − 提前量)。提前量同时受
//     cycle/2 约束，因此永远不会越过免打扰期。
//  6) 新客（只有 1 个采购日）：满 newVisitDays(默认 3) 做售后回访。
//  7) 静音 / 近 3 天已跟进：排除；新客在这次采购后只提醒回访一次。
//
//  每个客户都产出 basis（判定依据）文本，设置页「算法自检」可逐条核对，
//  不需要靠真机反复试来验证逻辑。
//

#import "WXRepurchaseEngine.h"
#import "WXRepContactName.h"
#include <math.h>

// 内部方法前置声明：Clang 在 @implementation 内调用后面定义的方法会警告，
// Theos 开 -Werror 会把警告变成编译错误。
@interface WXRepurchaseEngine ()
+ (WXRepSnapshot *)buildSnapshot;
+ (double)urgencyForCustomer:(WXRepCustomer *)c;
+ (NSInteger)countObservingInAll:(NSArray *)all;
@end

@interface WXRepSnapshot ()
@property (nonatomic, copy) NSDictionary<NSString *, WXRepCustomer *> *byWxid;
@end

@implementation WXRepSnapshot
@end

static WXRepSnapshot *sSnap = nil;
static NSUInteger sSnapMainVer = 0;
static NSUInteger sSnapOwnVer = 0;
static NSString *sSnapDay = nil;
static BOOL sSnapNamesHydrated = NO;

@implementation WXRepurchaseEngine

#pragma mark - 采购日（按自然日合并，这是全部判断的基础）

/// 返回降序的 yyyyMMdd 数组；同一天多笔只算一次，当日净增 <= 0 剔除
+ (NSArray<NSString *> *)purchaseDayKeysFromRecords:(NSArray *)records {
    if (![records isKindOfClass:[NSArray class]]) return @[];
    NSMutableDictionary<NSString *, NSNumber *> *daily = [NSMutableDictionary dictionary];
    for (id r in records) {
        if (![r isKindOfClass:[NSDictionary class]] || [r[@"reversed"] boolValue]) continue;
        NSDate *d = nil;
        id stampValue = r[@"stamp"];
        if ([stampValue isKindOfClass:[NSNumber class]]) {
            double ts = [stampValue doubleValue];
            if (isfinite(ts) && ts > 0) d = [NSDate dateWithTimeIntervalSince1970:ts];
        }
        if (!d) d = [WXRepCommon parseDate:r[@"date"]];
        if (!d) continue;
        NSString *k = [WXRepCommon dayKey:d];
        // 只有确实没有 meters 字段的旧流水才回退到积分；明确为 0 的奖励积分不算采购。
        id meterValue = r[@"meters"];
        NSInteger purchaseMeters = [meterValue respondsToSelector:@selector(integerValue)]
            ? [meterValue integerValue] : [r[@"delta"] integerValue];
        daily[k] = @([daily[k] integerValue] + purchaseMeters);
    }
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *k in daily.allKeys) {
        // 同一天净拿货米数为正才是采购，积分奖励与兑换不改变采购周期。
        NSInteger net = [daily[k] integerValue];
        if (net > 0) [keys addObject:k];
    }
    [keys sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [b compare:a];   // 降序：最新在前
    }];
    return keys;
}

/// 有效间隔（天）：3 <= gap <= 180，剔除补记与异常样本
+ (NSArray<NSNumber *> *)validGapsFromDayKeys:(NSArray<NSString *> *)keys {
    NSMutableArray<NSNumber *> *out = [NSMutableArray array];
    for (NSInteger i = 0; i + 1 < (NSInteger)keys.count; i++) {
        NSDate *older = [WXRepCommon dateFromDayKey:keys[i + 1]];
        NSDate *newer = [WXRepCommon dateFromDayKey:keys[i]];
        NSInteger g = [WXRepCommon calendarDaysFrom:older to:newer];
        if (g >= 3 && g <= 180) [out addObject:@(g)];
        if (out.count == 5) break;
    }
    return out;
}

/// 可信周期：中位数抗异常值；无有效间隔或过短 → 0（不可信）
+ (double)trustedCycleFromGaps:(NSArray<NSNumber *> *)gaps minCycle:(NSInteger)minCycle {
    if (gaps.count < 2) return 0;
    NSArray *sorted = [gaps sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [a compare:b];
    }];
    double med;
    NSUInteger n = sorted.count;
    if (n % 2 == 1) {
        med = [sorted[n / 2] doubleValue];
    } else {
        med = ([sorted[n / 2 - 1] doubleValue] + [sorted[n / 2] doubleValue]) / 2.0;
    }
    if (med < (double)minCycle) return 0;      // 周期过短基本是补记噪声，不做自动提醒
    return MIN(180.0, med);
}

#pragma mark - 显示名

+ (NSString *)displayNameForWxid:(NSString *)wxid bucket:(NSDictionary *)b {
    NSString *alias = b[@"alias"];
    if ([alias isKindOfClass:[NSString class]] && alias.length) return alias;
    NSString *custom = [WXRepCommon customNameForWxid:wxid];
    if (custom.length) return custom;

    // 主数据 alias 默认为空（记账时不写名字，主插件显示时才去通讯录取）。
    // 这里只读微信通讯录取备注/昵称，让老板认得出是谁；取不到再回退 wxid。
    NSString *contactName = [WXRepContactName nameForWxid:wxid];
    if (contactName.length) return contactName;

    if ([wxid hasPrefix:@"__"]) return [@"未识别客户 " stringByAppendingString:wxid];
    if (wxid.length <= 8) return wxid;
    return [wxid substringFromIndex:wxid.length - 8];
}

#pragma mark - 快照（一次算完，界面共用）

+ (void)invalidate {
    @synchronized ([WXRepurchaseEngine class]) {
        sSnap = nil;
        sSnapNamesHydrated = NO;
    }
}

+ (WXRepSnapshot *)snapshot {
    @synchronized ([WXRepurchaseEngine class]) {
        NSUInteger mv = [WXRepCommon mainDataVersion];
        NSUInteger ov = [WXRepCommon ownDataVersion];
        NSString *day = [WXRepCommon todayKey];
        BOOL isMain = [NSThread isMainThread];
        BOOL fresh = sSnap && sSnapMainVer == mv && sSnapOwnVer == ov && [sSnapDay isEqualToString:day]
                     && (!isMain || sSnapNamesHydrated);
        if (fresh) return sSnap;
        WXRepSnapshot *s = [self buildSnapshot];
        sSnap = s;
        sSnapMainVer = mv;
        sSnapOwnVer = ov;
        sSnapDay = day;
        sSnapNamesHydrated = isMain;
        return s;
    }
}

+ (NSInteger)countObservingInAll:(NSArray *)all {
    NSInteger n = 0;
    for (WXRepCustomer *c in all) if (c.state == WXRepStateActive && !c.cycleTrusted) n++;
    return n;
}

+ (double)urgencyForCustomer:(WXRepCustomer *)c {
    double base = 0;
    switch (c.state) {
        case WXRepStateDue:      base = 4000; break;
        case WXRepStateNear:     base = 3000; break;
        case WXRepStateNewVisit: base = 2000; break;
        case WXRepStateSleeping: base = 1000; break;
        case WXRepStateActive:   base = 0;    break;
    }
    if (c.state == WXRepStateNewVisit) return base - MIN(200.0, (double)c.daysSince);
    if (!c.cycleTrusted) return base + MIN(200.0, (double)c.daysSince);
    double relativeAge = (double)c.daysSince / c.avgCycleDays;
    if (c.state == WXRepStateSleeping) return base - MIN(200.0, relativeAge * 10.0);
    return base + MIN(200.0, relativeAge * 10.0);
}

+ (WXRepSnapshot *)buildSnapshot {
    WXRepSnapshot *snap = [WXRepSnapshot new];
    NSDictionary *db = [WXRepCommon readMainDatabase];
    NSDate *now = [NSDate date];
    NSDictionary *settings = [WXRepCommon readOwnStore];
    id savedFollowed = settings[@"followed"];
    NSDictionary *followed = [savedFollowed isKindOfClass:[NSDictionary class]] ? savedFollowed : @{};
    id savedSchedule = settings[@"nextFollowUp"];
    NSDictionary *schedules = [savedSchedule isKindOfClass:[NSDictionary class]] ? savedSchedule : @{};
    id savedOverrides = settings[@"overrides"];
    NSDictionary *overrides = [savedOverrides isKindOfClass:[NSDictionary class]] ? savedOverrides : @{};
    NSString *todayKey = [WXRepCommon todayKey];
    NSDate *todayDate = [WXRepCommon dateFromDayKey:todayKey];

    NSInteger advance = [WXRepCommon advanceDays];
    NSInteger visit   = [WXRepCommon newVisitDays];
    double    sleepM  = [WXRepCommon sleepMultiplier];
    NSInteger grace       = [WXRepCommon graceDays];
    NSInteger minCyc      = [WXRepCommon minCycleDays];
    NSInteger newSecond   = [WXRepCommon newSecondOrderDays];
    NSInteger newSleep    = MAX(newSecond + 5, [WXRepCommon newSleepDays]);
    NSInteger coolNormal  = [WXRepCommon followCooldownDays];
    NSInteger coolSleep   = [WXRepCommon sleepCooldownDays];
    NSInteger redeemHint  = [WXRepCommon redeemHintPoints];

    NSArray<NSDictionary *> *levels = [WXRepCommon readMemberLevels] ?: @[
        @{@"name": @"普通会员", @"min": @0},
        @{@"name": @"银牌会员", @"min": @500},
        @{@"name": @"金牌会员", @"min": @2000},
        @{@"name": @"钻石会员", @"min": @5000},
        @{@"name": @"至尊VIP",  @"min": @10000}
    ];
    levels = [levels sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [@([a[@"min"] integerValue]) compare:@([b[@"min"] integerValue])];
    }];

    NSMutableArray<WXRepCustomer *> *all = [NSMutableArray array];
    NSMutableDictionary<NSString *, WXRepCustomer *> *byWxid = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *recentlyHandled = [NSMutableSet set];

    for (NSString *wxid in db.allKeys) {
        @autoreleasepool {
            id raw = db[wxid];
            if (![raw isKindOfClass:[NSDictionary class]] || wxid.length == 0) continue;
            NSDictionary *b = raw;

            WXRepCustomer *c = [WXRepCustomer new];
            c.wxid = wxid;
            c.name = [self displayNameForWxid:wxid bucket:b];
            c.points = [b[@"points"] integerValue];
            c.meters = [b[@"meters"] integerValue];
            c.records = [b[@"records"] isKindOfClass:[NSArray class]] ? b[@"records"] : @[];
            c.redeemReady = (redeemHint > 0 && c.points >= redeemHint);
            // 计算当前等级与临门一脚冲级提醒（差额 ≤ 300 米 或 距下级进度 ≥ 80%）
            NSDictionary *curLv = levels.firstObject;
            NSDictionary *nextLv = nil;
            for (NSDictionary *lv in levels) {
                if (c.meters >= [lv[@"min"] integerValue]) curLv = lv;
                else { nextLv = lv; break; }
            }
            c.currentLevelName = [curLv[@"name"] isKindOfClass:[NSString class]] ? curLv[@"name"] : @"普通会员";
            if (nextLv) {
                NSInteger curMin = [curLv[@"min"] integerValue];
                NSInteger nextMin = [nextLv[@"min"] integerValue];
                NSInteger gap = MAX(0, nextMin - c.meters);
                double span = (double)MAX(1, nextMin - curMin);
                double prog = (double)(c.meters - curMin) / span;
                if (gap > 0 && (gap <= 300 || prog >= 0.80)) {
                    c.nearUpgradeGap = gap;
                    c.nearUpgradeTarget = [nextLv[@"name"] isKindOfClass:[NSString class]] ? nextLv[@"name"] : @"";
                    NSString *ub = [nextLv[@"upgradeBenefit"] isKindOfClass:[NSString class]] ? nextLv[@"upgradeBenefit"] : @"";
                    if (!ub.length && [nextLv[@"benefit"] isKindOfClass:[NSString class]]) ub = nextLv[@"benefit"];
                    c.nearUpgradeBenefit = ub;
                }
            }

            NSArray<NSString *> *keys = [self purchaseDayKeysFromRecords:c.records];
            NSArray<NSNumber *> *gaps = [self validGapsFromDayKeys:keys];
            c.purchaseCount = (NSInteger)keys.count;
            c.lastPurchase = keys.firstObject ? [WXRepCommon dateFromDayKey:keys.firstObject] : nil;
            c.daysSince = [WXRepCommon calendarDaysFrom:c.lastPurchase to:now];

            // 最近 4 个采购日（MM-dd），用于界面与自检
            NSMutableArray *shorts = [NSMutableArray array];
            NSInteger lim = MIN(4, (NSInteger)keys.count);
            for (NSInteger i = 0; i < lim; i++) {
                [shorts addObject:[WXRepCommon shortDate:[WXRepCommon dateFromDayKey:keys[i]]]];
            }
            c.dayKeys = [shorts componentsJoinedByString:@" / "];
            NSMutableArray *gapTexts = [NSMutableArray array];
            for (NSNumber *g in gaps) [gapTexts addObject:[NSString stringWithFormat:@"%ld", (long)g.integerValue]];
            c.gaps = gapTexts.count ? [gapTexts componentsJoinedByString:@" / "] : @"无";

            NSDictionary *overrideDict = [overrides[wxid] isKindOfClass:[NSDictionary class]] ? overrides[wxid] : nil;
            double trusted = [self trustedCycleFromGaps:gaps minCycle:minCyc];
            double manual  = [overrideDict[@"cycle"] isKindOfClass:[NSNumber class]] ? [overrideDict[@"cycle"] doubleValue] : 0;
            double cycle   = manual > 0 ? MIN(180.0, manual) : trusted;
            c.avgCycleDays = cycle;
            c.cycleTrusted = (cycle > 0);
            c.predictedDate = (cycle > 0 && c.lastPurchase)
                            ? [[WXRepCommon businessCalendar] dateByAddingUnit:NSCalendarUnitDay
                                        value:(NSInteger)(cycle + 0.5) toDate:c.lastPurchase options:0] : nil;

            // ---- 状态判定：按优先级逐层排除，任何一层命中都不再提醒 ----
            NSMutableArray *why = [NSMutableArray array];
            [why addObject:[NSString stringWithFormat:@"采购日 %@（%ld 天）",
                            c.dayKeys.length ? c.dayKeys : @"无", (long)c.purchaseCount]];
            [why addObject:[NSString stringWithFormat:@"有效间隔 %@ 天", c.gaps]];

            c.state = WXRepStateActive;
            NSString *verdict = @"";

            NSInteger muteLeft = 0;
            NSString *muteUntil = [overrideDict[@"muteUntil"] isKindOfClass:[NSString class]] ? overrideDict[@"muteUntil"] : nil;
            if (muteUntil.length > 0) {
                if ([muteUntil isEqualToString:@"forever"]) {
                    muteLeft = -1;
                } else if ([muteUntil compare:todayKey] == NSOrderedDescending && todayDate) {
                    NSDate *untilDate = [WXRepCommon dateFromDayKey:muteUntil];
                    if (untilDate) muteLeft = [WXRepCommon calendarDaysFrom:todayDate to:untilDate];
                }
            }
            if (muteLeft != 0) {
                verdict = muteLeft < 0 ? @"手动设为永不提醒 → 不提醒"
                                       : [NSString stringWithFormat:@"手动延后中（还剩 %ld 天）→ 不提醒", (long)muteLeft];
            } else if (c.purchaseCount == 0) {
                verdict = @"没有有效采购记录 → 不提醒";
            } else if (c.daysSince < grace) {
                verdict = [NSString stringWithFormat:@"刚进货 %ld 天 < 免打扰 %ld 天 → 不提醒",
                           (long)c.daysSince, (long)grace];
            } else if (c.purchaseCount == 1) {
                [why addObject:[NSString stringWithFormat:@"新客：只有 1 个采购日（%ld 天回访 · %ld 天促二单 · %ld 天沉睡）",
                                (long)visit, (long)newSecond, (long)newSleep]];
                if (c.daysSince >= newSleep) {
                    c.state = WXRepStateSleeping;
                    verdict = [NSString stringWithFormat:@"新客首单后已 %ld 天未复购（≥ %ld 天）→ 沉睡唤醒", (long)c.daysSince, (long)newSleep];
                } else if (c.daysSince >= newSecond) {
                    c.state = WXRepStateDue;
                    verdict = [NSString stringWithFormat:@"新客首单后已 %ld 天未复购（≥ %ld 天）→ 促二单跟进", (long)c.daysSince, (long)newSecond];
                } else if (c.daysSince >= visit) {
                    c.state = WXRepStateNewVisit;
                    verdict = [NSString stringWithFormat:@"距首单 %ld 天 ≥ 回访 %ld 天 → 新客回访",
                               (long)c.daysSince, (long)visit];
                } else {
                    verdict = [NSString stringWithFormat:@"距首单 %ld 天 < 回访 %ld 天 → 不提醒",
                               (long)c.daysSince, (long)visit];
                }
            } else if (!c.cycleTrusted) {
                double singleGap = (gaps.count == 1) ? MIN(180.0, [gaps.firstObject doubleValue]) : 0;
                if (singleGap >= (double)minCyc) {
                    double effAdvance = MIN((double)advance, MAX(1.0, singleGap / 2.0));
                    double nearStart = MAX((double)grace, singleGap - effAdvance);
                    double sleepAt = MAX(singleGap * sleepM, singleGap + 10.0);
                    [why addObject:[NSString stringWithFormat:@"周期尚未稳定（仅 1 个有效间隔 %.0f 天 · 提前 %.0f 天 · 临近线第 %.0f 天）",
                                    singleGap, effAdvance, nearStart]];
                    if ((double)c.daysSince < nearStart) {
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 < 临近线 %.0f 天）→ 不打扰",
                                   (long)c.daysSince, nearStart];
                    } else if ((double)c.daysSince < singleGap) {
                        c.state = WXRepStateNear;
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 ≥ %.0f 天）→ 临近参考，可轻轻铺垫",
                                   (long)c.daysSince, nearStart];
                    } else if ((double)c.daysSince < sleepAt) {
                        c.state = WXRepStateDue;
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 ≥ 参考间隔 %.0f 天）→ 该跟进",
                                   (long)c.daysSince, singleGap];
                    } else {
                        c.state = WXRepStateSleeping;
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 ≥ 沉睡参考线 %.0f 天）→ 沉睡",
                                   (long)c.daysSince, sleepAt];
                    }
                } else {
                    // 连日打样+大货等无有效间隔场景：按常规 15 天复购周期兜底，不再误判为 11 天沉睡
                    double fallbackWindow = MAX(15.0, (double)MAX(grace, MAX(visit, minCyc)));
                    double fallbackNear = MAX((double)grace, fallbackWindow - MIN((double)advance, fallbackWindow / 2.0));
                    double fallbackSleep = MAX(fallbackWindow * sleepM, fallbackWindow + 10.0);
                    [why addObject:[NSString stringWithFormat:@"周期未固定（有效间隔不足 · 按常规 %.0f 天周期兜底，%.0f 天沉睡）",
                                    fallbackWindow, fallbackSleep]];
                    if ((double)c.daysSince < fallbackNear) {
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 < 临近线 %.0f 天）→ 不提醒",
                                   (long)c.daysSince, fallbackNear];
                    } else if ((double)c.daysSince < fallbackWindow) {
                        c.state = WXRepStateNear;
                        verdict = [NSString stringWithFormat:@"周期观察中（距上次 %ld 天 ≥ 临近线 %.0f 天）→ 临近铺垫",
                                   (long)c.daysSince, fallbackNear];
                    } else if ((double)c.daysSince < fallbackSleep) {
                        c.state = WXRepStateDue;
                        verdict = [NSString stringWithFormat:@"周期未固定但已满 %.0f 天未补货（距上次 %ld 天）→ 该跟进",
                                   fallbackWindow, (long)c.daysSince];
                    } else {
                        c.state = WXRepStateSleeping;
                        verdict = [NSString stringWithFormat:@"周期未固定且超 %.0f 天未补货（距上次 %ld 天）→ 沉睡",
                                   fallbackSleep, (long)c.daysSince];
                    }
                }
            } else {
                double effAdvance = MIN((double)advance, MAX(1.0, cycle / 2.0));
                double nearStart = MAX((double)grace, cycle - effAdvance);
                double sleepAt   = MAX(cycle * sleepM, cycle + 10.0);
                [why addObject:[NSString stringWithFormat:@"%@周期 %.0f 天 · 提前 %.0f 天 · 临近线第 %.0f 天 · 沉睡第 %.0f 天",
                                manual > 0 ? @"手动" : @"可信", cycle, effAdvance, nearStart, sleepAt]];
                if ((double)c.daysSince < nearStart) {
                    verdict = [NSString stringWithFormat:@"距上次 %ld 天 < 临近线 %.0f 天 → 不打扰",
                               (long)c.daysSince, nearStart];
                } else if ((double)c.daysSince < cycle) {
                    c.state = WXRepStateNear;
                    verdict = [NSString stringWithFormat:@"距上次 %ld 天 ≥ %.0f 天 → 临近，可轻轻铺垫",
                               (long)c.daysSince, nearStart];
                } else if ((double)c.daysSince < sleepAt) {
                    c.state = WXRepStateDue;
                    verdict = [NSString stringWithFormat:@"距上次 %ld 天 ≥ 周期 %.0f 天 → 该跟进",
                               (long)c.daysSince, cycle];
                } else {
                    c.state = WXRepStateSleeping;
                    verdict = [NSString stringWithFormat:@"距上次 %ld 天 ≥ 沉睡线 %.0f 天 → 沉睡",
                               (long)c.daysSince, sleepAt];
                }
            }

            NSString *followDay = followed[wxid];
            NSDate *lastFollowed = [WXRepCommon dateFromDayKey:followDay];
            NSString *scheduled = schedules[wxid];
            NSDate *scheduledDate = [WXRepCommon dateFromDayKey:scheduled];
            NSString *lastPurchaseKey = c.lastPurchase ? [WXRepCommon dayKey:c.lastPurchase] : nil;
            // 客户若在预约后又产生了新采购（采购日晚于预约日，或在最近一次跟进后又下单且在免打扰期），旧预约自动失效
            BOOL supersededByPurchase = scheduledDate && lastPurchaseKey.length > 0 && scheduled.length > 0 &&
                ([lastPurchaseKey compare:scheduled] == NSOrderedDescending ||
                 (followDay.length > 0 && [lastPurchaseKey compare:followDay] == NSOrderedDescending && c.daysSince < grace));
            BOOL alreadyHandled = scheduledDate && lastFollowed &&
                [scheduledDate compare:lastFollowed] != NSOrderedDescending;
            c.scheduledFollowUp = (supersededByPurchase || alreadyHandled) ? nil : scheduledDate;
            BOOL dueAsScheduled = c.scheduledFollowUp && muteLeft == 0 &&
                [c.scheduledFollowUp compare:now] != NSOrderedDescending;
            if (dueAsScheduled) {
                c.state = WXRepStateDue;
                verdict = [NSString stringWithFormat:@"已到你安排的跟进日 · %@", [WXRepCommon shortDate:c.scheduledFollowUp]];
            } else if (c.scheduledFollowUp) {
                [recentlyHandled addObject:wxid];
                [why addObject:[NSString stringWithFormat:@"已安排 %@ 跟进", [WXRepCommon shortDate:c.scheduledFollowUp]]];
            } else if (supersededByPurchase) {
                [why addObject:@"客户已重新下单，旧预约自动作废"];
            }
            [why addObject:verdict];
            if (!dueAsScheduled && lastFollowed && c.state != WXRepStateActive) {
                NSInteger sinceFollowed = [WXRepCommon calendarDaysFrom:lastFollowed to:now];
                BOOL newCustomerAlreadyVisited = c.state == WXRepStateNewVisit && lastPurchaseKey.length > 0 && followDay.length > 0
                    && [followDay compare:lastPurchaseKey] != NSOrderedAscending;
                NSInteger cooldownDays = (c.state == WXRepStateSleeping) ? coolSleep : coolNormal;
                if (newCustomerAlreadyVisited || sinceFollowed < cooldownDays) {
                    [recentlyHandled addObject:wxid];
                    [why addObject:newCustomerAlreadyVisited
                        ? [NSString stringWithFormat:@"本次拿货后已回访（满 %ld 天未复购将再次提醒）", (long)newSecond]
                        : [NSString stringWithFormat:@"近 %ld 天内已跟进，暂缓提醒", (long)cooldownDays]];
                }
            }
            c.basis = [why componentsJoinedByString:@"\n"];
            c.reason = dueAsScheduled ? @"已到你约定的跟进日期，可以按上次沟通内容联系客户。"
                                      : [self reasonForCustomer:c];
            c.urgency = [self urgencyForCustomer:c];
            [all addObject:c];
            byWxid[wxid] = c;
        }
    }

    [all sortUsingComparator:^NSComparisonResult(WXRepCustomer *a, WXRepCustomer *b) {
        if (a.meters != b.meters) return a.meters > b.meters ? NSOrderedAscending : NSOrderedDescending;
        return [a.wxid compare:b.wxid];
    }];

    // v1.2.0 价值分层：累计米数相对排名（前 30% 高价值 / 中 40% / 后 30% 潜力）。
    // 只写显示字段 valueTier，绝不参与 state / cycle / today 的任何判断。
    NSInteger total = (NSInteger)all.count;
    for (NSInteger i = 0; i < total; i++) {
        WXRepCustomer *c = all[(NSUInteger)i];
        double ratio = total > 0 ? (double)i / (double)total : 1.0;
        c.valueTier = ratio < 0.30 ? @"高价值" : (ratio < 0.70 ? @"中价值" : @"潜力");
    }

    NSMutableArray<WXRepCustomer *> *today = [NSMutableArray array];
    NSInteger sleeping = 0;
    for (WXRepCustomer *c in all) {
        if (c.state == WXRepStateSleeping) sleeping++;
        if (c.state == WXRepStateActive) continue;
        if ([recentlyHandled containsObject:c.wxid]) continue;
        [today addObject:c];
    }
    [today sortUsingComparator:^NSComparisonResult(WXRepCustomer *a, WXRepCustomer *b) {
        if (a.scheduledFollowUp && b.scheduledFollowUp) {
            NSComparisonResult appointment = [a.scheduledFollowUp compare:b.scheduledFollowUp];
            if (appointment != NSOrderedSame) return appointment;
        } else if (a.scheduledFollowUp || b.scheduledFollowUp) {
            return a.scheduledFollowUp ? NSOrderedAscending : NSOrderedDescending;
        }
        if (a.urgency != b.urgency) return a.urgency > b.urgency ? NSOrderedAscending : NSOrderedDescending;
        if (a.meters != b.meters) return a.meters > b.meters ? NSOrderedAscending : NSOrderedDescending;
        return [a.wxid compare:b.wxid];
    }];

    NSInteger monthFollowed = 0;
    NSString *monthPrefix = [[WXRepCommon todayKey] substringToIndex:6];
    for (NSDictionary *h in [WXRepCommon followHistory]) {
        NSString *day = h[@"day"];
        if ([day isKindOfClass:[NSString class]] && [day hasPrefix:monthPrefix]) monthFollowed++;
    }

    snap.all = all;
    snap.byWxid = byWxid;
    snap.today = today;
    snap.board = @{ @"total": @(all.count),
                    @"today": @(today.count),
                    @"monthFollowed": @(monthFollowed),
                    @"sleeping": @(sleeping),
                    @"observing": @([self countObservingInAll:all]) };
    return snap;
}

#pragma mark - 兼容接口

+ (NSArray<WXRepCustomer *> *)allCustomers   { return [self snapshot].all; }
+ (WXRepCustomer *)customerForWxid:(NSString *)wxid {
    return wxid.length ? [self snapshot].byWxid[wxid] : nil;
}
+ (NSArray<WXRepCustomer *> *)todayList      { return [self snapshot].today; }
+ (NSDictionary *)dashboardNumbers           { return [self snapshot].board; }

#pragma mark - 打法建议

+ (NSString *)reasonForCustomer:(WXRepCustomer *)c {
    switch (c.state) {
        case WXRepStateActive:
            if (!c.cycleTrusted) {
                return @"先核对拿货记录。有效间隔达到两次后，会用最近的进货节奏安排跟进。也可按实际情况手动填写周期。";
            }
            return @"当前没有到期的复购动作。可在客户卡里查看免打扰、延后或跟进记录。";

        case WXRepStateNear: {
            if (!c.cycleTrusted) {
                return [NSString stringWithFormat:
                        @"%@已有 %ld 次采购记录（周期尚未固定），距上次进货已 %ld 天。可以先轻描淡写问一句库存或用料进度，不急着报价催单。",
                        c.name, (long)c.purchaseCount, (long)c.daysSince];
            }
            NSInteger left = (NSInteger)(c.avgCycleDays - c.daysSince);
            if (left < 0) left = 0;
            return [NSString stringWithFormat:
                    @"%@大约每 %.0f 天进一次货，这次已经 %ld 天，预计还有 %ld 天到点。现在是提前铺垫期：轻描淡写提一句新货、问一句库存，别急着报价催单。",
                    c.name, c.avgCycleDays, (long)c.daysSince, (long)left];
        }
        case WXRepStateDue:
            if (!c.cycleTrusted) {
                return [NSString stringWithFormat:
                        @"%@已有 %ld 次采购记录（周期尚未固定），距上次进货已过 %ld 天。建议先问库存或近期用料计划，有需要再提供规格或样品。",
                        c.name, (long)c.purchaseCount, (long)c.daysSince];
            }
            return [NSString stringWithFormat:
                    @"%@的参考采购周期为 %.0f 天，本次已过 %ld 天。建议先问库存或用料进度，有需求时再提供规格、样品或报价。",
                    c.name, c.avgCycleDays, (long)c.daysSince];

        case WXRepStateSleeping:
            if (!c.cycleTrusted) {
                return [NSString stringWithFormat:
                        @"%@已有 %ld 次采购记录（周期尚未固定），最近一次拿货已过 %ld 天。先轻松问候并了解近况，再根据反馈决定后续节奏。",
                        c.name, (long)c.purchaseCount, (long)c.daysSince];
            }
            return [NSString stringWithFormat:
                    @"%@的参考采购周期为 %.0f 天，最近一次拿货已过 %ld 天。先问候并了解近况，再根据对方反馈决定是否继续。",
                    c.name, c.avgCycleDays, (long)c.daysSince];

        case WXRepStateNewVisit:
            return [NSString stringWithFormat:
                    @"%@只进过 1 次货（%ld 天前），还没有周期可算。这是一次售后回访：问问上次那批料子用着怎么样、裁起来顺不顺、有没有要处理的。建立信任，不催复购。",
                    c.name, (long)c.daysSince];
    }
    return @"";
}

#pragma mark - v1.4.0 话术情形派生（只派生，不改任何判定）

/// 用现成字段派生 8 类情形。优先级顺序保证「刚进货的客户」落到刚进货期，
/// 而不是被旧的「活跃」大杂烩吞掉——这正是用户截图反馈的问题根因。
+ (WXRepScene)sceneForCustomer:(WXRepCustomer *)c {
    if (!c) return WXRepSceneActive;
    NSInteger grace = [WXRepCommon graceDays];
    NSInteger visit = [WXRepCommon newVisitDays];

    // 1) 刚进货期：距上次采购仍在免打扰期内（最高优先，含新客刚下单）
    if (c.daysSince < grace) return WXRepSceneJustBought;

    // 2) 沉睡 / 该跟进 / 临近：沿用引擎已算好的 state，只做映射
    if (c.state == WXRepStateSleeping) return WXRepSceneSleeping;
    if (c.state == WXRepStateDue)      return WXRepSceneDue;
    if (c.state == WXRepStateNear)     return WXRepSceneNear;

    // 3) 新客：只有 1 个采购日。state==NewVisit 表示已到回访点，否则待回访
    if (c.purchaseCount <= 1) {
        if (c.state == WXRepStateNewVisit || c.daysSince >= visit) return WXRepSceneNewVisit;
        return WXRepSceneNewVisitPending;
    }

    // 4) 观察中：多次采购但周期不可信
    if (!c.cycleTrusted) return WXRepSceneObserving;

    // 5) 其余为活跃
    return WXRepSceneActive;
}

#pragma mark - 算法自检（可自证，不用靠真机试）

+ (NSString *)auditReport {
    NSMutableArray *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"规则：免打扰 %ld 天 · 提前 %ld 天 · 新客回访 %ld 天 · 沉睡 %.1f 倍 · 周期下限 %ld 天",
                      (long)[WXRepCommon graceDays], (long)[WXRepCommon advanceDays],
                      (long)[WXRepCommon newVisitDays], [WXRepCommon sleepMultiplier],
                      (long)[WXRepCommon minCycleDays]]];
    [lines addObject:@"采购日 = 同一天多笔合并为一次；当日净增 <= 0 不算进货"];
    [lines addObject:@"────────────────────"];
    NSArray *all = [self snapshot].all;
    if (all.count == 0) [lines addObject:@"（主数据里还没有客户）"];
    for (WXRepCustomer *c in all) {
        [lines addObject:[NSString stringWithFormat:@"%@  [%@]  距上次 %ld 天",
                          c.name, [WXRepCommon stateTitle:c.state], (long)c.daysSince]];
        for (NSString *line in [c.basis componentsSeparatedByString:@"\n"]) {
            [lines addObject:[NSString stringWithFormat:@"    %@", line]];
        }
        [lines addObject:@""];
    }
    return [lines componentsJoinedByString:@"\n"];
}

+ (NSDictionary *)recoveryStats {
    return [self recoveryStatsForScope:WXRepReviewScopeThisMonth];
}

+ (NSDictionary *)recoveryStatsForMonthOnly:(BOOL)monthOnly {
    return [self recoveryStatsForScope:(monthOnly ? WXRepReviewScopeThisMonth : WXRepReviewScopeAllTime)];
}

// 每张销售单按首次成交时间和改单后的净米数归集。普通流水各自独立。
+ (NSArray *)reviewPurchases:(NSArray *)records now:(NSDate *)now {
    NSMutableDictionary *orders = [NSMutableDictionary dictionary];
    NSUInteger index = 0;
    for (id row in records) {
        if (![row isKindOfClass:NSDictionary.class] || [row[@"reversed"] boolValue]) continue;
        NSInteger meters = [row[@"meters"] integerValue];
        if (!meters) continue;
        NSDate *date = [row[@"stamp"] doubleValue] > 0
            ? [NSDate dateWithTimeIntervalSince1970:[row[@"stamp"] doubleValue]]
            : [WXRepCommon parseDate:row[@"date"]];
        if (!date || [date compare:now] == NSOrderedDescending) continue;
        NSString *orderID = row[@"order_id"];
        NSString *key = orderID.length ? [@"order:" stringByAppendingString:orderID]
            : [NSString stringWithFormat:@"row:%lu", (unsigned long)index++];
        NSMutableDictionary *order = orders[key] ?: [NSMutableDictionary dictionary];
        order[@"meters"] = @([order[@"meters"] integerValue] + meters);
        if (meters > 0 && (!order[@"date"] || [date compare:order[@"date"]] == NSOrderedAscending))
            order[@"date"] = date;
        orders[key] = order;
    }
    return orders.allValues;
}

+ (NSDictionary *)recoveryStatsForScope:(WXRepReviewScope)scope {
    return [self recoveryStatsForScope:scope history:[WXRepCommon followHistory]
        database:[WXRepCommon readMainDatabase] now:NSDate.date];
}

+ (NSDictionary *)recoveryStatsForScope:(WXRepReviewScope)scope history:(NSArray *)history
                               database:(NSDictionary *)db now:(NSDate *)now {
    NSCalendar *cal = [WXRepCommon businessCalendar];
    NSDate *startCutoff = nil;
    NSDate *endExclusive = nil;
    if (scope == WXRepReviewScopeThisMonth) {
        NSDateComponents *comps = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth) fromDate:now];
        comps.day = 1;
        startCutoff = [cal dateFromComponents:comps];
    } else if (scope == WXRepReviewScopeLastMonth) {
        NSDateComponents *comps = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth) fromDate:now];
        comps.day = 1;
        endExclusive = [cal dateFromComponents:comps];
        if (endExclusive) {
            startCutoff = [cal dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:endExclusive options:0];
        }
    }
    NSMutableDictionary *purchases = [NSMutableDictionary dictionary];
    NSMutableDictionary *nextFollow = [NSMutableDictionary dictionary];

    NSMutableSet<NSString *> *followedCustomers = [NSMutableSet set];
    NSMutableSet<NSString *> *convertedCustomers = [NSMutableSet set];
    NSMutableSet<NSString *> *awakenedSleepers = [NSMutableSet set];
    NSInteger convertedOrders = 0;
    NSInteger convertedMeters = 0;
    double totalResponseDays = 0;
    NSInteger responseSamples = 0;

    for (id item in history) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *h = item;
        NSString *wxid = [h[@"wxid"] isKindOfClass:[NSString class]] ? h[@"wxid"] : @"";
        NSString *day = [h[@"day"] isKindOfClass:[NSString class]] ? h[@"day"] : @"";
        NSDate *fDate = [WXRepCommon parseDate:h[@"stamp"]] ?: [WXRepCommon dateFromDayKey:day];
        if (!wxid.length || !fDate || [fDate compare:now] == NSOrderedDescending) continue;
        // followHistory 按新到旧排列，跨月的同一笔回单只归最近一次跟进。
        NSDate *until = nextFollow[wxid];
        nextFollow[wxid] = fDate;
        if (startCutoff && [fDate compare:startCutoff] == NSOrderedAscending) continue;
        if (endExclusive && [fDate compare:endExclusive] != NSOrderedAscending) continue;
        [followedCustomers addObject:wxid];

        NSDictionary *bucket = [db[wxid] isKindOfClass:[NSDictionary class]] ? db[wxid] : nil;
        if (!purchases[wxid]) {
            NSArray *rows = [bucket[@"records"] isKindOfClass:NSArray.class] ? bucket[@"records"] : @[];
            purchases[wxid] = [self reviewPurchases:rows now:now];
        }
        NSDate *previous = nil;
        NSInteger responses = 0;
        for (NSDictionary *order in purchases[wxid]) {
            NSInteger meters = [order[@"meters"] integerValue];
            NSDate *date = order[@"date"];
            if (!date || meters <= 0) continue;
            if ([date compare:fDate] == NSOrderedAscending) {
                if (!previous || [date compare:previous] == NSOrderedDescending) previous = date;
                continue;
            }
            if (until && [date compare:until] != NSOrderedAscending) continue;
            NSInteger days = [WXRepCommon calendarDaysFrom:fDate to:date];
            if (days > 7) continue;
            [convertedCustomers addObject:wxid];
            convertedOrders++;
            convertedMeters += meters;
            totalResponseDays += days;
            responseSamples++;
            responses++;
        }
        if (responses && previous && [WXRepCommon calendarDaysFrom:previous to:fDate] >= 25)
            [awakenedSleepers addObject:wxid];
    }
    NSInteger avgOrderMeters = convertedOrders > 0 ? (NSInteger)llround((double)convertedMeters / (double)convertedOrders) : 0;
    double avgDays = responseSamples > 0 ? (totalResponseDays / (double)responseSamples) : 0.0;
    return @{
        @"followedCount": @(followedCustomers.count),
        @"convertedCustomers": @(convertedCustomers.count),
        @"convertedOrders": @(convertedOrders),
        @"convertedMeters": @(convertedMeters),
        @"avgOrderMeters": @(avgOrderMeters),
        @"avgDays": @(avgDays),
        @"awakenedSleepers": @(awakenedSleepers.count)
    };
}

@end
