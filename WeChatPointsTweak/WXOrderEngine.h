#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const WXOrderErrorDomain;
FOUNDATION_EXPORT NSString * const WXOrderMaxMeterageString; // @"100000.00"

typedef NS_ENUM(NSInteger, WXOrderErrorCode) {
    WXOrderErrorInvalidInput        = 1001,
    WXOrderErrorWxidMismatch        = 1002,
    WXOrderErrorMeterageExceeded    = 1003,
    WXOrderErrorConfirmCheckNeeded  = 1004,
    WXOrderErrorAdminAuthRequired   = 1005,
    WXOrderErrorInvalidState        = 1006,
    WXOrderErrorLedgerCommitFailed  = 1007,
    WXOrderErrorFreightCommitFailed = 1008,
    WXOrderErrorDuplicateIdemKey    = 1009,
};

@interface WXOrderParsedYardage : NSObject
@property (nonatomic, copy) NSArray<NSString *> *segments;   // 精确2位字符串数组，如 @[@"38.00", @"42.50", @"25.00"]
@property (nonatomic, assign) NSInteger pieceCount;
@property (nonatomic, copy) NSString *totalMeterage;         // 精确2位字符串
@end

@interface WXOrderEngine : NSObject

+ (NSDecimalNumber *)decimalFromString:(nullable NSString *)str;
+ (NSString *)format2DP:(NSDecimalNumber *)num;
+ (NSInteger)floorIntegerFromDecimalString:(NSString *)str;
+ (NSInteger)centsFromDecimalString:(NSString *)str;
+ (NSInteger)centsFromDouble:(double)amount;
+ (NSString *)decimalStringFromCents:(NSInteger)cents;
+ (NSString *)sanitizedDecimalInput:(nullable NSString *)raw maxFractionDigits:(NSUInteger)maxFractionDigits;
+ (NSString *)yuan:(nullable NSString *)amount;
+ (nullable NSString *)normalizedHeight:(NSString *)height;
+ (nullable NSDictionary *)buildFabricNamed:(NSString *)name height:(NSString *)height color:(NSString *)color
    lengths:(NSString *)lengths price:(NSString *)price error:(NSError **)error;

/// 解析 "38+42.5+25"、"10.1 20.2"、"12,15" 等多段米数；非法返回 nil
+ (nullable WXOrderParsedYardage *)parseYardageInput:(NSString *)rawInput;

/// 规范化单行商品快照并计算 subtotal，校验非负
+ (nullable NSDictionary *)buildLineItemWithProductID:(nullable NSString *)productID
                                          productName:(NSString *)name
                                                 spec:(nullable NSString *)spec
                                           lengthsRaw:(NSString *)lengthsRaw
                                                 unit:(nullable NSString *)unit
                                            unitPrice:(NSString *)unitPrice
                                               source:(NSString *)source
                                                error:(NSError **)error;

/// 计算整单汇总（total_pieces / total_meterage / goods_amount / default_points），并校验 <= 100,000 米
+ (nullable NSDictionary *)summarizeItems:(NSArray<NSDictionary *> *)items
                        shippingSubsidy:(NSString *)shippingSubsidy
                                  error:(NSError **)error;

/// 判断单价偏离默认价百分比是否超过阈值（默认 30%）
+ (BOOL)isPrice:(NSString *)actualPrice deviatingFromDefault:(NSString *)defaultPrice thresholdPct:(NSInteger)pct;

/// 生成内部唯一存储/幂等单号 ORD_YYYYMMDD_HHMMSS_UUID
+ (NSString *)generateOrderIDAt:(NSDate *)date;

/// 生成单据展示用简短单号 DDYYMMDD-HHMM-XXXX
+ (NSString *)generateDisplayOrderIDAt:(NSDate *)date;

/// 获取订单展示单号（优先简短单号，兼容历史旧单）
+ (NSString *)displayOrderIDForOrder:(NSDictionary *)order;

/// 人民币大写金额（精确到分）
+ (NSString *)rmbUppercaseFromDecimalString:(NSString *)amountStr;

/// 生成客户核对文字版
+ (NSString *)confirmationTextForOrder:(NSDictionary *)order
                          customerName:(NSString *)customerName
                                params:(NSDictionary *)params;

/// 生成仓库细码发货清单（含精确复制时间戳）
+ (NSString *)warehouseChecklistForOrders:(NSArray<NSDictionary *> *)orders
                                  dayText:(NSString *)dayText
                             shippedCount:(NSInteger)shippedCount
                         customerNameMap:(NSDictionary<NSString *, NSString *> *)nameMap
                                   params:(NSDictionary *)params
                                copiedAt:(NSDate *)copiedAt;

@end

NS_ASSUME_NONNULL_END
