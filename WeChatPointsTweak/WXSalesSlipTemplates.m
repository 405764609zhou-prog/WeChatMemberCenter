#import "WXSalesSlipTemplates.h"
#import "WXOrderStore.h"
#import <math.h>

static NSString * const WXERPTemplateID = @"erp";

static BOOL WXSlipContainsOnlyKeys(id value, NSArray *keys) {
    return [value isKindOfClass:NSDictionary.class] &&
        [[NSSet setWithArray:[value allKeys]] isSubsetOfSet:[NSSet setWithArray:keys]];
}
static BOOL WXSlipText(id value, NSUInteger max) { return [value isKindOfClass:NSString.class] && [value length] <= max; }

@implementation WXSalesSlipTemplates
+ (NSArray<NSDictionary *> *)builtIns {
    NSArray *designs = @[
        @[@"erp",@"集团ERP商务标准单",@"erp_table",@"#1E3A5F",@"#1E3A5F",@"#325B83",@"#AB2027",@[@"制单",@"复核",@"客户签收"]],
        @[@"brand",@"高端软装品牌对账单",@"brand_card",@"#1F3A33",@"#E8EFEA",@"#9C773A",@"#285543",@[@"制单",@"复核",@"客户签收"]],
        @[@"mill",@"大厂专业多匹细码汇总表",@"mill_matrix",@"#2C3137",@"#2C3137",@"#323A43",@"#AB2027",@[@"质检",@"配货",@"客户核对"]]
    ];
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *d in designs) {
        [out addObject:@{@"id":d[0],@"name":d[1],@"layoutStyle":d[2],
            @"colors":@{@"header":d[3],@"table":d[4],@"text":@"#202624",@"secondary":@"#4D5753",@"accent":d[5],@"stamp":d[6]},
            @"header":@{@"title":@"",@"subtitle":@"",@"alignment":@"left"},
            @"footer":@{@"terms":@"",@"signatures":d[7]},
            @"visibleFields":@{@"category":@YES,@"height":@YES,@"color":@YES,@"segments":@YES,@"rolls":@YES,
                @"unitPrice":@YES,@"uppercase":@YES,@"freight":@YES,@"points":@YES,@"stamp":@YES},
            @"scale":@{@"font":@1,@"spacing":@1}}];
    }
    return out;
}
+ (NSDictionary *)parseJSON:(NSString *)text error:(NSError **)error {
    NSString *problem = nil;
    id json = nil;
    if (WXSlipText(text,24000)) json = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
        options:0 error:error];
    if (![json isKindOfClass:NSDictionary.class]) problem = @"模板必须是有效的 JSON 对象，最多 24000 字。";
    NSDictionary *data = problem ? @{} : json;
    NSRegularExpression *idPattern = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9_-]{1,40}$" options:0 error:nil];
    if (!problem && (!WXSlipContainsOnlyKeys(data,@[@"id",@"name",@"layoutStyle",@"colors",@"header",@"footer",@"visibleFields",@"scale"]) ||
        !WXSlipText(data[@"id"],40) || [idPattern numberOfMatchesInString:data[@"id"] options:0 range:NSMakeRange(0,[data[@"id"] length])] != 1 ||
        !WXSlipText(data[@"name"],32) || ![data[@"name"] length] ||
        ![@[@"erp_table",@"brand_card",@"mill_matrix"] containsObject:data[@"layoutStyle"] ?: @0]))
        problem = @"请检查模板 ID、名称、布局类型及未知字段。";
    if (!problem) {
        NSDictionary *colors = data[@"colors"];
        if (colors && !WXSlipContainsOnlyKeys(colors,@[@"header",@"table",@"text",@"secondary",@"accent",@"stamp"]))
            problem = @"colors 包含未知颜色字段。";
        if (!problem) for (NSString *key in colors) {
            if (!WXSlipText(colors[key],7) ||
                [colors[key] rangeOfString:@"^#[0-9A-Fa-f]{6}$" options:NSRegularExpressionSearch].location == NSNotFound) {
                problem = [NSString stringWithFormat:@"colors.%@ 必须使用 #RRGGBB。",key]; break;
            }
        }
    }
    if (!problem) {
        NSDictionary *header = data[@"header"], *footer = data[@"footer"];
        if ((header && !WXSlipContainsOnlyKeys(header,@[@"title",@"subtitle",@"alignment"])) ||
            (footer && !WXSlipContainsOnlyKeys(footer,@[@"terms",@"signatures"]))) problem = @"请检查 header 与 footer 的字段。";
        if (!problem && ((header[@"title"] && !WXSlipText(header[@"title"],60)) ||
            (header[@"subtitle"] && !WXSlipText(header[@"subtitle"],60)) ||
            (header[@"alignment"] && ![@[@"left",@"center",@"right"] containsObject:header[@"alignment"]]) ||
            (footer[@"terms"] && !WXSlipText(footer[@"terms"],160)))) problem = @"请检查抬头、对齐或条款长度。";
        if (!problem && footer[@"signatures"]) {
            NSArray *signs = footer[@"signatures"];
            if (![signs isKindOfClass:NSArray.class] || signs.count > 3) problem = @"签字栏最多三项。";
            else for (id sign in signs) if (!WXSlipText(sign,12)) { problem = @"签字栏每项最多 12 字。"; break; }
        }
    }
    if (!problem) {
        NSDictionary *visible = data[@"visibleFields"], *scale = data[@"scale"];
        if ((visible && !WXSlipContainsOnlyKeys(visible,@[@"category",@"height",@"color",@"segments",@"rolls",@"unitPrice",@"uppercase",@"freight",@"points",@"stamp"])) ||
            (scale && !WXSlipContainsOnlyKeys(scale,@[@"font",@"spacing"]))) problem = @"请检查 visibleFields 或 scale 字段。";
        if (!problem) for (NSString *key in visible) {
            if (CFGetTypeID((__bridge CFTypeRef)visible[key]) != CFBooleanGetTypeID()) {
                problem = [NSString stringWithFormat:@"visibleFields.%@ 应为 true 或 false。",key]; break;
            }
        }
        if (!problem) for (NSString *key in scale) {
            id n = scale[key];
            if (![n isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID() ||
                !isfinite([n doubleValue]) || [n doubleValue] < 0.85 || [n doubleValue] > 1.15) {
                problem = [NSString stringWithFormat:@"scale.%@ 应为 0.85 至 1.15 的数字。", key]; break;
            }
        }
    }
    if (problem) {
        if (error) *error = WXOrderFailure(problem);
        return nil;
    }
    for (NSDictionary *builtIn in [self builtIns]) {
        if (![builtIn[@"layoutStyle"] isEqual:data[@"layoutStyle"]]) continue;
        NSMutableDictionary *filled = [builtIn mutableCopy];
        for (NSString *key in @[@"id",@"name"]) filled[key] = data[key];
        for (NSString *key in @[@"colors",@"header",@"footer",@"visibleFields",@"scale"]) {
            NSMutableDictionary *section = [filled[key] mutableCopy];
            [section addEntriesFromDictionary:data[key] ?: @{}];
            filled[key] = section;
        }
        return filled;
    }
    return nil;
}
+ (BOOL)validLibrary:(NSArray *)entries defaultID:(NSString *)defaultID {
    if (entries && (![entries isKindOfClass:NSArray.class] || entries.count > 20)) return NO;
    NSMutableSet *ids = [NSMutableSet setWithArray:@[WXERPTemplateID,@"brand",@"mill"]];
    for (NSString *raw in entries) {
        NSDictionary *template = [self parseJSON:raw error:nil];
        if (!template || [ids containsObject:template[@"id"]]) return NO;
        [ids addObject:template[@"id"]];
    }
    return !defaultID || [ids containsObject:defaultID];
}
+ (NSArray<NSDictionary *> *)allWithParameters:(NSDictionary *)params {
    NSMutableArray *templates = [[self builtIns] mutableCopy];
    for (NSString *raw in params[@"custom_templates"]) {
        NSDictionary *accepted = [self parseJSON:raw error:nil];
        if (accepted) [templates addObject:accepted];
    }
    return templates;
}
+ (NSDictionary *)activeWithParameters:(NSDictionary *)params {
    for (NSDictionary *design in [self allWithParameters:params])
        if ([design[@"id"] isEqual:params[@"default_template"]]) return design;
    return [self builtIns].firstObject;
}
+ (NSDictionary *)renderParameters:(NSDictionary *)params template:(NSDictionary *)design hidePrices:(BOOL)hide {
    NSMutableDictionary *render = [params mutableCopy] ?: [NSMutableDictionary dictionary];
    render[@"layout_template"] = design;
    NSDictionary *visible = design[@"visibleFields"];
    render[@"show_unit_price"] = @(!hide && [visible[@"unitPrice"] boolValue] && [params[@"show_unit_price"] boolValue]);
    render[@"show_shipping_subsidy"] = @([render[@"show_unit_price"] boolValue] && [visible[@"freight"] boolValue] && [params[@"show_shipping_subsidy"] boolValue]);
    render[@"show_rmb_uppercase"] = @([render[@"show_unit_price"] boolValue] && [visible[@"uppercase"] boolValue] && [params[@"show_rmb_uppercase"] boolValue]);
    render[@"show_points"] = @([visible[@"points"] boolValue] && [params[@"show_points"] boolValue]);
    return render;
}
+ (NSDictionary *)parametersByDeletingTemplateID:(NSString *)identifier from:(NSDictionary *)params {
    for (NSDictionary *builtIn in [self builtIns]) if ([builtIn[@"id"] isEqual:identifier]) return params;
    NSMutableArray *remaining = [NSMutableArray array];
    for (NSString *raw in params[@"custom_templates"]) {
        NSDictionary *design = [self parseJSON:raw error:nil];
        if (![design[@"id"] isEqual:identifier]) [remaining addObject:raw];
    }
    NSMutableDictionary *updated = [params mutableCopy];
    updated[@"custom_templates"] = remaining;
    if ([updated[@"default_template"] isEqual:identifier]) updated[@"default_template"] = WXERPTemplateID;
    return updated;
}
+ (NSString *)JSONForTemplate:(NSDictionary *)design {
    NSData *data = [NSJSONSerialization dataWithJSONObject:design options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
+ (UIColor *)color:(NSString *)hex {
    unsigned rgb = 0;
    if (hex.length == 7) [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb];
    return [UIColor colorWithRed:((rgb >> 16) & 255)/255.0 green:((rgb >> 8) & 255)/255.0 blue:(rgb & 255)/255.0 alpha:1.0];
}
@end
