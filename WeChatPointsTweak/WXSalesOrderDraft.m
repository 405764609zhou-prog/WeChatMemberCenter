#import "WXSalesOrderDraft.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"

@implementation WXSalesOrderDraft

+ (NSMutableDictionary<NSString *, WXSalesOrderDraft *> *)drafts {
    static NSMutableDictionary *drafts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ drafts = [NSMutableDictionary dictionary]; });
    return drafts;
}

+ (instancetype)draftForCustomer:(NSString *)customer {
    WXSalesOrderDraft *draft = [[self drafts] objectForKey:customer];
    if (draft) return draft;
    draft = [self new];
    if (customer.length) [[self drafts] setObject:draft forKey:customer];
    return draft;
}

+ (void)clearDraftForCustomer:(NSString *)customer {
    if (customer.length) [[self drafts] removeObjectForKey:customer];
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _savedItems = @[];
    _fields = @{};
    _remark = @"";
    _freight = @"";
    return self;
}

- (NSDictionary *)inputLine:(NSError **)error {
    NSDictionary *f = self.fields;
    return [WXOrderEngine buildFabricNamed:f[@"product"] ?: @"" height:f[@"height"] ?: @""
        color:f[@"color"] ?: @"" lengths:f[@"meters"] ?: @"" price:f[@"price"] ?: @"" error:error];
}

- (NSDictionary *)evaluatedDraft {
    BOOL hasActiveInput = NO;
    for (NSString *field in @[@"product", @"height", @"color", @"meters", @"price"]) {
        if ([self.fields[field] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
            hasActiveInput = YES;
            break;
        }
    }
    if (!hasActiveInput) {
        return @{@"items":self.savedItems ?: @[], @"hasActiveInput":@NO, @"activeValid":@YES};
    }
    NSError *lineError = nil;
    NSDictionary *line = [self inputLine:&lineError];
    if (line) {
        return @{@"items":[self.savedItems arrayByAddingObject:line], @"hasActiveInput":@YES, @"activeValid":@YES};
    }
    NSMutableDictionary *res = [@{@"items":self.savedItems ?: @[], @"hasActiveInput":@YES, @"activeValid":@NO} mutableCopy];
    if (lineError) res[@"error"] = lineError;
    return res;
}

- (NSArray<NSDictionary *> *)effectiveDraftItems:(NSError **)error {
    NSDictionary *eval = [self evaluatedDraft];
    if (![eval[@"activeValid"] boolValue]) {
        if (error) {
            *error = eval[@"error"];
            return nil;
        }
        return eval[@"items"];
    }
    return eval[@"items"];
}

+ (NSArray<NSDictionary *> *)groupsForItems:(NSArray<NSDictionary *> *)items {
    NSMutableDictionary<NSArray *, NSMutableDictionary *> *byKey = [NSMutableDictionary dictionary];
    NSMutableArray<NSMutableDictionary *> *groups = [NSMutableArray array];
    for (NSDictionary *item in items) {
        NSArray *key = @[item[@"product_name"] ?: @"", item[@"height"] ?: @"", item[@"unit_price"] ?: @"0.00"];
        NSMutableDictionary *group = byKey[key];
        if (!group) {
            group = [@{@"product_name":key[0], @"height":key[1], @"unit_price":key[2],
                      @"items":[NSMutableArray array]} mutableCopy];
            byKey[key] = group;
            [groups addObject:group];
        }
        [group[@"items"] addObject:item];
    }
    for (NSMutableDictionary *group in groups) {
        NSArray *lines = [group[@"items"] copy];
        NSDictionary *summary = [WXOrderEngine summarizeItems:lines shippingSubsidy:@"" error:nil];
        NSMutableDictionary *segmentsByColor = [NSMutableDictionary dictionary];
        NSMutableArray *colors = [NSMutableArray array];
        NSMutableArray *allSegments = [NSMutableArray array];
        for (NSDictionary *item in lines) {
            NSString *color = item[@"color"] ?: item[@"spec"] ?: @"";
            if (!segmentsByColor[color]) {
                segmentsByColor[color] = [NSMutableArray array];
                [colors addObject:color];
            }
            for (NSString *segment in item[@"lengths"]) {
                NSString *meters = [WXOrderEngine decimalFromString:segment].stringValue;
                [segmentsByColor[color] addObject:meters];
                [allSegments addObject:meters];
            }
        }
        NSMutableArray *details = [NSMutableArray array];
        for (NSString *color in colors) {
            NSString *pieces = [segmentsByColor[color] componentsJoinedByString:@"+"];
            [details addObject:color.length ? [NSString stringWithFormat:@"%@(%@米)", color, pieces] :
                [NSString stringWithFormat:@"%@米", pieces]];
        }
        group[@"items"] = lines;
        group[@"details"] = [details copy];
        group[@"lengths"] = [allSegments copy];
        group[@"quantity"] = summary[@"total_meterage"] ?: @"0.00";
        group[@"piece_count"] = summary[@"total_pieces"] ?: @0;
        group[@"subtotal"] = summary[@"goods_amount"] ?: @"0.00";
    }
    return groups;
}

+ (NSDictionary *)freightWarningForBalance:(NSInteger)cents lastPurchase:(NSDate *)purchase
                                    lastGrant:(NSDate *)grant now:(NSDate *)now {
    NSDate *active = purchase && grant ? [purchase laterDate:grant] : (purchase ?: grant);
    if (cents <= 0 || !active || [active compare:now] == NSOrderedDescending) return nil;
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    NSInteger days = [calendar components:NSCalendarUnitDay fromDate:[calendar startOfDayForDate:active]
        toDate:[calendar startOfDayForDate:now] options:0].day;
    if (days < 25) return nil;
    NSInteger threshold = days >= 85 ? 90 : (days >= 55 ? 60 : 30);
    NSInteger percent = threshold == 90 ? 100 : (threshold == 60 ? 50 : 20);
    NSInteger suggested = (cents / 100) * percent + ((cents % 100) * percent) / 100;
    return @{@"days":@(days), @"remaining":@(MAX(0, threshold - days)), @"rate":@(percent), @"cents":@(suggested)};
}
@end
