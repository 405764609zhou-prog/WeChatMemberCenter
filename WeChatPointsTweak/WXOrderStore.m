#import "WXOrderStore.h"
#import "WXSettings.h"
#import "WXOrderEngine.h"
#import "WXPointsStore.h"
#import "WXAppLock.h"
#import "WXSalesSlipTemplates.h"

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
    NSArray *orderKeys = @[@"order_id",@"display_order_id",@"order_uuid",@"wxid",@"status",@"revision",@"created_at",@"updated_at",@"items_json",
        @"total_pieces",@"total_meterage",@"goods_amount",@"shipping_subsidy",@"payable_amount",@"default_points",
        @"points_awarded",@"remark",@"reply",@"freight_operation",@"confirmed_date",@"customer_name",@"created_by"];
    for (NSString *key in orders) {
        NSDictionary *order = orders[key];
        if (!WXOrderText(key, 80) || !WXOrderKeys(order, orderKeys) || ![order[@"order_id"] isEqual:key] ||
            (order[@"display_order_id"] && !WXOrderText(order[@"display_order_id"], 40)) ||
            (order[@"order_uuid"] && !WXOrderText(order[@"order_uuid"], 80)) ||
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
                @"quantity",@"unit",@"unit_price",@"subtotal",@"source",@"height",@"color",@"raw_segments"]) ||
                (item[@"height"] && (!WXOrderText(item[@"height"],8) ||
                    ![[WXOrderEngine normalizedHeight:item[@"height"]] isEqual:item[@"height"]])) ||
                (item[@"color"] && !WXOrderText(item[@"color"],64)) ||
                (item[@"raw_segments"] && (!WXOrderText(item[@"raw_segments"],320) ||
                    ![[WXOrderEngine parseYardageInput:item[@"raw_segments"]].segments isEqual:item[@"lengths"]])) ||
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
        if (!WXOrderText(name,64) || !WXOrderKeys(product,@[@"name",@"price",@"disabled",@"brandName",@"category",
            @"versionFee",@"heightPrices",@"params",@"sellingPoints",@"suppliers"]) ||
            ![product[@"name"] isEqual:name] || !WXOrderAmount(product[@"price"]) ||
            !WXOrderNumber(product[@"disabled"],0,1)) return NO;
        for (NSString *field in @[@"brandName",@"category",@"sellingPoints"])
            if (product[field] && !WXOrderText(product[field],256)) return NO;
        if (product[@"category"] && ![@[@"正品布",@"正品纱"] containsObject:product[@"category"]]) return NO;
        if (product[@"versionFee"] && !WXOrderAmount(product[@"versionFee"])) return NO;
        NSDictionary *prices = product[@"heightPrices"], *params = product[@"params"];
        NSArray *suppliers = product[@"suppliers"];
        if ((prices && ![prices isKindOfClass:NSDictionary.class]) ||
            (params && ![params isKindOfClass:NSDictionary.class]) ||
            (suppliers && ![suppliers isKindOfClass:NSArray.class]) ||
            prices.count > 40 || params.count > 40 || suppliers.count > 40) return NO;
        for (NSString *height in prices)
            if (!WXOrderText(height,8) || !height.length || ![[WXOrderEngine normalizedHeight:height] isEqual:height] ||
                !WXOrderAmount(prices[height])) return NO;
        for (NSString *key in params) if (!WXOrderText(key,64) || !WXOrderText(params[key],256)) return NO;
        for (id supplier in suppliers) if (!WXOrderText(supplier,128)) return NO;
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
        @"show_unit_price":@YES, @"show_shipping_subsidy":@YES, @"show_points":@YES, @"show_rmb_uppercase":@YES,
        @"custom_templates":@[], @"default_template":@"erp"};
}

+ (NSDictionary *)parameterSchema {
    return @{@"company_name":NSString.class, @"stamp_text":NSString.class, @"stamp_color":NSString.class,
        @"footer_notice":NSString.class, @"show_unit_price":NSNumber.class,
        @"show_shipping_subsidy":NSNumber.class, @"show_points":NSNumber.class, @"show_rmb_uppercase":NSNumber.class,
        @"custom_templates":@[NSString.class], @"default_template":NSString.class};
}

+ (BOOL)validParameters:(id)value {
    if (!WXOrderKeys(value, [self parameterSchema].allKeys)) return NO;
    NSDictionary *params = value;
    if (![WXSalesSlipTemplates validLibrary:params[@"custom_templates"] defaultID:params[@"default_template"]]) return NO;
    for (NSString *key in params) {
        if ([key isEqual:@"custom_templates"] || [key isEqual:@"default_template"]) continue;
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
        NSMutableDictionary *product = [catalog[name] mutableCopy] ?:
            [@{@"name":name,@"price":item[@"unit_price"],@"disabled":@NO} mutableCopy];
        NSString *height = item[@"height"];
        if (height.length) {
            NSMutableDictionary *prices = [product[@"heightPrices"] mutableCopy] ?: [NSMutableDictionary dictionary];
            if (!prices[height] && prices.count < 40) prices[height] = item[@"unit_price"];
            product[@"heightPrices"] = prices;
        }
        catalog[name] = product;
    }
}

+ (NSArray<NSDictionary *> *)variantsMatching:(NSString *)query {
    NSMutableArray *variants = [NSMutableArray array];
    for (NSDictionary *product in [self productsIncludingDisabled:NO]) {
        NSString *name = product[@"name"];
        if (query.length && [name rangeOfString:query options:NSCaseInsensitiveSearch|NSWidthInsensitiveSearch].location == NSNotFound) continue;
        NSDictionary *prices = product[@"heightPrices"];
        if (!prices.count) [variants addObject:@{@"name":name, @"height":@"", @"price":product[@"price"]}];
        else for (NSString *height in [prices.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            [variants addObject:@{@"name":name, @"height":height, @"price":prices[height]}];
        }
    }
    return variants;
}

+ (NSArray<NSDictionary *> *)parseProductImport:(NSString *)text error:(NSError **)error {
    NSMutableArray *products = [NSMutableArray array];
    NSUInteger lineNumber = 0;
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        lineNumber++;
        NSArray *tokens = [[line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
            filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if (!tokens.count) continue;
        if (tokens.count >= 3 && products.count < 200) {
            NSUInteger end = tokens.count;
            NSString *name = [[tokens subarrayWithRange:NSMakeRange(0,end - 2)] componentsJoinedByString:@" "];
            NSString *height = [WXOrderEngine normalizedHeight:tokens[end - 2]];
            NSString *price = tokens[end - 1];
            if (name.length <= 64 && height.length && WXOrderAmount(price) &&
                [[WXOrderEngine decimalFromString:price] compare:[WXOrderEngine decimalFromString:@"999999.99"]] != NSOrderedDescending) {
                [products addObject:@{@"product_name":name, @"height":height,
                    @"unit_price":[WXOrderEngine format2DP:[WXOrderEngine decimalFromString:price]]}];
                continue;
            }
        }
        if (error) *error = WXOrderFailure([NSString stringWithFormat:@"第 %lu 行无效。请输入品名、门幅、单价，每次最多 200 行。",(unsigned long)lineNumber]);
        return nil;
    }
    if (products.count) return products;
    if (error) *error = WXOrderFailure(@"请粘贴至少一行商品。");
    return nil;
}

+ (NSDictionary *)previewProductImport:(NSArray<NSDictionary *> *)products {
    NSDictionary *catalog = [WXPointsStore.sharedStore orderSnapshot][@"catalog"] ?: @{};
    NSMutableDictionary<NSString *, NSMutableDictionary *> *simPrices = [NSMutableDictionary dictionary];
    NSInteger added = 0, existing = 0, conflicts = 0, overflow = 0;
    NSMutableArray<NSDictionary *> *annotated = [NSMutableArray arrayWithCapacity:products.count];
    for (NSDictionary *item in products) {
        NSString *name = item[@"product_name"] ?: @"";
        NSString *height = item[@"height"] ?: @"";
        NSString *price = item[@"unit_price"] ?: @"0.00";
        NSMutableDictionary *prices = simPrices[name];
        if (!prices) {
            NSDictionary *existingProd = catalog[name];
            prices = [existingProd[@"heightPrices"] mutableCopy] ?: [NSMutableDictionary dictionary];
            simPrices[name] = prices;
        }
        NSString *status = @"added";
        NSString *existingPrice = height.length ? prices[height] : nil;
        if (existingPrice) {
            if ([existingPrice isEqualToString:price]) {
                existing++;
                status = @"existing";
            } else {
                conflicts++;
                status = @"conflict";
            }
        } else if (height.length && prices.count >= 40) {
            overflow++;
            status = @"overflow";
        } else {
            added++;
            if (height.length) prices[height] = price;
        }
        NSMutableDictionary *row = [item mutableCopy];
        row[@"import_status"] = status;
        if (existingPrice) row[@"existing_price"] = existingPrice;
        [annotated addObject:row];
    }
    return @{@"added":@(added), @"existing":@(existing), @"conflicts":@(conflicts), @"overflow":@(overflow), @"items":[annotated copy]};
}

+ (BOOL)importProducts:(NSArray<NSDictionary *> *)products error:(NSError **)error {
    if (!WXAppLock.shared.orderActionAuthorized) {
        if (error) *error = WXOrderFailure(@"请先验证管理密码。");
        return NO;
    }
    return [WXPointsStore.sharedStore commitOrderForCustomer:nil mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        NSMutableDictionary *catalog = state[@"catalog"];
        NSMutableDictionary<NSString *, NSMutableDictionary *> *sim = [NSMutableDictionary dictionary];
        for (NSDictionary *item in products) {
            NSString *name = item[@"product_name"] ?: @"";
            NSString *height = item[@"height"] ?: @"";
            if (!height.length) continue;
            NSMutableDictionary *prices = sim[name];
            if (!prices) {
                prices = [catalog[name][@"heightPrices"] mutableCopy] ?: [NSMutableDictionary dictionary];
                sim[name] = prices;
            }
            if (!prices[height]) {
                if (prices.count >= 40) {
                    if (failure) *failure = WXOrderFailure([NSString stringWithFormat:@"产品「%@」门幅数量已达 40 个上限，请精简后再导入。", name]);
                    return nil;
                }
                prices[height] = item[@"unit_price"];
            }
        }
        [self rememberProducts:products inState:state];
        return @{};
    } error:error];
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
        NSMutableDictionary *product = [state[@"catalog"][name] mutableCopy];
        NSString *oldDefault = product[@"price"] ?: @"";
        NSString *newDefault = [WXOrderEngine format2DP:[WXOrderEngine decimalFromString:price]];
        product[@"price"] = newDefault;
        product[@"disabled"] = @(disabled);
        NSDictionary *oldHeights = product[@"heightPrices"];
        if ([oldHeights isKindOfClass:[NSDictionary class]] && oldHeights.count > 0 && ![newDefault isEqualToString:oldDefault]) {
            NSMutableDictionary *updatedHeights = [oldHeights mutableCopy];
            for (NSString *hKey in oldHeights.allKeys) {
                if ([oldHeights[hKey] isEqualToString:oldDefault] || oldHeights.count == 1) {
                    updatedHeights[hKey] = newDefault;
                }
            }
            product[@"heightPrices"] = updatedHeights;
        }
        state[@"catalog"][name] = product;
        return @{};
    } error:error];
}

+ (BOOL)deleteProduct:(NSDictionary *)product error:(NSError **)error {
    NSString *name = product[@"name"];
    if (!WXAppLock.shared.orderActionAuthorized || WXSettings.shared.testMode || !name.length) {
        if (error) *error = WXOrderFailure(@"请退出测试模式并验证管理密码。");
        return NO;
    }
    return [WXPointsStore.sharedStore commitOrderForCustomer:nil mutation:^NSDictionary *(NSMutableDictionary *state,
        NSString *customer, NSInteger balance, NSError **failure) {
        if (![state[@"catalog"][name] isEqual:product]) {
            *failure = WXOrderFailure(@"产品已变更，请刷新常用库。");
            return nil;
        }
        [state[@"catalog"] removeObjectForKey:name];
        return @{};
    } error:error];
}
@end
