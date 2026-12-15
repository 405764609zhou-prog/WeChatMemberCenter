#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOrderCoordinator : NSObject
+ (nullable NSDictionary *)createOrderForCustomer:(NSString *)customer name:(NSString *)name
    items:(NSArray<NSDictionary *> *)items freight:(NSString *)freight points:(nullable NSNumber *)points
    remark:(NSString *)remark previewOnly:(BOOL)previewOnly error:(NSError **)error;
+ (BOOL)customer:(NSString *)customer matchesLockedChat:(NSString *)chat;
+ (nullable NSDictionary *)savePendingPreview:(NSDictionary *)preview replacing:(nullable NSDictionary *)original error:(NSError **)error;
+ (nullable NSDictionary *)confirmOrder:(NSDictionary *)order currentChat:(NSString *)currentChat
    acknowledged:(BOOL)acknowledged reply:(NSString *)reply error:(NSError **)error;
+ (nullable NSDictionary *)returnPreview:(NSDictionary *)order;
+ (BOOL)returnOrder:(NSDictionary *)order reason:(NSString *)reason
    acceptedPreview:(NSDictionary *)preview error:(NSError **)error;
+ (nullable NSDictionary *)editOrder:(NSDictionary *)order items:(NSArray<NSDictionary *> *)items
    freight:(NSString *)freight points:(nullable NSNumber *)points reason:(NSString *)reason error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
