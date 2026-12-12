#import <UIKit/UIKit.h>

FOUNDATION_EXPORT const CGFloat WXUISpacing;
FOUNDATION_EXPORT const CGFloat WXUISectionSpacing;
FOUNDATION_EXPORT const CGFloat WXUIPageInset;
FOUNDATION_EXPORT const CGFloat WXUICardRadius;
FOUNDATION_EXPORT const CGFloat WXUIControlRadius;
FOUNDATION_EXPORT const CGFloat WXUIMinimumTarget;

FOUNDATION_EXPORT UIColor *WXUIAccent(void);
FOUNDATION_EXPORT UIColor *WXUIDeepGreen(void);
FOUNDATION_EXPORT UIColor *WXUIHonor(void);
FOUNDATION_EXPORT UIColor *WXUIBlueColor(void);
FOUNDATION_EXPORT UIColor *WXUINeutralColor(void);
FOUNDATION_EXPORT UIColor *WXUIBackground(void);
FOUNDATION_EXPORT UIColor *WXUISurface(void);
FOUNDATION_EXPORT UIColor *WXUISecondarySurface(void);
FOUNDATION_EXPORT UIColor *WXUIAccentSurface(void);
FOUNDATION_EXPORT UIColor *WXUISeparator(void);
FOUNDATION_EXPORT UIColor *WXUIWarningColor(void);
FOUNDATION_EXPORT UIColor *WXUIDangerColor(void);

FOUNDATION_EXPORT CGFloat WXUIAdaptivePageInset(CGFloat containerWidth);
FOUNDATION_EXPORT NSString *WXUIFirstCharacter(NSString *text, NSString *fallback);
FOUNDATION_EXPORT UIFont *WXUIFont(CGFloat size, UIFontWeight weight);
FOUNDATION_EXPORT UIFont *WXUIMonospacedFont(CGFloat size, UIFontWeight weight);
FOUNDATION_EXPORT UILabel *WXUILabel(NSString *text, UIFontTextStyle style, UIColor *color);
FOUNDATION_EXPORT UILabel *WXUISectionHeader(NSString *text);
FOUNDATION_EXPORT UILabel *WXUIPageTitleLabel(NSString *text);
FOUNDATION_EXPORT UIImage *WXUISymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight);
FOUNDATION_EXPORT UIImage *WXUIIconBadge(NSString *symbol, UIColor *tint);
FOUNDATION_EXPORT UIView *WXUIIconBadgeView(NSString *symbol, UIColor *tint, CGFloat size);
FOUNDATION_EXPORT void WXUIStylePage(UIViewController *page);
FOUNDATION_EXPORT void WXUIStyleCard(UIView *card, UIColor *color);
FOUNDATION_EXPORT void WXUIStyleInsetCard(UIView *card);
FOUNDATION_EXPORT void WXUIStyleCell(UITableViewCell *cell);
FOUNDATION_EXPORT UIStackView *WXUIStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing);
FOUNDATION_EXPORT UIView *WXUICardWithContent(UIView *content, UIColor *color, CGFloat inset);
FOUNDATION_EXPORT UIView *WXUIStat(NSString *title, NSString *value, NSString *symbol);
FOUNDATION_EXPORT UIButton *WXUIAction(NSString *title, NSString *symbol, BOOL primary);
FOUNDATION_EXPORT UIView *WXUIStatusPill(NSString *text, UIColor *dotColor, UIColor *textColor, UIColor *backgroundColor, UILabel **outLabel, UIView **outDot);
FOUNDATION_EXPORT void WXUISetTableHeader(UITableView *table, UIView *content);
FOUNDATION_EXPORT void WXUIFitTableHeader(UITableView *table);
FOUNDATION_EXPORT UIScrollView *WXUIInstallForm(UIViewController *controller, UIView *content);
FOUNDATION_EXPORT void WXUISafePresent(UIViewController *presenter, UIViewController *target, BOOL animated, void (^completion)(void));

/// Liquid Glass 交互层容器（iOS 26 优先原生 UIGlassEffect，低版本自动降级为系统毛玻璃材质与高光描边）
@interface WXUILiquidGlassView : UIView
@property (nonatomic, assign) CGFloat glassCornerRadius;
@property (nonatomic, assign) BOOL interactiveGlow;
- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius circular:(BOOL)circular;
- (UIView *)glassContentView;
@end

/// Liquid Glass 圆形导航/悬浮按钮（触控热区 >= 44x44）
@interface WXUIGlassButton : UIControl
@property (nonatomic, strong, readonly) UIImageView *iconView;
+ (instancetype)circleButtonWithSymbol:(NSString *)symbol accessibilityLabel:(NSString *)label target:(id)target action:(SEL)action;
+ (UIBarButtonItem *)barButtonItemWithSymbol:(NSString *)symbol title:(NSString *)title accessibilityIdentifier:(NSString *)identifier target:(id)target action:(SEL)action;
@end

/// 等权 Bento 统计单元：图标 + 标题 + 单行等宽数值与单位（整行联动字号，100 ~ 100,000,000 绝不折断）
@interface WXUIBentoMetricView : UIView
@property (nonatomic, strong, readonly) UIImageView *iconView;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UILabel *valueLabel;
@property (nonatomic, copy) void (^onContentChange)(void);
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint;
- (void)setValue:(NSString *)value unit:(NSString *)unit accentColor:(UIColor *)color;
- (void)setValue:(NSString *)value unit:(NSString *)unit accentColor:(UIColor *)color fontSize:(CGFloat)fontSize;
- (void)applySyncedFontSize:(CGFloat)fontSize;
- (CGFloat)requiredValueWidth;
- (CGFloat)requiredValueWidthAtFontSize:(CGFloat)fontSize;
@end

/// 等权 Bento 统计网格卡片（白卡内通透留白 + 0.5pt 细分割线，自动重排 3/2/1 列并联动字号）
@interface WXUIBentoGridCard : UIView
@property (nonatomic, copy, readonly) NSArray<WXUIBentoMetricView *> *metrics;
@property (nonatomic, strong, readonly) UIStackView *gridStack;
@property (nonatomic, assign) BOOL embedded;
- (instancetype)initWithMetrics:(NSArray<WXUIBentoMetricView *> *)metrics title:(NSString *)title;
- (void)updateHeaderView:(UIView *)accessoryView;
- (void)setFooterView:(UIView *)footerView;
@end

/// 苹果原生圆角卡片确认弹窗（信息左对齐分行，支持滚动防裁切，兼容 title / message 查询）
@interface WXUIConfirmModalVC : UIViewController
@property (nonatomic, copy, readonly) NSString *message;
+ (instancetype)confirmWithTitle:(NSString *)title
                         message:(NSString *)message
                    confirmTitle:(NSString *)confirmTitle
                     cancelTitle:(NSString *)cancelTitle
                     destructive:(BOOL)destructive
                       onConfirm:(dispatch_block_t)onConfirm;
@end

/// 规范化 UI 工厂
@interface WXMemberUI : NSObject
+ (UIAlertController *)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                                  preferredStyle:(UIAlertControllerStyle)style;
+ (UIView *)formInputFieldContainerWithTitle:(NSString *)title required:(BOOL)required field:(UIView *)field;
+ (UITextField *)styledTextFieldWithPlaceholder:(NSString *)placeholder;
+ (UISegmentedControl *)styledSegmentedControlWithItems:(NSArray<NSString *> *)items;
+ (UIButton *)quickChipButtonWithTitle:(NSString *)title selected:(BOOL)selected;
+ (UIView *)quickChipBarWithTitles:(NSArray<NSString *> *)titles
                          onSelect:(void (^)(NSUInteger index, NSString *title))onSelect;
+ (NSAttributedString *)attributedMetricValue:(NSString *)value unit:(NSString *)unit baseSize:(CGFloat)baseSize textColor:(UIColor *)textColor unitColor:(UIColor *)unitColor;
+ (void)applyHairlineBorderToLayer:(CALayer *)layer traitCollection:(UITraitCollection *)traits;
+ (UIToolbar *)keyboardDoneToolbarWithTarget:(id)target action:(SEL)action;
+ (UIColor *)translucentGlassCardBackground;
+ (UIColor *)translucentGlassBorderColor;
+ (void)showToast:(NSString *)message;
@end
