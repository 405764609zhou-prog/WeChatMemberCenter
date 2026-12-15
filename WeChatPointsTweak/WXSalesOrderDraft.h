#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXSalesOrderDraft : NSObject
@property (nonatomic, copy) NSArray<NSDictionary *> *savedItems;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *fields;
@property (nonatomic, copy) NSString *remark;
@property (nonatomic, copy) NSString *freight;
@property (nonatomic, strong, nullable) NSNumber *points;
@property (nonatomic, copy, nullable) NSDictionary *pendingOrder;
+ (instancetype)draftForCustomer:(NSString *)customer;
+ (void)clearDraftForCustomer:(NSString *)customer;
/// 统一评估草稿状态：@{@"items":NSArray, @"hasActiveInput":@(BOOL), @"activeValid":@(BOOL), @"error"?:NSError}
- (NSDictionary *)evaluatedDraft;
- (nullable NSArray<NSDictionary *> *)effectiveDraftItems:(NSError **)error;
- (nullable NSDictionary *)inputLine:(NSError **)error;
+ (NSArray<NSDictionary *> *)groupsForItems:(NSArray<NSDictionary *> *)items;
+ (nullable NSDictionary *)freightWarningForBalance:(NSInteger)cents lastPurchase:(nullable NSDate *)purchase
                                            lastGrant:(nullable NSDate *)grant now:(NSDate *)now;
@end

NS_ASSUME_NONNULL_END
