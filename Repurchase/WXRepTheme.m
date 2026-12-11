//
//  WXRepTheme.m
//  WeChatRepurchase
//  统一设计系统实现。固定浅色卡片风格，不依赖微信主题，也不使用任何废弃 API。
//

#import "../WeChatPointsTweak/WXMemberUI.h"
#import "WXRepTheme.h"

static UIColor *WXRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

#pragma mark - 指标卡（v1.1.5）

// v1.1.4 及以前：metricWithFrame: 用传入的 frame 计算内部 label 的 frame，
// 而调用方传 CGRectZero → 内部宽度 = -8 → 标题被压成一个字（截图「距上次(天)」只剩「次」）。
// v1.1.5：改为自带 layoutSubviews，按自身 bounds 排布，外层只管改容器 frame。
@interface WXRepMetricCard : UIView
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *valueL;
@property (nonatomic, strong) UILabel *titleL;
@end

@implementation WXRepMetricCard
- (instancetype)initWithFrame:(CGRect)f {
    if (self = [super initWithFrame:f]) {
        self.backgroundColor = [WXRepTheme cardAlt];
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.cornerRadius = [WXRepTheme smallRadius];
        _bar = [UIView new];
        _bar.layer.cornerRadius = 1.5;
        [self addSubview:_bar];
        _valueL = [WXRepTheme label:@""
                               font:[UIFont monospacedDigitSystemFontOfSize:24 weight:UIFontWeightBold]
                              color:[WXRepTheme ink]];
        _valueL.textAlignment = NSTextAlignmentCenter;
        _valueL.numberOfLines = 1;
        _valueL.adjustsFontSizeToFitWidth = YES;
        _valueL.minimumScaleFactor = 0.55;
        _valueL.allowsDefaultTighteningForTruncation = YES;
        _valueL.lineBreakMode = NSLineBreakByClipping;
        [self addSubview:_valueL];
        _titleL = [WXRepTheme label:@"" font:[WXRepTheme f11] color:[WXRepTheme ink3]];
        _titleL.textAlignment = NSTextAlignmentCenter;
        _titleL.numberOfLines = 1;      // 宁可省略号，也不再被压成单字
        [self addSubview:_titleL];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGRect bf = CGRectMake(w / 2.0 - 13, 7, 26, 3);
    if (!CGRectEqualToRect(_bar.frame, bf)) _bar.frame = bf;
    CGRect vf = CGRectMake(3, 16, w - 6, 28);
    if (!CGRectEqualToRect(_valueL.frame, vf)) _valueL.frame = vf;
    CGRect tf = CGRectMake(2, h - 20, w - 4, 15);
    if (!CGRectEqualToRect(_titleL.frame, tf)) _titleL.frame = tf;
}
@end

#pragma mark - 主页看板卡（v1.1.5）

// 2×2 数字卡片：左上色条 + 大数字 + 下方标题。自带 bounds 布局，
// 与指标卡同理，外层只改容器 frame，内部自动跟上。
@interface WXRepBoardCard : UIView
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *valueL;
@property (nonatomic, strong) UILabel *titleL;
@end

@implementation WXRepBoardCard
- (instancetype)initWithFrame:(CGRect)f {
    if (self = [super initWithFrame:f]) {
        self.backgroundColor = [WXRepTheme card];
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.cornerRadius = [WXRepTheme smallRadius];
        self.layer.shadowColor = WXRGB(30, 40, 60, 1.0).CGColor;
        self.layer.shadowOpacity = 0.06;
        self.layer.shadowRadius = 8;
        self.layer.shadowOffset = CGSizeMake(0, 2);
        _bar = [UIView new];
        _bar.layer.cornerRadius = 2;
        [self addSubview:_bar];
        _valueL = [WXRepTheme label:@""
                               font:[UIFont monospacedDigitSystemFontOfSize:28 weight:UIFontWeightBold]
                              color:[WXRepTheme ink]];
        _valueL.numberOfLines = 1;
        _valueL.adjustsFontSizeToFitWidth = YES;
        _valueL.minimumScaleFactor = 0.55;
        _valueL.allowsDefaultTighteningForTruncation = YES;
        _valueL.lineBreakMode = NSLineBreakByClipping;
        [self addSubview:_valueL];
        _titleL = [WXRepTheme label:@"" font:[WXRepTheme f12] color:[WXRepTheme ink3]];
        [self addSubview:_titleL];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.bounds.size.height;
    CGRect bf = CGRectMake(12, 14, 3, h - 28);
    if (!CGRectEqualToRect(_bar.frame, bf)) _bar.frame = bf;
    CGRect vf = CGRectMake(24, 10, self.bounds.size.width - 36, 36);
    if (!CGRectEqualToRect(_valueL.frame, vf)) _valueL.frame = vf;
    CGRect tf = CGRectMake(24, h - 30, self.bounds.size.width - 36, 18);
    if (!CGRectEqualToRect(_titleL.frame, tf)) _titleL.frame = tf;
}
@end

@implementation WXRepTheme

#pragma mark - 颜色

// v1.4.1 视觉回退：恢复 v1.3.0 橙红体系（用户真机反馈青绿版不如上一版好看）
+ (UIColor *)pageBg      { return WXUIBackground(); }
+ (UIColor *)card        { return WXUISurface(); }
+ (UIColor *)cardAlt     { return WXUISecondarySurface(); }
+ (UIColor *)ink         { return UIColor.labelColor; }
+ (UIColor *)ink2        { return UIColor.secondaryLabelColor; }
+ (UIColor *)ink3        { return UIColor.tertiaryLabelColor; }
+ (UIColor *)line        { return WXUISeparator(); }
+ (UIColor *)accent      { return WXRGB(242, 106, 61, 1.0); }   // 提醒强调色（角标/紧迫提示）
+ (UIColor *)accentDeep  { return WXRGB(224, 78, 42, 1.0); }
+ (UIColor *)accentSoft  { return [WXRGB(242, 106, 61, 1.0) colorWithAlphaComponent:0.14]; }
+ (UIColor *)brand       { return WXUIAccent(); }     // 全局统一品牌墨绿主色
+ (UIColor *)brandDeep   { return WXUIDeepGreen(); }
+ (UIColor *)brandSoft   { return WXUIAccentSurface(); }

+ (UIImage *)badgeIcon:(NSString *)symbol tint:(UIColor *)tint {
    return WXUIIconBadge(symbol, tint);
}
// 以下两个仅为兼容保留定义：值回到橙红，界面已不再调用（v1.4.1 回退 CTA 特化色）
+ (UIColor *)cta         { return [self accent]; }
+ (UIColor *)ctaDeep     { return [self accentDeep]; }

+ (UIColor *)stateColor:(WXRepState)s {
    switch (s) {
        case WXRepStateActive:   return WXRGB(38, 166, 116, 1.0);
        case WXRepStateNear:     return WXRGB(226, 158, 44, 1.0);
        case WXRepStateDue:      return WXRGB(242, 106, 61, 1.0);
        case WXRepStateSleeping: return WXRGB(211, 76, 76, 1.0);
        case WXRepStateNewVisit: return WXRGB(70, 120, 226, 1.0);
    }
    return [self ink2];
}

// v1.4.1 悬浮球已回退为 v1.3.0 有/无二元着色；这两个方法保留定义仅为接口兼容，不会被调用。
+ (UIColor *)ballColorForLevel:(NSInteger)level {
    return level > 0 ? [self accent] : [self ink3];
}
+ (UIColor *)ballDeepColorForLevel:(NSInteger)level {
    return level > 0 ? [self accentDeep] : [self ink2];
}

+ (UIColor *)stateSoft:(WXRepState)s {
    return [[self stateColor:s] colorWithAlphaComponent:0.14];
}

#pragma mark - 字体层级

+ (UIFont *)f11  { return [UIFont systemFontOfSize:11 weight:UIFontWeightRegular]; }
+ (UIFont *)f12  { return [UIFont systemFontOfSize:12 weight:UIFontWeightRegular]; }
+ (UIFont *)f13  { return [UIFont systemFontOfSize:13 weight:UIFontWeightRegular]; }
+ (UIFont *)f15  { return [UIFont systemFontOfSize:15 weight:UIFontWeightRegular]; }
+ (UIFont *)f15b { return [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; }
+ (UIFont *)f17b { return [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]; }
+ (UIFont *)f20b { return [UIFont systemFontOfSize:20 weight:UIFontWeightBold]; }
+ (UIFont *)f26b { return [UIFont systemFontOfSize:26 weight:UIFontWeightBold]; }
+ (UIFont *)f34b { return [UIFont systemFontOfSize:34 weight:UIFontWeightBold]; }

#pragma mark - 尺寸

+ (CGFloat)pad         { return WXUIPageInset; }
+ (CGFloat)gap         { return WXUISpacing; }
+ (CGFloat)radius      { return WXUICardRadius; }
+ (CGFloat)smallRadius { return WXUIControlRadius; }

#pragma mark - 组件工厂

+ (UIView *)cardWithFrame:(CGRect)f {
    UIView *v = [[UIView alloc] initWithFrame:f];
    WXUIStyleCard(v, [self card]);
    v.layer.shadowColor = WXRGB(30, 40, 60, 1.0).CGColor;
    v.layer.shadowOpacity = 0.04;
    v.layer.shadowRadius = 9;
    v.layer.shadowOffset = CGSizeMake(0, 6);
    return v;
}

+ (UIView *)cardAltWithFrame:(CGRect)f {
    UIView *v = [[UIView alloc] initWithFrame:f];
    v.backgroundColor = [self cardAlt];
    v.layer.cornerRadius = [self smallRadius];
    return v;
}

+ (UILabel *)label:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = font;
    l.textColor = color;
    l.numberOfLines = 0;
    return l;
}

+ (UILabel *)pill:(NSString *)text color:(UIColor *)color {
    UILabel *l = [UILabel new];
    l.text = [NSString stringWithFormat:@"  %@  ", text];
    l.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    l.textColor = [UIColor whiteColor];
    l.backgroundColor = color;
    l.layer.cornerRadius = 9;
    l.clipsToBounds = YES;
    [l sizeToFit];
    CGRect f = l.frame;
    f.size.height = 20;
    l.frame = f;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

+ (UIButton *)primaryButton:(NSString *)title {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = WXUIFont(16, UIFontWeightSemibold);
    b.titleLabel.adjustsFontForContentSizeCategory = YES;
    b.backgroundColor = WXUIDeepGreen();
    b.layer.cornerRadius = WXUIControlRadius;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    return b;
}

+ (UIButton *)ctaButton:(NSString *)title {
    // v1.4.0：行动橙 CTA，视觉权重最高（用于「复制并去聊天」）
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = WXUIFont(16, UIFontWeightSemibold);
    b.titleLabel.adjustsFontForContentSizeCategory = YES;
    b.backgroundColor = WXUIDeepGreen();
    b.layer.cornerRadius = WXUIControlRadius;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    return b;
}

+ (UIButton *)ghostButton:(NSString *)title {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[self ink2] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    b.backgroundColor = [self cardAlt];
    b.layer.cornerRadius = 12;
    return b;
}

+ (UIView *)dividerAtY:(CGFloat)y width:(CGFloat)w {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake([self pad], y, w - 2 * [self pad], 1.0 / [UIScreen mainScreen].scale)];
    v.backgroundColor = [self line];
    return v;
}

+ (UIView *)metricWithFrame:(CGRect)f value:(NSString *)v title:(NSString *)t tint:(UIColor *)tint {
    // v1.1.5：内部布局由 WXRepMetricCard.layoutSubviews 按自身 bounds 完成，
    // 不再依赖创建时的 f（调用方通常传 CGRectZero）。
    WXRepMetricCard *box = [[WXRepMetricCard alloc] initWithFrame:f];
    box.valueL.text = v;
    box.valueL.textColor = tint;
    box.titleL.text = t;
    box.bar.backgroundColor = tint;
    return box;
}

+ (UIView *)boardCardWithValue:(NSString *)v title:(NSString *)t tint:(UIColor *)tint {
    WXRepBoardCard *card = [[WXRepBoardCard alloc] initWithFrame:CGRectZero];
    card.valueL.text = v;
    card.valueL.textColor = tint;
    card.titleL.text = t;
    card.bar.backgroundColor = tint;
    return card;
}

+ (UILabel *)sectionHeader:(NSString *)text width:(CGFloat)w {
    UILabel *l = [self label:text font:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold] color:[self ink3]];
    l.frame = CGRectMake([self pad], 0, w - 2 * [self pad], 20);
    return l;
}

+ (UIView *)emptyStateWithFrame:(CGRect)f title:(NSString *)title subtitle:(NSString *)sub {
    UIView *v = [[UIView alloc] initWithFrame:f];
    CGFloat cx = f.size.width / 2.0;
    UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(cx - 32, 18, 64, 64)];
    ring.backgroundColor = WXUIAccentSurface();
    ring.layer.cornerRadius = 32;
    [v addSubview:ring];
    UILabel *tick = [self label:@"✓" font:[UIFont systemFontOfSize:30 weight:UIFontWeightSemibold]
                          color:WXUIAccent()];
    tick.textAlignment = NSTextAlignmentCenter;
    tick.frame = CGRectMake(cx - 32, 18, 64, 64);
    [v addSubview:tick];
    UILabel *t = [self label:title font:[self f15b] color:[self ink]];
    t.textAlignment = NSTextAlignmentCenter;
    t.frame = CGRectMake(16, 92, f.size.width - 32, 22);
    [v addSubview:t];
    UILabel *s = [self label:sub font:[self f12] color:[self ink3]];
    s.textAlignment = NSTextAlignmentCenter;
    CGFloat subH = MAX(36.0, f.size.height - 124.0);
    s.frame = CGRectMake(16, 116, f.size.width - 32, subH);
    [v addSubview:s];
    return v;
}

+ (void)applyGradientToBall:(UIView *)ball from:(UIColor *)a to:(UIColor *)b {
    // 复用同一层，只改颜色：删层/插层会让 CALayer 反复标脏，触发持续 layout。
    CAGradientLayer *g = nil;
    for (CALayer *l in [ball.layer.sublayers copy]) {
        if ([l isKindOfClass:[CAGradientLayer class]]) { g = (CAGradientLayer *)l; break; }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!g) {
        g = [CAGradientLayer layer];
        g.startPoint = CGPointMake(0.1, 0.0);
        g.endPoint = CGPointMake(0.9, 1.0);
        [ball.layer insertSublayer:g atIndex:0];
    }
    g.colors = @[(id)a.CGColor, (id)b.CGColor];
    if (!CGRectEqualToRect(g.frame, ball.bounds)) g.frame = ball.bounds;
    CGFloat r = ball.bounds.size.width / 2.0;
    if (g.cornerRadius != r) g.cornerRadius = r;
    [CATransaction commit];
}

@end
