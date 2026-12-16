#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^WXOrderConfirmedHandler)(NSDictionary *confirmedOrder,
                                        NSArray<NSData *> *pagePNGs,
                                        NSArray<UIImage *> *pageImages,
                                        BOOL textFallbackOnly);

@interface WXOrderSheetVCs : NSObject
+ (void)showError:(NSString *)message from:(UIViewController *)host;
+ (void)presentSlip:(NSDictionary *)order from:(UIViewController *)host;
+ (void)presentDraftPreview:(NSDictionary *)preview
                       from:(UIViewController *)host
                 lockedChat:(nullable NSString *)chat
         requiresLockedChat:(BOOL)requiresLockedChat
                  confirmed:(WXOrderConfirmedHandler)confirmed;
+ (void)presentReturnsForCustomer:(NSString *)customer from:(UIViewController *)host changed:(void (^ _Nullable)(void))changed;
+ (UIViewController *)historyForCustomer:(NSString *)customer;
+ (UIViewController *)catalog;
+ (void)presentProductPickerFrom:(UIViewController *)host selected:(void (^)(NSDictionary *product))select;
+ (UIViewController *)parameters;
@end

NS_ASSUME_NONNULL_END
