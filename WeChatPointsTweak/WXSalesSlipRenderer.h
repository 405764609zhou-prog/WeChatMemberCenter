#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXSalesSlipRenderResult : NSObject
@property (nonatomic, strong, nullable) UIImage *image;
@property (nonatomic, strong, nullable) NSData *pngData;
@property (nonatomic, copy, nullable) NSArray<UIImage *> *pages;
@property (nonatomic, copy, nullable) NSArray<NSData *> *pagePNGs;
@property (nonatomic, assign) NSInteger pixelWidth;          // 恒为 1125 (375pt @3x) 或降级 750 (@2x)
@property (nonatomic, assign) NSInteger pixelHeight;
@property (nonatomic, copy) NSArray<NSString *> *drawnColumns;
@property (nonatomic, copy) NSString *stampHex;
@property (nonatomic, assign) NSInteger clipOverflowCount;
@end

@interface WXSalesSlipRenderer : NSObject

/// 同步渲染（可在后台队列调用，供单测/selfcheck.py P1-IMG-01 直接断言）
+ (WXSalesSlipRenderResult *)renderSyncForOrder:(NSDictionary *)order
                                   customerName:(NSString *)customerName
                                  customerLevel:(nullable NSString *)levelName
                                         params:(NSDictionary *)params;

/// 异步在后台队列绘制，完成后回主线程回调（避免阻塞微信主线程）
+ (void)renderAsyncForOrder:(NSDictionary *)order
               customerName:(NSString *)customerName
              customerLevel:(nullable NSString *)levelName
                     params:(NSDictionary *)params
                 completion:(void (^)(WXSalesSlipRenderResult *result))completion;

@end

NS_ASSUME_NONNULL_END
