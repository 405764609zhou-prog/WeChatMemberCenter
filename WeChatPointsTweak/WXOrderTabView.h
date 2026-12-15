#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXOrderTabView : UIView
- (instancetype)initWithHost:(UIViewController *)host customer:(NSString *)customer name:(NSString *)name;
@property (nonatomic, copy, nullable) NSString *(^activeChat)(void);
@property (nonatomic, copy, nullable) BOOL (^canCreate)(void);
@property (nonatomic, copy, nullable) void (^notice)(NSString *text);
@property (nonatomic, copy, nullable) void (^ordersChanged)(void);
- (void)editExistingOrder:(NSDictionary *)order;
- (void)reloadPending;
@end

NS_ASSUME_NONNULL_END
