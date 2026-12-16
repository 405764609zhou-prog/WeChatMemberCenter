#import "WXSalesSlipRenderer.h"
#import "WXOrderEngine.h"
#import "WXSalesOrderDraft.h"
#import "WXSalesSlipTemplates.h"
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
        if (res.pages.count) {
            NSMutableArray<NSData *> *encoded = [NSMutableArray arrayWithCapacity:res.pages.count];
            for (UIImage *pg in res.pages) {
                NSData *d = UIImagePNGRepresentation(pg);
                if (d) [encoded addObject:d];
            }
            res.pagePNGs = [encoded copy];
            res.pngData = encoded.firstObject;
        } else if (res.image) {
            res.pngData = UIImagePNGRepresentation(res.image);
            if (res.pngData) res.pagePNGs = @[res.pngData];
        }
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


static CGFloat WXSlipText(CGContextRef context, NSString *text, CGFloat x, CGFloat y, CGFloat width,
                         UIFont *font, UIColor *color, NSTextAlignment alignment) {
    if (!text.length || width <= 0) return 0;
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineBreakMode = NSLineBreakByCharWrapping;
    para.alignment = alignment;
    NSDictionary *attrs = @{NSFontAttributeName:font,NSForegroundColorAttributeName:color,NSParagraphStyleAttributeName:para};
    NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading;
    CGFloat height = ceil([text boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:options attributes:attrs context:nil].size.height) + 1;
    if (context) [text drawWithRect:CGRectMake(x,y,width,height) options:options attributes:attrs context:nil];
    return height;
}
static void WXSlipFill(CGContextRef c, CGRect rect, UIColor *color) {
    if (!c) return;
    CGContextSetFillColorWithColor(c,color.CGColor);
    CGContextFillRect(c,rect);
}
static void WXSlipBorder(CGContextRef c, CGRect rect, UIColor *color) {
    if (!c) return;
    CGContextSetStrokeColorWithColor(c,color.CGColor);
    CGContextSetLineWidth(c,0.55);
    CGContextStrokeRect(c,rect);
}
static UIColor *WXSlipContrast(UIColor *color) {
    CGFloat r=0,g=0,b=0,a=0;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (r*0.2126 + g*0.7152 + b*0.0722) > 0.60 ? UIColor.blackColor : UIColor.whiteColor;
}
static NSString *WXSlipLabel(NSDictionary *group, NSDictionary *visible) {
    return [visible[@"height"] boolValue] && [group[@"height"] length] ?
        [NSString stringWithFormat:@"%@ · %@米",group[@"product_name"],group[@"height"]] : group[@"product_name"];
}
static NSDictionary *WXSlipColors(NSDictionary *template) {
    NSMutableDictionary *mapped = [NSMutableDictionary dictionary];
    for (NSString *key in template[@"colors"]) mapped[key] = [WXSalesSlipTemplates color:template[@"colors"][key]];
    return mapped;
}
static CGFloat WXSlipTableLine(CGContextRef c, NSArray<NSString *> *values, NSArray<NSNumber *> *widths,
                                  CGFloat y, CGFloat padding, UIFont *font, UIColor *ink, UIColor *fill, UIColor *rule) {
    CGFloat row = 0;
    for (NSUInteger i=0;i<values.count;i++) row = MAX(row,WXSlipText(NULL,values[i],0,0,widths[i].doubleValue - 8,font,ink,NSTextAlignmentLeft));
    row += 2 * padding;
    CGFloat x = 16;
    for (NSUInteger i=0;i<values.count;i++) {
        CGFloat w = widths[i].doubleValue;
        CGRect cell = CGRectMake(x,y,w,row);
        WXSlipFill(c,cell,fill);
        WXSlipBorder(c,cell,rule);
        WXSlipText(c,values[i],x+4,y+padding,w-8,font,ink,i==0 ? NSTextAlignmentCenter : NSTextAlignmentLeft);
        x += w;
    }
    return row;
}

+ (CGFloat)drawOrder:(NSDictionary *)order customer:(NSString *)name level:(NSString *)level params:(NSDictionary *)params
    template:(NSDictionary *)design groups:(NSArray<NSDictionary *> *)groups context:(CGContextRef)c compact:(BOOL)compact
    pageIndex:(NSUInteger)pageIndex pageCount:(NSUInteger)pageCount groupStartNumber:(NSUInteger)groupStartNumber {
    const CGFloat x = 16, w = 343;
    BOOL isLastPage = (pageIndex + 1 >= pageCount);
    NSDictionary *colors = WXSlipColors(design), *visible = design[@"visibleFields"];
    UIColor *top = colors[@"header"], *table = colors[@"table"], *ink = colors[@"text"], *muted = colors[@"secondary"];
    UIColor *accent = colors[@"accent"], *stamp = colors[@"stamp"], *line = [UIColor colorWithWhite:0.81 alpha:1];
    UIColor *light = [top colorWithAlphaComponent:0.07];
    UIColor *white = UIColor.whiteColor;
    BOOL erp = [design[@"layoutStyle"] isEqual:@"erp_table"], brand = [design[@"layoutStyle"] isEqual:@"brand_card"];
    BOOL price = [params[@"show_unit_price"] boolValue], freight = [params[@"show_shipping_subsidy"] boolValue];
    BOOL details = [visible[@"segments"] boolValue], colorCodes = [visible[@"color"] boolValue], rolls = [visible[@"rolls"] boolValue];
    CGFloat fontScale = compact ? .85 : [design[@"scale"][@"font"] doubleValue];
    CGFloat gap = (compact ? 3 : 6) * [design[@"scale"][@"spacing"] doubleValue];
    UIFont *body = [UIFont systemFontOfSize:10 * fontScale];
    UIFont *small = [UIFont systemFontOfSize:9 * fontScale];
    UIFont *bold = [UIFont systemFontOfSize:12 * fontScale weight:UIFontWeightSemibold];
    UIFont *hero = [UIFont systemFontOfSize:17 * fontScale weight:UIFontWeightBold];
    NSString *company = [design[@"header"][@"title"] length] ? design[@"header"][@"title"] : params[@"company_name"];
    NSString *subtitle = [design[@"header"][@"subtitle"] length] ? design[@"header"][@"subtitle"] : @"销货确认单";
    NSString *status = [order[@"status"] isEqual:@"returned"] ? @"已退货" : @"";
    NSString *align = design[@"header"][@"alignment"];
    NSTextAlignment alignment = [align isEqual:@"center"] ? NSTextAlignmentCenter : ([align isEqual:@"right"] ? NSTextAlignmentRight : NSTextAlignmentLeft);
    CGFloat y = 16;
    CGFloat titleWidth = (erp && status.length) ? w - 84 : w;
    NSString *heading = company.length ? company : subtitle;
    CGFloat titleH = WXSlipText(NULL,heading,0,0,titleWidth,hero,ink,alignment);
    CGFloat subtitleH = company.length ? WXSlipText(NULL,subtitle,0,0,titleWidth,bold,ink,alignment) + 3 : 0;
    if (!erp) {
        WXSlipFill(c,CGRectMake(0,0,375,titleH+subtitleH+(status.length ? 52 : 34)),top);
        if (status.length) WXSlipText(c,status,x,y+titleH+subtitleH+4,w,small,WXSlipContrast(top),NSTextAlignmentRight);
    } else if (status.length) {
        WXSlipFill(c,CGRectMake(x+w-66,y,66,22),light);
        WXSlipText(c,status,x+w-66,y+4,66,bold,top,NSTextAlignmentCenter);
    }
    UIColor *headerInk = erp ? top : WXSlipContrast(top);
    WXSlipText(c,heading,x,y,titleWidth,hero,headerInk,alignment);
    if (subtitleH) WXSlipText(c,subtitle,x,y+titleH+3,titleWidth,bold,headerInk,alignment);
    y += titleH + subtitleH + (erp ? 12 : (status.length ? 36 : 22));
    WXSlipFill(c,CGRectMake(x,y,w,1.2),brand ? accent : top); y += 8;
    NSDateFormatter *date = [NSDateFormatter new];
    date.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"]; date.dateFormat = @"yyyy-MM-dd HH:mm";
    NSString *displayOrderNo = [WXOrderEngine displayOrderIDForOrder:order];
    NSString *orderNoMeta = pageCount > 1 ?
        [NSString stringWithFormat:@"单号：%@（第 %lu/%lu 页）", displayOrderNo, (unsigned long)(pageIndex + 1), (unsigned long)pageCount] :
        [NSString stringWithFormat:@"单号：%@", displayOrderNo];
    NSArray *meta = @[orderNoMeta,
        [NSString stringWithFormat:@"客户：%@%@",name ?: @"",level.length ? [NSString stringWithFormat:@"（%@）",level] : @""],
        [NSString stringWithFormat:@"日期：%@",[date stringFromDate:[NSDate dateWithTimeIntervalSince1970:[order[@"created_at"] doubleValue]/1000]]]];
    for (NSUInteger i=0;i<meta.count;i++)
        y += WXSlipText(c,meta[i],x,y,w,body,ink,erp && i==0 ? NSTextAlignmentRight : NSTextAlignmentLeft) + 3;
    y += gap;

    if (erp) {
        CGFloat indexW = 22, nameW = 74, qtyW = 56;
        CGFloat priceW = price ? 50 : 0, subtotalW = price ? 54 : 0;
        CGFloat detailW = w - indexW - nameW - qtyW - priceW - subtotalW;
        NSMutableArray *labels = [@[@"序号",@"品名 / 门幅"] mutableCopy];
        NSMutableArray *widths = [@[@(indexW),@(nameW)] mutableCopy];
        if (details || colorCodes) {
            [labels addObject:@"色号与细码明细"];
            [widths addObject:@(detailW)];
        } else {
            widths[1] = @(nameW + detailW);
        }
        [labels addObject:rolls ? @"匹数 / 米数" : @"米数"];
        [widths addObject:@(qtyW)];
        if (price) {
            [labels addObjectsFromArray:@[@"单价",@"小计"]];
            [widths addObjectsFromArray:@[@(priceW),@(subtotalW)]];
        }
        y += WXSlipTableLine(c,labels,widths,y,gap,bold,WXSlipContrast(table),table,line);
        NSUInteger number = groupStartNumber;
        for (NSDictionary *g in groups) {
            NSMutableArray *values = [@[[NSString stringWithFormat:@"%lu",(unsigned long)++number],WXSlipLabel(g,visible)] mutableCopy];
            if (details || colorCodes) {
                NSArray *words = colorCodes && details ? g[@"details"] : g[@"lengths"];
                if (!details) {
                    NSMutableOrderedSet *codes = [NSMutableOrderedSet orderedSet];
                    for (NSDictionary *item in g[@"items"]) {
                        NSString *code = item[@"color"] ?: item[@"spec"];
                        if (code.length) [codes addObject:code];
                    }
                    words = codes.array;
                }
                [values addObject:[words componentsJoinedByString:@" · "]];
            }
            [values addObject:[NSString stringWithFormat:@"%@%@米",rolls ? [NSString stringWithFormat:@"%@匹 / ",g[@"piece_count"]] : @"",g[@"quantity"]]];
            if (price) [values addObjectsFromArray:@[[WXOrderEngine yuan:g[@"unit_price"]],[WXOrderEngine yuan:g[@"subtotal"]]]];
            y += WXSlipTableLine(c,values,widths,y,gap,small,ink,white,line);
        }
    } else {
        for (NSDictionary *g in groups) {
            CGFloat first = y;
            NSString *title = WXSlipLabel(g,visible);
            NSString *amount = [NSString stringWithFormat:@"%@米%@%@",g[@"quantity"],
                rolls ? [NSString stringWithFormat:@" · %@匹",g[@"piece_count"]] : @"",
                price ? [NSString stringWithFormat:@" · %@",[WXOrderEngine yuan:g[@"subtotal"]]] : @""];
            CGFloat head = MAX(WXSlipText(NULL,title,0,0,w*0.56,bold,ink,NSTextAlignmentLeft),
                WXSlipText(NULL,amount,0,0,w*0.36,body,ink,NSTextAlignmentRight)) + 2*gap;
            WXSlipFill(c,CGRectMake(x,y,w,head),table);
            UIColor *headInk = WXSlipContrast(table);
            WXSlipText(c,title,x+7,y+gap,w*0.56,bold,headInk,NSTextAlignmentLeft);
            WXSlipText(c,amount,x+w*0.61,y+gap,w*0.36,body,headInk,NSTextAlignmentRight);
            y += head + gap;
            for (NSDictionary *item in g[@"items"]) {
                NSString *code = item[@"color"] ?: item[@"spec"];
                if (colorCodes && code.length) {
                    CGFloat h = WXSlipText(NULL,code,0,0,w-18,small,ink,NSTextAlignmentLeft);
                    WXSlipFill(c,CGRectMake(x+6,y,w-12,h+3),light);
                    y += WXSlipText(c,code,x+9,y+1,w-18,small,ink,NSTextAlignmentLeft) + 4;
                }
                if (!details) continue;
                NSUInteger columns = brand ? 5 : 4;
                NSArray *pieces = item[@"lengths"];
                CGFloat cell = (w-12)/columns;
                for (NSUInteger i=0;i<pieces.count;i+=columns) {
                    CGFloat h = ceil(small.lineHeight)+gap;
                    for (NSUInteger j=0;j<columns && i+j<pieces.count;j++) {
                        CGFloat xx=x+6+j*cell;
                        CGRect box=CGRectMake(xx,y,cell-(brand ? 3 : 0),h);
                        WXSlipFill(c,box,light);
                        if (!brand) WXSlipBorder(c,box,line);
                        WXSlipText(c,pieces[i+j],xx+2,y+1,cell-6,small,ink,NSTextAlignmentCenter);
                    }
                    y += h + (brand ? 2 : 0);
                }
                y += 2;
            }
            if (price) y += WXSlipText(c,[NSString stringWithFormat:@"单价 %@/米",[WXOrderEngine yuan:g[@"unit_price"]]],
                x+6,y,w-12,small,muted,NSTextAlignmentRight);
            y += gap;
            WXSlipBorder(c,CGRectMake(x,first,w,y-first),line);
            y += gap;
        }
    }
    y += gap;
    if (!isLastPage) {
        NSString *cont = [NSString stringWithFormat:@"本页共 %lu 组，明细续接下一页（第 %lu / %lu 页）",
            (unsigned long)groups.count, (unsigned long)(pageIndex + 1), (unsigned long)pageCount];
        y += WXSlipText(c, cont, x, y, w, small, muted, NSTextAlignmentRight) + gap;
        return ceil(y + 12);
    }
    NSMutableArray *totals = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"合计 %@ 米%@",order[@"total_meterage"] ?: @"0",
        rolls ? [NSString stringWithFormat:@" · %@匹",order[@"total_pieces"] ?: @"0"] : @""]];
    if (price) {
        NSString *deduction = freight ? order[@"shipping_subsidy"] : @"0.00";
        NSString *payable = order[@"payable_amount"] ?: order[@"goods_amount"] ?: @"0.00";
        [totals addObject:[@"货款合计 " stringByAppendingString:[WXOrderEngine yuan:order[@"goods_amount"]]]];
        if ([WXOrderEngine centsFromDecimalString:deduction ?: @""] > 0)
            [totals addObject:[@"运费抵扣 −" stringByAppendingString:[WXOrderEngine yuan:deduction]]];
        [totals addObject:[@"实付金额 " stringByAppendingString:[WXOrderEngine yuan:payable]]];
        if ([params[@"show_rmb_uppercase"] boolValue])
            [totals addObject:[@"人民币大写 " stringByAppendingString:[WXOrderEngine rmbUppercaseFromDecimalString:payable ?: @"0"]]];
    }
    if ([params[@"show_points"] boolValue]) [totals addObject:[NSString stringWithFormat:@"赠送积分 %@ 分",order[@"points_awarded"] ?: @0]];
    CGFloat totalHeight = 2*gap;
    for (NSString *total in totals) totalHeight += WXSlipText(NULL,total,0,0,w-16,bold,ink,NSTextAlignmentRight)+2;
    UIColor *sumBackground = erp || brand ? light : top;
    UIColor *sumInk = erp || brand ? ink : WXSlipContrast(top);
    WXSlipFill(c,CGRectMake(x,y,w,totalHeight),sumBackground); y += gap;
    for (NSString *total in totals) y += WXSlipText(c,total,x+8,y,w-16,bold,sumInk,NSTextAlignmentRight)+2;
    y += 2*gap;
    if ([order[@"remark"] length]) y += WXSlipText(c,[@"备注：" stringByAppendingString:order[@"remark"]],x,y,w,body,ink,NSTextAlignmentLeft) + gap;
    NSString *terms = [design[@"footer"][@"terms"] length] ? design[@"footer"][@"terms"] : params[@"footer_notice"];
    BOOL showStamp = [visible[@"stamp"] boolValue];
    CGFloat stampTop = y;
    y += WXSlipText(c,terms,x,y,w-(showStamp ? 80 : 0),small,muted,NSTextAlignmentLeft) + gap;
    if (c && showStamp) [self drawCircularStampInContext:c center:CGPointMake(x+w-33,stampTop+31) radius:30
        company:company stampText:params[@"stamp_text"] color:stamp];
    if (showStamp) y = MAX(y,stampTop+64);
    NSArray *signatures = design[@"footer"][@"signatures"];
    if (signatures.count) {
        CGFloat sw=w/signatures.count;
        for (NSUInteger i=0;i<signatures.count;i++)
            WXSlipText(c,[NSString stringWithFormat:@"%@ ________",signatures[i]],x+i*sw,y,sw,small,ink,NSTextAlignmentLeft);
        y += small.lineHeight+4;
    }
    return ceil(y+16);
}

+ (UIImage *)renderPageForOrder:(NSDictionary *)order customer:(NSString *)customerName level:(NSString *)levelName
                         params:(NSDictionary *)effective template:(NSDictionary *)design
                         groups:(NSArray<NSDictionary *> *)groups compact:(BOOL)compact scale:(CGFloat)scale
                      pageIndex:(NSUInteger)pageIndex pageCount:(NSUInteger)pageCount
               groupStartNumber:(NSUInteger)groupStartNumber outHeight:(CGFloat *)outHeight {
    CGFloat height = [self drawOrder:order customer:customerName level:levelName params:effective
        template:design groups:groups context:NULL compact:compact
        pageIndex:pageIndex pageCount:pageCount groupStartNumber:groupStartNumber];
    if (outHeight) *outHeight = height;
    if (height <= 0 || height * scale > 7500) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = YES;
    format.scale = scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(375,height) format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        WXSlipFill(ctx.CGContext,CGRectMake(0,0,375,height),UIColor.whiteColor);
        [self drawOrder:order customer:customerName level:levelName params:effective
            template:design groups:groups context:ctx.CGContext compact:compact
            pageIndex:pageIndex pageCount:pageCount groupStartNumber:groupStartNumber];
    }];
}

+ (WXSalesSlipRenderResult *)renderSyncForOrder:(NSDictionary *)order customerName:(NSString *)customerName
                                  customerLevel:(NSString *)levelName params:(NSDictionary *)params {
    WXSalesSlipRenderResult *result = [WXSalesSlipRenderResult new];
    NSDictionary *design = params[@"layout_template"] ?: [WXSalesSlipTemplates activeWithParameters:params];
    BOOL isBuiltIn = [@[@"erp", @"brand", @"mill"] containsObject:design[@"id"] ?: @""];
    if (isBuiltIn && [params[@"stamp_color"] isEqual:@"wechat_green"]) {
        NSMutableDictionary *configured = [design mutableCopy];
        NSMutableDictionary *colors = [design[@"colors"] mutableCopy];
        colors[@"stamp"] = @"#07C160";
        configured[@"colors"] = colors;
        design = configured;
    }
    NSDictionary *effective = [WXSalesSlipTemplates renderParameters:params template:design hidePrices:NO];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:order[@"items_json"] ?: @[]];
    result.drawnColumns = [effective[@"show_unit_price"] boolValue] ?
        @[@"product_spec",@"lengths",@"pieces",@"meterage",@"unit_price",@"subtotal"] :
        @[@"product_spec",@"lengths",@"pieces",@"meterage"];
    result.stampHex = design[@"colors"][@"stamp"];
    if (!groups.count) {
        result.clipOverflowCount = 1;
        return result;
    }
    CGFloat height = [self drawOrder:order customer:customerName level:levelName params:effective
        template:design groups:groups context:NULL compact:NO pageIndex:0 pageCount:1 groupStartNumber:0];
    BOOL compact = height > 2500;
    if (compact) height = [self drawOrder:order customer:customerName level:levelName params:effective
        template:design groups:groups context:NULL compact:YES pageIndex:0 pageCount:1 groupStartNumber:0];
    CGFloat scale = height <= 2500 ? 3 : 2;
    if (height > 0 && height * scale <= 7500) {
        UIImage *render = [self renderPageForOrder:order customer:customerName level:levelName params:effective
            template:design groups:groups compact:compact scale:scale pageIndex:0 pageCount:1 groupStartNumber:0 outHeight:NULL];
        if (render) {
            result.image = render;
            result.pages = @[render];
            result.pixelWidth = CGImageGetWidth(render.CGImage);
            result.pixelHeight = CGImageGetHeight(render.CGImage);
            return result;
        }
    }
    // 超长单自动分页（每页严格 <= 7500px @2x，保障大单清晰且永不阻断落单）
    NSMutableArray<NSArray<NSDictionary *> *> *chunks = [NSMutableArray array];
    NSUInteger cursor = 0;
    while (cursor < groups.count) {
        NSUInteger end = cursor + 1;
        while (end < groups.count) {
            NSArray *candidate = [groups subarrayWithRange:NSMakeRange(cursor, end - cursor + 1)];
            BOOL candidateLast = (end + 1 == groups.count);
            CGFloat h = [self drawOrder:order customer:customerName level:levelName params:effective
                template:design groups:candidate context:NULL compact:YES
                pageIndex:chunks.count pageCount:(candidateLast ? chunks.count + 1 : chunks.count + 2)
                groupStartNumber:cursor];
            if (h * 2.0 > 7500.0) break;
            end++;
        }
        [chunks addObject:[groups subarrayWithRange:NSMakeRange(cursor, end - cursor)]];
        cursor = end;
    }
    NSMutableArray<UIImage *> *renderedPages = [NSMutableArray arrayWithCapacity:chunks.count];
    NSUInteger startNum = 0;
    for (NSUInteger p = 0; p < chunks.count; p++) {
        NSArray<NSDictionary *> *chunk = chunks[p];
        CGFloat pageH = 0;
        UIImage *img = [self renderPageForOrder:order customer:customerName level:levelName params:effective
            template:design groups:chunk compact:YES scale:2.0 pageIndex:p pageCount:chunks.count
            groupStartNumber:startNum outHeight:&pageH];
        if (!img) {
            result.clipOverflowCount = 1;
            return result;
        }
        [renderedPages addObject:img];
        startNum += chunk.count;
    }
    result.pages = [renderedPages copy];
    result.image = renderedPages.firstObject;
    result.pixelWidth = CGImageGetWidth(result.image.CGImage);
    result.pixelHeight = CGImageGetHeight(result.image.CGImage);
    return result;
}
@end
