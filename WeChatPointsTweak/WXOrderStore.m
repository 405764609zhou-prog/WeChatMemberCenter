#import "WXOrderStore.h"
#import "WXOrderEngine.h"
#import "WXPointsStore.h"
#import "WXAppLock.h"

NSString * const WXOrderParamsPreference = @"WXP_OrderParamsV1";

NSError *WXOrderFailure(NSString *message) {
    return [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
        userInfo:@{NSLocalizedDescriptionKey:message}];
}

NSString *WXOrderPointsDebtText(NSInteger points) {
    NSUInteger debt = points < 0 ? (NSUInteger)(-(points + 1)) + 1 : 0;
    return [NSString stringWithFormat:@"待冲抵欠分 %@ 分",
        [NSNumberFormatter localizedStringFromNumber:@(debt) numberStyle:NSNumberFormatterDecimalStyle]];
}

static BOOL WXOrderKeys(id value, NSArray<NSString *> *keys) {
    return [value isKindOfClass:NSDictionary.class] &&
        [[NSSet setWithArray:[value allKeys]] isSubsetOfSet:[NSSet setWithArray:keys]];
}

static BOOL WXOrderText(id value, NSUInteger limit) {
    return [value isKindOfClass:NSString.class] && [value length] <= limit;
}

static BOOL WXOrderNumber(id value, NSInteger min, NSInteger max) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    NSInteger integer = [value integerValue];
    return integer >= min && integer <= max && [value isEqual:@(integer)];
}

static BOOL WXOrderAmount(id value) {
    return WXOrderText(value, 18) &&
        [value rangeOfString:@"^[0-9]{1,12}(\\.[0-9]{1,2})?$" options:NSRegularExpressionSearch].location != NSNotFound;
}

@implementation WXOrderStore

+ (NSString *)filePathInDirectory:(NSString *)directory {
    return [directory stringByAppendingPathComponent:@"orders-v1.plist"];
}

+ (NSMutableDictionary *)readStateAtPath:(NSString *)path error:(NSError **)error {
    NSError *failure = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&failure];
    if (!data && [failure.domain isEqualToString:NSCocoaErrorDomain] && failure.code == NSFileReadNoSuchFileError) {
        return [@{@"version":@1, @"orders":[NSMutableDictionary dictionary],
            @"catalog":[NSMutableDictionary dictionary], @"audit":[NSMutableDictionary dictionary]} mutableCopy];
    }
    id state = data ? [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListMutableContainers format:NULL error:&failure] : nil;
    if (![self validateBackupState:state]) {
        if (error) *error = failure ?: WXOrderFailure(@"订单文件异常，请先核对加密备份。");
        return nil;
    }
    return state;
}

+ (BOOL)validateBackupState:(id)value {
    if (!WXOrderKeys(value, @[@"version",@"orders",@"catalog",@"audit"])) return NO;
    NSDictionary *state = value;
    if (![state[@"version"] isEqual:@1]) return NO;
    NSDictionary *orders = state[@"orders"], *catalog = state[@"catalog"], *audit = state[@"audit"];
    if (![orders isKindOfClass:NSDictionary.class] || ![catalog isKindOfClass:NSDictionary.class] ||
        ![audit isKindOfClass:NSDictionary.class] || orders.count != audit.count) return NO;
    NSArray *orderKeys = @[@"order_id",@"wxid",@"status",@"revision",@"created_at",@"updated_at",@"items_json",
        @"total_pieces",@"total_meterage",@"goods_amount",@"shipping_subsidy",@"payable_amount",@"default_points",
        @"points_awarded",@"remark",@"reply",@"freight_operation",@"confirmed_date",@"customer_name",@"created_by"];
    for (NSString *key in orders) {
        NSDictionary *order = orders[key];
        if (!WXOrderText(key, 80) || !WXOrderKeys(order, orderKeys) || ![order[@"order_id"] isEqual:key] ||
            !WXOrderText(order[@"wxid"], 200) || ![order[@"wxid"] length] ||
            ![@[@"pending",@"confirmed",@"returned"] containsObject:order[@"status"] ?: @0] ||
            !WXOrderNumber(order[@"revision"], 1, NSIntegerMax) || !WXOrderNumber(order[@"created_at"], 1, NSIntegerMax) ||
            !WXOrderAmount(order[@"shipping_subsidy"]) || !WXOrderNumber(order[@"points_awarded"], 0, 100000)) return NO;
        if (!WXOrderText(order[@"remark"], 160) || !WXOrderText(order[@"customer_name"], 200) ||
            (order[@"reply"] && !WXOrderText(order[@"reply"], 160)) ||
            (order[@"freight_operation"] && !WXOrderText(order[@"freight_operation"], 80)) ||
            (order[@"created_by"] && !WXOrderText(order[@"created_by"], 64)) ||
            (order[@"confirmed_date"] && ![order[@"confirmed_date"] isKindOfClass:NSDate.class]) ||
            (order[@"updated_at"] && !WXOrderNumber(order[@"updated_at"], 1, NSIntegerMax))) return NO;
        if ([order[@"status"] isEqual:@"pending"]) {
            if (order[@"confirmed_date"] || order[@"freight_operation"] || order[@"reply"]) return NO;
        } else if (!order[@"confirmed_date"] || ![order[@"reply"] length] ||
                   ([WXOrderEngine centsFromDecimalString:order[@"shipping_subsidy"]] > 0 && ![order[@"freight_operation"] length])) return NO;
        NSArray *items = order[@"items_json"];
        if (![items isKindOfClass:NSArray.class] || items.count < 1 || items.count > 20) return NO;
        for (NSDictionary *item in items) {
            if (!WXOrderKeys(item, @[@"item_id",@"product_id",@"product_name",@"spec",@"lengths",@"piece_count",
                @"quantity",@"unit",@"unit_price",@"subtotal",@"source"]) ||
                !WXOrderText(item[@"item_id"], 80) || !WXOrderText(item[@"product_id"], 80) ||
                !WXOrderText(item[@"product_name"], 64) || !WXOrderText(item[@"spec"], 64) ||
                !WXOrderAmount(item[@"unit_price"]) || ![item[@"unit"] isEqual:@"米"] ||
                ![@[@"manual",@"catalog"] containsObject:item[@"source"] ?: @0]) return NO;
            NSArray *segments = item[@"lengths"];
            if (![segments isKindOfClass:NSArray.class] || segments.count < 1 || segments.count > 32) return NO;
            for (id segment in segments) if (!WXOrderAmount(segment)) return NO;
            NSDictionary *calculated = [WXOrderEngine buildLineItemWithProductID:item[@"product_id"] productName:item[@"product_name"]
                spec:item[@"spec"] lengthsRaw:[segments componentsJoinedByString:@"+"] unit:@"米"
                unitPrice:item[@"unit_price"] source:item[@"source"] error:nil];
            for (NSString *field in @[@"lengths",@"piece_count",@"quantity",@"subtotal",@"unit_price"])
                if (![calculated[field] isEqual:item[field]]) return NO;
        }
        NSDictionary *summary = [WXOrderEngine summarizeItems:items shippingSubsidy:order[@"shipping_subsidy"] error:nil];
        for (NSString *field in @[@"total_pieces",@"total_meterage",@"goods_amount",@"shipping_subsidy",@"payable_amount",@"default_points"])
            if (![summary[field] isEqual:order[field]]) return NO;
        if (![summary[@"default_points"] integerValue] && [order[@"points_awarded"] integerValue]) return NO;
        NSArray *history = audit[key];
        if (![history isKindOfClass:NSArray.class] || history.count != [order[@"revision"] unsignedIntegerValue]) return NO;
        for (NSDictionary *entry in history) {
            if (!WXOrderKeys(entry,@[@"action",@"time",@"id",@"reason"]) ||
                !WXOrderText(entry[@"action"], 24) || ![entry[@"time"] isKindOfClass:NSDate.class] ||
                !WXOrderText(entry[@"id"], 80) || !WXOrderText(entry[@"reason"], 160)) return NO;
        }
    }
    for (NSString *name in catalog) {
        NSDictionary *product = catalog[name];
        if (!WXOrderText(name,64) || !WXOrderKeys(product,@[@"name",@"price",@"disabled"]) ||
            ![product[@"name"] isEqual:name] || !WXOrderAmount(product[@"price"]) ||
            !WXOrderNumber(product[@"disabled"],0,1)) return NO;
    }
    return YES;
}

+ (BOOL)backupState:(NSDictionary *)backup coversCurrentState:(NSDictionary *)current {
    for (NSString *section in @[@"orders",@"catalog",@"audit"]) {
        NSDictionary *entries = current[section];
        for (NSString *key in entries) {
            if (![entries[key] isEqual:backup[section][key]]) return NO;
        }
    }
    return YES;
}

+ (NSInteger)protectedMetersForCustomer:(NSString *)customer state:(NSDictionary *)state {
    NSInteger total = 0;
    for (NSDictionary *order in [state[@"orders"] allValues]) {
        if ([order[@"wxid"] isEqual:customer] && [order[@"status"] isEqual:@"confirmed"] &&
            __builtin_add_overflow(total, [order[@"default_points"] integerValue], &total)) return NSIntegerMax;
    }
    return total;
}

+ (void)migrateState:(NSMutableDictionary *)state from:(NSString *)source to:(NSString *)target {
    NSMutableDictionary *orders = state[@"orders"];
    for (NSString *key in orders.allKeys) {
        NSMutableDictionary *order = [orders[key] mutableCopy];
        if ([order[@"wxid"] isEqual:source]) {
            order[@"wxid"] = target;
            orders[key] = order;
        }
    }
}

+ (NSDictionary *)defaultParameters {
    return @{@"company_name":@"", @"stamp_text":@"业务专用章", @"stamp_color":@"red",
        @"footer_notice":@"本单仅作销货明细核对，实际长度以裁剪码单为准；回复确认后即安排发货并计入会员积分。",
        @"show_unit_price":@YES, @"show_shipping_subsidy":@YES, @"show_points":@YES, @"show_rmb_uppercase":@YES};
}

+ (NSDictionary *)parameterSchema {
    return @{@"company_name":NSString.class, @"stamp_text":NSString.class, @"stamp_color":NSString.class,
        @"footer_notice":NSString.class, @"show_unit_price":NSNumber.class,
        @"show_shipping_subsidy":NSNumber.class, @"show_points":NSNumber.class, @"show_rmb_uppercase":NSNumber.class};
}

+ (BOOL)validParameters:(id)value {
    if (!WXOrderKeys(value, [self parameterSchema].allKeys)) return NO;
    NSDictionary *params = value;
    for (NSString *key in params) {
        if ([key hasPrefix:@"show_"]) {
            if (!WXOrderNumber(params[key],0,1)) return NO;
        } else if (!WXOrderText(params[key], [key isEqual:@"footer_notice"] ? 84 : 32)) return NO;
    }
    return !params[@"stamp_color"] || [@[@"red",@"wechat_green"] containsObject:params[@"stamp_color"]];
}

+ (NSDictionary *)parameters {
    id saved = [NSUserDefaults.standardUserDefaults objectForKey:WXOrderParamsPreference];
    NSMutableDictionary *params = [[self defaultParameters] mutableCopy];
    if ([self validParameters:saved]) [params addEntriesFromDictionary:saved];
    return params;
}

+ (BOOL)saveParameters:(NSDictionary *)params error:(NSError **)error {
    if (!WXAppLock.shared.orderActionAuthorized) {
        if (error) *error = WXOrderFailure(@"请先验证管理密码。");
        return NO;
    }
    return [WXPointsStore.sharedStore saveOrderParameters:params error:error];
}

+ (NSArray<NSDictionary *> *)ordersForCustomer:(NSString *)customer status:(NSString *)status {
    WXPointsStore *ledger = WXPointsStore.sharedStore;
    NSDictionary *snapshot = [ledger orderSnapshot];
    NSString *resolved = [ledger resolvedWxidForWxid:customer];
    NSMutableArray *orders = [NSMutableArray array];
    for (NSDictionary *order in [snapshot[@"orders"] allValues]) {
        if ([order[@"wxid"] isEqual:resolved] && (!status || [order[@"status"] isEqual:status])) [orders addObject:order];
    }
    return [orders sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"created_at" ascending:NO]]];
}

+ (NSArray<NSDictionary *> *)productsIncludingDisabled:(BOOL)includeDisabled {
    NSArray *products = [[WXPointsStore.sharedStore orderSnapshot][@"catalog"] allValues];
    if (!includeDisabled) products = [products filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"disabled == NO"]];
    return [products sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]] ?: @[];
}

+ (void)rememberProducts:(NSArray<NSDictionary *> *)items inState:(NSMutableDictionary *)state {
    NSMutableDictionary *catalog = state[@"catalog"];
    for (NSDictionary *item in items) {
        NSString *name = item[@"product_name"];
        if (!catalog[name]) catalog[name] = @{@"name":name,@"price":item[@"unit_price"],@"disabled":@NO};
    }
}

+ (BOOL)updateProduct:(NSString *)name price:(NSString *)price disabled:(BOOL)disabled error:(NSError **)error {
    if (!WXAppLock.shared.orderActionAuthorized) {
        if (error) *error = WXOrderFailure(@"请先验证管理密码。");
        return NO;
    }
    if (!WXOrderAmount(price) || [[WXOrderEngine decimalFromString:price] compare:[WXOrderEngine decimalFromString:@"999999.99"]] == NSOrderedDescending) {
        if (error) *error = WXOrderFailure(@"请输入 0 至 999999.99 的默认单价。");
        return NO;
    }
    return [WXPointsStore.sharedStore commitOrderForCustomer:nil mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        if (!state[@"catalog"][name]) {
            *failure = WXOrderFailure(@"产品已变更，请刷新常用库。");
            return nil;
        }
        state[@"catalog"][name] = @{@"name":name,@"price":[WXOrderEngine format2DP:[WXOrderEngine decimalFromString:price]],
            @"disabled":@(disabled)};
        return @{};
    } error:error];
}
@end
