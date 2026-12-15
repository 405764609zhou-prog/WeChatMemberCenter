#import "WXSalesSlipRenderer.h"
#import "WXOrderEngine.h"
#import <math.h>

@implementation WXSalesSlipRenderResult
@end

@implementation WXSalesSlipRenderer

+ (void)renderAsyncForOrder:(NSDictionary *)order
               customerName:(NSString *)customerName
              customerLevel:(NSString *)levelName
                     params:(NSDictionary *)params
                 completion:(void (^)(WXSalesSlipRenderResult *))completion {
    static dispatch_queue_t renderQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ renderQueue = dispatch_queue_create("local.wxmember.sales-slip", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(renderQueue, ^{
        WXSalesSlipRenderResult *res = [self renderSyncForOrder:order customerName:customerName customerLevel:levelName params:params];
        if (res.image) res.pngData = UIImagePNGRepresentation(res.image);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(res);
        });
    });
}

+ (void)drawCircularStampInContext:(CGContextRef)ctx
                            center:(CGPoint)c
                            radius:(CGFloat)r
                           company:(NSString *)company
                         stampText:(NSString *)stampText
                             color:(UIColor *)color {
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, 0.72);
    CGContextSetStrokeColorWithColor(ctx, color.CGColor);
    CGContextSetFillColorWithColor(ctx, color.CGColor);

    // 外粗圈 + 内细圈
    CGContextSetLineWidth(ctx, 2.0);
    CGContextAddArc(ctx, c.x, c.y, r, 0, M_PI * 2.0, 0);
    CGContextStrokePath(ctx);
    CGContextSetLineWidth(ctx, 0.75);
    CGContextAddArc(ctx, c.x, c.y, r - 3.0, 0, M_PI * 2.0, 0);
    CGContextStrokePath(ctx);

    // 中心五角星
    CGFloat sr = r * 0.22;
    CGMutablePathRef star = CGPathCreateMutable();
    for (int i = 0; i < 10; i++) {
        CGFloat rad = (i % 2 == 0) ? sr : sr * 0.42;
        CGFloat ang = -M_PI_2 + i * (M_PI / 5.0);
        CGPoint p = CGPointMake(c.x + rad * cos(ang), c.y + rad * sin(ang));
        if (i == 0) CGPathMoveToPoint(star, NULL, p.x, p.y);
        else CGPathAddLineToPoint(star, NULL, p.x, p.y);
    }
    CGPathCloseSubpath(star);
    CGContextAddPath(ctx, star);
    CGContextFillPath(ctx);
    CGPathRelease(star);

    // 环绕公司全称
    NSString *title = company.length ? company : @"销货确认单";
    NSUInteger n = MIN(title.length, (NSUInteger)16);
    UIFont *ringFont = [UIFont systemFontOfSize:7.5 weight:UIFontWeightSemibold];
    NSDictionary *ringAttrs = @{NSFontAttributeName: ringFont, NSForegroundColorAttributeName: color};
    CGFloat startAng = -M_PI * 0.82;
    CGFloat step = n > 1 ? (M_PI * 0.64) / (CGFloat)(n - 1) : 0;
    for (NSUInteger i = 0; i < n; i++) {
        NSString *ch = [title substringWithRange:NSMakeRange(i, 1)];
        CGFloat ang = startAng + i * step;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, c.x + (r - 9.0) * cos(ang), c.y + (r - 9.0) * sin(ang));
        CGContextRotateCTM(ctx, ang + M_PI_2);
        CGSize sz = [ch sizeWithAttributes:ringAttrs];
        [ch drawAtPoint:CGPointMake(-sz.width / 2.0, -sz.height / 2.0) withAttributes:ringAttrs];
        CGContextRestoreGState(ctx);
    }

    // 底部印章文字（业务专用章）
    UIFont *subFont = [UIFont systemFontOfSize:7.2 weight:UIFontWeightSemibold];
    NSDictionary *subAttrs = @{NSFontAttributeName: subFont, NSForegroundColorAttributeName: color};
    NSString *st = stampText.length ? stampText : @"业务专用章";
    CGSize stSz = [st sizeWithAttributes:subAttrs];
    [st drawAtPoint:CGPointMake(c.x - stSz.width / 2.0, c.y + r * 0.42 - stSz.height / 2.0) withAttributes:subAttrs];

    CGContextRestoreGState(ctx);
}

+ (WXSalesSlipRenderResult *)renderSyncForOrder:(NSDictionary *)order
                                   customerName:(NSString *)customerName
                                  customerLevel:(NSString *)levelName
                                         params:(NSDictionary *)params {
    const CGFloat W = 375.0; // 逻辑宽度固定 375pt，@3x 输出 1125px
    const CGFloat pad = 16.0;
    const CGFloat innerW = W - pad * 2.0;

    BOOL showPrice   = params[@"show_unit_price"] ? [params[@"show_unit_price"] boolValue] : YES;
    BOOL showSubsidy = params[@"show_shipping_subsidy"] ? [params[@"show_shipping_subsidy"] boolValue] : YES;
    BOOL showPoints  = params[@"show_points"] ? [params[@"show_points"] boolValue] : YES;
    BOOL showUpper   = params[@"show_rmb_uppercase"] ? [params[@"show_rmb_uppercase"] boolValue] : YES;

    BOOL isGreenStamp = [params[@"stamp_color"] isEqualToString:@"wechat_green"];
    NSString *stampHex = isGreenStamp ? @"#07C160" : @"#C8232C";
    UIColor *stampColor = isGreenStamp
        ? [UIColor colorWithRed:7/255.0 green:193/255.0 blue:96/255.0 alpha:1.0]
        : [UIColor colorWithRed:200/255.0 green:35/255.0 blue:44/255.0 alpha:1.0];
    UIColor *inkDark  = [UIColor colorWithWhite:0.10 alpha:1.0];
    UIColor *inkMuted = [UIColor colorWithWhite:0.42 alpha:1.0];
    UIColor *lineCol  = [UIColor colorWithWhite:0.80 alpha:1.0];
    UIColor *wxGreen  = [UIColor colorWithRed:7/255.0 green:193/255.0 blue:96/255.0 alpha:1.0];

    NSArray<NSDictionary *> *items = order[@"items_json"] ?: @[];
    NSArray<NSString *> *drawnColumns = showPrice
        ? @[@"index", @"product_spec", @"lengths", @"pieces", @"meterage", @"unit_price", @"subtotal"]
        : @[@"index", @"product_spec", @"lengths", @"pieces", @"meterage"];

    // 预计算每行动态高度（防止长品名或超长多段细码截断）
    UIFont *cellFont = [UIFont systemFontOfSize:9.5 weight:UIFontWeightRegular];
    UIFont *monoFont = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightRegular];
    UIFont *monoBold = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightSemibold];

    struct { CGFloat widths[7]; } columns;
    if (showPrice) {
        columns.widths[0]=20; columns.widths[1]=78; columns.widths[2]=72; columns.widths[3]=24; columns.widths[4]=44; columns.widths[5]=46; columns.widths[6]=innerW-284;
    } else {
        columns.widths[0]=24; columns.widths[1]=118; columns.widths[2]=105; columns.widths[3]=36; columns.widths[4]=innerW-283; columns.widths[5]=0; columns.widths[6]=0;
    }

    NSMutableArray<NSNumber *> *rowHeights = [NSMutableArray arrayWithCapacity:items.count];
    CGFloat rowsTotalH = 0;
    for (NSDictionary *it in items) {
        NSString *pTitle = [it[@"spec"] length]
            ? [NSString stringWithFormat:@"%@\n%@", it[@"product_name"], it[@"spec"]]
            : (it[@"product_name"] ?: @"");
        NSString *segStr = [(it[@"lengths"] ?: @[]) componentsJoinedByString:@" + "];
        CGRect r1 = [pTitle boundingRectWithSize:CGSizeMake(columns.widths[1] - 6, 400)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{NSFontAttributeName: cellFont} context:nil];
        CGRect r2 = [segStr boundingRectWithSize:CGSizeMake(columns.widths[2] - 6, 400)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{NSFontAttributeName: monoFont} context:nil];
        CGFloat h = MAX(28.0, MAX(ceil(r1.size.height), ceil(r2.size.height)) + 10.0);
        [rowHeights addObject:@(h)];
        rowsTotalH += h;
    }

    CGFloat headerH  = 78.0;
    NSString *customerLine = levelName.length ? [NSString stringWithFormat:@"客户：%@（%@）", customerName, levelName]
        : [NSString stringWithFormat:@"客户：%@", customerName ?: @""];
    NSString *orderNumberLine = [NSString stringWithFormat:@"NO. %@", order[@"order_id"] ?: @""];
    NSMutableParagraphStyle *orderNumberStyle = [NSMutableParagraphStyle new];
    orderNumberStyle.lineBreakMode = NSLineBreakByCharWrapping;
    NSString *remarkLine = [NSString stringWithFormat:@"备注：%@", [order[@"remark"] length] ? order[@"remark"] : @"无"];
    NSString *terms = [params[@"footer_notice"] length] ? params[@"footer_notice"]
        : @"本单仅作销货明细核对，实际长度以裁剪码单为准；回复确认后即安排发货并计入会员积分。";
    NSDictionary *metaAttrs = @{NSFontAttributeName:[UIFont systemFontOfSize:10], NSForegroundColorAttributeName:inkDark};
    NSStringDrawingOptions drawing = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading;
    NSDictionary *orderNumberAttrs = @{NSFontAttributeName:monoFont, NSForegroundColorAttributeName:inkDark,
        NSParagraphStyleAttributeName:orderNumberStyle};
    CGFloat orderNumberHeight = ceil([orderNumberLine boundingRectWithSize:CGSizeMake(innerW, CGFLOAT_MAX)
        options:drawing attributes:orderNumberAttrs context:nil].size.height) + 4;
    CGFloat customerH = ceil([customerLine boundingRectWithSize:CGSizeMake(innerW, CGFLOAT_MAX) options:drawing attributes:metaAttrs context:nil].size.height) + 4;
    CGFloat remarkH = ceil([remarkLine boundingRectWithSize:CGSizeMake(innerW, CGFLOAT_MAX) options:drawing attributes:metaAttrs context:nil].size.height) + 4;
    NSDictionary *termsAttrs = @{NSFontAttributeName:[UIFont systemFontOfSize:8.5], NSForegroundColorAttributeName:inkMuted};
    CGFloat termsHeight = ceil([terms boundingRectWithSize:CGSizeMake(innerW - 86, CGFLOAT_MAX) options:drawing attributes:termsAttrs context:nil].size.height) + 4;
    CGFloat metaH = customerH + orderNumberHeight + remarkH + 25;
    CGFloat tblHeadH = 24.0;
    CGFloat sumH     = 26.0 + (showPrice ? 20.0 : 0) + (showUpper && showPrice ? 18.0 : 0)
                     + (showSubsidy ? 18.0 : 0) + (showPoints ? 18.0 : 0);
    CGFloat footerH = MAX(96, termsHeight + 48);
    CGFloat totalH   = pad + headerH + metaH + tblHeadH + rowsTotalH + sumH + footerH + pad;

    if (totalH > 2400) {
        WXSalesSlipRenderResult *overflow = [WXSalesSlipRenderResult new];
        overflow.clipOverflowCount = 1;
        return overflow;
    }
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 3.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(W, totalH) format:fmt];

    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *rctx) {
        CGContextRef ctx = rctx.CGContext;
        [[UIColor whiteColor] setFill];
        CGContextFillRect(ctx, CGRectMake(0, 0, W, totalH));

        // 顶部 3pt 微信绿细线点缀
        [wxGreen setFill];
        CGContextFillRect(ctx, CGRectMake(0, 0, W, 3.0));

        CGFloat y = pad + 4.0;
        // 1. 居中公文抬头
        NSMutableParagraphStyle *centerPS = [NSMutableParagraphStyle new];
        centerPS.alignment = NSTextAlignmentCenter;
        NSString *comp = [params[@"company_name"] length] ? params[@"company_name"] : @"销货确认单";
        UIFont *companyFont = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        CGFloat companyWidth = [comp sizeWithAttributes:@{NSFontAttributeName:companyFont}].width;
        if (companyWidth > innerW) companyFont = [companyFont fontWithSize:companyFont.pointSize * innerW / companyWidth];
        [comp drawInRect:CGRectMake(pad, y, innerW, 22)
          withAttributes:@{NSFontAttributeName:companyFont, NSForegroundColorAttributeName:inkDark,
                           NSParagraphStyleAttributeName:centerPS}];
        y += 24;
        NSString *sub = [params[@"company_name"] length] ? @"销 货 确 认 单" : @"";
        [sub drawInRect:CGRectMake(pad, y, innerW, 18)
         withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold],
                          NSForegroundColorAttributeName: inkDark, NSParagraphStyleAttributeName: centerPS}];
        y += 20;

        // 状态标签（右上角）
        NSString *statusLabel = [order[@"status"] isEqual:@"pending"] ? @"待客户确认" :
            ([order[@"status"] isEqual:@"returned"] ? @"已退货" : ([order[@"revision"] integerValue] > 2 ? @"已修订确认" : @"已确认成单"));
        NSMutableParagraphStyle *rightPS = [NSMutableParagraphStyle new];
        rightPS.alignment = NSTextAlignmentRight;
        [statusLabel drawInRect:CGRectMake(W - pad - 80, pad + 6, 80, 14)
                 withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold],
                                  NSForegroundColorAttributeName: wxGreen, NSParagraphStyleAttributeName: rightPS}];

        // 经典双横线（上粗下细）
        [inkDark setFill];
        CGContextFillRect(ctx, CGRectMake(pad, y, innerW, 1.5));
        CGContextFillRect(ctx, CGRectMake(pad, y + 3.0, innerW, 0.5));
        y += 12.0;

        // 2. 基础信息两列
        NSDateFormatter *df = [NSDateFormatter new];
        df.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        df.dateFormat = @"yyyy-MM-dd HH:mm";
        NSDate *ct = [NSDate dateWithTimeIntervalSince1970:[order[@"created_at"] doubleValue] / 1000.0];
        [customerLine drawWithRect:CGRectMake(pad,y,innerW,customerH) options:drawing attributes:metaAttrs context:nil];
        y += customerH;
        [orderNumberLine drawWithRect:CGRectMake(pad,y,innerW,orderNumberHeight)
            options:drawing attributes:orderNumberAttrs context:nil];
        y += orderNumberHeight;
        [[NSString stringWithFormat:@"日期：%@", [df stringFromDate:ct]]
            drawInRect:CGRectMake(pad,y,innerW,16) withAttributes:metaAttrs];
        y += 17;
        [remarkLine drawWithRect:CGRectMake(pad,y,innerW,remarkH) options:drawing attributes:metaAttrs context:nil];
        y += remarkH + 8;

        // 3. 极细全边框表格
        CGFloat tblTop = y;
        [[UIColor colorWithWhite:0.96 alpha:1.0] setFill];
        CGContextFillRect(ctx, CGRectMake(pad, y, innerW, tblHeadH));

        NSArray *headers = showPrice ? @[@"#", @"品名/规格", @"细码(米)", @"匹", @"总米数", @"单价", @"金额"]
                                     : @[@"#", @"品名/规格", @"细码(米)", @"匹", @"总米数"];
        CGFloat cx = pad;
        for (NSUInteger c = 0; c < headers.count; c++) {
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.alignment = (c >= 3) ? NSTextAlignmentRight : (c == 0 ? NSTextAlignmentCenter : NSTextAlignmentLeft);
            [headers[c] drawInRect:CGRectMake(cx + 3, y + 6, columns.widths[c] - 6, 14)
                    withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold],
                                     NSForegroundColorAttributeName: inkDark, NSParagraphStyleAttributeName: ps}];
            cx += columns.widths[c];
        }
        y += tblHeadH;

        for (NSUInteger i = 0; i < items.count; i++) {
            NSDictionary *it = items[i];
            CGFloat rh = rowHeights[i].doubleValue;
            NSString *pTitle = [it[@"spec"] length]
                ? [NSString stringWithFormat:@"%@\n%@", it[@"product_name"], it[@"spec"]]
                : (it[@"product_name"] ?: @"");
            NSString *segStr = [(it[@"lengths"] ?: @[]) componentsJoinedByString:@" + "];
            NSArray *vals = showPrice
                ? @[[NSString stringWithFormat:@"%lu", (unsigned long)(i + 1)], pTitle, segStr,
                    [NSString stringWithFormat:@"%@", it[@"piece_count"]], it[@"quantity"], it[@"unit_price"], it[@"subtotal"]]
                : @[[NSString stringWithFormat:@"%lu", (unsigned long)(i + 1)], pTitle, segStr,
                    [NSString stringWithFormat:@"%@", it[@"piece_count"]], it[@"quantity"]];
            cx = pad;
            for (NSUInteger c = 0; c < vals.count; c++) {
                NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
                ps.alignment = (c >= 3) ? NSTextAlignmentRight : (c == 0 ? NSTextAlignmentCenter : NSTextAlignmentLeft);
                UIFont *f = (c >= 2) ? monoFont : cellFont;
                if (c >= 3) {
                    CGFloat width = [vals[c] sizeWithAttributes:@{NSFontAttributeName:f}].width;
                    if (width > columns.widths[c] - 6) f = [f fontWithSize:f.pointSize * (columns.widths[c] - 6) / width];
                }
                [vals[c] drawWithRect:CGRectMake(cx + 3, y + 5, columns.widths[c] - 6, rh - 8) options:drawing
                    attributes:@{NSFontAttributeName:f, NSForegroundColorAttributeName:inkDark, NSParagraphStyleAttributeName:ps} context:nil];
                cx += columns.widths[c];
            }
            // 行分割线
            [lineCol setStroke];
            CGContextSetLineWidth(ctx, 0.5);
            CGContextMoveToPoint(ctx, pad, y + rh);
            CGContextAddLineToPoint(ctx, pad + innerW, y + rh);
            CGContextStrokePath(ctx);
            y += rh;
        }

        // 表格外框与列竖线
        [lineCol setStroke];
        CGContextSetLineWidth(ctx, 0.75);
        CGContextStrokeRect(ctx, CGRectMake(pad, tblTop, innerW, y - tblTop));
        cx = pad;
        for (NSUInteger c = 0; c < headers.count - 1; c++) {
            cx += columns.widths[c];
            CGContextSetLineWidth(ctx, 0.5);
            CGContextMoveToPoint(ctx, cx, tblTop);
            CGContextAddLineToPoint(ctx, cx, y);
            CGContextStrokePath(ctx);
        }

        // 4. 一体封口合计区
        y += 8.0;
        NSString *sumLine = showPrice
            ? [NSString stringWithFormat:@"合计：%@ 匹｜总米数：%@ 米｜货款：¥%@",
               order[@"total_pieces"], order[@"total_meterage"], order[@"goods_amount"]]
            : [NSString stringWithFormat:@"合计：%@ 匹｜总米数：%@ 米",
               order[@"total_pieces"], order[@"total_meterage"]];
        [sumLine drawInRect:CGRectMake(pad, y, innerW, 18)
             withAttributes:@{NSFontAttributeName: monoBold, NSForegroundColorAttributeName: inkDark, NSParagraphStyleAttributeName: rightPS}];
        y += 18.0;

        if (showPrice && showSubsidy && [WXOrderEngine centsFromDecimalString:order[@"shipping_subsidy"]] > 0) {
            [[NSString stringWithFormat:@"运费抵扣：-¥%@", order[@"shipping_subsidy"]]
                drawInRect:CGRectMake(pad, y, innerW, 16)
            withAttributes:@{NSFontAttributeName: monoFont, NSForegroundColorAttributeName: wxGreen, NSParagraphStyleAttributeName: rightPS}];
            y += 17.0;
        }
        if (showPrice) {
            [[NSString stringWithFormat:@"实付金额：¥%@", order[@"payable_amount"]]
                drawInRect:CGRectMake(pad, y, innerW, 18)
            withAttributes:@{NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightBold],
                             NSForegroundColorAttributeName: inkDark, NSParagraphStyleAttributeName: rightPS}];
            y += 19.0;
            if (showUpper) {
                [[NSString stringWithFormat:@"大写：%@", [WXOrderEngine rmbUppercaseFromDecimalString:order[@"payable_amount"]]]
                    drawInRect:CGRectMake(pad, y, innerW, 16)
                withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.5], NSForegroundColorAttributeName: inkMuted, NSParagraphStyleAttributeName: rightPS}];
                y += 17.0;
            }
        }
        if (showPoints) {
            [[NSString stringWithFormat:@"成单预计赠送积分：%@ 分", order[@"points_awarded"]]
                drawInRect:CGRectMake(pad, y, innerW, 16)
            withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium],
                             NSForegroundColorAttributeName: wxGreen, NSParagraphStyleAttributeName: rightPS}];
            y += 18.0;
        }

        // 5. 底部条款与矢量圆形业务章
        y += 10.0;
        [terms drawWithRect:CGRectMake(pad,y,innerW - 86,termsHeight) options:drawing attributes:termsAttrs context:nil];
        [[NSString stringWithFormat:@"制单人：%@     客户确认：____________", order[@"created_by"] ?: @"客服"]
            drawInRect:CGRectMake(pad, y + MAX(44,termsHeight + 5), innerW - 86, 16)
        withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.5], NSForegroundColorAttributeName: inkDark}];

        [self drawCircularStampInContext:ctx
                                  center:CGPointMake(W - pad - 38, y + 32)
                                  radius:34.0
                                 company:comp
                               stampText:params[@"stamp_text"]
                                   color:stampColor];
    }];

    WXSalesSlipRenderResult *res = [WXSalesSlipRenderResult new];
    res.image = img;
    res.pixelWidth = (NSInteger)CGImageGetWidth(img.CGImage);
    res.pixelHeight = (NSInteger)CGImageGetHeight(img.CGImage);
    res.drawnColumns = drawnColumns;
    res.stampHex = stampHex;
    return res;
}

@end
