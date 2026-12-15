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
    NSMutableDictionary *record = [summary mutableCopy];
    NSString *orderID = [WXOrderEngine generateOrderIDAt:NSDate.date];
    [record addEntriesFromDictionary:@{@"order_id":orderID, @"wxid":customer, @"status":@"pending",
        @"created_at":@((long long)(NSDate.date.timeIntervalSince1970 * 1000)), @"items_json":[items copy],
        @"customer_name":name.length > 200 ? [name substringToIndex:200] : (name ?: @""), @"remark":WXOrderTrim(remark)}];
    if (previewOnly || WXSettings.shared.testMode) return record;
    return [self savePendingPreview:record replacing:nil error:error];
}

+ (NSDictionary *)savePendingPreview:(NSDictionary *)preview replacing:(NSDictionary *)original error:(NSError **)error {
    if (WXSettings.shared.testMode) return preview;
    NSString *customer = preview[@"wxid"];
    if (!customer.length || ![preview[@"status"] isEqual:@"pending"] ||
        (original && ![self customer:original[@"wxid"] matchesLockedChat:customer])) {
        return WXOrderReject(error, @"待确认单的客户不匹配，请重新打开。");
    }
    NSMutableDictionary *record = [preview mutableCopy];
    BOOL saved = [WXPointsStore.sharedStore commitOrderForCustomer:customer mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *resolved, NSInteger balance, NSError **failure) {
        NSString *key = original ? original[@"order_id"] : preview[@"order_id"];
        NSDictionary *current = state[@"orders"][key];
        if (original) {
            if (![current[@"wxid"] isEqual:resolved] || ![current[@"status"] isEqual:@"pending"] ||
                ![current[@"revision"] isEqual:original[@"revision"]])
                return WXOrderReject(failure, @"待确认单已变化，请重新打开。");
            record[@"order_id"] = current[@"order_id"];
            record[@"created_at"] = current[@"created_at"];
        } else if (current) return WXOrderReject(failure, @"此待确认单已经生成。");
        record[@"wxid"] = resolved;
        WXOrderAudit(state, record, original ? @"revise_pending" : @"create", @"");
        [WXOrderStore rememberProducts:record[@"items_json"] inState:state];
        return @{};
    } error:error];
    return saved ? record : nil;
}

+ (NSDictionary *)confirmOrder:(NSDictionary *)request currentChat:(NSString *)currentChat
    acknowledged:(BOOL)acknowledged reply:(NSString *)reply error:(NSError **)error {
    NSString *summary = WXOrderTrim(reply);
    if (![self customer:request[@"wxid"] matchesLockedChat:currentChat])
        return WXOrderReject(error, @"当前聊天与订单客户不匹配。");
    if (!acknowledged || !summary.length || summary.length > 160 || !currentChat.length || WXSettings.shared.testMode)
        return WXOrderReject(error, @"请在对应客户单聊中勾选已看到回复并填写原话摘要（最多 160 字）。");
    __block NSDictionary *result = nil;
    BOOL saved = [WXPointsStore.sharedStore commitOrderForCustomer:currentChat mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        NSDictionary *current = WXOrderFind(state, request, customer);
        if ([current[@"status"] isEqual:@"confirmed"] && [current[@"revision"] integerValue] == [request[@"revision"] integerValue] + 1 &&
            [state[@"audit"][current[@"order_id"]] lastObject] && [[state[@"audit"][current[@"order_id"]] lastObject][@"action"] isEqual:@"confirm"]) {
            result = current;
            return @{@"unchanged":@YES};
        }
        if (![current[@"status"] isEqual:@"pending"] || ![current[@"revision"] isEqual:request[@"revision"]])
            return WXOrderReject(failure, @"客户不符或订单已变化，请刷新待确认列表。");
        NSInteger debit = [WXOrderEngine centsFromDecimalString:current[@"shipping_subsidy"]];
        if (debit > 0) {
            NSDictionary *freight = [WXFreightStore.shared readOnlyOrderFreightForCustomer:customer at:NSDate.date];
            if (debit > [freight[@"balance"] integerValue])
                return WXOrderReject(failure, @"运费余额已变化，请通过「修改重出」按最新余额调整后再确认。");
        }
        NSMutableDictionary *order = [current mutableCopy];
        order[@"status"] = @"confirmed";
        order[@"confirmed_date"] = NSDate.date;
        order[@"reply"] = summary;
        NSString *operation = WXOrderAudit(state, order, @"confirm", summary);
        NSString *debitOperation = [@"SHIP_SUB:" stringByAppendingString:order[@"order_id"]];
        if (debit > 0) order[@"freight_operation"] = debitOperation;
        NSMutableArray *events = [NSMutableArray array];
        WXOrderAddEvent(events, order[@"order_id"], operation, [order[@"default_points"] integerValue],
            [order[@"points_awarded"] integerValue], @"purchase", @"销货确认成单");
        result = order;
        return @{@"events":events, @"operation":debitOperation, @"debit":@(debit)};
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
