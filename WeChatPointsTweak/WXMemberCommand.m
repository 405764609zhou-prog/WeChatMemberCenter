#import "WXMemberCommand.h"
#import "WXSettings.h"

NSString * const WXMemberPurchaseKind = @"purchase";
NSString * const WXMemberCreditKind = @"credit";
NSString * const WXMemberReferralKind = @"referral";
NSString * const WXMemberDebitKind = @"debit";
NSString * const WXMemberReturnKind = @"return";
NSString * const WXMemberRedemptionKind = @"redemption";
const NSInteger WXMemberSyncAmountLimit = 100000;

NSInteger WXMemberParseDrawerAmount(NSString *text) {
    if (!text.length || [text rangeOfString:@"^[0-9]{1,6}$" options:NSRegularExpressionSearch].location == NSNotFound) return 0;
    NSInteger amount = text.integerValue;
    return amount > 0 && amount <= WXMemberSyncAmountLimit ? amount : 0;
}

static NSString *WXCommandBody(NSString *command, WXSettings *settings) {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *trimmed = [command stringByTrimmingCharactersInSet:spaces];
    NSString *prefix = settings.prefix.length ? settings.prefix : @"#";
    if (![trimmed hasPrefix:prefix]) return nil;
    return [[trimmed substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:spaces];
}

static NSString *WXLeadingKeyword(NSString *body, WXSettings *settings) {
    NSArray *words = [@[@"下单", @"积分", @"扣积分", @"推荐", @"兑换", @"退货", @"退款", @"积分+", @"积分-", @"加", @"减"]
        arrayByAddingObjectsFromArray:(settings.addKeywords ?: @[])];
    words = [words arrayByAddingObjectsFromArray:(settings.subKeywords ?: @[])];
    NSString *best = nil;
    for (id entry in words) {
        if (![entry isKindOfClass:[NSString class]]) continue;
        if ([entry length] > best.length && [body hasPrefix:entry]) best = entry;
    }
    return best;
}

BOOL WXRecognizesAccountingCommand(NSString *command, WXSettings *settings) {
    NSString *body = WXCommandBody(command, settings);
    return WXLeadingKeyword(body, settings).length > 0;
}

NSDictionary *WXParseAccountingCommand(NSString *command, WXSettings *settings, NSString **problem) {
    if (problem) *problem = nil;
    NSString *body = WXCommandBody(command, settings);
    if (!WXRecognizesAccountingCommand(command, settings)) {
        if (problem) *problem = [NSString stringWithFormat:@"请输入完整记账指令，例如 %@下单100米。", settings.prefix ?: @"#"];
        return nil;
    }
    NSString *word = WXLeadingKeyword(body, settings) ?: @"";
    NSString *prefix = settings.prefix.length ? settings.prefix : @"#";
    NSDictionary *kinds = @{@"下单":WXMemberPurchaseKind, @"积分":WXMemberCreditKind, @"扣积分":WXMemberDebitKind,
        @"推荐":WXMemberReferralKind, @"兑换":WXMemberRedemptionKind, @"退货":WXMemberReturnKind};
    NSString *kind = kinds[word];
    if (!kind) {
        if (problem) *problem = [NSString stringWithFormat:@"请使用 %@下单100、%@积分100、%@推荐1、%@兑换100 或 %@退货100。", prefix, prefix, prefix, prefix, prefix];
        return nil;
    }
    NSString *input = [body substringFromIndex:word.length];
    static NSRegularExpression *format;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        format = [NSRegularExpression regularExpressionWithPattern:
            @"^\\s*([0-9]{1,9})\\s*(积分|分|米)?(?:[\\s，,：:]+(\\S[\\s\\S]*))?\\s*$"
            options:0 error:nil];
    });
    NSTextCheckingResult *match = [format firstMatchInString:input options:0 range:NSMakeRange(0, input.length)];
    BOOL hasUnit = match && [match rangeAtIndex:2].location != NSNotFound;
    NSString *unit = hasUnit ? [input substringWithRange:[match rangeAtIndex:2]] : @"";
    BOOL hasNote = match && [match rangeAtIndex:3].location != NSNotFound;
    NSString *note = hasNote ? [[input substringWithRange:[match rangeAtIndex:3]]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : nil;
    NSInteger amount = match ? [[input substringWithRange:[match rangeAtIndex:1]] integerValue] : 0;
    BOOL redeem = [kind isEqualToString:WXMemberRedemptionKind];
    BOOL debit = [kind isEqualToString:WXMemberDebitKind];
    BOOL actualReturn = [kind isEqualToString:WXMemberReturnKind];
    BOOL purchase = [kind isEqualToString:WXMemberPurchaseKind];
    BOOL referral = [kind isEqualToString:WXMemberReferralKind];
    if (!amount || ((actualReturn || purchase) && hasUnit && ![unit isEqualToString:@"米"]) ||
        ((redeem || debit) && [unit isEqualToString:@"米"]) || (referral && (hasUnit || amount > 10))) {
        if (problem) *problem = referral
            ? [NSString stringWithFormat:@"每次推荐填写 1 至 10 人，例如 %@推荐1。", prefix]
            : [NSString stringWithFormat:@"请检查数量和单位，例如 %@%@100%@。", prefix, word, (actualReturn || purchase) ? @"米" : @""];
        return nil;
    }
    NSDate *returnDate = nil;
    if (actualReturn && note.length >= 10) {
        NSString *dateText = [note substringToIndex:10];
        if ([dateText rangeOfString:@"^[0-9]{4}-[0-9]{2}-[0-9]{2}$" options:NSRegularExpressionSearch].location != NSNotFound) {
            NSDateFormatter *format = [NSDateFormatter new];
            format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            format.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
            format.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
            format.dateFormat = @"yyyy-MM-dd";
            returnDate = [format dateFromString:dateText];
            if (!returnDate || ![[format stringFromDate:returnDate] isEqualToString:dateText] ||
                [returnDate compare:[NSDate date]] == NSOrderedDescending) {
                if (problem) *problem = [NSString stringWithFormat:@"请输入有效且不晚于今天的实际退货日期，例如 %@退货20米 2026-01-15。", prefix];
                return nil;
            }
            if (note.length > 10 && ![[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[note characterAtIndex:10]]) {
                if (problem) *problem = @"实际退货日期后如需写备注，请先空一格。";
                return nil;
            }
            note = [[note substringFromIndex:10] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            note = [NSString stringWithFormat:@"实际退货 %@%@", dateText, note.length ? [@" · " stringByAppendingString:note] : @""];
        }
    }
    NSInteger meters = [kind isEqualToString:WXMemberPurchaseKind] ? amount : (actualReturn ? -amount : 0);
    NSInteger rate = referral ? settings.referralPointsPerPerson : 0;
    NSInteger delta = referral ? amount * rate : ((actualReturn || redeem || debit) ? -amount : amount);
    if (labs(delta) > WXMemberSyncAmountLimit || labs(meters) > WXMemberSyncAmountLimit) {
        if (problem) *problem = @"单笔积分或米数上限为 100000（防云端同步超限），大额订单请分多笔登记。";
        return nil;
    }
    NSDictionary *notes = @{ WXMemberPurchaseKind:settings.quickNotes.firstObject ?: @"正常采购",
        WXMemberReturnKind:@"退货扣减", WXMemberCreditKind:@"积分奖励", WXMemberDebitKind:@"奖励积分扣回", WXMemberReferralKind:@"推荐奖励",
        WXMemberRedemptionKind:@"礼品兑换" };
    NSMutableDictionary *result = [@{ @"kind":kind, @"delta":@(delta), @"meters":@(meters),
        @"note":note.length ? note : notes[kind] } mutableCopy];
    if (referral) {
        result[@"referralCount"] = @(amount);
        result[@"referralRate"] = @(rate);
    }
    if (returnDate) result[@"effectiveDate"] = returnDate;
    return result;
}
