#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOrderSheetVCs : NSObject
+ (void)showError:(NSString *)message from:(UIViewController *)host;
+ (void)presentSlip:(NSDictionary *)order from:(UIViewController *)host;
+ (void)presentPendingForCustomer:(NSString *)customer from:(UIViewController *)host
    activeChat:(NSString * _Nullable (^)(void))activeChat notice:(void (^ _Nullable)(NSString *))notice
    changed:(void (^ _Nullable)(void))changed;
+ (void)presentReturnsForCustomer:(NSString *)customer from:(UIViewController *)host changed:(void (^ _Nullable)(void))changed;
+ (UIViewController *)historyForCustomer:(NSString *)customer;
+ (UIViewController *)catalog;
+ (void)presentProductPickerFrom:(UIViewController *)host selected:(void (^)(NSDictionary *product))select;
+ (UIViewController *)parameters;
@end

NS_ASSUME_NONNULL_END
