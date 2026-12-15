#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString * const WXFreightDidChangeNotification;

@interface WXFreightStore : NSObject
+ (instancetype)shared;
+ (NSInteger)centsFromAmount:(NSString *)amount;
+ (NSString *)amountFromCents:(NSInteger)cents;
+ (NSString *)expirationSummaryForAccount:(NSDictionary *)account;
+ (NSDate *)expirationFromDate:(NSDate *)date preset:(NSString *)preset customDay:(NSDate *)customDay;
+ (NSDate *)defaultExpirationFromDate:(NSDate *)date;
+ (NSString *)labelForExpiration:(NSDate *)end;
- (NSDictionary *)overviewAt:(NSDate *)date;
- (NSDictionary *)readOnlyOrderFreightForCustomer:(NSString *)customer at:(NSDate *)date;
- (NSDictionary *)readOnlySummaryForCustomer:(NSString *)customer at:(NSDate *)date;
- (NSDictionary *)summaryForCustomer:(NSString *)customer at:(NSDate *)date;
- (NSDictionary<NSString *, NSNumber *> *)balancesAt:(NSDate *)date;
- (NSDictionary *)apply:(NSString *)kind cents:(NSInteger)cents customer:(NSString *)customer
               expiresAt:(NSDate *)expiresAt source:(NSString *)source note:(NSString *)note
               operation:(NSString *)operation batch:(NSString *)batch at:(NSDate *)date;
- (NSDictionary *)grantBatch:(NSString *)batch customers:(NSArray<NSString *> *)customers
                       cents:(NSInteger)cents expiresAt:(NSDate *)expiresAt note:(NSString *)note at:(NSDate *)date;
- (NSDictionary *)previewDebitBatchForCustomers:(NSArray<NSString *> *)customers
                                          cents:(NSInteger)cents at:(NSDate *)date;
- (NSDictionary *)debitBatch:(NSString *)batch customers:(NSArray<NSString *> *)customers
                       cents:(NSInteger)cents note:(NSString *)note at:(NSDate *)date;
- (NSDictionary *)grantEntryForBatch:(NSString *)batch customer:(NSString *)customer;
- (NSDictionary *)debitEntryForBatch:(NSString *)batch customer:(NSString *)customer;
- (NSDictionary *)sameDayDuplicateBatchForKind:(NSString *)kind
                                    customers:(NSArray<NSString *> *)customers
                                        cents:(NSInteger)cents
                                           at:(NSDate *)date;
- (BOOL)mergeCustomer:(NSString *)sourceWxid intoCustomer:(NSString *)targetWxid;
- (BOOL)mergeCustomer:(NSString *)sourceWxid intoCustomer:(NSString *)targetWxid notify:(BOOL)notify;
- (NSInteger)refundableOrderDebit:(NSString *)debit customer:(NSString *)customer at:(NSDate *)date;
- (BOOL)refundOrderDebit:(NSString *)debit customer:(NSString *)customer at:(NSDate *)date;
- (NSDictionary *)applyOrderDebitCents:(NSInteger)cents customer:(NSString *)customer
                                  note:(NSString *)note operation:(NSString *)operation at:(NSDate *)date;
- (NSArray<NSDictionary *> *)recentBatches;
- (NSString *)storeFilePath;
- (void)notifyDidChange;
@end
