//
//  WXPointsStore.m
//  WeChatPoints
//

#import "WXPointsStore.h"
#import "WXPluginBridge.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXContactHelper.h"
#import "WXMemberCommand.h"
#import <UIKit/UIKit.h>

NSString * const WXMemberCustomerDidMergeNotification = @"WXMemberCustomerDidMergeNotification";

@implementation WXPointsRecord
@end

@interface WXPointsStore ()
@property (nonatomic, strong) NSMutableDictionary *db;   // wxid -> @{ @"points":NSNumber, @"alias":String, @"records":[dict] }
@property (nonatomic, strong) NSRecursiveLock *lock;
@property (nonatomic, strong) NSDictionary *lastUndo;
@property (nonatomic, strong) dispatch_queue_t ioQueue;  // 串行写盘队列，避免主线程卡顿
@property (nonatomic, assign) BOOL flushPending;         // 是否有待合并的写盘任务
@property (nonatomic, assign) BOOL dirty;                // 内存数据是否尚未落盘
@property (nonatomic, strong) NSMutableDictionary *mergedMap; // 旧 wxid -> 合并后 wxid（独立文件，不污染客户列表）
@property (nonatomic, copy) NSArray<NSDictionary *> *cachedOperationLogs;
@end

static NSDateFormatter *WXStoreDateFormatter(NSString *dateFormat) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    f.dateFormat = dateFormat;
    return f;
}

@implementation WXPointsStore

+ (instancetype)sharedStore {
    static WXPointsStore *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        _lock = [NSRecursiveLock new];
        _db = [NSMutableDictionary dictionary];
        _ioQueue = dispatch_queue_create("com.25mao.wxpoints.io", DISPATCH_QUEUE_SERIAL);
        _flushPending = NO;
        // 升级前先做一次安全备份（在任何写入之前），核心数据永不因升级丢失
        [self ensureUpgradeSafety];
        [self load];
        _lastUndo = [NSDictionary dictionaryWithContentsOfFile:[self lastUndoPath]];
        // 进入后台 / 即将退出时强制落盘，防止异步写盘丢失最后一笔
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(appWillBackground:)
                                                     name:UIApplicationDidEnterBackgroundNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(appWillTerminate:)
                                                     name:UIApplicationWillTerminateNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)appWillBackground:(NSNotification *)n { [self flush]; }
- (void)appWillTerminate:(NSNotification *)n { [self flush]; }

/// 版本升级安全：检测到数据文件存在但引导版本低于当前版本时，先备份再写新标记。
/// 每天首次启动也会留一份当日备份，形成多重保护。
- (void)ensureUpgradeSafety {
    NSString *src = [self plistPath];
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:src];
    if (!exists) {
        // 无数据，直接写标记，避免下次误判
        [self writeBootstrapVersion];
        return;
    }
    NSDictionary *boot = [NSDictionary dictionaryWithContentsOfFile:[self bootstrapPath]];
    NSInteger bootVer = [boot[@"version"] integerValue];
    NSInteger curVer = kWXSettingsSchemaVersion;   // 用配置结构版本作为数据引导版本
    NSString *bootDay = boot[@"day"] ?: @"";

    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd");
    NSString *today = [f stringFromDate:[NSDate date]];

    if (bootVer < curVer || ![bootDay isEqualToString:today]) {
        NSData *original = [NSData dataWithContentsOfFile:src];
        if ([self saveBackup_unlocked:original]) [self writeBootstrapVersion];
    }
}

- (NSString *)bootstrapPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_bootstrap.plist"];
}

- (void)writeBootstrapVersion {
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd");
    NSDictionary *d = @{ @"version":@(kWXSettingsSchemaVersion), @"day":[f stringFromDate:[NSDate date]] };
    [d writeToFile:[self bootstrapPath] atomically:YES];
}

#pragma mark - 路径

- (NSString *)dataDirectory {
    NSString *base = nil;
    if (kWXAppGroupID.length > 0) {
        NSURL *u = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
        if (u) base = u.path;
    }
    if (!base) base = NSHomeDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return dir;
}

- (NSString *)plistPath {
    return [[self dataDirectory] stringByAppendingPathComponent:kWXDataPlistName];
}

- (NSString *)csvPath {
    return [[self dataDirectory] stringByAppendingPathComponent:kWXDataCSVName];
}

- (NSString *)lastUndoPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_lastundo.plist"];
}

/// 合并映射单独存文件，不放 _db，避免污染客户列表/排名/导出
- (NSString *)mergedMapPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_merged.plist"];
}

- (NSMutableDictionary *)mergedMap_unlocked {
    if (!_mergedMap) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self mergedMapPath]];
        _mergedMap = [d mutableCopy] ?: [NSMutableDictionary dictionary];
    }
    return _mergedMap;
}

#pragma mark - 读写

- (void)load {
    [_lock lock];
    NSString *path = [self plistPath];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSDictionary *d = nil;
    if (data.length > 0) {
        NSError *err = nil;
        id parsed = [NSPropertyListSerialization propertyListWithData:data
                                                              options:NSPropertyListMutableContainers
                                                               format:NULL
                                                                error:&err];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            d = parsed;
        } else {
            NSLog(@"[WeChatPoints] plist parse failed (%@): %@", path, err);
            for (NSString *bakName in [self backupFiles]) {
                NSString *bakPath = [[self backupDirectory] stringByAppendingPathComponent:bakName];
                NSData *bak = [NSData dataWithContentsOfFile:bakPath];
                if (bak.length == 0) continue;
                id bakParsed = [NSPropertyListSerialization propertyListWithData:bak
                                                                         options:NSPropertyListMutableContainers
                                                                          format:NULL
                                                                           error:nil];
                if (![bakParsed isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *ledger = [bakParsed[@"schema"] isEqual:@"wxpoints.backup.v2"] ? bakParsed[@"ledger"] : bakParsed;
                if ([ledger isKindOfClass:[NSDictionary class]]) { d = ledger; break; }
            }
        }
    }
    if (d) [_db setDictionary:d];
    [_lock unlock];
}

/// 同步落盘（导出/进入后台/手动调用时用，保证完成时数据已写盘）
- (void)flush {
    [_lock lock];
    if (self.dirty || ![[NSFileManager defaultManager] fileExistsAtPath:[self plistPath]]) {
        [self writeDatabase_unlockedWithNotification:self.dirty];
    }
    [_lock unlock];
}

/// 记账热路径用的"合并写盘"：只在内存改数据，实际写盘合并到后台串行队列，
/// 300ms 内的多笔记账只写一次盘。避免客户/流水多时每次记账都全量序列化阻塞主线程。
- (void)flushAsyncDebounced_unlocked {
    self.dirty = YES;
    if (self.flushPending) return;
    self.flushPending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   self.ioQueue, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [_lock lock];
        self.flushPending = NO;
        if (self.dirty) [self flush_unlocked];
        [_lock unlock];
    });
}

#pragma mark - 业务

- (NSMutableDictionary *)bucketForWxid:(NSString *)wxid create:(BOOL)create {
    if (wxid.length == 0) return nil;
    NSMutableDictionary *b = _db[wxid];
    if (!b && create) {
        b = [NSMutableDictionary dictionaryWithObjectsAndKeys:
             @(0), @"points", @[], @"records", nil];
        _db[wxid] = b;
    }
    return b;
}

- (NSString *)nowString {
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
    return [f stringFromDate:[NSDate date]];
}

- (BOOL)addDelta:(NSInteger)delta forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw {
    return [self addDelta:delta meters:0 forWxid:wxid note:note raw:raw];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw {
    NSString *kind = meters > 0 ? WXMemberPurchaseKind : (meters < 0 ? WXMemberReturnKind :
        (delta < 0 ? WXMemberDebitKind : WXMemberCreditKind));
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind error:nil];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind error:(NSError **)error {
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind effectiveDate:nil error:error];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind
   effectiveDate:(NSDate *)effectiveDate error:(NSError **)error {
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind effectiveDate:effectiveDate
        referralCount:0 referralRate:0 error:error];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind effectiveDate:(NSDate *)effectiveDate
   referralCount:(NSUInteger)count referralRate:(NSUInteger)rate error:(NSError **)error {
    BOOL referral = [kind isEqualToString:WXMemberReferralKind];
    if (referral && (count < 1 || count > 10 || rate < 1 || rate > 999999999 || delta != (NSInteger)(count * rate) || meters != 0)) {
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"推荐人数或奖励积分有误。"}];
        return NO;
    }
    if (effectiveDate && (![kind isEqualToString:WXMemberReturnKind] || meters >= 0 ||
        [effectiveDate compare:[NSDate date]] == NSOrderedDescending)) {
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"请检查实际退货日期。"}];
        return NO;
    }
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *previous = [_db[wxid ?: @""] mutableCopy];
    BOOL redemption = [kind isEqualToString:WXMemberRedemptionKind];
    if (redemption && (delta >= 0 || meters != 0 || [previous[@"points"] integerValue] + delta < 0)) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"积分余额不足，兑换未登记。"}];
        return NO;
    }
    if ([kind isEqualToString:WXMemberReturnKind] && (meters >= 0 || delta >= 0 ||
        -meters > MAX(0, [previous[@"meters"] integerValue]))) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"退货米数超过累计采购米数或不符合规则。"}];
        return NO;
    }
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return NO; }
    BOOL wasDirty = self.dirty;
    NSString *stamp = [self nowString];

    // 撤销快照：只保留最近一次，撤销后清空，避免误撤销更早数据
    NSDictionary *before = @{
        @"wxid": wxid ?: @"",
        @"points": b[@"points"] ?: @(0),
        @"meters": b[@"meters"] ?: @(0),
        @"alias": b[@"alias"] ?: @"",
        @"redemptionCount": b[@"redemptionCount"] ?: @0,
        @"referralCount": b[@"referralCount"] ?: @0,
        @"records": b[@"records"] ?: @[]
    };
    NSInteger cur = [b[@"points"] integerValue] + delta;
    b[@"points"] = @(cur);

    NSInteger curMeters = [b[@"meters"] integerValue] + meters;
    b[@"meters"] = @(curMeters);
    if (redemption) b[@"redemptionCount"] = @([b[@"redemptionCount"] unsignedIntegerValue] + 1);

    if (referral) b[@"referralCount"] = @([b[@"referralCount"] unsignedIntegerValue] + count);
    NSString *recordID = [NSUUID UUID].UUIDString;
    NSMutableArray *recs = [b[@"records"] mutableCopy] ?: [NSMutableArray array];
    [recs insertObject:@{ @"date":stamp, @"delta":@(delta), @"id":recordID,
                          @"referralCount":@(count), @"referralRate":@(rate),
                          @"meters":@(meters),
                          @"kind":kind ?: WXMemberCreditKind,
                          @"stamp":@([(effectiveDate ?: [NSDate date]) timeIntervalSince1970]),
                          @"note":note ?: @"", @"raw":raw ?: @"" } atIndex:0];
    // 最多留 500 条，避免 plist 无限膨胀
    if (recs.count > 500) [recs removeObjectsInRange:NSMakeRange(500, recs.count - 500)];
    b[@"records"] = recs;

    if (![self writeDatabase_unlockedWithNotification:YES]) {
        if (previous) _db[wxid] = previous; else [_db removeObjectForKey:wxid];
        self.dirty = wasDirty;
        [_lock unlock];
        return NO;
    }
    NSDictionary *undo = @{ @"before":before, @"recordID":recordID, @"date":stamp, @"delta":@(delta), @"meters":@(meters), @"note":note ?: @"" };
    self.lastUndo = [undo writeToFile:[self lastUndoPath] atomically:YES] ? undo : nil;
    if (!self.lastUndo) [[NSFileManager defaultManager] removeItemAtPath:[self lastUndoPath] error:nil];
    if ([WXSettings shared].writeCSV) [self appendCSV_unlockedDate:stamp
                                            wxid:wxid
                                           alias:b[@"alias"] ?: @""
                                           delta:delta
                                          meters:meters
                                            note:note ?: @""
                                             raw:raw ?: @""];
    NSString *shortId = wxid.length > 8 ? [wxid substringFromIndex:wxid.length - 8] : wxid;
    [self appendOpLog_unlocked:@"记账"
                       detail:[NSString stringWithFormat:@"%@  %+ld分  %+ld米  %@",
                                shortId, (long)delta, (long)meters, note ?: @""]];
    [_lock unlock];
    return YES;
}

- (NSUInteger)referralCountForWxid:(NSString *)wxid {
    [_lock lock];
    NSUInteger count = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"referralCount"] unsignedIntegerValue];
    [_lock unlock];
    return count;
}

- (BOOL)reverseRecord:(NSString *)recordID forWxid:(NSString *)wxid error:(NSError **)error {
    if (!recordID.length) return NO;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *bucket = _db[wxid ?: @""];
    NSMutableArray *records = [bucket[@"records"] mutableCopy];
    NSUInteger index = [records indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger i, BOOL *stop) {
        return [entry[@"id"] isEqualToString:recordID];
    }];
    if (!records || index == NSNotFound || [records[index][@"reversed"] boolValue]) {
        [_lock unlock];
        return NO;
    }
    NSMutableDictionary *entry = [records[index] mutableCopy];
    NSInteger delta = [entry[@"delta"] integerValue], meters = [entry[@"meters"] integerValue];
    NSInteger adjustedMeters = [bucket[@"meters"] integerValue] - meters;
    if (meters > 0 && adjustedMeters < 0) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:5
            userInfo:@{NSLocalizedDescriptionKey:@"请先撤销相关退货，再撤销这笔采购。"}];
        return NO;
    }
    NSDictionary *previous = [bucket copy];
    BOOL wasDirty = self.dirty;
    entry[@"reversed"] = @YES;
    records[index] = entry;
    bucket[@"records"] = records;
    bucket[@"points"] = @([bucket[@"points"] integerValue] - delta);
    bucket[@"meters"] = @(adjustedMeters);
    if ([entry[@"kind"] isEqualToString:WXMemberRedemptionKind])
        bucket[@"redemptionCount"] = @(MAX(0, [bucket[@"redemptionCount"] integerValue] - 1));
    bucket[@"referralCount"] = @(MAX(0, [bucket[@"referralCount"] integerValue] - [entry[@"referralCount"] integerValue]));
    if (![self writeDatabase_unlockedWithNotification:YES]) {
        _db[wxid] = [previous mutableCopy];
        self.dirty = wasDirty;
        [_lock unlock];
        return NO;
    }
    self.lastUndo = nil;
    [[NSFileManager defaultManager] removeItemAtPath:[self lastUndoPath] error:nil];
    NSString *date = [self nowString];
    NSString *note = [NSString stringWithFormat:@"撤销%@流水（%@）", entry[@"date"], recordID];
    if ([WXSettings shared].writeCSV)
        [self appendCSV_unlockedDate:date wxid:wxid alias:bucket[@"alias"] ?: @"" delta:-delta meters:-meters note:note raw:@""];
    [self appendOpLog_unlocked:@"撤销记账" detail:note];
    [_lock unlock];
    return YES;
}

- (NSUInteger)redemptionCountForWxid:(NSString *)wxid {
    [_lock lock];
    NSUInteger count = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"redemptionCount"] unsignedIntegerValue];
    [_lock unlock];
    return count;
}

+ (NSString *)shippingProvinceFromAddress:(NSString *)address {
    NSArray<NSString *> *regions = @[@"北京市", @"天津市", @"上海市", @"重庆市", @"河北省", @"山西省", @"辽宁省",
        @"吉林省", @"黑龙江省", @"江苏省", @"浙江省", @"安徽省", @"福建省", @"江西省", @"山东省", @"河南省",
        @"湖北省", @"湖南省", @"广东省", @"海南省", @"四川省", @"贵州省", @"云南省", @"陕西省", @"甘肃省",
        @"青海省", @"台湾省", @"内蒙古自治区", @"广西壮族自治区", @"西藏自治区", @"宁夏回族自治区",
        @"新疆维吾尔自治区", @"香港特别行政区", @"澳门特别行政区"];
    NSArray<NSString *> *shortRegions = @[@"内蒙古", @"广西", @"西藏", @"宁夏", @"新疆", @"香港", @"澳门"];
    NSString *clean = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([clean hasPrefix:@"中国"]) {
        clean = [[clean substringFromIndex:2] stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n，,、"]];
    }
    for (NSUInteger index = 0; index < regions.count; index++) {
        NSString *region = regions[index];
        NSString *shortName = index < regions.count - shortRegions.count ? [region substringToIndex:region.length - 1]
            : shortRegions[index - (regions.count - shortRegions.count)];
        if ([clean hasPrefix:region] || [clean hasPrefix:shortName]) return shortName;
    }
    return @"";
}

- (NSDictionary<NSString *, NSString *> *)shippingForWxid:(NSString *)wxid {
    [_lock lock];
    NSDictionary *shipping = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"shipping"] copy];
    [_lock unlock];
    return [shipping isKindOfClass:[NSDictionary class]] ? shipping : @{};
}

- (BOOL)updateShipping:(NSDictionary<NSString *, NSString *> *)fields forWxid:(NSString *)wxid {
    [_lock lock];
    NSMutableDictionary *bucket = _db[[self resolvedWxidForWxid:wxid] ?: @""];
    if (!bucket) { [_lock unlock]; return NO; }
    NSDictionary *previous = bucket[@"shipping"];
    NSMutableDictionary *shipping = [[self shippingForWxid:wxid] mutableCopy];
    for (NSString *key in @[@"recipient", @"phone", @"address", @"province", @"method", @"express", @"logistics"]) {
        NSString *value = fields[key];
        if (!value) continue;
        value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([key isEqualToString:@"province"]) value = [WXPointsStore shippingProvinceFromAddress:value];
        if ([key isEqualToString:@"method"] && ![@[@"快递", @"物流"] containsObject:value]) value = @"";
        shipping[key] = value;
    }
    bucket[@"shipping"] = [shipping copy];
    BOOL saved = [self writeDatabase_unlockedWithNotification:NO];
    if (!saved) bucket[@"shipping"] = previous;
    [_lock unlock];
    return saved;
}

- (void)setAlias:(NSString *)alias forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (b) {
        b[@"alias"] = alias ?: @"";
        [self flushAsyncDebounced_unlocked];
    }
    [_lock unlock];
}

- (NSString *)aliasForWxid:(NSString *)wxid {
    if (wxid.length == 0) return wxid;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *b = _db[wxid];
    NSString *a = b[@"alias"];
    [_lock unlock];
    if (a.length > 0) return a;
    // 占位客户（旧版识别失败产生）明确标出来，方便在后台合并/删除清理
    if ([wxid hasPrefix:@"__"]) return [@"未识别客户(占位) " stringByAppendingString:wxid];
    // 没手动备注 -> 读微信通讯录的备注名/昵称，比 wxid 后 8 位友好得多
    NSString *contactName = [WXContactHelper displayNameForWxid:wxid];
    if (contactName.length > 0) return contactName;
    if (wxid.length <= 8) return wxid;
    return [wxid substringFromIndex:wxid.length - 8];
}

- (void)setTags:(NSArray<NSString *> *)tags forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (b) {
        b[@"tags"] = tags ?: @[];
        [self flushAsyncDebounced_unlocked];
    }
    [_lock unlock];
}

- (NSArray<NSString *> *)tagsForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @[];
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSArray *tags = _db[wxid][@"tags"];
    [_lock unlock];
    return [tags isKindOfClass:[NSArray class]] ? tags : @[];
}

#pragma mark - 客户指令权限（v0.9）

- (BOOL)queryAllowedForWxid:(NSString *)wxid {
    if (wxid.length == 0) return NO;
    // 客户可能还用合并前的旧 wxid 发查询，映射后再判断授权
    NSString *real = [self resolvedWxidForWxid:wxid] ?: wxid;
    [_lock lock];
    BOOL allowed = [_db[real][@"queryAllowed"] boolValue];
    [_lock unlock];
    return allowed;
}

- (void)setQueryAllowed:(BOOL)allowed forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (b) {
        b[@"queryAllowed"] = @(allowed);
        [self flushAsyncDebounced_unlocked];
    }
    [_lock unlock];
}

- (BOOL)mergeWxid:(NSString *)sourceWxid intoWxid:(NSString *)targetWxid {
    if (sourceWxid.length == 0 || targetWxid.length == 0 ||
        [sourceWxid isEqualToString:targetWxid]) return NO;
    [_lock lock];
    NSMutableDictionary *src = _db[sourceWxid];
    if (!src) { [_lock unlock]; return NO; }
    NSMutableDictionary *oldTarget = [_db[targetWxid] mutableCopy];
    BOOL wasDirty = self.dirty;
    if (![self backup_unlocked]) { [_lock unlock]; return NO; }
    NSMutableDictionary *dst = [self bucketForWxid:targetWxid create:YES];
    if (!dst) { [_lock unlock]; return NO; }

    NSInteger srcPts = [src[@"points"] integerValue];
    NSInteger dstPts = [dst[@"points"] integerValue];
    NSInteger srcMet = [src[@"meters"] integerValue];
    NSInteger dstMet = [dst[@"meters"] integerValue];
    dst[@"points"] = @(srcPts + dstPts);
    dst[@"meters"] = @(srcMet + dstMet);
    dst[@"referralCount"] = @([src[@"referralCount"] unsignedIntegerValue] + [dst[@"referralCount"] unsignedIntegerValue]);
    dst[@"redemptionCount"] = @([src[@"redemptionCount"] unsignedIntegerValue] +
                               [dst[@"redemptionCount"] unsignedIntegerValue]);

    // 备注/标签：目标为空才用源的，不覆盖老板已设好的
    if (![dst[@"alias"] isKindOfClass:[NSString class]] || [dst[@"alias"] length] == 0) {
        dst[@"alias"] = src[@"alias"] ?: @"";
    }
    NSDictionary *sourceShipping = [self shippingForWxid:sourceWxid];
    NSMutableDictionary *targetShipping = [[self shippingForWxid:targetWxid] mutableCopy];
    if (![targetShipping[@"address"] length] && [sourceShipping[@"address"] length]) {
        for (NSString *key in @[@"address", @"province", @"recipient", @"phone"])
            targetShipping[key] = sourceShipping[key] ?: @"";
    }
    if (![targetShipping[@"method"] length]) targetShipping[@"method"] = sourceShipping[@"method"];
    for (NSString *key in @[@"express", @"logistics"]) {
        if (![targetShipping[key] length]) targetShipping[key] = sourceShipping[key];
    }
    if (targetShipping.count) dst[@"shipping"] = [targetShipping copy];
    NSMutableArray *tags = [dst[@"tags"] mutableCopy] ?: [NSMutableArray array];
    for (NSString *t in (src[@"tags"] ?: @[])) {
        if (![tags containsObject:t]) [tags addObject:t];
    }
    dst[@"tags"] = tags;
    dst[@"queryAllowed"] = @([dst[@"queryAllowed"] boolValue] || [src[@"queryAllowed"] boolValue]);

    // 流水：按日期归并，保留最新 500 条
    NSMutableArray *merged = [NSMutableArray array];
    [merged addObjectsFromArray:(dst[@"records"] ?: @[])];
    [merged addObjectsFromArray:(src[@"records"] ?: @[])];
    [merged sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"date"] compare:a[@"date"]];
    }];
    if (merged.count > 500) [merged removeObjectsInRange:NSMakeRange(500, merged.count - 500)];
    dst[@"records"] = merged;

    [_db removeObjectForKey:sourceWxid];

    // 记录旧号 -> 新号：客户若还用旧 wxid 发查询，授权/数据仍指向合并后的客户。
    // 之后再把所有原本指向 source 的映射改为指向 target，避免链式查找断在中间。
    NSDictionary *oldMap = [[self mergedMap_unlocked] copy];
    NSMutableDictionary *map = [oldMap mutableCopy];
    map[sourceWxid] = targetWxid;
    for (NSString *k in [map allKeys]) {
        if ([map[k] isEqualToString:sourceWxid]) map[k] = targetWxid;
    }
    BOOL wroteMap = [map writeToFile:[self mergedMapPath] atomically:YES];
    if (!wroteMap || ![self writeDatabase_unlockedWithNotification:YES]) {
        _db[sourceWxid] = src;
        if (oldTarget) _db[targetWxid] = oldTarget; else [_db removeObjectForKey:targetWxid];
        self.dirty = wasDirty;
        if (wroteMap) [oldMap writeToFile:[self mergedMapPath] atomically:YES];
        [_lock unlock];
        return NO;
    }
    self.mergedMap = map;
    NSString *undoCustomer = self.lastUndo[@"before"][@"wxid"];
    if ([undoCustomer isEqualToString:sourceWxid] || [undoCustomer isEqualToString:targetWxid]) {
        self.lastUndo = nil;
        [[NSFileManager defaultManager] removeItemAtPath:[self lastUndoPath] error:nil];
    }
    [self appendOpLog_unlocked:@"合并客户"
                       detail:[NSString stringWithFormat:@"%@ -> %@ (合计 %ld分/%ld米)",
                                sourceWxid, targetWxid, (long)(srcPts + dstPts), (long)(srcMet + dstMet)]];
    [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:WXMemberCustomerDidMergeNotification
            object:self userInfo:@{sourceWxid: targetWxid}];
    });
    return YES;
}

- (NSDictionary<NSString *, NSString *> *)mergedCustomerAliases {
    [_lock lock];
    NSMutableDictionary *aliases = [NSMutableDictionary dictionary];
    for (NSString *source in [self mergedMap_unlocked]) {
        NSString *target = [self resolvedWxidForWxid:source];
        if (![target isEqualToString:source]) aliases[source] = target;
    }
    [_lock unlock];
    return aliases;
}

- (NSString *)resolvedWxidForWxid:(NSString *)wxid {
    if (wxid.length == 0) return wxid;
    [_lock lock];
    NSDictionary *map = [self mergedMap_unlocked];
    NSString *cur = wxid;
    NSMutableSet *seen = [NSMutableSet set];
    // 最多跳 8 层，防止环导致死循环
    for (NSInteger i = 0; i < 8 && !_db[cur]; i++) {
        NSString *next = map[cur];
        if (next.length == 0 || [next isEqualToString:cur] || [seen containsObject:next]) break;
        [seen addObject:next];
        cur = next;
    }
    BOOL found = _db[cur] != nil;
    [_lock unlock];
    return found ? cur : wxid;
}

- (BOOL)deleteWxid:(NSString *)wxid {
    if (wxid.length == 0) return NO;
    [_lock lock];
    if (!_db[wxid] || ![self backup_unlocked]) { [_lock unlock]; return NO; }
    NSMutableDictionary *database = [_db mutableCopy];
    [database removeObjectForKey:wxid];

    // 清掉映射里与被删客户有关的关系，避免查询跳到已不存在的档案
    NSMutableDictionary *map = [[self mergedMap_unlocked] mutableCopy];
    NSArray *keys = [map allKeys];
    for (NSString *k in keys) {
        if ([map[k] isEqualToString:wxid]) [map removeObjectForKey:k];
    }
    [map removeObjectForKey:wxid];
    if (![self replaceDatabase_unlocked:database aliases:map]) { [_lock unlock]; return NO; }
    if ([self.lastUndo[@"before"][@"wxid"] isEqualToString:wxid]) [self clearUndo_unlocked];
    [self appendOpLog_unlocked:@"删除客户" detail:wxid];
    [_lock unlock];
    return YES;
}

- (NSArray<NSString *> *)allWxidsSortedByPoints {
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    [_lock unlock];
    return keys;
}

- (NSInteger)pointsForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger p = [_db[wxid][@"points"] integerValue];
    [_lock unlock];
    return p;
}

- (NSInteger)metersForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger m = [_db[wxid][@"meters"] integerValue];
    [_lock unlock];
    return m;
}

- (void)addMeters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return; }
    NSInteger cur = [b[@"meters"] integerValue] + meters;
    b[@"meters"] = @(cur);

    NSMutableArray *recs = [b[@"records"] mutableCopy] ?: [NSMutableArray array];
    [recs insertObject:@{ @"date":[self nowString], @"delta":@(0),
                          @"note":note ?: @"", @"raw":note ?: @"",
                          @"meters":@(meters) } atIndex:0];
    if (recs.count > 500) [recs removeObjectsInRange:NSMakeRange(500, recs.count - 500)];
    b[@"records"] = recs;

    [self flushAsyncDebounced_unlocked];
    [_lock unlock];
}

- (NSUInteger)totalCount {
    [_lock lock];
    NSUInteger n = _db.count;
    [_lock unlock];
    return n;
}

- (NSUInteger)rankForWxid:(NSString *)wxid {
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger mine = [_db[wxid][@"points"] integerValue];
    NSUInteger rank = 1;
    for (NSString *k in _db) {
        NSInteger p = [_db[k][@"points"] integerValue];
        if (p > mine) rank++;
    }
    [_lock unlock];
    return rank;
}

- (NSArray<WXPointsRecord *> *)recordsForWxid:(NSString *)wxid limit:(NSUInteger)limit {
    if (wxid.length == 0) return @[];
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSArray *arr = _db[wxid][@"records"] ?: @[];
    NSUInteger n = MIN(limit, arr.count);
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *d = arr[i];
        WXPointsRecord *r = [WXPointsRecord new];
        r.date  = d[@"date"]  ?: @"";
        r.note  = d[@"note"]  ?: @"";
        r.raw   = d[@"raw"]   ?: @"";
        r.delta = [d[@"delta"] integerValue];
        r.meters = [d[@"meters"] integerValue];
        r.recordID = d[@"id"];
        r.reversed = [d[@"reversed"] boolValue];
        r.referralCount = [d[@"referralCount"] unsignedIntegerValue];
        r.referralRate = [d[@"referralRate"] unsignedIntegerValue];
        r.kind = d[@"kind"] ?: (r.meters > 0 ? WXMemberPurchaseKind : (r.meters < 0 ? WXMemberReturnKind :
            (r.delta < 0 ? WXMemberDebitKind : WXMemberCreditKind)));
        [out addObject:r];
    }
    [_lock unlock];
    return out;
}

- (NSString *)summaryForWxid:(NSString *)wxid {
    [self flush];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger pts = [self pointsForWxid:wxid];
    NSDictionary *lv = [[WXSettings shared] levelForMeters:[self metersForWxid:wxid]];
    NSMutableString *s = [NSMutableString stringWithFormat:
                          @"【%@】\n当前积分：%ld\n累计净采购：%ld 米\n当前等级：%@\n等级福利：%@\n礼品兑换：%lu 次\n排名：第 %lu 名 / 共 %lu 人\n\n最近流水：\n",
                          [self aliasForWxid:wxid],
                          (long)pts,
                          (long)[self metersForWxid:wxid],
                          lv[@"name"] ?: @"—",
                          lv[@"benefit"] ?: @"—",
                          (unsigned long)[self redemptionCountForWxid:wxid],
                          (unsigned long)[self rankForWxid:wxid],
                          (unsigned long)[self totalCount]];
    NSArray *recs = [self recordsForWxid:wxid limit:8];
    if (recs.count == 0) {
        [s appendString:@"（暂无记录）"];
    } else {
        for (WXPointsRecord *r in recs) {
            if (r.meters != 0) {
                [s appendFormat:@"%@  %ld米  %@\n",
                 r.date, (long)r.meters, r.note];
            } else {
                [s appendFormat:@"%@  %@%ld  %@\n",
                 r.date, r.delta >= 0 ? @"+" : @"", (long)r.delta, r.note];
            }
        }
    }
    return s;
}

- (NSString *)customerQueryReplyForWxid:(NSString *)wxid {
    return [self customerQueryReplyForWxid:wxid contactWxid:wxid];
}

- (NSString *)customerQueryReplyForWxid:(NSString *)wxid contactWxid:(NSString *)contactWxid {
    [_lock lock];
    NSDictionary *bucket = [_db[[self resolvedWxidForWxid:wxid] ?: @""] copy];
    [_lock unlock];
    NSInteger balance = [bucket[@"points"] integerValue];
    WXSettings *settings = [WXSettings shared];
    NSString *tier = [settings levelForMeters:[bucket[@"meters"] integerValue]][@"name"] ?: @"普通会员";
    NSString *salutation = [WXContactHelper salutationForWxid:contactWxid options:settings.salutationOptions
        fallback:settings.salutationFallback];
    return [NSString stringWithFormat:@"%@，您当前有 %ld 积分，会员等级为%@。", salutation, (long)balance, tier];
}

- (NSString *)summaryAll {
    [self flush];
    NSMutableString *s = [NSMutableString stringWithString:@"【全部客户积分】\n"];
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    NSMutableArray<NSDictionary *> *snapshot = [NSMutableArray arrayWithCapacity:keys.count];
    for (NSString *k in keys) {
        [snapshot addObject:@{ @"wxid": k ?: @"", @"points": _db[k][@"points"] ?: @0 }];
    }
    [_lock unlock];
    for (NSDictionary *item in snapshot) {
        [s appendFormat:@"%@ : %ld\n", [self aliasForWxid:item[@"wxid"]], (long)[item[@"points"] integerValue]];
    }
    [s appendFormat:@"\n共 %lu 位客户。文件：%@", (unsigned long)snapshot.count, [self plistPath]];
    return s;
}

#pragma mark - 内部（调用时已持锁）

- (void)flush_unlocked {
    [self writeDatabase_unlockedWithNotification:YES];
}

/// Serializes the latest database while locked. Observers receive only committed writes.
- (BOOL)writeDatabase_unlockedWithNotification:(BOOL)notify {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:_db
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:nil];
    NSString *path = [self plistPath];
    BOOL saved = data && [data writeToFile:path atomically:YES];
    self.dirty = !saved;
    if (!saved || !notify) return saved;

    [WXPluginBridge noteDataBroadcast];
    NSDictionary *info = @{ @"path": path,
                            @"time": [self nowString],
                            @"customerCount": @(_db.count),
                            @"schema": @"wxpoints.datafile.v1" };
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
         postNotificationName:WeChatPointsDataFileDidUpdateNotification object:nil userInfo:info];
    });
    return YES;
}

static NSString *WXEscapeCSVField(NSString *x) {
    NSString *s = [x isKindOfClass:[NSString class]] ? x : @"";
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""];
    s = [s stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    return s;
}

- (void)appendCSV_unlockedDate:(NSString *)date
                          wxid:(NSString *)wxid
                         alias:(NSString *)alias
                         delta:(NSInteger)delta
                        meters:(NSInteger)meters
                          note:(NSString *)note
                           raw:(NSString *)raw {
    NSString *path = [self csvPath];
    BOOL needHeader = ![[NSFileManager defaultManager] fileExistsAtPath:path];
    NSMutableString *line = [NSMutableString string];

    // 兼容旧版 CSV：只读取文件"第一小段"判断表头是否含"米数"，
    // 不再 dataWithContentsOfFile 整表 + componentsSeparatedByString 全量切分（那是 O(全部流水) 的卡顿源）。
    if (!needHeader) {
        NSFileHandle *rh = [NSFileHandle fileHandleForReadingAtPath:path];
        NSData *headData = rh ? [rh readDataOfLength:512] : nil;
        [rh closeFile];
        NSString *headText = [[NSString alloc] initWithData:headData encoding:NSUTF8StringEncoding] ?: @"";
        NSRange nl = [headText rangeOfString:@"\n"];
        NSString *firstLine = nl.location == NSNotFound ? headText : [headText substringToIndex:nl.location];
        if (firstLine.length > 0 && [firstLine rangeOfString:@"米数"].location == NSNotFound) {
            [line appendString:@"\n时间,客户wxid,备注,增减,米数,说明,原指令\n"];
        }
    }
    if (needHeader) [line appendString:@"时间,客户wxid,备注,增减,米数,说明,原指令\n"];
    [line appendFormat:@"%@,%@,\"%@\",%ld,%ld,\"%@\",\"%@\"\n",
     WXEscapeCSVField(date), WXEscapeCSVField(wxid), WXEscapeCSVField(alias),
     (long)delta, (long)meters, WXEscapeCSVField(note), WXEscapeCSVField(raw)];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } else {
        [[line dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
    }
}

#pragma mark - 统计

- (NSDictionary *)statistics {
    [_lock lock];
    NSUInteger customers = _db.count;
    NSInteger totalPoints = 0, totalMeters = 0;
    NSMutableDictionary *levelCount = [NSMutableDictionary dictionary];
    WXSettings *cfg = [WXSettings shared];
    for (NSString *k in _db) {
        NSInteger p = [_db[k][@"points"] integerValue];
        totalPoints += p;
        totalMeters += [_db[k][@"meters"] integerValue];
        NSString *lvName = [cfg levelForMeters:[_db[k][@"meters"] integerValue]][@"name"] ?: @"未分级";
        levelCount[lvName] = @([levelCount[lvName] integerValue] + 1);
    }
    [_lock unlock];
    return @{ @"customers":@(customers),
              @"totalPoints":@(totalPoints),
              @"totalMeters":@(totalMeters),
              @"levels":levelCount };
}

#pragma mark - 导出

static NSString *WXWeeklyMaskedName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return @"会员**";
    NSString *clean = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] precomposedStringWithCanonicalMapping];
    if (!clean.length) return @"会员**";
    NSRange first = [clean rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *initial = [clean substringWithRange:first];
    if ([initial rangeOfString:@"^\\p{L}\\p{M}*$" options:NSRegularExpressionSearch].location == NSNotFound)
        return @"会员**";
    __block NSUInteger characters = 0;
    [clean enumerateSubstringsInRange:NSMakeRange(0, clean.length)
                              options:NSStringEnumerationByComposedCharacterSequences
                           usingBlock:^(NSString *part, NSRange range, NSRange enclosingRange, BOOL *stop) {
        if (++characters == 6) *stop = YES;
    }];
    return [initial stringByPaddingToLength:initial.length + MAX((NSUInteger)1, characters - 1)
                                 withString:@"*" startingAtIndex:0];
}

- (NSDictionary *)weeklyRankingForDate:(NSDate *)date error:(NSError **)error {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    calendar.firstWeekday = 2;
    NSDate *start = nil;
    if (![calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&start interval:NULL forDate:date ?: [NSDate date]]) {
        if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:2
                                           userInfo:@{NSLocalizedDescriptionKey: @"无法计算周次，请重新选择日期。"}];
        return nil;
    }
    NSDate *end = [calendar dateByAddingUnit:NSCalendarUnitDay value:7 toDate:start options:0];
    NSDateFormatter *format = [NSDateFormatter new];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.calendar = calendar;
    format.timeZone = calendar.timeZone;
    format.dateFormat = @"yyyy-MM-dd";
    NSString *monday = [format stringFromDate:start];
    NSString *followingMonday = [format stringFromDate:end];

    [_lock lock];
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithCapacity:_db.count];
    [_db enumerateKeysAndObjectsUsingBlock:^(NSString *wxid, NSDictionary *bucket, BOOL *stop) {
        snapshot[wxid] = [bucket copy];
    }];
    [_lock unlock];

    NSMutableArray<NSDictionary *> *ranked = [NSMutableArray array];
    for (NSString *wxid in snapshot) {
        NSDictionary *bucket = snapshot[wxid];
        NSInteger net = 0;
        for (NSDictionary *record in bucket[@"records"]) {
            if (![record isKindOfClass:[NSDictionary class]]) continue;
            if ([record[@"reversed"] boolValue]) continue;
            if ([record[@"stamp"] isKindOfClass:[NSNumber class]]) {
                NSDate *event = [NSDate dateWithTimeIntervalSince1970:[record[@"stamp"] doubleValue]];
                if ([event compare:start] == NSOrderedAscending || [event compare:end] != NSOrderedAscending) continue;
            } else {
                NSString *stamp = record[@"date"];
                if (![stamp isKindOfClass:[NSString class]] || stamp.length < 10) continue;
                NSString *day = [stamp substringToIndex:10];
                if ([day compare:monday] == NSOrderedAscending || [day compare:followingMonday] != NSOrderedAscending)
                    continue;
            }
            id meters = record[@"meters"];
            if ([meters respondsToSelector:@selector(integerValue)]) net += [meters integerValue];
        }
        if (net > 0) {
            NSDictionary *shipping = [bucket[@"shipping"] isKindOfClass:[NSDictionary class]] ? bucket[@"shipping"] : @{};
            NSString *province = [WXPointsStore shippingProvinceFromAddress:shipping[@"province"]];
            [ranked addObject:@{@"id": wxid, @"meters": @(net), @"alias": bucket[@"alias"] ?: @"", @"province":province}];
        }
    }
    [ranked sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult byMeters = [b[@"meters"] compare:a[@"meters"]];
        return byMeters == NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : byMeters;
    }];

    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN((NSUInteger)10, ranked.count); i++) {
        NSDictionary *row = ranked[i];
        id alias = row[@"alias"];
        NSString *name = [alias isKindOfClass:[NSString class]] ? alias : @"";
        if (!name.length && ![row[@"id"] hasPrefix:@"__"]) {
            NSString *wxid = row[@"id"];
            if ([NSThread isMainThread]) {
                name = [WXContactHelper displayNameForWxid:wxid];
            } else {
                __block NSString *displayName;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    displayName = [WXContactHelper displayNameForWxid:wxid];
                });
                name = displayName;
            }
        }
        [rows addObject:@{ @"name": WXWeeklyMaskedName(name), @"meters":row[@"meters"], @"province":row[@"province"] }];
    }
    return @{ @"monday":monday, @"rows":[rows copy], @"start":start, @"end":end };
}

- (NSString *)exportWeeklyRankingCSVPathForDate:(NSDate *)date error:(NSError **)error {
    NSDictionary *ranking = [self weeklyRankingForDate:date error:error];
    return ranking ? [self exportWeeklyRankingCSV:ranking error:error] : nil;
}

- (NSString *)exportWeeklyRankingCSV:(NSDictionary *)ranking error:(NSError **)error {
    NSArray *rows = ranking[@"rows"];
    NSString *monday = ranking[@"monday"];
    if (!rows.count || !monday.length) {
        if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"所选周没有可上榜的拿货流水。"}];
        return nil;
    }
    NSMutableString *csv = [NSMutableString stringWithString:@"\uFEFF周一,姓名,米数,省份\r\n"];
    for (NSDictionary *row in rows) {
        NSString *province = [WXPointsStore shippingProvinceFromAddress:row[@"province"]];
        [csv appendFormat:@"%@,%@,%@,%@\r\n", monday, row[@"name"], row[@"meters"], province];
    }
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error])
        return nil;
    NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"商城周榜-%@.csv", monday]];
    return [csv writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error] ? path : nil;
}

- (NSArray *)sortedKeys_unlocked {
    return [_db.allKeys sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [_db[b][@"points"] compare:_db[a][@"points"]];
    }];
}

- (NSString *)exportCSVPath {
    [self flush];
    // 先在锁内摘出快照，避免锁内做 KVC/通讯录读取（耗时）阻塞
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    NSMutableArray *snapshot = [NSMutableArray array];
    NSUInteger rank = 1;
    for (NSString *k in keys) {
        NSDictionary *b = _db[k] ?: @{};
        [snapshot addObject:@{
            @"wxid": k ?: @"",
            @"alias": b[@"alias"] ?: @"",
            @"tags": [b[@"tags"] isKindOfClass:[NSArray class]] ? b[@"tags"] : @[],
            @"points": b[@"points"] ?: @(0),
            @"meters": b[@"meters"] ?: @(0),
            @"redemptionCount": b[@"redemptionCount"] ?: @0,
            @"rank": @(rank++),
            @"records": b[@"records"] ?: @[]
        }];
    }
    [_lock unlock];

    WXSettings *settings = [WXSettings shared];
    NSMutableString *csv = [NSMutableString stringWithString:@"客户名称,识别码(wxid),标签,积分,累计米数,排名,会员等级,兑换次数\n"];
    for (NSDictionary *row in snapshot) {
        NSString *wxid = row[@"wxid"] ?: @"";
        // 客户名称：后台备注 > 微信通讯录显示名 > wxid 后8位
        NSString *name = WXEscapeCSVField([self aliasForWxid:wxid]);
        NSString *wxidEscaped = WXEscapeCSVField(wxid);
        NSString *tagText = WXEscapeCSVField([(NSArray *)row[@"tags"] componentsJoinedByString:@"/"]);
        NSInteger meters = [row[@"meters"] integerValue];
        NSString *tier = WXEscapeCSVField([settings levelForMeters:meters][@"name"] ?: @"普通会员");
        [csv appendFormat:@"\"%@\",\"%@\",\"%@\",%ld,%ld,%lu,\"%@\",%lu\n",
         name, wxidEscaped, tagText,
         (long)[row[@"points"] integerValue],
         (long)meters, (unsigned long)[row[@"rank"] integerValue], tier,
         (unsigned long)[row[@"redemptionCount"] unsignedIntegerValue]];
    }
    [csv appendString:@"\n--- 流水明细 ---\n时间,客户名称,识别码(wxid),积分变化,米数变化,说明\n"];
    NSDateFormatter *stampFmt = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
    for (NSDictionary *row in snapshot) {
        NSString *wxid = row[@"wxid"] ?: @"";
        NSString *name = WXEscapeCSVField([self aliasForWxid:wxid]);
        NSString *wxidEscaped = WXEscapeCSVField(wxid);
        for (NSDictionary *r in (NSArray *)row[@"records"]) {
            if (![r isKindOfClass:[NSDictionary class]] || [r[@"reversed"] boolValue]) continue;
            NSString *dateText = [r[@"stamp"] isKindOfClass:[NSNumber class]]
                ? [stampFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:[r[@"stamp"] doubleValue]]]
                : ([r[@"date"] isKindOfClass:[NSString class]] ? r[@"date"] : @"");
            NSString *note = WXEscapeCSVField(r[@"note"]);
            [csv appendFormat:@"%@,\"%@\",\"%@\",%ld,%ld,\"%@\"\n",
             WXEscapeCSVField(dateText), name, wxidEscaped,
             (long)[r[@"delta"] integerValue],
             (long)[r[@"meters"] integerValue], note];
        }
    }

    NSString *exportDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:exportDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [exportDir stringByAppendingPathComponent:@"WeChatPoints_积分表.csv"];
    if (![csv writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    [self appendOpLog:@"导出数据" detail:@"CSV 积分表（含客户名称/识别码/标签）"];
    return path;
}

- (NSString *)exportTextPath {
    [self flush];
    NSMutableString *txt = [NSMutableString string];
    [txt appendFormat:@"微信会员积分数据导出\n导出时间：%@\n\n", [self nowString]];
    [txt appendString:[self summaryAll]];
    [txt appendString:@"\n\n========== 客户明细 ==========\n\n"];
    [_lock lock];
    NSArray *keys = [[self sortedKeys_unlocked] copy];
    [_lock unlock];
    for (NSString *k in keys) {
        [txt appendString:[self summaryForWxid:k]];
        [txt appendString:@"\n------------------------\n\n"];
    }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"WeChatPoints_完整报告.txt"];
    if (![txt writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    [self appendOpLog:@"导出数据" detail:@"完整报告"];
    return path;
}

#pragma mark - 备份 / 恢复 / 清空

- (NSString *)backupDirectory {
    NSString *dir = [[self dataDirectory] stringByAppendingPathComponent:@"backups"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (BOOL)backup_unlocked {
    NSDictionary *snapshot = @{@"schema":@"wxpoints.backup.v2", @"ledger":_db, @"aliases":[self mergedMap_unlocked]};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:snapshot
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [self saveBackup_unlocked:data];
}

- (BOOL)saveBackup_unlocked:(NSData *)data {
    if (!data.length) return NO;
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd_HHmmss_SSS");
    NSString *name = [NSString stringWithFormat:@"backup_%@_%@.plist", [f stringFromDate:[NSDate date]], [NSUUID UUID].UUIDString];
    NSString *dst = [[self backupDirectory] stringByAppendingPathComponent:name];
    if (![data writeToFile:dst atomically:YES]) return NO;

    // 只留最近 10 份（每日+升级备份，多留几份更安全）
    NSArray *files = [self backupFiles];
    if (files.count > 10) {
        for (NSUInteger i = 10; i < files.count; i++) {
            [[NSFileManager defaultManager] removeItemAtPath:
             [[self backupDirectory] stringByAppendingPathComponent:files[i]] error:nil];
        }
    }
    return YES;
}

- (NSArray<NSString *> *)backupFiles {
    NSArray *raw = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self backupDirectory] error:nil] ?: @[];
    NSArray *plist = [raw filteredArrayUsingPredicate:
                      [NSPredicate predicateWithFormat:@"pathExtension == 'plist'"]];
    return [plist sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [b compare:a];   // 时间倒序（文件名含时间戳）
    }];
}

- (BOOL)restoreFromBackup:(NSString *)fileName {
    if (![[self backupFiles] containsObject:fileName ?: @""]) return NO;
    NSString *path = [[self backupDirectory] stringByAppendingPathComponent:fileName];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return NO;
    NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data
                                                                options:NSPropertyListMutableContainers
                                                                 format:NULL error:nil];
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    BOOL versioned = [d[@"schema"] isEqual:@"wxpoints.backup.v2"];
    NSDictionary *ledger = versioned ? d[@"ledger"] : d;
    if (![ledger isKindOfClass:[NSDictionary class]] ||
        (versioned && ![d[@"aliases"] isKindOfClass:[NSDictionary class]])) return NO;
    for (id bucket in ledger.allValues) {
        if (![bucket isKindOfClass:[NSDictionary class]]) return NO;
        if (bucket[@"records"] && ![bucket[@"records"] isKindOfClass:[NSArray class]]) return NO;
    }
    [_lock lock];
    NSDictionary *previousAliases = versioned ? d[@"aliases"] : [self mergedMap_unlocked];
    NSMutableDictionary *aliases = [NSMutableDictionary dictionary];
    for (NSString *source in previousAliases) {
        id target = previousAliases[source];
        if (!ledger[source] && [target isKindOfClass:[NSString class]] && ledger[target]) aliases[source] = target;
    }
    if (![self backup_unlocked] || ![self replaceDatabase_unlocked:ledger aliases:aliases]) { [_lock unlock]; return NO; }
    [self clearUndo_unlocked];
    [self appendOpLog_unlocked:@"恢复备份" detail:fileName];
    [_lock unlock];
    return YES;
}

- (BOOL)deleteBackupFile:(NSString *)fileName {
    if (fileName.length == 0) return NO;
    // 只允许删备份目录里的纯文件名，防路径拼接
    if ([fileName rangeOfString:@"/"].location != NSNotFound ||
        [fileName rangeOfString:@"\\"].location != NSNotFound) return NO;
    NSString *path = [[self backupDirectory] stringByAppendingPathComponent:fileName];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return NO;
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    if (ok) [self appendOpLog:@"删除备份" detail:fileName];
    return ok;
}

- (BOOL)clearAllData {
    [_lock lock];
    if (![self backup_unlocked] || ![self replaceDatabase_unlocked:@{} aliases:@{}]) { [_lock unlock]; return NO; }
    [[NSFileManager defaultManager] removeItemAtPath:[self csvPath] error:nil];
    [self clearUndo_unlocked];
    [self appendOpLog_unlocked:@"清空数据" detail:@"已自动备份，可从备份恢复"];
    [_lock unlock];
    return YES;
}

- (void)clearUndo_unlocked {
    self.lastUndo = nil;
    [[NSFileManager defaultManager] removeItemAtPath:[self lastUndoPath] error:nil];
}

- (BOOL)replaceDatabase_unlocked:(NSDictionary *)database aliases:(NSDictionary *)aliases {
    NSDictionary *previousAliases = [[self mergedMap_unlocked] copy];
    BOOL changedAliases = ![aliases isEqual:previousAliases];
    if (changedAliases && ![aliases writeToFile:[self mergedMapPath] atomically:YES]) return NO;
    NSDictionary *previous = [_db copy];
    BOOL wasDirty = self.dirty;
    [_db setDictionary:database];
    if (![self writeDatabase_unlockedWithNotification:YES]) {
        [_db setDictionary:previous];
        if (changedAliases) [previousAliases writeToFile:[self mergedMapPath] atomically:YES];
        self.dirty = wasDirty;
        return NO;
    }
    self.mergedMap = [aliases mutableCopy];
    return YES;
}

#pragma mark - 操作日志

- (NSString *)opLogPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_oplog.plist"];
}

- (NSArray<NSDictionary *> *)operationLogs_unlocked {
    if (!self.cachedOperationLogs) self.cachedOperationLogs = [NSArray arrayWithContentsOfFile:[self opLogPath]] ?: @[];
    return self.cachedOperationLogs;
}

- (NSArray<NSDictionary *> *)operationLogs {
    [_lock lock];
    NSArray *logs = [self operationLogs_unlocked];
    [_lock unlock];
    return logs;
}

- (void)appendOpLog:(NSString *)action detail:(NSString *)detail {
    [_lock lock];
    [self appendOpLog_unlocked:action detail:detail];
    [_lock unlock];
}

- (void)appendOpLog_unlocked:(NSString *)action detail:(NSString *)detail {
    NSMutableArray *logs = [[self operationLogs_unlocked] mutableCopy];
    if (detail.length > 2048) {
        NSRange last = [detail rangeOfComposedCharacterSequenceAtIndex:2047];
        detail = [[detail substringToIndex:last.location] stringByAppendingString:@"…"];
    }
    [logs insertObject:@{ @"date":[self nowString], @"action":action ?: @"", @"detail":detail ?: @"" } atIndex:0];
    if (logs.count > 200) [logs removeObjectsInRange:NSMakeRange(200, logs.count - 200)];
    if ([logs writeToFile:[self opLogPath] atomically:YES]) self.cachedOperationLogs = logs;
}

- (void)clearOperationLogs {
    [_lock lock];
    [[NSFileManager defaultManager] removeItemAtPath:[self opLogPath] error:nil];
    self.cachedOperationLogs = nil;
    [self appendOpLog_unlocked:@"清除日志" detail:@"操作日志已清空"];
    [_lock unlock];
}

#pragma mark - 复购提醒

- (NSString *)lastPurchaseDateForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *b = _db[wxid];
    NSString *last = nil;
    for (NSDictionary *r in (b[@"records"] ?: @[])) {
        if ([r[@"reversed"] boolValue]) continue;
        NSInteger m = [r[@"meters"] integerValue];
        if (m <= 0) continue;
        NSString *d = r[@"date"];
        if (d.length > 0) { last = d; break; }   // records 最新在前
    }
    [_lock unlock];
    return last;
}

@end
