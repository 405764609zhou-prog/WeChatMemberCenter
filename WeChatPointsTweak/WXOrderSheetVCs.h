#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOrderSheetVCs : NSObject
+ (void)showError:(NSString *)message from:(UIViewController *)host;
+ (void)presentSlip:(NSDictionary *)order from:(UIViewController *)host;
+ (void)presentDraftPreview:(NSDictionary *)preview from:(UIViewController *)host
    replacing:(nullable NSDictionary *)pending saved:(void (^)(void))saved;
+ (void)presentPendingForCustomer:(NSString *)customer from:(UIViewController *)host
    lockedChat:(NSString *)chat notice:(void (^ _Nullable)(NSString *))notice
    changed:(void (^ _Nullable)(void))changed revise:(void (^)(NSDictionary *order))revise;
+ (void)presentReturnsForCustomer:(NSString *)customer from:(UIViewController *)host changed:(void (^ _Nullable)(void))changed;
+ (UIViewController *)historyForCustomer:(NSString *)customer;
+ (UIViewController *)catalog;
+ (void)presentProductPickerFrom:(UIViewController *)host selected:(void (^)(NSDictionary *product))select;
+ (UIViewController *)parameters;
@end

NS_ASSUME_NONNULL_END
