//
//  WXPluginBridge.m
//  WeChatPoints
//
//  v0.14.0：插件扩展对接层实现。纯本地、只读快照，不碰记账内核。
//

#import "WXPluginBridge.h"
#import "WXPointsStore.h"
#import "WXSettings.h"
#import "WXConfig.h"
#import "WXOperatingPlan.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "../Repurchase/WXRepurchaseEngine.h"

NSString * const WeChatPointsDidHandleCommandNotification = @"WeChatPointsDidHandleCommandNotification";
NSString * const WeChatPointsDataFileDidUpdateNotification = @"WeChatPointsDataFileDidUpdateNotification";

static NSInteger gBridgeBroadcastCount = 0;
static NSString *gBridgeLastBroadcast = nil;

@interface WXPluginBridge ()
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *registrations;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *entries;
- (void)ensureDirectories;
- (void)reloadFileExtensions;
+ (void)ensureDirectoriesForExport;
@end

@implementation WXPluginBridge

+ (NSDictionary *)operatingContext {
    NSDate *now = [NSDate date];
    WXOperatingPlan *plan = [[WXOperatingPlan alloc] initWithDefaults:NSUserDefaults.standardUserDefaults date:now];
    NSDictionary *ledger = [[WXPointsStore sharedStore] ledgerSummaryForMonth:now];
    NSInteger net = [ledger[@"monthlyNetMeters"] integerValue];
    id followed = [WXRepCommon readOwnStore][@"followed"];
    NSString *followDay = [WXRepCommon dayKey:now];
    NSUInteger completedFollowUps = 0;
    if ([followed isKindOfClass:NSDictionary.class]) {
        for (id day in [followed allValues]) {
            if ([followDay isEqual:day]) completedFollowUps++;
        }
    }
    return @{@"schema": @"wxpoints.operating.v1", @"day": plan.dayKey, @"month": plan.monthKey,
             @"monthlyTarget": @(plan.monthlyTarget), @"ledger": ledger,
             @"remainingWorkdays": @(plan.remainingWorkdays),
             @"dailyRequiredMeters": @([plan dailyRequiredMetersForNetMeters:net]),
             @"newCustomers": @(plan.newCustomerCount), @"newCustomerTarget": @(plan.dailyNewCustomerTarget),
             @"completedFollowUps": @(completedFollowUps), @"followUpTarget": @(plan.dailyFollowUpTarget),
             @"pendingFollowUps": @([WXRepurchaseEngine todayList].count), @"casePosted": @(plan.casePosted)};
}

+ (instancetype)shared {
    static WXPluginBridge *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[WXPluginBridge alloc] init];
        inst.registrations = [NSMutableArray array];
        inst.entries = [NSMutableArray array];
        [inst ensureDirectories];
        [inst reloadFileExtensions];
    });
    return inst;
}

#pragma mark - 目录

+ (NSString *)sharedDataDirectory {
    NSString *p = [[WXPointsStore sharedStore] dataDirectory];
    if (p.length > 0) return p;
    NSString *base = NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
}

+ (NSString *)extensionsDirectory {
    return [[self sharedDataDirectory] stringByAppendingPathComponent:@"extensions"];
}

+ (NSString *)snapshotPath {
    return [[self sharedDataDirectory] stringByAppendingPathComponent:@"shared-snapshot.json"];
}

- (void)ensureDirectories {
    NSString *dir = [WXPluginBridge extensionsDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
}

#pragma mark - 扩展插件登记

+ (void)registerExtensionWithId:(NSString *)identifier
                           title:(NSString *)title
                         version:(NSString *)version {
    if (identifier.length == 0) return;
    WXPluginBridge *b = [self shared];
    @synchronized (b) {
        for (NSDictionary *r in b.registrations) {
            if ([r[@"id"] isEqualToString:identifier]) return;
        }
        [b.registrations addObject:@{
            @"id": identifier,
            @"title": title ?: identifier,
            @"version": version ?: @"—",
            @"source": @"runtime"
        }];
    }
    [[WXPointsStore sharedStore] appendOpLog:@"扩展插件接入"
                                      detail:[NSString stringWithFormat:@"%@ %@", title ?: identifier, version ?: @""]];
}

+ (void)addEntryWithId:(NSString *)identifier
                  title:(NSString *)title
                 detail:(NSString *)detail
                handler:(void (^)(void))handler {
    if (identifier.length == 0) return;
    WXPluginBridge *b = [self shared];
    @synchronized (b) {
        for (NSMutableDictionary *e in b.entries) {
            if ([e[@"id"] isEqualToString:identifier]) {
                e[@"title"] = title ?: identifier;
                e[@"detail"] = detail ?: @"";
                if (handler) e[@"handler"] = [handler copy];
                return;
            }
        }
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        e[@"id"] = identifier;
        e[@"title"] = title ?: identifier;
        e[@"detail"] = detail ?: @"";
        e[@"source"] = @"runtime";
        if (handler) e[@"handler"] = [handler copy];
        [b.entries addObject:e];
    }
}

/// 扫描 extensions/<id>.plist：扩展插件即使没和主插件同进程，也能在后台留下登记信息。
- (void)reloadFileExtensions {
    NSString *dir = [WXPluginBridge extensionsDirectory];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] ?: @[];
    @synchronized (self) {
        NSMutableArray *kept = [NSMutableArray array];
        for (NSDictionary *e in self.entries) {
            if (![e[@"source"] isEqualToString:@"file"]) [kept addObject:e];
        }
        self.entries = kept;
        // 文件式登记项每次扫描都会重建，先清掉上一轮，避免列表里出现重复项
        NSMutableArray *keptRegs = [NSMutableArray array];
        for (NSDictionary *r in self.registrations) {
            if (![r[@"source"] isEqualToString:@"file"]) [keptRegs addObject:r];
        }
        self.registrations = keptRegs;

        for (NSString *f in files) {
            if (![[f pathExtension] isEqualToString:@"plist"]) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:
                               [dir stringByAppendingPathComponent:f]];
            if (!d) continue;
            NSString *rawId = d[@"id"];
            NSString *identifier = ([rawId isKindOfClass:[NSString class]] && rawId.length > 0) ? rawId : [f stringByDeletingPathExtension];
            BOOL exists = NO;
            for (NSDictionary *e in self.entries) {
                if ([e[@"id"] isEqualToString:identifier]) { exists = YES; break; }
            }
            if (exists) continue;
            NSString *name = [d[@"title"] isKindOfClass:[NSString class]] ? d[@"title"] : identifier;
            NSString *ver  = [d[@"version"] isKindOfClass:[NSString class]] ? d[@"version"] : @"未知版本";
            NSString *entryTitle = [d[@"entryTitle"] isKindOfClass:[NSString class]] ? d[@"entryTitle"] : name;
            NSString *entryDetail = [d[@"entryDetail"] isKindOfClass:[NSString class]] ? d[@"entryDetail"]
                : [NSString stringWithFormat:@"%@ · %@ · 文件登记", name, ver];
            NSMutableDictionary *e = [NSMutableDictionary dictionary];
            e[@"id"] = identifier;
            e[@"title"] = entryTitle;
            e[@"detail"] = entryDetail;
            e[@"source"] = @"file";
            [self.entries addObject:e];
            [self.registrations addObject:@{ @"id": identifier, @"title": name,
                                             @"version": ver, @"source": @"file" }];
        }
    }
}

+ (NSArray<NSDictionary *> *)registeredExtensions {
    WXPluginBridge *b = [self shared];
    [b reloadFileExtensions];
    @synchronized (b) { return [b.registrations copy]; }
}

+ (NSArray<NSDictionary *> *)extensionEntries {
    WXPluginBridge *b = [self shared];
    [b reloadFileExtensions];
    @synchronized (b) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:b.entries.count];
        for (NSDictionary *e in b.entries) {
            [out addObject:@{ @"id": e[@"id"] ?: @"",
                              @"title": e[@"title"] ?: @"扩展插件",
                              @"detail": e[@"detail"] ?: @"",
                              @"source": e[@"source"] ?: @"runtime" }];
        }
        return out;
    }
}

+ (NSString *)extensionSummary {
    NSUInteger n = [self registeredExtensions].count;
    // v0.14.2：监听型插件不需要登记，所以直接把"数据是否在广播"摆在明面上，
    // 免得后台显示"未接入"让人误以为扩展没工作。
    return [NSString stringWithFormat:@"%@ · %lu 个插件登记",
            [self bridgeStatus], (unsigned long)n];
}

+ (NSString *)bridgeStatus {
    @synchronized ([WXPluginBridge class]) {
        if (gBridgeBroadcastCount == 0) return @"本次启动尚未广播（记一笔账后会出现）";
        return [NSString stringWithFormat:@"已广播 %ld 次数据更新（最近 %@）",
                (long)gBridgeBroadcastCount, gBridgeLastBroadcast ?: @"—"];
    }
}

+ (void)runEntryAtIndex:(NSUInteger)index from:(UIViewController *)vc {
    WXPluginBridge *b = [self shared];
    [b reloadFileExtensions];
    void (^handler)(void) = nil;
    NSDictionary *info = nil;
    @synchronized (b) {
        if (index < b.entries.count) {
            info = [b.entries[index] copy];
            handler = b.entries[index][@"handler"];
        }
    }
    if (!info) return;
    if (handler) { handler(); return; }
    // 文件式登记项：没有可执行代码，展示登记信息
    NSString *msg = [NSString stringWithFormat:@"%@\n\n%@\n\n标识：%@\n来源：文件登记（未注入同进程）\n\n目录：%@",
                     info[@"title"] ?: @"扩展插件",
                     info[@"detail"] ?: @"",
                     info[@"id"] ?: @"",
                     [self extensionsDirectory]];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"扩展插件"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    // 后台面板总会传 self；不碰 iOS 13 起已废弃的 keyWindow（Theos 开 -Werror）
    if (!vc) return;
    [vc presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 数据快照（只读，扩展插件用）

static NSString *WXBridgeNowString(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"] ?: [NSTimeZone localTimeZone];
    [f setDateFormat:@"yyyy-MM-dd HH:mm:ss"];
    return [f stringFromDate:[NSDate date]] ?: @"";
}

+ (NSDictionary *)sharedSnapshot {
    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *cfg = [WXSettings shared];
    NSMutableArray *customers = [NSMutableArray array];

    for (NSString *wxid in [store allWxidsSortedByPoints]) {
        NSMutableArray *records = [NSMutableArray array];
        for (WXPointsRecord *r in [store recordsForWxid:wxid limit:20]) {
            if (r.reversed) continue;
            [records addObject:@{ @"date":   r.date ?: @"",
                                  @"delta":  @(r.delta),
                                  @"meters": @(r.meters),
                                  @"note":   r.note ?: @"",
                                  @"raw":    r.raw ?: @"" }];
        }
        NSInteger meters = [store metersForWxid:wxid];
        NSDictionary *lv = [cfg levelForMeters:meters] ?: @{};
        [customers addObject:@{
            @"wxid":             wxid ?: @"",
            @"alias":            [store aliasForWxid:wxid] ?: @"",
            @"points":           @([store pointsForWxid:wxid]),
            @"meters":           @(meters),
            @"rank":             @([store rankForWxid:wxid]),
            @"level":            lv[@"name"] ?: @"",
            @"levelBenefit":     lv[@"benefit"] ?: @"",
            @"tags":             [store tagsForWxid:wxid] ?: @[],
            @"queryAllowed":     @([store queryAllowedForWxid:wxid]),
            @"lastPurchaseDate": [store lastPurchaseDateForWxid:wxid] ?: @"",
            @"recentRecords":    records
        }];
    }

    return @{
        @"schema":         @"wxpoints.snapshot.v1",
        @"pluginVersion":  kWXPluginVersion ?: @"",
        @"generatedAt":    WXBridgeNowString(),
        @"totalCustomers": @([store totalCount]),
        @"statistics":     [store statistics] ?: @{},
        @"levels":         cfg.levels ?: @[],
        @"extensions":     [self registeredExtensions] ?: @[],
        @"customers":      customers
    };
}

+ (NSString *)exportSnapshotJSON {
    NSDictionary *snap = [self sharedSnapshot];
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data) {
        NSLog(@"[WeChatPoints] bridge snapshot JSON failed: %@", err.localizedDescription);
        return nil;
    }
    [self ensureDirectoriesForExport];
    NSString *path = [self snapshotPath];
    if (![data writeToFile:path atomically:YES]) return nil;
    NSArray *customers = snap[@"customers"] ?: @[];
    [[WXPointsStore sharedStore] appendOpLog:@"导出对接快照"
                                      detail:[NSString stringWithFormat:@"%lu 位客户 · %@",
                                              (unsigned long)customers.count,
                                              path.lastPathComponent]];
    return path;
}

+ (void)ensureDirectoriesForExport {
    [[NSFileManager defaultManager] createDirectoryAtPath:[self sharedDataDirectory]
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
}

#pragma mark - 事件

+ (void)noteDataBroadcast {
    @synchronized ([WXPluginBridge class]) {
        gBridgeBroadcastCount++;
        gBridgeLastBroadcast = WXBridgeNowString();
    }
}

+ (void)didHandleCommand:(NSString *)content targetWxid:(NSString *)wxid {
    NSDictionary *info = @{ @"content": content ?: @"",
                            @"wxid":    wxid ?: @"",
                            @"time":    WXBridgeNowString() };
    if ([NSThread isMainThread]) {
        [[NSNotificationCenter defaultCenter]
         postNotificationName:WeChatPointsDidHandleCommandNotification
                       object:nil
                     userInfo:info];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
             postNotificationName:WeChatPointsDidHandleCommandNotification
                           object:nil
                         userInfo:info];
        });
    }
}

@end
