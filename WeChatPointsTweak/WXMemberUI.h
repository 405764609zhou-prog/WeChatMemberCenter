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

@interface WXMemberUI : NSObject
+ (UIAlertController *)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                                  preferredStyle:(UIAlertControllerStyle)style;
@end
