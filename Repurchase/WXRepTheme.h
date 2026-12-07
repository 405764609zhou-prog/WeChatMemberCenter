//
//  WXRepTheme.h
//  WeChatRepurchase
//  统一设计系统：所有界面共用同一套配色、字体层级、间距与组件工厂。
//  目的：界面风格一致、不随微信主题漂移、改一处即可全局生效。
//

#import <UIKit/UIKit.h>
#import "WXRepurchaseCommon.h"

@interface WXRepTheme : NSObject

#pragma mark - 颜色
+ (UIColor *)pageBg;        // 页面/浮层背景
+ (UIColor *)card;          // 卡片
+ (UIColor *)cardAlt;       // 次级卡片（浅灰底）
+ (UIColor *)ink;           // 主文字
+ (UIColor *)ink2;          // 次文字
+ (UIColor *)ink3;          // 弱化文字
+ (UIColor *)line;          // 分隔线
+ (UIColor *)accent;        // 提醒强调色（橙红 #F26A3D，用于角标与警示）
+ (UIColor *)accentDeep;    // 提醒色深
+ (UIColor *)accentSoft;    // 提醒色浅底
+ (UIColor *)brand;         // 全局统一品牌主色（深翡翠绿 #145848）
+ (UIColor *)brandDeep;     // 品牌深色
+ (UIColor *)brandSoft;     // 品牌浅底
+ (UIImage *)badgeIcon:(NSString *)symbol tint:(UIColor *)tint;
+ (UIColor *)cta;           // v1.4.0 行动橙 #E8834A（唯一关键 CTA）
+ (UIColor *)ctaDeep;       // v1.4.0 行动橙深（渐变用）
+ (UIColor *)stateColor:(WXRepState)s;
+ (UIColor *)stateSoft:(WXRepState)s;
+ (UIColor *)ballColorForLevel:(NSInteger)level;   // v1.4.0 悬浮球状态色：2 橙/1 琥珀/0 灰
+ (UIColor *)ballDeepColorForLevel:(NSInteger)level;   // 对应深色（渐变止点）

#pragma mark - 字体层级
+ (UIFont *)f11;
+ (UIFont *)f12;
+ (UIFont *)f13;
+ (UIFont *)f15;
+ (UIFont *)f15b;
+ (UIFont *)f17b;
+ (UIFont *)f20b;
+ (UIFont *)f26b;
+ (UIFont *)f34b;

#pragma mark - 尺寸
+ (CGFloat)pad;             // 16
+ (CGFloat)gap;             // 10
+ (CGFloat)radius;          // 16
+ (CGFloat)smallRadius;     // 10

#pragma mark - 组件工厂
+ (UIView *)cardWithFrame:(CGRect)f;
+ (UIView *)cardAltWithFrame:(CGRect)f;
+ (UILabel *)label:(NSString *)text font:(UIFont *)font color:(UIColor *)color;
+ (UILabel *)pill:(NSString *)text color:(UIColor *)color;
+ (UIButton *)primaryButton:(NSString *)title;
+ (UIButton *)ctaButton:(NSString *)title;      // v1.4.0 行动橙CTA（最高视觉权重）
+ (UIButton *)ghostButton:(NSString *)title;
+ (UIView *)dividerAtY:(CGFloat)y width:(CGFloat)w;
+ (UIView *)metricWithFrame:(CGRect)f value:(NSString *)v title:(NSString *)t tint:(UIColor *)tint;
// v1.1.5 主页数字看板卡：大数字 + 小标题 + 左侧色条，自带内部布局
+ (UIView *)boardCardWithValue:(NSString *)v title:(NSString *)t tint:(UIColor *)tint;
+ (UILabel *)sectionHeader:(NSString *)text width:(CGFloat)w;
+ (UIView *)emptyStateWithFrame:(CGRect)f title:(NSString *)title subtitle:(NSString *)sub;
+ (void)applyGradientToBall:(UIView *)ball from:(UIColor *)a to:(UIColor *)b;

@end
