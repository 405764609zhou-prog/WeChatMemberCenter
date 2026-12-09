#import "WXOperatingPlan.h"

static NSString * const kWXOperatingPlanNewCustomerTarget = @"WXP_OperatingPlan.dailyNewCustomerTarget";
static NSString * const kWXOperatingPlanFollowUpTarget = @"WXP_OperatingPlan.dailyFollowUpTarget";
static const NSInteger kWXOperatingPlanDefaultDailyTarget = 3;

@interface WXOperatingPlan ()
@property (nonatomic, strong) NSUserDefaults *planDefaults;
@end

@implementation WXOperatingPlan

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults date:(NSDate *)date {
    self = [super init];
    if (!self) return nil;

    _planDefaults = defaults;
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    NSDateComponents *parts = [calendar components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
        fromDate:date];
    _monthKey = [NSString stringWithFormat:@"%04ld-%02ld", (long)parts.year, (long)parts.month];
    _dayKey = [NSString stringWithFormat:@"%@-%02ld", _monthKey, (long)parts.day];

    // Gregorian calendar weekdays are numbered from Sunday (1) to Saturday (7).
    NSRange daysInMonth = [calendar rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:date];
    NSInteger weekday = [calendar component:NSCalendarUnitWeekday fromDate:date];
    for (NSInteger day = parts.day; day <= (NSInteger)NSMaxRange(daysInMonth) - 1; day++) {
        if (weekday != 1) _remainingWorkdays++;
        weekday = weekday % 7 + 1;
    }
    return self;
}

- (NSInteger)monthlyTarget {
    NSString *key = [@"WXP_OperatingPlan.monthlyTarget." stringByAppendingString:self.monthKey];
    return MAX(0, [self.planDefaults integerForKey:key]);
}

- (void)setMonthlyTarget:(NSInteger)target {
    NSString *key = [@"WXP_OperatingPlan.monthlyTarget." stringByAppendingString:self.monthKey];
    [self.planDefaults setInteger:MAX(0, target) forKey:key];
}

- (NSInteger)dailyNewCustomerTarget {
    if (![self.planDefaults objectForKey:kWXOperatingPlanNewCustomerTarget]) {
        return kWXOperatingPlanDefaultDailyTarget;
    }
    return MAX(0, [self.planDefaults integerForKey:kWXOperatingPlanNewCustomerTarget]);
}

- (void)setDailyNewCustomerTarget:(NSInteger)target {
    [self.planDefaults setInteger:MAX(0, target) forKey:kWXOperatingPlanNewCustomerTarget];
}

- (NSInteger)dailyFollowUpTarget {
    if (![self.planDefaults objectForKey:kWXOperatingPlanFollowUpTarget]) {
        return kWXOperatingPlanDefaultDailyTarget;
    }
    return MAX(0, [self.planDefaults integerForKey:kWXOperatingPlanFollowUpTarget]);
}

- (void)setDailyFollowUpTarget:(NSInteger)target {
    [self.planDefaults setInteger:MAX(0, target) forKey:kWXOperatingPlanFollowUpTarget];
}

- (NSInteger)newCustomerCount {
    NSString *key = [@"WXP_OperatingPlan.newCustomerCount." stringByAppendingString:self.dayKey];
    return MAX(0, [self.planDefaults integerForKey:key]);
}

- (void)setNewCustomerCount:(NSInteger)count {
    NSString *key = [@"WXP_OperatingPlan.newCustomerCount." stringByAppendingString:self.dayKey];
    [self.planDefaults setInteger:MAX(0, count) forKey:key];
}

- (BOOL)casePosted {
    NSString *key = [@"WXP_OperatingPlan.casePosted." stringByAppendingString:self.dayKey];
    return [self.planDefaults boolForKey:key];
}

- (void)setCasePosted:(BOOL)posted {
    NSString *key = [@"WXP_OperatingPlan.casePosted." stringByAppendingString:self.dayKey];
    [self.planDefaults setBool:posted forKey:key];
}

- (NSInteger)dailyRequiredMetersForNetMeters:(NSInteger)netMeters {
    NSInteger target = self.monthlyTarget;
    if (target == 0 || netMeters >= target || self.remainingWorkdays == 0) return 0;

    // The difference fits in NSUInteger even when a refund leaves netMeters negative.
    NSUInteger metersLeft = (NSUInteger)target - (NSUInteger)netMeters;
    NSUInteger days = (NSUInteger)self.remainingWorkdays;
    NSUInteger required = metersLeft / days + (metersLeft % days != 0);
    return (NSInteger)MIN(required, (NSUInteger)NSIntegerMax);
}

@end
