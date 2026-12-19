#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const WXOrderParamsPreference;
FOUNDATION_EXPORT NSError *WXOrderFailure(NSString *message);
FOUNDATION_EXPORT NSString *WXOrderPointsDebtText(NSInteger points);

typedef NSDictionary * _Nullable (^WXOrderMutation)(NSMutableDictionary *state, NSString *customer, NSInteger balance, NSError **failure);

@interface WXOrderStore : NSObject
+ (NSString *)filePathInDirectory:(NSString *)directory;
+ (nullable NSMutableDictionary *)readStateAtPath:(NSString *)path error:(NSError **)error;
+ (BOOL)validateBackupState:(id)value;
+ (BOOL)backupState:(NSDictionary *)backup coversCurrentState:(NSDictionary *)current;
+ (NSInteger)protectedMetersForCustomer:(NSString *)customer state:(NSDictionary *)state;
+ (void)migrateState:(NSMutableDictionary *)state from:(NSString *)source to:(NSString *)target;
+ (NSDictionary *)defaultParameters;
+ (NSDictionary *)parameterSchema;
+ (BOOL)validParameters:(id)value;
+ (NSDictionary *)parameters;
+ (BOOL)saveParameters:(NSDictionary *)params error:(NSError **)error;
+ (NSArray<NSDictionary *> *)ordersForCustomer:(NSString *)customer status:(nullable NSString *)status;
+ (NSArray<NSDictionary *> *)productsIncludingDisabled:(BOOL)includeDisabled;
+ (NSArray<NSDictionary *> *)variantsMatching:(NSString *)query;
+ (nullable NSArray<NSDictionary *> *)parseProductImport:(NSString *)text error:(NSError **)error;
+ (NSDictionary *)previewProductImport:(NSArray<NSDictionary *> *)products;
+ (BOOL)importProducts:(NSArray<NSDictionary *> *)products error:(NSError **)error;
+ (void)rememberProducts:(NSArray<NSDictionary *> *)items inState:(NSMutableDictionary *)state;
+ (BOOL)updateProduct:(NSString *)name price:(NSString *)price disabled:(BOOL)disabled error:(NSError **)error;
+ (BOOL)deleteProduct:(NSDictionary *)product error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
