#import <UIKit/UIKit.h>

FOUNDATION_EXPORT const CGFloat WXUISpacing;
FOUNDATION_EXPORT const CGFloat WXUIPageInset;
FOUNDATION_EXPORT const CGFloat WXUICardRadius;
FOUNDATION_EXPORT const CGFloat WXUIControlRadius;
FOUNDATION_EXPORT const CGFloat WXUIMinimumTarget;

FOUNDATION_EXPORT UIColor *WXUIAccent(void);
FOUNDATION_EXPORT UIColor *WXUIDeepGreen(void);
FOUNDATION_EXPORT UIColor *WXUIHonor(void);
FOUNDATION_EXPORT UIColor *WXUIBackground(void);
FOUNDATION_EXPORT UIColor *WXUISurface(void);
FOUNDATION_EXPORT UIColor *WXUIAccentSurface(void);
FOUNDATION_EXPORT UIFont *WXUIFont(CGFloat size, UIFontWeight weight);
FOUNDATION_EXPORT UILabel *WXUILabel(NSString *text, UIFontTextStyle style, UIColor *color);
FOUNDATION_EXPORT UIImage *WXUISymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight);
FOUNDATION_EXPORT UIImage *WXUIIconBadge(NSString *symbol, UIColor *tint);
FOUNDATION_EXPORT void WXUIStylePage(UIViewController *page);
FOUNDATION_EXPORT void WXUIStyleCard(UIView *card, UIColor *color);
FOUNDATION_EXPORT void WXUIStyleCell(UITableViewCell *cell);
FOUNDATION_EXPORT UIStackView *WXUIStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing);
FOUNDATION_EXPORT UIView *WXUICardWithContent(UIView *content, UIColor *color, CGFloat inset);
FOUNDATION_EXPORT UIView *WXUIStat(NSString *title, NSString *value, NSString *symbol);
FOUNDATION_EXPORT UIButton *WXUIAction(NSString *title, NSString *symbol, BOOL primary);
FOUNDATION_EXPORT void WXUISetTableHeader(UITableView *table, UIView *content);
FOUNDATION_EXPORT void WXUIFitTableHeader(UITableView *table);
FOUNDATION_EXPORT UIScrollView *WXUIInstallForm(UIViewController *controller, UIView *content);

@interface WXMemberUI : NSObject
+ (UIAlertController *)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                                  preferredStyle:(UIAlertControllerStyle)style;
@end
