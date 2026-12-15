#import <UIKit/UIKit.h>

@interface WXFreightFormVC : UIViewController
@property (nonatomic, copy) NSString *scopeText;
@property (nonatomic, copy) NSString *balanceText;
@property (nonatomic, copy) NSString *expiryText;
@property (nonatomic, assign) NSUInteger batchCount;
@property (nonatomic, copy) NSString *actionTitle;
@property (nonatomic, copy) NSString *initialAmount;
@property (nonatomic, copy) NSString *initialNote;
@property (nonatomic, copy) void (^submit)(WXFreightFormVC *form, NSInteger cents, NSString *note);
- (void)showMessage:(NSString *)title detail:(NSString *)detail;
@end

@interface WXFreightExpiryVC : UIViewController
@property (nonatomic, copy) void (^saveDay)(NSDate *day);
@end

/// 完整版批量运费补贴页：增加/扣除切换、五选一对象（所有客户/当月已开单/当月未开单/指定等级/手动选择）、
/// 每位金额、有效期、备注、带本月采购/退货米数标注的预览名单，以及防误发二次预览确认弹窗。
@interface WXFreightBatchVC : UIViewController
@end

/// 历史批量发放 / 扣除记录（点任一批次可随时重看名单与补复制通知）
@interface WXFreightBatchHistoryVC : UITableViewController
@end
