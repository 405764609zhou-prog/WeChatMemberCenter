#import "WXFreightStore.h"
#import "WXConfig.h"
#import "WXPointsStore.h"

NSString * const WXFreightDidChangeNotification = @"WXFreightDidChangeNotification";

@interface WXFreightStore ()
@property (nonatomic, copy) NSString *path;
@end

@implementation WXFreightStore

+ (instancetype)shared {
    static WXFreightStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [self new];
        NSString *base = nil;
        if (kWXAppGroupID.length > 0) {
            NSURL *u = [[NSFileManager defaultManager]
                        containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
            if (u) base = u.path;
        }
        if (!base) base = NSHomeDirectory();
        store.path = [base stringByAppendingPathComponent:@"Library/WeChatPoints/freight-v1.plist"];
    });
    return store;
}

+ (NSInteger)centsFromAmount:(NSString *)amount {
    NSString *clean = [amount stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length ||
        [clean rangeOfString:@"^[0-9]{1,9}(\\.[0-9]{1,2})?$" options:NSRegularExpressionSearch].location == NSNotFound) return 0;
    NSArray<NSString *> *parts = [clean componentsSeparatedByString:@"."];
    NSString *fraction = parts.count == 2 ? parts.lastObject : @"";
    return parts.firstObject.integerValue * 100 + fraction.integerValue * (fraction.length == 1 ? 10 : 1);
}

+ (NSString *)amountFromCents:(NSInteger)cents {
    NSInteger absCents = labs(cents);
    NSString *sign = cents < 0 ? @"-" : @"";
    return [NSString stringWithFormat:@"%@%ld.%02ld", sign, (long)(absCents / 100), (long)(absCents % 100)];
}

+ (NSString *)expirationSummaryForAccount:(NSDictionary *)account {
    if (!account.count) return @"暂无法读取";
    if ([account[@"balance"] integerValue] <= 0) return @"暂无可用补贴";
    NSDate *end = account[@"nextExpiration"];
    if (!end) return @"永久有效";
    return [NSString stringWithFormat:@"%@ 到期 %@ 元", [self labelForExpiration:end],
        [self amountFromCents:[account[@"expiring"] integerValue]]];
}

+ (NSString *)labelForExpiration:(NSDate *)end {
    if (!end) return @"永久有效";
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyy-MM-dd";
    return [formatter stringFromDate:[end dateByAddingTimeInterval:-1]];
}

+ (NSDate *)expirationFromDate:(NSDate *)date preset:(NSString *)preset customDay:(NSDate *)customDay {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    if ([preset isEqualToString:@"custom"] && customDay) {
        return [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:[calendar startOfDayForDate:customDay] options:0];
    }
    if ([preset isEqualToString:@"30d"]) {
        NSDate *day = [calendar startOfDayForDate:date];
        return [calendar dateByAddingUnit:NSCalendarUnitDay value:30 toDate:day options:0];
    }
    if ([preset isEqualToString:@"90d"]) {
        NSDate *day = [calendar startOfDayForDate:date];
        return [calendar dateByAddingUnit:NSCalendarUnitDay value:90 toDate:day options:0];
    }
    if ([preset isEqualToString:@"yearEnd"]) {
        NSDate *yearStart = nil;
        if (![calendar rangeOfUnit:NSCalendarUnitYear startDate:&yearStart interval:NULL forDate:date]) return nil;
        return [calendar dateByAddingUnit:NSCalendarUnitYear value:1 toDate:yearStart options:0];
    }
    NSDate *monthStart;
    if (![calendar rangeOfUnit:NSCalendarUnitMonth startDate:&monthStart interval:NULL forDate:date]) return nil;
    if ([preset isEqualToString:@"month"]) {
        return [calendar dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:monthStart options:0];
    }
    if ([preset isEqualToString:@"nextMonth"]) {
        return [calendar dateByAddingUnit:NSCalendarUnitMonth value:2 toDate:monthStart options:0];
    }
    return nil;
}

+ (NSDate *)defaultExpirationFromDate:(NSDate *)date {
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    NSString *preset = [settings stringForKey:@"WXFreightDefaultExpiration"] ?: @"permanent";
    id stored = [settings objectForKey:@"WXFreightDefaultCustomDay"];
    return [self expirationFromDate:date preset:preset customDay:[stored isKindOfClass:NSDate.class] ? stored : nil];
}

- (NSMutableDictionary *)readState {
    NSError *error;
    NSData *data = [NSData dataWithContentsOfFile:self.path options:0 error:&error];
    if (!data) {
        if (error.code != NSFileReadNoSuchFileError || ![error.domain isEqualToString:NSCocoaErrorDomain]) return nil;
        return [@{@"accounts":[NSMutableDictionary dictionary], @"operations":[NSMutableDictionary dictionary]} mutableCopy];
    }
    id state = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:NULL error:NULL];
    if (![state isKindOfClass:NSMutableDictionary.class] ||
        ![state[@"accounts"] isKindOfClass:NSMutableDictionary.class] ||
        ![state[@"operations"] isKindOfClass:NSMutableDictionary.class]) return nil;
    return state;
}

- (BOOL)saveState:(NSDictionary *)state {
    if (WXMemberRecoveryBlocked()) return NO;
    if (![NSFileManager.defaultManager createDirectoryAtPath:self.path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:NULL]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return [data writeToFile:self.path options:NSDataWritingAtomic error:NULL];
}

- (NSMutableDictionary *)accountForCustomer:(NSString *)customer state:(NSMutableDictionary *)state {
    NSMutableDictionary *accounts = state[@"accounts"];
    NSMutableDictionary *account = accounts[customer];
    if (!account && accounts) {
        account = [@{@"lots":[NSMutableArray array], @"ledger":[NSMutableArray array]} mutableCopy];
        accounts[customer] = account;
    }
    return account;
}

- (NSInteger)balance:(NSDictionary *)account {
    NSInteger balance = 0;
    for (NSDictionary *lot in account[@"lots"]) balance += [lot[@"remaining"] integerValue];
    return balance;
}

- (NSDictionary *)entry:(NSString *)kind cents:(NSInteger)cents customer:(NSString *)customer before:(NSInteger)before
                    date:(NSDate *)date source:(NSString *)source note:(NSString *)note operation:(NSString *)operation
                   batch:(NSString *)batch validUntil:(NSDate *)until {
    BOOL increases = [kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"];
    NSMutableDictionary *entry = [@{
        @"id":operation, @"customer":customer, @"kind":kind, @"cents":@(cents), @"before":@(before),
        @"after":@(before + (increases ? cents : -cents)), @"source":source, @"note":note ?: @"",
        @"date":date, @"batch":batch ?: @""
    } mutableCopy];
    if (until) entry[@"expiresAt"] = until;
    return entry;
}

- (BOOL)expireForCustomer:(NSString *)customer account:(NSMutableDictionary *)account at:(NSDate *)date {
    BOOL changed = NO;
    NSInteger balance = [self balance:account];
    for (NSMutableDictionary *lot in account[@"lots"]) {
        NSInteger remaining = [lot[@"remaining"] integerValue];
        NSDate *until = lot[@"expiresAt"];
        if (!remaining || !until || [until compare:date] == NSOrderedDescending) continue;
        NSString *operation = [@"expiry-" stringByAppendingString:lot[@"id"]];
        NSMutableDictionary *entry = [[self entry:@"expire" cents:remaining customer:customer before:balance
            date:until source:@"expiration" note:nil operation:operation batch:nil validUntil:until] mutableCopy];
        entry[@"grantedAt"] = lot[@"grantedAt"];
        [account[@"ledger"] addObject:entry];
        lot[@"remaining"] = @0;
        balance -= remaining;
        changed = YES;
    }
    return changed;
}

- (NSDictionary *)recordGrant:(NSString *)kind cents:(NSInteger)cents customer:(NSString *)customer
                      account:(NSMutableDictionary *)account expiresAt:(NSDate *)expiresAt source:(NSString *)source
                         note:(NSString *)note operation:(NSString *)operation batch:(NSString *)batch at:(NSDate *)date {
    NSMutableDictionary *entry = [[self entry:kind cents:cents customer:customer before:[self balance:account]
        date:date source:source note:note operation:operation batch:batch validUntil:expiresAt] mutableCopy];
    NSMutableDictionary *lot = [@{@"id":operation, @"remaining":@(cents), @"grantedAt":date} mutableCopy];
    if (expiresAt) lot[@"expiresAt"] = expiresAt;
    entry[@"grantedAt"] = date;
    [account[@"lots"] addObject:lot];
    [account[@"ledger"] addObject:entry];
    return entry;
}

- (NSDictionary *)recordDebitCents:(NSInteger)cents customer:(NSString *)customer
                           account:(NSMutableDictionary *)account source:(NSString *)source
                              note:(NSString *)note operation:(NSString *)operation
                             batch:(NSString *)batch at:(NSDate *)date {
    NSInteger before = [self balance:account];
    NSMutableDictionary *debit = [[self entry:@"debit" cents:cents customer:customer before:before
        date:date source:source note:note operation:operation batch:batch validUntil:nil] mutableCopy];
    NSArray *ordered = [account[@"lots"] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSDate *aEnd = a[@"expiresAt"] ?: NSDate.distantFuture;
        NSDate *bEnd = b[@"expiresAt"] ?: NSDate.distantFuture;
        NSComparisonResult order = [aEnd compare:bEnd];
        return order == NSOrderedSame ? [a[@"grantedAt"] compare:b[@"grantedAt"]] : order;
    }];
    NSInteger left = cents;
    NSMutableArray *allocations = [NSMutableArray array];
    for (NSMutableDictionary *lot in ordered) {
        NSInteger remaining = [lot[@"remaining"] integerValue];
        NSInteger used = MIN(remaining, left);
        if (used == 0) continue;
        lot[@"remaining"] = @(remaining - used);
        NSMutableDictionary *allocation = [@{@"lot":lot[@"id"], @"cents":@(used), @"grantedAt":lot[@"grantedAt"]} mutableCopy];
        if (lot[@"expiresAt"]) allocation[@"expiresAt"] = lot[@"expiresAt"];
        [allocations addObject:allocation];
        left -= used;
        if (!left) break;
    }
    debit[@"allocations"] = allocations;
    [account[@"ledger"] addObject:debit];
    return debit;
}

- (NSDictionary *)grantBatch:(NSString *)batch customers:(NSArray<NSString *> *)customers
                       cents:(NSInteger)cents expiresAt:(NSDate *)expiresAt note:(NSString *)note at:(NSDate *)date {
    NSArray *unique = [NSOrderedSet orderedSetWithArray:customers].array;
    if (!batch.length || !unique.count || cents <= 0 || unique.count > (NSUInteger)(NSIntegerMax / cents)) {
        return @{@"error":@"没有可发放的客户，或金额无效。"};
    }
    NSDictionary *summary;
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return @{@"error":@"无法读取本机运费账户。"};
        NSMutableDictionary *batches = state[@"batches"];
        if (!batches) state[@"batches"] = batches = [NSMutableDictionary dictionary];
        NSDictionary *prior = batches[batch];
        if (prior) {
            if (![prior[@"customers"] isEqual:unique] || ![prior[@"perCustomer"] isEqual:@(cents)] ||
                ![(prior[@"expiresAt"] ?: NSNull.null) isEqual:(expiresAt ?: NSNull.null)] ||
                ![prior[@"note"] isEqual:(note ?: @"")]) return @{@"error":@"这个批次已用于另一项发放。"};
            return prior;
        }
        if (expiresAt && [expiresAt compare:date] != NSOrderedDescending) return @{@"error":@"所选有效期已经结束。"};
        NSMutableDictionary *operations = state[@"operations"];
        for (NSString *customer in unique) {
            if (!customer.length) return @{@"error":@"存在无效客户编号，本批未入账。"};
            NSString *operation = [NSString stringWithFormat:@"batch:%@:%@", batch, customer];
            if (operations[operation]) return @{@"error":@"发现重复的流水编号，本批未入账。"};
            NSMutableDictionary *account = [self accountForCustomer:customer state:state];
            [self expireForCustomer:customer account:account at:date];
            if ([self balance:account] > NSIntegerMax - cents) return @{@"error":@"有客户余额超出上限，本批未入账。"};
            operations[operation] = [self recordGrant:@"grant" cents:cents customer:customer account:account expiresAt:expiresAt
                source:@"batch_grant" note:note operation:operation batch:batch at:date];
        }
        NSMutableDictionary *record = [@{@"kind":@"grant", @"date":(date ?: NSDate.date), @"customers":unique, @"perCustomer":@(cents), @"total":@(cents * (NSInteger)unique.count),
            @"success":@(unique.count), @"skipped":@(customers.count - unique.count), @"failed":@0, @"note":note ?: @""} mutableCopy];
        if (expiresAt) record[@"expiresAt"] = expiresAt;
        batches[batch] = record;
        if (![self saveState:state]) return @{@"error":@"保存失败，本批未入账。"};
        summary = record;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:nil];
    });
    return summary;
}

- (NSDictionary *)previewDebitBatchForCustomers:(NSArray<NSString *> *)customers
                                          cents:(NSInteger)cents at:(NSDate *)date {
    NSArray *unique = [NSOrderedSet orderedSetWithArray:customers ?: @[]].array;
    NSDictionary<NSString *, NSNumber *> *balances = [self balancesAt:(date ?: NSDate.date)] ?: @{};
    NSUInteger effectiveCount = 0, fullCount = 0, partialCount = 0, zeroCount = 0;
    NSInteger actualTotal = 0;
    for (NSString *customer in unique) {
        NSInteger bal = [balances[customer] integerValue];
        if (bal <= 0) {
            zeroCount++;
        } else if (cents > 0) {
            NSInteger deduct = MIN(bal, cents);
            effectiveCount++;
            if (bal < cents) partialCount++; else fullCount++;
            actualTotal += deduct;
        }
    }
    NSInteger requestedTotal = (cents > 0 && unique.count <= (NSUInteger)(NSIntegerMax / cents))
        ? cents * (NSInteger)unique.count : 0;
    return @{
        @"targetCount": @(unique.count),
        @"effectiveCount": @(effectiveCount),
        @"fullCount": @(fullCount),
        @"partialCount": @(partialCount),
        @"zeroCount": @(zeroCount),
        @"requestedTotal": @(requestedTotal),
        @"actualTotal": @(actualTotal)
    };
}

- (NSDictionary *)debitBatch:(NSString *)batch customers:(NSArray<NSString *> *)customers
                       cents:(NSInteger)cents note:(NSString *)note at:(NSDate *)date {
    NSArray *unique = [NSOrderedSet orderedSetWithArray:customers].array;
    if (!batch.length || !unique.count || cents <= 0) {
        return @{@"error":@"没有可扣除的客户，或金额无效。"};
    }
    NSDictionary *summary;
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return @{@"error":@"无法读取本机运费账户。"};
        NSMutableDictionary *batches = state[@"batches"];
        if (!batches) state[@"batches"] = batches = [NSMutableDictionary dictionary];
        NSDictionary *prior = batches[batch];
        if (prior) {
            if (![prior[@"customers"] isEqual:unique] || ![prior[@"perCustomer"] isEqual:@(cents)] ||
                ![prior[@"note"] isEqual:(note ?: @"")]) return @{@"error":@"这个批次已用于另一项扣除。"};
            return prior;
        }
        NSMutableDictionary *operations = state[@"operations"];
        NSUInteger effectiveCount = 0, partialCount = 0, zeroCount = 0;
        NSInteger actualTotal = 0;
        NSMutableArray *affected = [NSMutableArray array];
        for (NSString *customer in unique) {
            if (!customer.length) return @{@"error":@"存在无效客户编号，本批未入账。"};
            NSString *operation = [NSString stringWithFormat:@"batch_debit:%@:%@", batch, customer];
            if (operations[operation]) return @{@"error":@"发现重复的流水编号，本批未入账。"};
            NSMutableDictionary *account = [self accountForCustomer:customer state:state];
            [self expireForCustomer:customer account:account at:date];
            NSInteger before = [self balance:account];
            if (before <= 0) {
                zeroCount++;
                continue;
            }
            NSInteger deduct = MIN(before, cents);
            if (before < cents) partialCount++;
            operations[operation] = [self recordDebitCents:deduct customer:customer account:account
                source:@"batch_debit" note:note operation:operation batch:batch at:date];
            effectiveCount++;
            actualTotal += deduct;
            [affected addObject:customer];
        }
        if (effectiveCount == 0) {
            return @{@"error":@"所选客户当前均无可用运费余额，未执行扣除。"};
        }
        NSDictionary *record = @{
            @"kind": @"debit",
            @"date": (date ?: NSDate.date),
            @"customers": unique,
            @"affectedCustomers": affected,
            @"perCustomer": @(cents),
            @"total": @(actualTotal),
            @"success": @(effectiveCount),
            @"partial": @(partialCount),
            @"zeroBalance": @(zeroCount),
            @"skipped": @(zeroCount + (customers.count - unique.count)),
            @"failed": @0,
            @"note": note ?: @""
        };
        batches[batch] = record;
        if (![self saveState:state]) return @{@"error":@"保存失败，本批未入账。"};
        summary = record;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:nil];
    });
    return summary;
}

- (NSDictionary *)grantEntryForBatch:(NSString *)batch customer:(NSString *)customer {
    if (!batch.length || !customer.length) return nil;
    NSString *operation = [NSString stringWithFormat:@"batch:%@:%@", batch, customer];
    @synchronized (self) { return [self readState][@"operations"][operation]; }
}

- (NSDictionary *)debitEntryForBatch:(NSString *)batch customer:(NSString *)customer {
    if (!batch.length || !customer.length) return nil;
    NSString *operation = [NSString stringWithFormat:@"batch_debit:%@:%@", batch, customer];
    @synchronized (self) { return [self readState][@"operations"][operation]; }
}


+ (NSString *)beijingDayKeyForDate:(NSDate *)date {
    if (![date isKindOfClass:NSDate.class]) return @"";
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    fmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    fmt.dateFormat = @"yyyy-MM-dd";
    return [fmt stringFromDate:date] ?: @"";
}

- (NSDictionary *)sameDayDuplicateBatchForKind:(NSString *)kind
                                    customers:(NSArray<NSString *> *)customers
                                        cents:(NSInteger)cents
                                           at:(NSDate *)date {
    if (!kind.length || !customers.count || cents <= 0) return nil;
    NSString *targetDay = [[self class] beijingDayKeyForDate:(date ?: NSDate.date)];
    if (!targetDay.length) return nil;
    NSSet<NSString *> *targetSet = [NSSet setWithArray:customers];

    @synchronized (self) {
        NSDictionary *state = [self readState];
        NSDictionary *batches = [state[@"batches"] isKindOfClass:NSDictionary.class] ? state[@"batches"] : nil;
        if (!batches.count) return nil;

        NSDictionary *latestMatch = nil;
        NSDate *latestDate = nil;
        for (NSString *batchId in batches) {
            NSDictionary *rec = batches[batchId];
            if (![rec isKindOfClass:NSDictionary.class]) continue;
            NSString *recKind = [rec[@"kind"] isKindOfClass:NSString.class] ? rec[@"kind"] : @"grant";
            if (![recKind isEqualToString:kind]) continue;
            if ([rec[@"perCustomer"] integerValue] != cents) continue;
            NSArray *recCustomers = [rec[@"customers"] isKindOfClass:NSArray.class] ? rec[@"customers"] : nil;
            if (!recCustomers.count) continue;
            if (![[NSSet setWithArray:recCustomers] isEqualToSet:targetSet]) continue;

            NSDate *recDate = [rec[@"date"] isKindOfClass:NSDate.class] ? rec[@"date"] : nil;
            if (!recDate && recCustomers.count > 0) {
                NSString *firstCust = recCustomers.firstObject;
                NSString *opKey = [recKind isEqualToString:@"debit"]
                    ? [NSString stringWithFormat:@"batch_debit:%@:%@", batchId, firstCust]
                    : [NSString stringWithFormat:@"batch:%@:%@", batchId, firstCust];
                NSDictionary *op = state[@"operations"][opKey];
                if ([op[@"date"] isKindOfClass:NSDate.class]) recDate = op[@"date"];
            }
            if (!recDate || ![[[self class] beijingDayKeyForDate:recDate] isEqualToString:targetDay]) continue;

            if (!latestDate || [recDate compare:latestDate] == NSOrderedDescending) {
                latestDate = recDate;
                NSMutableDictionary *copy = [rec mutableCopy];
                copy[@"batchId"] = batchId;
                copy[@"date"] = recDate;
                latestMatch = [copy copy];
            }
        }
        return latestMatch;
    }
}

- (BOOL)mergeCustomer:(NSString *)sourceWxid intoCustomer:(NSString *)targetWxid {
    return [self mergeCustomer:sourceWxid intoCustomer:targetWxid notify:YES];
}

- (BOOL)mergeCustomer:(NSString *)sourceWxid intoCustomer:(NSString *)targetWxid notify:(BOOL)notify {
    if (!sourceWxid.length || !targetWxid.length || [sourceWxid isEqualToString:targetWxid]) return NO;
    BOOL changed = NO;
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return NO;
        NSMutableDictionary *accounts = state[@"accounts"];
        NSMutableDictionary *src = accounts[sourceWxid];
        if (!src) return YES;
        NSMutableDictionary *dst = [self accountForCustomer:targetWxid state:state];
        NSArray *srcLots = [src[@"lots"] isKindOfClass:NSArray.class] ? src[@"lots"] : @[];
        NSArray *srcLedger = [src[@"ledger"] isKindOfClass:NSArray.class] ? src[@"ledger"] : @[];
        [dst[@"lots"] addObjectsFromArray:srcLots];
        [dst[@"ledger"] addObjectsFromArray:srcLedger];
        [dst[@"ledger"] sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSDate *da = [a[@"date"] isKindOfClass:NSDate.class] ? a[@"date"] : NSDate.distantPast;
            NSDate *db = [b[@"date"] isKindOfClass:NSDate.class] ? b[@"date"] : NSDate.distantPast;
            return [da compare:db];
        }];
        [accounts removeObjectForKey:sourceWxid];
        changed = [self saveState:state];
    }
    if (changed && notify) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:targetWxid];
        });
    }
    return changed;
}

- (NSDictionary *)readOnlyOrderFreightForCustomer:(NSString *)customer at:(NSDate *)date {
    if (!customer.length) return @{};
    @synchronized (self) {
        NSDictionary *account = [self readState][@"accounts"][customer];
        NSInteger cents = 0;
        NSDate *lastGrant = nil;
        for (NSDictionary *lot in account[@"lots"]) {
            NSDate *end = lot[@"expiresAt"];
            if (!end || [end compare:date] == NSOrderedDescending) cents += [lot[@"remaining"] integerValue];
        }
        for (NSDictionary *entry in account[@"ledger"]) {
            NSDate *issued = entry[@"date"];
            if ([entry[@"kind"] isEqual:@"grant"] && [issued isKindOfClass:NSDate.class])
                lastGrant = lastGrant ? [lastGrant laterDate:issued] : issued;
        }
        return lastGrant ? @{@"balance":@(cents), @"lastGrant":lastGrant} : @{@"balance":@(cents)};
    }
}

- (NSDictionary *)readOnlySummaryForCustomer:(NSString *)customer at:(NSDate *)date {
    if (!customer.length) return @{};
    @synchronized (self) {
        NSDictionary *account = [self readState][@"accounts"][customer];
        if (!account) return @{};
        NSInteger balance = 0, granted = 0, used = 0, expired = 0, expiring = 0;
        NSDate *next = nil;
        for (NSDictionary *entry in account[@"ledger"]) {
            NSString *kind = entry[@"kind"];
            NSInteger cents = [entry[@"cents"] integerValue];
            if ([kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"]) granted += cents;
            else if ([kind isEqualToString:@"expire"]) expired += cents;
            else used += cents;
        }
        for (NSDictionary *lot in account[@"lots"]) {
            NSDate *until = lot[@"expiresAt"];
            NSInteger remaining = [lot[@"remaining"] integerValue];
            if (!remaining) continue;
            if (until && [until compare:date] != NSOrderedDescending) {
                expired += remaining;
                continue;
            }
            balance += remaining;
            if (!until) continue;
            if (!next || [until compare:next] == NSOrderedAscending) {
                next = until;
                expiring = remaining;
            } else if ([until isEqualToDate:next]) expiring += remaining;
        }
        NSMutableDictionary *summary = [@{@"balance":@(balance), @"granted":@(granted),
            @"used":@(used), @"expired":@(expired), @"expiring":@(expiring), @"ledger":[account[@"ledger"] copy] ?: @[]} mutableCopy];
        if (next) summary[@"nextExpiration"] = next;
        return summary;
    }
}

- (NSDictionary *)summaryForCustomer:(NSString *)customer at:(NSDate *)date {
    if (!customer.length) return @{};
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        NSMutableDictionary *account = [self accountForCustomer:customer state:state];
        if (!account) return @{};
        if ([self expireForCustomer:customer account:account at:date] && ![self saveState:state]) return @{};
        NSInteger granted = 0, used = 0, expired = 0, expiring = 0;
        NSDate *next = nil;
        for (NSDictionary *entry in account[@"ledger"]) {
            NSString *kind = entry[@"kind"];
            NSInteger cents = [entry[@"cents"] integerValue];
            if ([kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"]) granted += cents;
            else if ([kind isEqualToString:@"expire"]) expired += cents;
            else used += cents;
        }
        for (NSDictionary *lot in account[@"lots"]) {
            NSDate *until = lot[@"expiresAt"];
            NSInteger remaining = [lot[@"remaining"] integerValue];
            if (!until || !remaining) continue;
            if (!next || [until compare:next] == NSOrderedAscending) {
                next = until;
                expiring = remaining;
            } else if ([until isEqualToDate:next]) expiring += remaining;
        }
        NSMutableDictionary *summary = [@{@"balance":@([self balance:account]), @"granted":@(granted),
            @"used":@(used), @"expired":@(expired), @"expiring":@(expiring), @"ledger":[account[@"ledger"] copy]} mutableCopy];
        if (next) summary[@"nextExpiration"] = next;
        return summary;
    }
}

- (NSDictionary<NSString *, NSNumber *> *)balancesAt:(NSDate *)date {
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return nil;
        NSDictionary *accounts = state[@"accounts"];
        NSMutableDictionary *balances = [NSMutableDictionary dictionaryWithCapacity:accounts.count];
        BOOL expired = NO;
        for (NSString *customer in accounts) {
            NSMutableDictionary *account = accounts[customer];
            if ([self expireForCustomer:customer account:account at:date]) expired = YES;
            balances[customer] = @([self balance:account]);
        }
        if (expired && ![self saveState:state]) return nil;
        return [balances copy];
    }
}

- (NSDictionary *)overviewAt:(NSDate *)date {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    NSDate *monthStart = nil;
    if (![calendar rangeOfUnit:NSCalendarUnitMonth startDate:&monthStart interval:NULL forDate:date]) return nil;
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return nil;
        NSInteger total = 0, customers = 0, granted = 0, used = 0, expired = 0;
        BOOL changed = NO;
        NSDictionary *accounts = state[@"accounts"];
        for (NSString *customer in accounts) {
            NSMutableDictionary *account = accounts[customer];
            changed = [self expireForCustomer:customer account:account at:date] || changed;
            NSInteger balance = [self balance:account];
            total += balance;
            customers += balance > 0;
            for (NSDictionary *entry in account[@"ledger"]) {
                NSDate *time = entry[@"date"];
                if (![time isKindOfClass:NSDate.class] || [time compare:monthStart] == NSOrderedAscending ||
                    [time compare:date] == NSOrderedDescending) continue;
                NSInteger cents = [entry[@"cents"] integerValue];
                NSString *kind = entry[@"kind"];
                if ([kind isEqualToString:@"grant"]) granted += cents;
                else if ([kind isEqualToString:@"debit"]) used += cents;
                else if ([kind isEqualToString:@"expire"]) expired += cents;
            }
        }
        if (changed && ![self saveState:state]) return nil;
        return @{@"balance":@(total), @"customers":@(customers), @"granted":@(granted),
            @"used":@(used), @"expired":@(expired)};
    }
}

- (NSDictionary *)apply:(NSString *)kind cents:(NSInteger)cents customer:(NSString *)customer
               expiresAt:(NSDate *)expiresAt source:(NSString *)source note:(NSString *)note
               operation:(NSString *)operation batch:(NSString *)batch at:(NSDate *)date {
    return [self apply:kind cents:cents customer:customer expiresAt:expiresAt source:source note:note
              operation:operation batch:batch at:date notify:YES];
}

static NSArray *WXRefundableOrderAllocations(NSDictionary *state, NSString *debit, NSString *customer, NSDate *date) {
    NSDictionary *entry = state[@"operations"][debit];
    if (![entry[@"kind"] isEqual:@"debit"]) return nil;
    // 合并后历史流水保留原署名，当前运费账户中的归属才决定谁可以退回抵扣。
    BOOL belongsToAccount = NO;
    for (NSDictionary *record in [state[@"accounts"][customer][@"ledger"] reverseObjectEnumerator]) {
        if ([record[@"id"] isEqual:debit] && [record[@"kind"] isEqual:@"debit"]) {
            belongsToAccount = YES;
            break;
        }
    }
    if (!belongsToAccount) return nil;
    NSArray *allocations = entry[@"allocations"];
    if (!allocations.count) return nil;
    NSMutableArray *available = [NSMutableArray array];
    NSInteger sum = 0;
    for (NSDictionary *part in allocations) {
        NSInteger cents = [part[@"cents"] integerValue];
        NSDate *end = part[@"expiresAt"];
        if (cents <= 0 || cents > [entry[@"cents"] integerValue] - sum) return nil;
        sum += cents;
        if (!end || [end compare:date] == NSOrderedDescending) [available addObject:part];
    }
    return sum == [entry[@"cents"] integerValue] ? available : nil;
}

- (NSInteger)refundableOrderDebit:(NSString *)debit customer:(NSString *)customer at:(NSDate *)date {
    if (!debit.length) return 0;
    @synchronized (self) {
        NSArray *parts = WXRefundableOrderAllocations([self readState], debit, customer, date);
        if (!parts) return -1;
        NSInteger cents = 0;
        for (NSDictionary *part in parts) cents += [part[@"cents"] integerValue];
        return cents;
    }
}

- (BOOL)refundOrderDebit:(NSString *)debit customer:(NSString *)customer at:(NSDate *)date {
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        NSArray *parts = WXRefundableOrderAllocations(state, debit, customer, date);
        if (!parts) return NO;
        if (!parts.count) return YES;
        NSMutableDictionary *account = [self accountForCustomer:customer state:state];
        [self expireForCustomer:customer account:account at:date];
        NSUInteger index = 0;
        for (NSDictionary *part in parts) {
            NSString *operation = [NSString stringWithFormat:@"order-refund:%@:%lu", debit, (unsigned long)index++];
            if (state[@"operations"][operation]) return NO;
            NSInteger cents = [part[@"cents"] integerValue];
            if ([self balance:account] > NSIntegerMax - cents) return NO;
            NSDictionary *entry = [self recordGrant:@"restore" cents:cents customer:customer account:account
                expiresAt:part[@"expiresAt"] source:@"sales_order" note:@"订单运费抵扣退回"
                operation:operation batch:nil at:date];
            state[@"operations"][operation] = entry;
        }
        return [self saveState:state];
    }
}

- (NSDictionary *)applyOrderDebitCents:(NSInteger)cents customer:(NSString *)customer
                                  note:(NSString *)note operation:(NSString *)operation at:(NSDate *)date {
    return [self apply:@"debit" cents:cents customer:customer expiresAt:nil source:@"quick_drawer_combo" note:note
              operation:operation batch:nil at:date notify:NO];
}

- (NSDictionary *)apply:(NSString *)kind cents:(NSInteger)cents customer:(NSString *)customer
               expiresAt:(NSDate *)expiresAt source:(NSString *)source note:(NSString *)note
               operation:(NSString *)operation batch:(NSString *)batch at:(NSDate *)date notify:(BOOL)notify {
    BOOL adds = [kind isEqualToString:@"grant"] || [kind isEqualToString:@"restore"];
    if ((!adds && ![kind isEqualToString:@"debit"]) || cents <= 0 || !customer.length || !operation.length ||
        !source.length || (adds && expiresAt && [expiresAt compare:date] != NSOrderedDescending)) {
        return @{@"error":@"请检查补贴金额、客户和有效期。"};
    }
    NSDictionary *result;
    @synchronized (self) {
        NSMutableDictionary *state = [self readState];
        if (!state) return @{@"error":@"无法读取本机运费账户。"};
        NSDictionary *previous = state[@"operations"][operation];
        if (previous) {
            if (![previous[@"customer"] isEqual:customer] || ![previous[@"kind"] isEqual:kind] ||
                ![previous[@"cents"] isEqual:@(cents)]) return @{@"error":@"操作编号已用于另一笔记录。"};
            return @{@"entry":previous, @"duplicate":@YES};
        }
        NSMutableDictionary *account = [self accountForCustomer:customer state:state];
        BOOL expired = [self expireForCustomer:customer account:account at:date];
        NSInteger before = [self balance:account];
        if (adds && before > NSIntegerMax - cents) return @{@"error":@"补贴余额超出上限。"};
        if (!adds && before < cents) {
            if (expired && ![self saveState:state]) return @{@"error":@"无法保存到期流水。"};
            return @{@"error":@"运费补贴余额不足。"};
        }
        NSDictionary *entry;
        if (adds) {
            entry = [self recordGrant:kind cents:cents customer:customer account:account expiresAt:expiresAt
                source:source note:note operation:operation batch:batch at:date];
        } else {
            entry = [self recordDebitCents:cents customer:customer account:account
                source:source note:note operation:operation batch:batch at:date];
        }
        state[@"operations"][operation] = entry;
        if (![self saveState:state]) return @{@"error":@"保存失败，操作未入账。"};
        result = @{@"entry":entry, @"duplicate":@NO};
    }
    if (notify) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:customer];
        });
    }
    return result;
}


- (NSString *)storeFilePath {
    return self.path;
}

- (void)notifyDidChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:nil];
    });
}

- (NSArray<NSDictionary *> *)recentBatches {
    @synchronized (self) {
        NSDictionary *state = [self readState];
        NSDictionary *batches = [state[@"batches"] isKindOfClass:NSDictionary.class] ? state[@"batches"] : nil;
        if (!batches.count) return @[];
        NSMutableArray<NSDictionary *> *list = [NSMutableArray arrayWithCapacity:batches.count];
        for (NSString *batchId in batches) {
            NSDictionary *rec = batches[batchId];
            if (![rec isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *item = [rec mutableCopy];
            item[@"batchId"] = batchId;
            if (![item[@"kind"] isKindOfClass:NSString.class]) item[@"kind"] = @"grant";
            if (![item[@"date"] isKindOfClass:NSDate.class]) {
                NSArray *custs = [item[@"customers"] isKindOfClass:NSArray.class] ? item[@"customers"] : nil;
                if (custs.count > 0) {
                    NSString *opKey = [item[@"kind"] isEqualToString:@"debit"]
                        ? [NSString stringWithFormat:@"batch_debit:%@:%@", batchId, custs.firstObject]
                        : [NSString stringWithFormat:@"batch:%@:%@", batchId, custs.firstObject];
                    NSDictionary *op = state[@"operations"][opKey];
                    if ([op[@"date"] isKindOfClass:NSDate.class]) item[@"date"] = op[@"date"];
                }
            }
            [list addObject:[item copy]];
        }
        [list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSDate *da = [a[@"date"] isKindOfClass:NSDate.class] ? a[@"date"] : NSDate.distantPast;
            NSDate *db = [b[@"date"] isKindOfClass:NSDate.class] ? b[@"date"] : NSDate.distantPast;
            return [db compare:da];
        }];
        return [list copy];
    }
}

@end
