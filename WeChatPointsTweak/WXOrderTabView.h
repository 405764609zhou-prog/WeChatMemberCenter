#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOrderTabView : UIView
- (instancetype)initWithHost:(UIViewController *)host customer:(NSString *)customer name:(NSString *)name;
@property (nonatomic, copy, nullable) NSString *lockedChatWxid;
@property (nonatomic, copy, nullable) void (^notice)(NSString *text);
@property (nonatomic, copy, nullable) void (^ordersChanged)(void);
@property (nonatomic, strong, readonly) UIView *footerView;
- (void)editExistingOrder:(NSDictionary *)order;
- (void)resumePendingOrder:(NSDictionary *)order;
- (void)reloadPending;
- (void)refreshFreight;
- (void)revealFocusedField;
@end

NS_ASSUME_NONNULL_END
