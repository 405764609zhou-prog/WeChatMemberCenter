#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOperatingPlan : NSObject

@property (nonatomic, copy, readonly) NSString *dayKey;
@property (nonatomic, copy, readonly) NSString *monthKey;
@property (nonatomic, readonly) NSInteger remainingWorkdays;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults date:(NSDate *)date NS_DESIGNATED_INITIALIZER;

- (NSInteger)monthlyTarget;
- (void)setMonthlyTarget:(NSInteger)target;
- (NSInteger)dailyNewCustomerTarget;
- (void)setDailyNewCustomerTarget:(NSInteger)target;
- (NSInteger)dailyFollowUpTarget;
- (void)setDailyFollowUpTarget:(NSInteger)target;
- (NSInteger)newCustomerCount;
- (void)setNewCustomerCount:(NSInteger)count;
- (BOOL)casePosted;
- (void)setCasePosted:(BOOL)posted;

// Returns zero when no target is set, the goal is met, or no workdays remain.
- (NSInteger)dailyRequiredMetersForNetMeters:(NSInteger)netMeters;

@end

NS_ASSUME_NONNULL_END
