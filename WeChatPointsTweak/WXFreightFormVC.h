#import <UIKit/UIKit.h>

@interface WXFreightFormVC : UIViewController
@property (nonatomic, copy) NSString *scopeText;
@property (nonatomic, copy) NSString *balanceText;
@property (nonatomic, copy) NSString *expiryText;
@property (nonatomic, assign) NSUInteger batchCount;
@property (nonatomic, copy) NSString *actionTitle;
@property (nonatomic, copy) void (^submit)(WXFreightFormVC *form, NSInteger cents, NSString *note);
- (void)showMessage:(NSString *)title detail:(NSString *)detail;
@end

@interface WXFreightExpiryVC : UIViewController
@property (nonatomic, copy) void (^saveDay)(NSDate *day);
@end
