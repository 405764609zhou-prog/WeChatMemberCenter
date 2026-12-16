#import "WXOrderCoordinator.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXPointsStore.h"
#import "WXFreightStore.h"
#import "WXSettings.h"
#import "WXAppLock.h"

static NSString *WXOrderTrim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

static NSDictionary *WXOrderReject(NSError **error, NSString *message) {
    if (error) *error = WXOrderFailure(message);
    return nil;
}

static NSDictionary *WXOrderSummary(NSArray *items, NSString *freight, NSNumber *points, NSError **error) {
    if (freight.length && [freight rangeOfString:@"^[0-9]{1,12}(\\.[0-9]{1,2})?$"
        options:NSRegularExpressionSearch].location == NSNotFound) return WXOrderReject(error, @"运费抵扣金额格式有误。");
    NSMutableDictionary *summary = [[WXOrderEngine summarizeItems:items shippingSubsidy:freight error:error] mutableCopy];
    if (!summary) return nil;
    NSNumber *pointsToAward = points ?: summary[@"default_points"];
    NSInteger value = pointsToAward.integerValue;
    if (![summary[@"default_points"] integerValue]) value = 0;
    if (value < 0 || value > 100000) return WXOrderReject(error, @"赠送积分请输入 0 至 100,000 的整数。");
    summary[@"points_awarded"] = @(value);
    return summary;
}

static NSDictionary *WXOrderFind(NSDictionary *state, NSDictionary *request, NSString *customer) {
    NSDictionary *order = state[@"orders"][request[@"order_id"]];
    return [order[@"wxid"] isEqual:customer] ? order : nil;
}

static NSString *WXOrderAudit(NSMutableDictionary *state, NSMutableDictionary *order, NSString *action, NSString *reason) {
    NSString *key = order[@"order_id"];
    NSMutableArray *history = [state[@"audit"][key] mutableCopy] ?: [NSMutableArray array];
    NSString *operation = NSUUID.UUID.UUIDString;
    [history addObject:@{@"action":action, @"time":NSDate.date, @"id":operation, @"reason":reason ?: @""}];
    order[@"revision"] = @(history.count);
    order[@"updated_at"] = @((long long)(NSDate.date.timeIntervalSince1970 * 1000));
    state[@"audit"][key] = history;
    state[@"orders"][key] = order;
    return operation;
}

static void WXOrderAddEvent(NSMutableArray *events, NSString *orderID, NSString *operation,
                             NSInteger meters, NSInteger points, NSString *kind, NSString *note) {
    if (!meters && !points) return;
    NSString *record = [NSString stringWithFormat:@"%@-%lu", operation, (unsigned long)events.count];
    [events addObject:@{@"record_id":record, @"order_id":orderID, @"meters":@(meters), @"delta":@(points),
        @"kind":kind, @"note":note}];
}

static NSDictionary *WXOrderReturnFigures(NSDictionary *order, NSInteger balance, NSString *customer) {
    NSInteger points = [order[@"points_awarded"] integerValue], after = 0;
    if (__builtin_sub_overflow(balance, points, &after)) return nil;
    NSInteger freight = [WXFreightStore.shared refundableOrderDebit:order[@"freight_operation"] customer:customer at:NSDate.date];
    if (freight < 0) return nil;
    return @{@"balance":@(balance), @"deduct":@(points), @"after":@(after),
        @"debt":@(after == NSIntegerMin ? (NSUInteger)NSIntegerMax + 1 : (NSUInteger)MAX(0,-after)),
        @"freight":@(freight), @"revision":order[@"revision"]};
}

@implementation WXOrderCoordinator

+ (BOOL)customer:(NSString *)customer matchesLockedChat:(NSString *)chat {
    if (!customer.length || !chat.length) return NO;
    WXPointsStore *store = WXPointsStore.sharedStore;
    return [[store resolvedWxidForWxid:customer] isEqualToString:[store resolvedWxidForWxid:chat]];
}

+ (NSDictionary *)createOrderForCustomer:(NSString *)customer name:(NSString *)name items:(NSArray<NSDictionary *> *)items
    freight:(NSString *)freight points:(NSNumber *)points remark:(NSString *)remark previewOnly:(BOOL)previewOnly error:(NSError **)error {
    NSDictionary *summary = WXOrderSummary(items, freight, points, error);
    if (!summary) return nil;
    if (!customer.length || customer.length > 200 || WXOrderTrim(remark).length > 160)
        return WXOrderReject(error, @"请检查客户与备注（最多 160 字）。");
    NSDate *now = NSDate.date;
    NSString *orderUUID = NSUUID.UUID.UUIDString;
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    f.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *orderID = [NSString stringWithFormat:@"ORD_%@_%@", [f stringFromDate:now], orderUUID];
    NSString *displayID = [WXOrderEngine generateDisplayOrderIDAt:now];
    NSMutableDictionary *record = [summary mutableCopy];
    [record addEntriesFromDictionary:@{
        @"order_id":orderID,
        @"display_order_id":displayID,
        @"order_uuid":orderUUID,
        @"wxid":customer,
        @"status":@"preview",
        @"created_at":@((long long)(now.timeIntervalSince1970 * 1000)),
        @"items_json":[items copy],
        @"customer_name":name.length > 200 ? [name substringToIndex:200] : (name ?: @""),
        @"remark":WXOrderTrim(remark)
    }];
    if (previewOnly || WXSettings.shared.testMode) return record;
    return [self submitConfirmedOrderFromPreview:record currentChat:customer requiresLockedChat:NO error:error];
}

+ (NSDictionary *)recentDuplicateOrderForCustomer:(NSString *)customer
                                    totalMeterage:(NSString *)totalMeterage
                                     payableCents:(NSInteger)payableCents
                                           within:(NSTimeInterval)seconds {
    if (!customer.length || !totalMeterage.length || seconds <= 0) return nil;
    NSDate *now = NSDate.date;
    for (NSDictionary *order in [WXOrderStore ordersForCustomer:customer status:@"confirmed"]) {
        NSDate *confirmedAt = order[@"confirmed_date"];
        if (![confirmedAt isKindOfClass:NSDate.class]) continue;
        NSTimeInterval age = [now timeIntervalSinceDate:confirmedAt];
        if (age < -5.0 || age > seconds) continue;
        if ([order[@"total_meterage"] isEqualToString:totalMeterage] &&
            [WXOrderEngine centsFromDecimalString:order[@"payable_amount"]] == payableCents) {
            return order;
        }
    }
    return nil;
}

+ (NSDictionary *)submitConfirmedOrderFromPreview:(NSDictionary *)preview
                                      currentChat:(NSString *)currentChat
                               requiresLockedChat:(BOOL)requiresLockedChat
                                            error:(NSError **)error {
    if (![preview isKindOfClass:NSDictionary.class]) return WXOrderReject(error, @"订单预览数据无效。");
    NSString *customerReq = preview[@"wxid"];
    if (!customerReq.length) return WXOrderReject(error, @"缺少客户信息，请重新打开。");
    if ((requiresLockedChat || currentChat.length) &&
        ![self customer:customerReq matchesLockedChat:currentChat ?: @""]) {
        return WXOrderReject(error, @"当前聊天与订单客户不匹配。");
    }
    NSDictionary *summary = WXOrderSummary(preview[@"items_json"], preview[@"shipping_subsidy"] ?: @"", preview[@"points_awarded"], error);
    if (!summary) return nil;
    if (WXSettings.shared.testMode) {
        NSMutableDictionary *sim = [preview mutableCopy];
        [sim addEntriesFromDictionary:summary];
        sim[@"status"] = @"confirmed";
        sim[@"confirmed_date"] = NSDate.date;
        sim[@"reply"] = @"测试预览";
        return sim;
    }
    NSString *orderID = [preview[@"order_id"] isKindOfClass:NSString.class] && [preview[@"order_id"] length]
        ? preview[@"order_id"] : [WXOrderEngine generateOrderIDAt:NSDate.date];
    NSString *displayID = [preview[@"display_order_id"] isKindOfClass:NSString.class] && [preview[@"display_order_id"] length]
        ? preview[@"display_order_id"] : [WXOrderEngine generateDisplayOrderIDAt:NSDate.date];
    NSString *orderUUID = [preview[@"order_uuid"] isKindOfClass:NSString.class] && [preview[@"order_uuid"] length]
        ? preview[@"order_uuid"] : NSUUID.UUID.UUIDString;
    __block NSDictionary *result = nil;
    BOOL saved = [WXPointsStore.sharedStore commitOrderForCustomer:customerReq mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        NSDictionary *existing = state[@"orders"][orderID];
        if (existing) {
            if ([existing[@"wxid"] isEqual:customer] && [existing[@"status"] isEqual:@"confirmed"]) {
                result = existing;
                return @{@"unchanged":@YES};
            }
            return WXOrderReject(failure, @"该订单已存在，请刷新后重试。");
        }
        NSInteger debitCents = [WXOrderEngine centsFromDecimalString:summary[@"shipping_subsidy"]];
        if (debitCents > 0) {
            NSDictionary *freight = [WXFreightStore.shared readOnlyOrderFreightForCustomer:customer at:NSDate.date];
            NSInteger liveBalanceCents = [freight[@"balance"] integerValue];
            if (debitCents > liveBalanceCents) {
                return WXOrderReject(failure, [NSString stringWithFormat:@"当前可用运费余额为 %@，不足以抵扣 %@，请按最新余额重算后再确认。",
                    [WXOrderEngine yuan:[WXOrderEngine decimalStringFromCents:liveBalanceCents]],
                    [WXOrderEngine yuan:[WXOrderEngine decimalStringFromCents:debitCents]]]);
            }
        }
        NSMutableDictionary *order = [preview mutableCopy];
        [order addEntriesFromDictionary:summary];
        order[@"order_id"] = orderID;
        order[@"display_order_id"] = displayID;
        order[@"order_uuid"] = orderUUID;
        order[@"wxid"] = customer;
        order[@"status"] = @"confirmed";
        order[@"confirmed_date"] = NSDate.date;
        order[@"reply"] = @"一键确认成单";
        if (![order[@"created_at"] isKindOfClass:NSNumber.class] || [order[@"created_at"] longLongValue] <= 0) {
            order[@"created_at"] = @((long long)(NSDate.date.timeIntervalSince1970 * 1000));
        }
        order[@"remark"] = WXOrderTrim(order[@"remark"] ?: @"");
        NSString *cName = [order[@"customer_name"] isKindOfClass:NSString.class] ? order[@"customer_name"] : @"";
        order[@"customer_name"] = cName.length > 200 ? [cName substringToIndex:200] : cName;
        NSString *operation = WXOrderAudit(state, order, @"confirm", @"一键确认成单");
        NSString *debitOperation = [@"SHIP_SUB:" stringByAppendingString:orderID];
        if (debitCents > 0) order[@"freight_operation"] = debitOperation;
        else [order removeObjectForKey:@"freight_operation"];
        NSMutableArray *events = [NSMutableArray array];
        WXOrderAddEvent(events, orderID, operation, [order[@"default_points"] integerValue],
            [order[@"points_awarded"] integerValue], @"purchase", @"销货确认成单");
        [WXOrderStore rememberProducts:order[@"items_json"] inState:state];
        result = [order copy];
        return @{@"events":events, @"operation":debitOperation, @"debit":@(debitCents)};
    } error:error];
    return saved ? result : nil;
}

+ (NSDictionary *)returnPreview:(NSDictionary *)order {
    if (![order[@"status"] isEqual:@"confirmed"]) return nil;
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSString *customer = [store resolvedWxidForWxid:order[@"wxid"]];
    return WXOrderReturnFigures(order, [store pointsForWxid:customer], customer);
}

+ (BOOL)returnOrder:(NSDictionary *)request reason:(NSString *)reason acceptedPreview:(NSDictionary *)preview error:(NSError **)error {
    if (WXSettings.shared.testMode || WXOrderTrim(reason).length > 160) {
        WXOrderReject(error, @"测试模式不能退货，退货备注最多 160 字。");
        return NO;
    }
    return [WXPointsStore.sharedStore commitOrderForCustomer:request[@"wxid"] mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        NSDictionary *current = WXOrderFind(state, request, customer);
        if ([current[@"status"] isEqual:@"returned"] && [current[@"revision"] integerValue] == [request[@"revision"] integerValue] + 1)
            return @{@"unchanged":@YES};
        if (![current[@"status"] isEqual:@"confirmed"] || ![current[@"revision"] isEqual:request[@"revision"]] ||
            ![WXOrderReturnFigures(current, balance, customer) isEqual:preview])
            return WXOrderReject(failure, @"订单、可退运费或积分余额已变化，请重新核对退货数字。");
        NSMutableDictionary *order = [current mutableCopy];
        order[@"status"] = @"returned";
        NSString *operation = WXOrderAudit(state, order, @"return", WXOrderTrim(reason));
        NSMutableArray *events = [NSMutableArray array];
        WXOrderAddEvent(events, order[@"order_id"], operation, -[order[@"default_points"] integerValue],
            -[order[@"points_awarded"] integerValue], @"return", @"销货订单退货");
        return @{@"events":events, @"refund":order[@"freight_operation"] ?: @""};
    } error:error];
}

+ (NSDictionary *)editOrder:(NSDictionary *)request items:(NSArray<NSDictionary *> *)items freight:(NSString *)freight
    points:(NSNumber *)points reason:(NSString *)reason error:(NSError **)error {
    if (WXSettings.shared.testMode || !WXAppLock.shared.orderActionAuthorized || !WXOrderTrim(reason).length ||
        WXOrderTrim(reason).length > 160) return WXOrderReject(error, @"改单需要管理密码及改单原因（最多 160 字）。");
    NSDictionary *summary = WXOrderSummary(items, freight, points, error);
    if (!summary) return nil;
    __block NSDictionary *result = nil;
    BOOL saved = [WXPointsStore.sharedStore commitOrderForCustomer:request[@"wxid"] mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        NSDictionary *old = WXOrderFind(state, request, customer);
        if (![old[@"status"] isEqual:@"confirmed"] || ![old[@"revision"] isEqual:request[@"revision"]])
            return WXOrderReject(failure, @"订单已变化，请刷新后再改单。");
        NSMutableDictionary *order = [old mutableCopy];
        [order addEntriesFromDictionary:summary];
        order[@"items_json"] = [items copy];
        NSInteger meters = [order[@"default_points"] integerValue] - [old[@"default_points"] integerValue];
        NSInteger delta = [order[@"points_awarded"] integerValue] - [old[@"points_awarded"] integerValue];
        NSString *operation = WXOrderAudit(state, order, @"edit", WXOrderTrim(reason));
        NSInteger debit = [WXOrderEngine centsFromDecimalString:order[@"shipping_subsidy"]];
        BOOL freightChanged = ![order[@"shipping_subsidy"] isEqual:old[@"shipping_subsidy"]];
        if (freightChanged) order[@"freight_operation"] = debit ? operation : nil;
        NSMutableArray *events = [NSMutableArray array];
        BOOL split = (meters > 0 && delta < 0) || (meters < 0 && delta > 0);
        if (meters) WXOrderAddEvent(events, order[@"order_id"], operation, meters, split ? 0 : delta,
            meters > 0 ? @"purchase" : @"return", @"销货订单改单");
        if (!meters || split) WXOrderAddEvent(events, order[@"order_id"], operation, 0, delta,
            delta > 0 ? @"credit" : @"debit", @"销货订单积分更正");
        [WXOrderStore rememberProducts:items inState:state];
        result = order;
        return @{@"events":events, @"operation":operation, @"debit":@(freightChanged ? debit : 0),
            @"refund":freightChanged ? (old[@"freight_operation"] ?: @"") : @""};
    } error:error];
    return saved ? result : nil;
}
@end
