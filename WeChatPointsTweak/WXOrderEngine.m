#import "WXOrderEngine.h"
#import "WXSalesOrderDraft.h"
#import <math.h>
#import <stdlib.h>


NSString * const WXOrderErrorDomain = @"WXOrderErrorDomain";
NSString * const WXOrderMaxMeterageString = @"100000.00";

@implementation WXOrderParsedYardage
@end

static NSDecimalNumberHandler *WXOrderRounding2DP(void) {
    static NSDecimalNumberHandler *h;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        h = [NSDecimalNumberHandler decimalNumberHandlerWithRoundingMode:NSRoundPlain
                                                                   scale:2
                                                        raiseOnExactness:NO
                                                         raiseOnOverflow:NO
                                                        raiseOnUnderflow:NO
                                                     raiseOnDivideByZero:NO];
    });
    return h;
}

static NSDecimalNumberHandler *WXOrderFloor0DP(void) {
    static NSDecimalNumberHandler *h;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        h = [NSDecimalNumberHandler decimalNumberHandlerWithRoundingMode:NSRoundDown
                                                                   scale:0
                                                        raiseOnExactness:NO
                                                         raiseOnOverflow:NO
                                                        raiseOnUnderflow:NO
                                                     raiseOnDivideByZero:NO];
    });
    return h;
}

@implementation WXOrderEngine

+ (NSDecimalNumber *)decimalFromString:(NSString *)str {
    if (![str isKindOfClass:[NSString class]]) return [NSDecimalNumber zero];
    NSString *trimmed = [str stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return [NSDecimalNumber zero];
    NSDecimalNumber *n = [NSDecimalNumber decimalNumberWithString:trimmed locale:@{NSLocaleDecimalSeparator: @"."}];
    if ([n isEqualToNumber:[NSDecimalNumber notANumber]]) return [NSDecimalNumber zero];
    return n;
}

+ (NSString *)format2DP:(NSDecimalNumber *)num {
    if (!num || [num isEqualToNumber:[NSDecimalNumber notANumber]]) return @"0.00";
    NSDecimalNumber *r = [num decimalNumberByRoundingAccordingToBehavior:WXOrderRounding2DP()];
    NSDecimalNumber *scaled = [r decimalNumberByMultiplyingByPowerOf10:2 withBehavior:WXOrderRounding2DP()];
    long long cents = scaled.longLongValue;
    BOOL neg = cents < 0;
    unsigned long long absCents = (unsigned long long)(neg ? -cents : cents);
    return [NSString stringWithFormat:@"%@%llu.%02llu", neg ? @"-" : @"", absCents / 100ULL, absCents % 100ULL];
}

+ (NSInteger)floorIntegerFromDecimalString:(NSString *)str {
    NSDecimalNumber *d = [self decimalFromString:str];
    if ([d compare:[NSDecimalNumber zero]] == NSOrderedAscending) return 0;
    return [d decimalNumberByRoundingAccordingToBehavior:WXOrderFloor0DP()].integerValue;
}

+ (NSInteger)centsFromDecimalString:(NSString *)str {
    NSDecimalNumber *d = [self decimalFromString:str];
    NSDecimalNumber *c = [d decimalNumberByMultiplyingByPowerOf10:2 withBehavior:WXOrderRounding2DP()];
    return c.integerValue;
}

+ (NSInteger)centsFromDouble:(double)amount {
    if (!isfinite(amount)) return 0;
    return (NSInteger)llround(amount * 100.0);
}

+ (NSString *)decimalStringFromCents:(NSInteger)cents {
    BOOL neg = cents < 0;
    long long absCents = llabs((long long)cents);
    return [NSString stringWithFormat:@"%@%lld.%02lld", neg ? @"-" : @"", absCents / 100LL, absCents % 100LL];
}

+ (NSString *)sanitizedDecimalInput:(NSString *)raw maxFractionDigits:(NSUInteger)maxFractionDigits {
    if (![raw isKindOfClass:NSString.class] || !raw.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
    BOOL seenDot = NO;
    NSUInteger fracCount = 0;
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar ch = [raw characterAtIndex:i];
        if (ch >= 0xFF10 && ch <= 0xFF19) ch = (unichar)('0' + (ch - 0xFF10));
        else if (ch == 0xFF0E || ch == 0x3002) ch = '.';
        if (ch >= '0' && ch <= '9') {
            if (seenDot) {
                if (fracCount >= maxFractionDigits) continue;
                fracCount++;
            }
            [out appendFormat:@"%C", ch];
        } else if (ch == '.' && !seenDot && maxFractionDigits > 0) {
            seenDot = YES;
            if (!out.length) [out appendString:@"0"];
            [out appendString:@"."];
        }
    }
    return [out copy];
}

+ (NSString *)yuan:(NSString *)amount {
    return [@"¥" stringByAppendingString:[self format2DP:[self decimalFromString:amount]]];
}

+ (NSString *)normalizedHeight:(NSString *)height {
    NSString *value = [height stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([value hasSuffix:@"米"]) value = [[value substringToIndex:value.length - 1]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!value.length) return @"";
    if ([value rangeOfString:@"^[0-9]{1,3}(\\.[0-9]{1,3})?$" options:NSRegularExpressionSearch].location == NSNotFound ||
        [[self decimalFromString:value] compare:NSDecimalNumber.zero] != NSOrderedDescending) return nil;
    return [self decimalFromString:value].stringValue;
}

+ (NSDictionary *)buildFabricNamed:(NSString *)name height:(NSString *)height color:(NSString *)color
    lengths:(NSString *)lengths price:(NSString *)price error:(NSError **)error {
    NSString *normalized = [self normalizedHeight:height];
    if (!normalized) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
            userInfo:@{NSLocalizedDescriptionKey:@"请输入有效门幅，例如 2.8。"}];
        return nil;
    }
    NSMutableDictionary *line = [[self buildLineItemWithProductID:nil productName:name spec:color
        lengthsRaw:lengths unit:@"米" unitPrice:price source:@"manual" error:error] mutableCopy];
    if (!line) return nil;
    line[@"height"] = normalized;
    line[@"color"] = line[@"spec"];
    line[@"raw_segments"] = lengths;
    return line;
}

+ (WXOrderParsedYardage *)parseYardageInput:(NSString *)rawInput {
    if (![rawInput isKindOfClass:[NSString class]] || rawInput.length > 320) return nil;
    NSMutableString *normalized = [NSMutableString stringWithCapacity:rawInput.length];
    for (NSUInteger i = 0; i < rawInput.length; i++) {
        unichar ch = [rawInput characterAtIndex:i];
        if (ch >= 0xFF10 && ch <= 0xFF19) ch = (unichar)('0' + (ch - 0xFF10));
        else if (ch == 0xFF0B) ch = '+';       // 全角＋
        else if (ch == 0xFF0C || ch == 0x3001) ch = ','; // 全角，、顿号、
        else if (ch == 0xFF0E) ch = '.';       // 全角．
        else if (ch == 0x3000) ch = ' ';       // 全角空格
        [normalized appendFormat:@"%C", ch];
    }
    NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@"+, \t\n\r"];
    NSArray<NSString *> *parts = [normalized componentsSeparatedByCharactersInSet:seps];

    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    NSDecimalNumber *total = [NSDecimalNumber zero];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,7}(\\.[0-9]{1,2})?$" options:0 error:nil];

    for (NSString *part in parts) {
        if (!part.length) continue;
        if ([re numberOfMatchesInString:part options:0 range:NSMakeRange(0, part.length)] == 0) return nil;
        NSDecimalNumber *v = [self decimalFromString:part];
        if ([v compare:[NSDecimalNumber zero]] != NSOrderedDescending) return nil;
        [segments addObject:[self format2DP:v]];
        total = [total decimalNumberByAdding:v withBehavior:WXOrderRounding2DP()];
    }
    if (!segments.count || segments.count > 32 || [total compare:[self decimalFromString:WXOrderMaxMeterageString]] == NSOrderedDescending) return nil;

    WXOrderParsedYardage *res = [WXOrderParsedYardage new];
    res.segments = [segments copy];
    res.pieceCount = (NSInteger)segments.count;
    res.totalMeterage = [self format2DP:total];
    return res;
}

+ (NSDictionary *)buildLineItemWithProductID:(NSString *)productID
                                 productName:(NSString *)name
                                        spec:(NSString *)spec
                                  lengthsRaw:(NSString *)lengthsRaw
                                        unit:(NSString *)unit
                                   unitPrice:(NSString *)unitPrice
                                      source:(NSString *)source
                                       error:(NSError **)error {
    NSString *cleanName = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!cleanName.length || cleanName.length > 64 || spec.length > 64) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
                                            userInfo:@{NSLocalizedDescriptionKey: @"请输入品名。"}];
        return nil;
    }
    WXOrderParsedYardage *parsed = [self parseYardageInput:lengthsRaw];
    if (!parsed) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
                                            userInfo:@{NSLocalizedDescriptionKey: @"米数格式有误，支持 38+42.5+25 或空格分隔。"}];
        return nil;
    }
    NSString *priceStr = [unitPrice stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSDecimalNumber *priceDec = priceStr.length ? [self decimalFromString:priceStr] : [NSDecimalNumber zero];
    NSString *pricePattern = @"^[0-9]{1,6}(\\.[0-9]{1,2})?$";
    if (priceStr.length && [priceStr rangeOfString:pricePattern options:NSRegularExpressionSearch].location == NSNotFound) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
                                            userInfo:@{NSLocalizedDescriptionKey: @"单价请输入 0 至 999999.99 之间的金额。"}];
        return nil;
    }
    NSDecimalNumber *qtyDec = [self decimalFromString:parsed.totalMeterage];
    NSDecimalNumber *subDec = [qtyDec decimalNumberByMultiplyingBy:priceDec withBehavior:WXOrderRounding2DP()];

    return @{
        @"item_id": [NSUUID UUID].UUIDString,
        @"product_id": productID ?: @"",
        @"product_name": cleanName,
        @"spec": [spec stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"",
        @"lengths": parsed.segments,
        @"piece_count": @(parsed.pieceCount),
        @"quantity": parsed.totalMeterage,
        @"unit": unit.length ? unit : @"米",
        @"unit_price": [self format2DP:priceDec],
        @"subtotal": [self format2DP:subDec],
        @"source": ([source isEqualToString:@"catalog"] ? @"catalog" : @"manual")
    };
}

+ (NSDictionary *)summarizeItems:(NSArray<NSDictionary *> *)items
                 shippingSubsidy:(NSString *)shippingSubsidy
                           error:(NSError **)error {
    if (!items.count || items.count > 20) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
                                            userInfo:@{NSLocalizedDescriptionKey: @"请至少添加一款产品。"}];
        return nil;
    }
    NSInteger totalPieces = 0;
    NSDecimalNumber *totalMeter = [NSDecimalNumber zero];
    NSDecimalNumber *goodsAmount = [NSDecimalNumber zero];

    for (NSDictionary *item in items) {
        totalPieces += [item[@"piece_count"] integerValue];
        totalMeter = [totalMeter decimalNumberByAdding:[self decimalFromString:item[@"quantity"]] withBehavior:WXOrderRounding2DP()];
        goodsAmount = [goodsAmount decimalNumberByAdding:[self decimalFromString:item[@"subtotal"]] withBehavior:WXOrderRounding2DP()];
    }
    NSDecimalNumber *maxMeter = [self decimalFromString:WXOrderMaxMeterageString];
    if ([totalMeter compare:maxMeter] == NSOrderedDescending) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorMeterageExceeded
                                            userInfo:@{NSLocalizedDescriptionKey: @"单笔总米数不能超过 100,000 米。"}];
        return nil;
    }
    NSInteger goodsCents = [self centsFromDecimalString:[self format2DP:goodsAmount]];
    NSInteger subsidyCents = [self centsFromDecimalString:shippingSubsidy];
    if (subsidyCents < 0) subsidyCents = 0;
    if (subsidyCents > goodsCents) {
        if (error) *error = [NSError errorWithDomain:WXOrderErrorDomain code:WXOrderErrorInvalidInput
            userInfo:@{NSLocalizedDescriptionKey:@"运费抵扣不能超过货款。"}];
        return nil;
    }
    NSInteger payableCents = goodsCents - subsidyCents;

    NSString *totalMeterStr = [self format2DP:totalMeter];
    NSInteger defaultPoints = [self floorIntegerFromDecimalString:totalMeterStr]; // 1米=1积分，向下取整

    return @{
        @"total_pieces": @(totalPieces),
        @"total_meterage": totalMeterStr,
        @"goods_amount": [self decimalStringFromCents:goodsCents],
        @"shipping_subsidy": [self decimalStringFromCents:subsidyCents],
        @"payable_amount": [self decimalStringFromCents:payableCents],
        @"default_points": @(defaultPoints)
    };
}

+ (BOOL)isPrice:(NSString *)actualPrice deviatingFromDefault:(NSString *)defaultPrice thresholdPct:(NSInteger)pct {
    if (pct <= 0) return NO;
    NSDecimalNumber *def = [self decimalFromString:defaultPrice];
    if ([def compare:[NSDecimalNumber zero]] != NSOrderedDescending) return NO;
    NSDecimalNumber *act = [self decimalFromString:actualPrice];
    NSDecimalNumber *diff = [act decimalNumberBySubtracting:def];
    if ([diff compare:[NSDecimalNumber zero]] == NSOrderedAscending) {
        diff = [diff decimalNumberByMultiplyingBy:[NSDecimalNumber decimalNumberWithString:@"-1"]];
    }
    NSDecimalNumber *ratioPct = [[diff decimalNumberByDividingBy:def] decimalNumberByMultiplyingByPowerOf10:2];
    return [ratioPct compare:[NSDecimalNumber decimalNumberWithMantissa:(unsigned long long)pct exponent:0 isNegative:NO]] == NSOrderedDescending;
}

+ (NSString *)generateOrderIDAt:(NSDate *)date {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    f.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *uuid = NSUUID.UUID.UUIDString;
    return [NSString stringWithFormat:@"ORD_%@_%@", [f stringFromDate:(date ?: [NSDate date])], uuid];
}

+ (NSString *)generateDisplayOrderIDAt:(NSDate *)date {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    f.dateFormat = @"yyMMdd-HHmm";
    uint32_t suffix = arc4random_uniform(10000);
    return [NSString stringWithFormat:@"DD%@-%04u", [f stringFromDate:(date ?: [NSDate date])], suffix];
}

+ (NSString *)displayOrderIDForOrder:(NSDictionary *)order {
    NSString *display = [order[@"display_order_id"] isKindOfClass:NSString.class] ? order[@"display_order_id"] : @"";
    if (display.length) return display;
    NSString *oid = [order[@"order_id"] isKindOfClass:NSString.class] ? order[@"order_id"] : @"";
    return oid;
}

+ (NSString *)rmbUppercaseFromDecimalString:(NSString *)amountStr {
    NSInteger cents = [self centsFromDecimalString:amountStr];
    if (cents <= 0) return @"零元整";
    NSArray<NSString *> *digits = @[@"零", @"壹", @"贰", @"叁", @"肆", @"伍", @"陆", @"柒", @"捌", @"玖"];
    NSArray<NSString *> *units  = @[@"", @"拾", @"佰", @"仟"];
    NSArray<NSString *> *bigs   = @[@"", @"万", @"亿"];

    long long integerPart = cents / 100;
    NSInteger jiao = (cents % 100) / 10;
    NSInteger fen  = cents % 10;

    NSMutableString *out = [NSMutableString string];
    if (integerPart == 0) {
        [out appendString:@"零元"];
    } else {
        NSString *intStr = [NSString stringWithFormat:@"%lld", integerPart];
        NSInteger len = (NSInteger)intStr.length;
        BOOL zeroPending = NO;
        BOOL groupHasDigits = NO;
        for (NSInteger i = 0; i < len; i++) {
            NSInteger d = [intStr characterAtIndex:i] - '0';
            NSInteger posFromRight = len - 1 - i;
            NSInteger unitIdx = posFromRight % 4;
            NSInteger bigIdx  = posFromRight / 4;
            if (d == 0) {
                zeroPending = YES;
            } else {
                if (zeroPending) { [out appendString:@"零"]; zeroPending = NO; }
                groupHasDigits = YES;
                [out appendString:digits[d]];
                [out appendString:units[unitIdx]];
            }
            if (unitIdx == 0 && bigIdx < (NSInteger)bigs.count) {
                if (groupHasDigits) [out appendString:bigs[bigIdx]];
                groupHasDigits = NO;
            }
        }
        [out appendString:@"元"];
    }
    if (jiao == 0 && fen == 0) {
        [out appendString:@"整"];
    } else {
        if (jiao > 0) [out appendFormat:@"%@角", digits[jiao]];
        else [out appendString:@"零"];
        if (fen > 0) [out appendFormat:@"%@分", digits[fen]];
    }
    return [out copy];
}

+ (NSString *)confirmationTextForOrder:(NSDictionary *)order
                          customerName:(NSString *)customerName
                                params:(NSDictionary *)params {
    BOOL showPrice   = params[@"show_unit_price"] ? [params[@"show_unit_price"] boolValue] : YES;
    BOOL showSubsidy = params[@"show_shipping_subsidy"] ? [params[@"show_shipping_subsidy"] boolValue] : YES;
    BOOL showPoints  = params[@"show_points"] ? [params[@"show_points"] boolValue] : YES;

    NSMutableString *txt = [NSMutableString stringWithFormat:@"【销货确认单】%@\n", [self displayOrderIDForOrder:order]];
    [txt appendFormat:@"客户：%@\n", customerName ?: @""];
    [txt appendString:@"--------------------\n"];
    NSDictionary *visible = params[@"layout_template"][@"visibleFields"];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:order[@"items_json"] ?: @[]];
    for (NSDictionary *group in groups) {
        [txt appendFormat:@"%@",group[@"product_name"]];
        if ((!visible || [visible[@"height"] boolValue]) && [group[@"height"] length])
            [txt appendFormat:@" · %@米",group[@"height"]];
        if (!visible || [visible[@"segments"] boolValue]) {
            NSArray *detail = !visible || [visible[@"color"] boolValue] ? group[@"details"] : group[@"lengths"];
            [txt appendFormat:@"｜%@",[detail componentsJoinedByString:@" · "]];
        }
        if (!visible || [visible[@"rolls"] boolValue]) [txt appendFormat:@"｜%@匹",group[@"piece_count"]];
        [txt appendFormat:@"｜%@米",group[@"quantity"]];
        if (showPrice) [txt appendFormat:@" × %@ = %@",[self yuan:group[@"unit_price"]],[self yuan:group[@"subtotal"]]];
        [txt appendString:@"\n"];
    }
    [txt appendString:@"--------------------\n"];
    [txt appendFormat:@"合计：%@ 匹｜总米数：%@ 米", order[@"total_pieces"], order[@"total_meterage"]];
    if (showPrice) [txt appendFormat:@"｜货款 %@", [self yuan:order[@"goods_amount"]]];
    [txt appendString:@"\n"];
    if (showPrice) {
        BOOL hasSubsidy = [self centsFromDecimalString:order[@"shipping_subsidy"]] > 0;
        if (showSubsidy && hasSubsidy) {
            [txt appendFormat:@"运费抵扣：−%@｜实付：%@\n", [self yuan:order[@"shipping_subsidy"]], [self yuan:order[@"payable_amount"]]];
        } else {
            [txt appendFormat:@"实付：%@\n", [self yuan:order[@"payable_amount"] ?: order[@"goods_amount"]]];
        }
    }
    if (showPoints) {
        [txt appendFormat:@"确认成单赠送积分：%@ 分\n", order[@"points_awarded"]];
    }
    if ([order[@"remark"] length]) {
        [txt appendFormat:@"备注：%@\n", order[@"remark"]];
    }
    [txt appendFormat:@"\n%@", params[@"footer_notice"] ?: @"本单仅作销货明细核对，实际长度以裁剪码单为准；回复确认后即安排发货并计入会员积分。"];
    return [txt copy];
}

+ (NSString *)warehouseChecklistForOrders:(NSArray<NSDictionary *> *)orders
                                  dayText:(NSString *)dayText
                             shippedCount:(NSInteger)shippedCount
                          customerNameMap:(NSDictionary<NSString *, NSString *> *)nameMap
                                   params:(NSDictionary *)params
                                 copiedAt:(NSDate *)copiedAt {
    NSDateFormatter *tf = [NSDateFormatter new];
    tf.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    tf.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    tf.dateFormat = @"yyyy-MM-dd HH:mm";

    NSString *header = [params[@"warehouse_tpl_header"] length] ? params[@"warehouse_tpl_header"] : @"【今日发货清单】";
    NSString *footer = [params[@"warehouse_tpl_footer"] length] ? params[@"warehouse_tpl_footer"] : @"请仓库核对细码发出后回复~";

    NSMutableString *txt = [NSMutableString stringWithFormat:@"%@%@（复制时间 %@）\n",
                            header, dayText ?: @"", [tf stringFromDate:(copiedAt ?: [NSDate date])]];
    [txt appendFormat:@"汇总：共 %lu 单待发（已发 %ld 单）\n--------------------\n",
     (unsigned long)orders.count, (long)shippedCount];

    for (NSUInteger i = 0; i < orders.count; i++) {
        NSDictionary *o = orders[i];
        NSString *wxid = o[@"wxid"] ?: @"";
        NSString *cName = nameMap[wxid] ?: wxid;
        NSDate *ct = [NSDate dateWithTimeIntervalSince1970:[o[@"created_at"] doubleValue] / 1000.0];
        [txt appendFormat:@"%lu. %@ | %@下单\n", (unsigned long)(i + 1), cName, [tf stringFromDate:ct]];
        for (NSDictionary *it in (o[@"items_json"] ?: @[])) {
            NSString *spec = [it[@"spec"] length] ? [NSString stringWithFormat:@"（%@）", it[@"spec"]] : @"";
            NSArray *segs = it[@"lengths"] ?: @[];
            NSString *segText = segs.count > 1 ? [NSString stringWithFormat:@" [%@]", [segs componentsJoinedByString:@" + "]] : @"";
            [txt appendFormat:@"   · %@%@｜%@匹 共%@%@%@\n",
             it[@"product_name"], spec, it[@"piece_count"], it[@"quantity"], it[@"unit"] ?: @"米", segText];
        }
        [txt appendFormat:@"   备注：%@\n\n", [o[@"remark"] length] ? o[@"remark"] : @"无"];
    }
    [txt appendFormat:@"--------------------\n%@", footer];
    return [txt copy];
}

@end
