//
//  WXRepAI.m
//  WeChatRepurchase
//  AI 话术层。复购分析由本地引擎完成，模型只根据情形和采购摘要生成待编辑草稿。
//

#import "WXRepAI.h"
#import "WXRepurchaseEngine.h"   // 仅用 sceneForCustomer: 纯派生（读客户字段，不读主数据）

static NSString *const WXRepDeepSeekURL = @"https://api.deepseek.com/v1";
static NSString *const WXRepDeepSeekModel = @"deepseek-chat";
static NSString *const WXRepDraftCacheKey = @"aiDraftCache";
static NSString *WXRepAILastError = nil;
static NSString * const kWXRepAIErrorLock = @"WXRepAIErrorLock";

static void WXRepAISetLastError(NSString *err) {
    @synchronized (kWXRepAIErrorLock) {
        WXRepAILastError = [err copy];
    }
}

#pragma mark - 小工具

static NSString *WXRepAIStr(id v) {
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : @"";
}

static NSDictionary *WXRepAIDict(id v) {
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : @{};
}

static NSString *WXRepAITrim(id v) {
    return [WXRepAIStr(v) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *WXRepAIDesensitizeNote(NSString *note) {
    if (!note.length) return @"";
    NSMutableString *s = [note mutableCopy];
    NSArray<NSString *> *patterns = @[
        @"(?:\\+?86[-\\s]?)?1[3-9]\\d{9}",
        @"(?:\\+?86[-\\s]?)?\\d{3,4}[-\\s]\\d{7,8}",
        @"(?:欠款|货款|定金|押金|尾款|已付|实付|成交价|报价|价格|单价|总价)[:：\\s]*[0-9][0-9,\\.]*\\s*(?:元|块|万|万元)?",
        @"[0-9]+(?:\\.[0-9]+)?\\s*(?:元|块|万|万元|¥|￥|人民币)",
        @"(?:地址|住址|送货地址|收货地址|收件地址)[:：\\s]*[^，。；,;\\n]{1,40}",
        @"[\\u4e00-\\u9fa5]{2,4}(?:省|市)[\\u4e00-\\u9fa5\\d]{0,12}(?:区|县|市|路|街|号|镇|村)",
        @"(?:微信|微|wx|WX|wxid|微信号)[:：\\s]*[A-Za-z0-9_-]{4,}",
        @"\\bwxid_[A-Za-z0-9_-]{4,}\\b",
        @"\\d{7,}",
    ];
    for (NSString *pattern in patterns) {
        NSError *error = nil;
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
        if (!re) continue;
        [re replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"[已脱敏]"];
    }
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSURLComponents *WXRepAIEndpoint(NSString *address) {
    NSURLComponents *components = [NSURLComponents componentsWithString:WXRepAITrim(address)];
    NSString *scheme = components.scheme.lowercaseString;
    NSString *host = components.host.lowercaseString;
    if (!host.length || components.user || components.password || components.fragment) return nil;
    BOOL loopback = [@[@"localhost", @"127.0.0.1", @"::1", @"[::1]"] containsObject:host];
    if (![scheme isEqualToString:@"https"] && !([scheme isEqualToString:@"http"] && loopback)) return nil;
    return components.URL ? components : nil;
}

static BOOL WXRepAIIsDeepSeek(NSURLComponents *endpoint) {
    return [endpoint.scheme.lowercaseString isEqualToString:@"https"] &&
           [endpoint.percentEncodedHost.lowercaseString isEqualToString:@"api.deepseek.com"] &&
           (!endpoint.port || endpoint.port.integerValue == 443);
}

static BOOL WXRepAIIsGemini(NSURLComponents *endpoint) {
    return [endpoint.scheme.lowercaseString isEqualToString:@"https"] &&
           [endpoint.percentEncodedHost.lowercaseString isEqualToString:@"generativelanguage.googleapis.com"];
}

static NSString *WXRepAIModel(NSString *model, NSURLComponents *endpoint) {
    NSString *selected = WXRepAITrim(model);
    if (WXRepAIIsGemini(endpoint) && [selected hasPrefix:@"models/"]) {
        selected = WXRepAITrim([selected substringFromIndex:@"models/".length]);
    }
    if (!selected.length && WXRepAIIsDeepSeek(endpoint)) {
        return WXRepDeepSeekModel;
    }
    if (!selected.length && WXRepAIIsGemini(endpoint)) {
        return @"gemini-3.5-flash-lite";
    }
    return selected;
}

static BOOL WXRepAISameOrigin(NSURL *a, NSURL *b) {
    NSString *scheme = a.scheme.lowercaseString;
    NSInteger defaultPort = [scheme isEqualToString:@"https"] ? 443 : 80;
    return [scheme isEqualToString:b.scheme.lowercaseString] &&
        [a.host.lowercaseString isEqualToString:b.host.lowercaseString] &&
        (a.port ? a.port.integerValue : defaultPort) == (b.port ? b.port.integerValue : defaultPort);
}

static NSURLComponents *WXRepAICompatibleEndpoint(NSString *address, BOOL listModels) {
    NSURLComponents *endpoint = WXRepAIEndpoint(address);
    if (!endpoint) return nil;
    NSString *path = endpoint.percentEncodedPath ?: @"";
    while ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    // Google Gemini OpenAI 兼容入口必须在 /v1beta/openai 下；若用户只填了根域名或 /v1beta 自动补全，避免 404
    if (WXRepAIIsGemini(endpoint) && [path rangeOfString:@"/openai" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        if (!path.length || [path isEqualToString:@"/v1"] || [path isEqualToString:@"/v1beta"]) {
            path = @"/v1beta/openai";
        }
    }
    NSString *suffix = @"/chat/completions";
    if (listModels) {
        if ([path hasSuffix:suffix]) path = [path substringToIndex:path.length - suffix.length];
        if (![path hasSuffix:@"/models"]) path = [path stringByAppendingString:@"/models"];
        endpoint.percentEncodedPath = path;
    } else {
        if ([path hasSuffix:@"/models"]) path = [path substringToIndex:path.length - @"/models".length];
        if (![path hasSuffix:suffix]) path = [path stringByAppendingString:suffix];
        endpoint.percentEncodedPath = path;
    }
    return endpoint;
}

static NSInteger WXRepAIIndex(id value, NSInteger count, NSInteger defaultIndex) {
    NSInteger i = [value isKindOfClass:[NSNumber class]] ? [value integerValue] : defaultIndex;
    return i >= 0 && i < count ? i : defaultIndex;
}

static NSString *WXRepAIShareableURL(NSDictionary *entry) {
    NSURLComponents *address = [NSURLComponents componentsWithString:WXRepAITrim(entry[@"baseURL"])];
    address.user = nil;
    address.password = nil;
    address.query = nil;
    address.fragment = nil;
    NSString *credential = WXRepAITrim(entry[@"key"]);
    if (credential.length && ([address.string containsString:credential] ||
                               [address.path containsString:credential])) return @"";
    return address.string ?: @"";
}

@interface WXRepAIRedirectPolicy : NSObject <NSURLSessionTaskDelegate>
@end

@implementation WXRepAIRedirectPolicy
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                      newRequest:(NSURLRequest *)request
               completionHandler:(void (^)(NSURLRequest *))completionHandler {
    NSURL *newURL = request.URL;
    BOOL sameOrigin = WXRepAISameOrigin(task.originalRequest.URL, newURL) && !newURL.user && !newURL.password;
    BOOL sameMethod = [task.originalRequest.HTTPMethod isEqualToString:request.HTTPMethod];
    completionHandler(sameOrigin && sameMethod ? request : nil);
}
@end

@interface WXRepAIService ()
+ (NSMutableDictionary *)aiSettings;
+ (void)setAIValue:(id)v forKey:(NSString *)key;
+ (NSArray<NSDictionary *> *)modelsFromSettings:(NSDictionary *)ai;
+ (void)setModelValue:(NSString *)value key:(NSString *)key index:(NSInteger)index;
+ (NSString *)readCacheForKey:(NSString *)key context:(NSArray *)context;
+ (void)writeCache:(NSString *)text key:(NSString *)key context:(NSArray *)context;
+ (NSString *)promptFor:(WXRepCustomer *)c;
+ (NSString *)chainPromptFor:(WXRepCustomer *)c;
+ (NSArray<NSString *> *)splitChain:(NSString *)text;
+ (void)generateWithPrompt:(NSString *)prompt
                  customer:(WXRepCustomer *)c
                     chain:(BOOL)chain
                  useCache:(BOOL)useCache
                completion:(void (^)(NSString *text, NSString *source))completion;
+ (void)requestJSON:(NSURL *)url method:(NSString *)method
             secret:(NSString *)secret body:(NSDictionary *)body
            timeout:(NSTimeInterval)timeout
         completion:(void (^)(id json, NSString *err))completion;
+ (void)openAIRequest:(NSString *)baseURL
                  key:(NSString *)key
                model:(NSString *)model
         systemPrompt:(NSString *)systemPrompt
               prompt:(NSString *)prompt
           completion:(void (^)(NSString *text, NSString *err))completion;
@end

@implementation WXRepAIService

#pragma mark - 配置（全部存自有目录，绝不碰主数据）

+ (NSMutableDictionary *)aiSettings {
    NSDictionary *all = [WXRepCommon readOwnStore];
    NSDictionary *ai = WXRepAIDict(all[@"ai"]);
    return [ai mutableCopy];
}

+ (void)setAIValue:(id)v forKey:(NSString *)key {
    @try {
        @synchronized ([WXRepCommon class]) {
            NSMutableDictionary *all = [WXRepCommon readOwnStore];
            NSMutableDictionary *ai = [WXRepAIDict(all[@"ai"]) mutableCopy];
            if (v) ai[key] = v; else [ai removeObjectForKey:key];
            all[@"ai"] = ai;
            [WXRepCommon writeOwnStore:all];
        }
    } @catch (NSException *e) { NSLog(@"[Repurchase] AI save exception: %@", e.reason); }
}

#pragma mark - v1.4.0 可管理模型条目（全部存自有 store）

/// 兼容旧版：若用户之前填了单条 baseURL/key/model 但没有 models，自动升级为首个条目
+ (NSArray<NSDictionary *> *)models {
    return [self modelsFromSettings:[self aiSettings]];
}

+ (NSArray<NSDictionary *> *)modelsFromSettings:(NSDictionary *)ai {
    NSArray *raw = ai[@"models"];
    if ([raw isKindOfClass:[NSArray class]]) {
        NSMutableArray *clean = [NSMutableArray array];
        for (id one in raw) if ([one isKindOfClass:[NSDictionary class]]) [clean addObject:one];
        return clean;
    }
    // 旧配置迁移为一条默认模型
    NSString *u = WXRepAIStr(ai[@"baseURL"]);
    NSString *k = WXRepAIStr(ai[@"key"]);
    NSString *m = WXRepAIStr(ai[@"model"]);
    if (u.length || k.length) {
        if (!u.length) u = WXRepDeepSeekURL;
        return @[@{@"name": @"我的模型", @"baseURL": u, @"key": k, @"model": m}];
    }
    return @[];
}

+ (void)setModelValue:(NSString *)value key:(NSString *)key index:(NSInteger)index {
    NSMutableArray<NSDictionary *> *models = [[self models] mutableCopy];
    if (!models.count) {
        [models addObject:@{
            @"name": @"我的模型", @"baseURL": WXRepDeepSeekURL, @"model": WXRepDeepSeekModel
        }];
    }
    if (index < 0 || index >= (NSInteger)models.count) return;
    NSMutableDictionary *entry = [models[index] mutableCopy];
    if ([key isEqualToString:@"baseURL"] &&
        !WXRepAISameOrigin(WXRepAIEndpoint(WXRepAIStr(entry[@"baseURL"])).URL, WXRepAIEndpoint(value).URL)) {
        entry[@"key"] = @"";
    }
    entry[key] = value ?: @"";
    models[index] = entry;
    [self setModels:models];
}

+ (void)setModels:(NSArray<NSDictionary *> *)models {
    if (![models isKindOfClass:[NSArray class]]) return;
    NSMutableArray *clean = [NSMutableArray array];
    for (id one in models) {
        if (![one isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *d = [one mutableCopy];
        // 补全缺省键，避免取值时类型判断散落各处
        if (![d[@"name"] isKindOfClass:[NSString class]]) d[@"name"] = @"未命名模型";
        if (![d[@"baseURL"] isKindOfClass:[NSString class]]) d[@"baseURL"] = @"";
        if (![d[@"key"] isKindOfClass:[NSString class]]) d[@"key"] = @"";
        if (![d[@"model"] isKindOfClass:[NSString class]]) d[@"model"] = @"";
        [clean addObject:d];
    }
    [self setAIValue:clean forKey:@"models"];
}

+ (NSInteger)activeModelIndex {
    NSDictionary *settings = [self aiSettings];
    return WXRepAIIndex(settings[@"activeIndex"], [self modelsFromSettings:settings].count, 0);
}
+ (void)setActiveModelIndex:(NSInteger)i { [self setAIValue:@(i) forKey:@"activeIndex"]; }

+ (NSInteger)backupModelIndex {
    NSDictionary *settings = [self aiSettings];
    return WXRepAIIndex(settings[@"backupIndex"], [self modelsFromSettings:settings].count, -1);
}
+ (void)setBackupModelIndex:(NSInteger)i { [self setAIValue:@(i) forKey:@"backupIndex"]; }

+ (NSDictionary *)modelAt:(NSInteger)i {
    NSArray *ms = [self models];
    if (i < 0 || i >= (NSInteger)ms.count) return @{};
    return WXRepAIDict(ms[i]);
}

+ (NSString *)keyForEndpoint:(NSString *)endpoint entered:(NSString *)entered
                    savedKey:(NSString *)savedKey savedEndpoint:(NSString *)savedEndpoint {
    NSString *key = WXRepAITrim(entered);
    if (key.length) return key;
    return WXRepAISameOrigin(WXRepAIEndpoint(endpoint).URL, WXRepAIEndpoint(savedEndpoint).URL)
        ? WXRepAITrim(savedKey) : @"";
}

/// 导出模型名称、地址、模型 ID、槽位和口吻。认证信息留在原设备。
+ (NSString *)exportConfigText {
    @try {
        NSArray *models = [self models];
        if (!models.count) return @"";
        NSMutableArray *entries = [NSMutableArray arrayWithCapacity:models.count];
        for (NSDictionary *entry in models) {
            [entries addObject:@{
                @"name": WXRepAIStr(entry[@"name"]),
                @"baseURL": WXRepAIShareableURL(entry),
                @"model": WXRepAIStr(entry[@"model"])
            }];
        }
        NSMutableDictionary *payload = [NSMutableDictionary dictionary];
        payload[@"v"] = @1;
        payload[@"models"] = entries;
        payload[@"activeIndex"] = @([self activeModelIndex]);
        payload[@"backupIndex"] = @([self backupModelIndex]);
        payload[@"tone"] = @([self aiTone]);
        NSData *raw = [NSPropertyListSerialization dataWithPropertyList:payload
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0 error:NULL];
        if (!raw) return @"";
        return [NSString stringWithFormat:@"REPCFG1:%@", [raw base64EncodedStringWithOptions:0]];
    } @catch (NSException *e) { return @""; }
}

+ (BOOL)importConfigText:(NSString *)text {
    @try {
        NSString *s = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![s hasPrefix:@"REPCFG1:"]) return NO;
        NSString *b64 = [s substringFromIndex:@"REPCFG1:".length];
        NSData *raw = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
        if (!raw) return NO;
        id payload = [NSPropertyListSerialization propertyListWithData:raw options:0 format:NULL error:NULL];
        if (![payload isKindOfClass:[NSDictionary class]]) return NO;
        NSArray *ms = ((NSDictionary *)payload)[@"models"];
        if (![ms isKindOfClass:[NSArray class]] || !ms.count) return NO;
        NSArray *previous = [self models];
        NSMutableArray *entries = [NSMutableArray arrayWithCapacity:ms.count];
        for (id raw in ms) {
            if (![raw isKindOfClass:[NSDictionary class]]) continue;
            // 保留旧格式的导入能力。新格式回导到原设备时沿用该模型已保存的 Key。
            NSMutableDictionary *entry = [raw mutableCopy];
            NSString *url = WXRepAIStr(entry[@"baseURL"]);
            if (!entry[@"key"] && url.length) {
                for (NSDictionary *old in previous) {
                    if ([WXRepAIShareableURL(old) isEqualToString:url] &&
                        [WXRepAIStr(old[@"model"]) isEqualToString:WXRepAIStr(entry[@"model"])] &&
                        [WXRepAIStr(old[@"name"]) isEqualToString:WXRepAIStr(entry[@"name"])]) {
                        entry[@"key"] = WXRepAIStr(old[@"key"]);
                        entry[@"baseURL"] = WXRepAIStr(old[@"baseURL"]);
                        break;
                    }
                }
            }
            [entries addObject:entry];
        }
        if (!entries.count) return NO;
        [self setModels:entries];
        id ai = ((NSDictionary *)payload)[@"activeIndex"];
        if ([ai isKindOfClass:[NSNumber class]]) [self setActiveModelIndex:[ai integerValue]];
        id bi = ((NSDictionary *)payload)[@"backupIndex"];
        if ([bi isKindOfClass:[NSNumber class]]) [self setBackupModelIndex:[bi integerValue]];
        id tone = ((NSDictionary *)payload)[@"tone"];
        if ([tone isKindOfClass:[NSNumber class]]) [self setAiTone:[tone integerValue]];
        return YES;
    } @catch (NSException *e) { return NO; }
}

static NSInteger WXRepAIProvider(NSDictionary *settings) {
    id v = settings[@"provider"];
    NSInteger p = [v isKindOfClass:[NSNumber class]] ? [v integerValue] : -1;
    // 已移除 WorkBuddy(1) 通道，旧配置安全回落到本地模板或 OpenAI 兼容模式
    if (p == 1) return [WXRepAIService modelsFromSettings:settings].count > 0 ? 0 : -1;
    return p == 0 ? 0 : -1;
}

+ (NSInteger)aiProvider {
    return WXRepAIProvider([self aiSettings]);
}
+ (void)setAiProvider:(NSInteger)p { [self setAIValue:@(p == 0 ? 0 : -1) forKey:@"provider"]; }
+ (NSString *)aiProviderTitle {
    return [self aiProvider] == 0 ? @"OpenAI 兼容 API（免费 / 付费）" : @"仅本地模板";
}

+ (NSString *)maskedKey:(NSString *)key {
    NSString *k = WXRepAITrim(key);
    if (!k.length) return @"未填写";
    if (k.length <= 8) return @"****";
    return [NSString stringWithFormat:@"%@****%@",
            [k substringToIndex:4], [k substringFromIndex:k.length - 4]];
}

+ (NSArray<NSDictionary *> *)presetTemplates {
    return @[
        @{@"group": @"国内直连·免费", @"name": @"硅基流动-免费", @"tag": @"永久免费模型",
          @"baseURL": @"https://api.siliconflow.cn/v1", @"model": @"Qwen/Qwen2.5-7B-Instruct",
          @"registerURL": @"https://cloud.siliconflow.cn",
          @"steps": @"1. 打开 cloud.siliconflow.cn 手机号注册并实名；\n2. 左侧菜单点「API 密钥」→「新建 API 密钥」→ 复制；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://cloud.siliconflow.cn\n1. 注册实名后点左侧「API 密钥」新建并复制 Key；\n2. 模型名以官网带“免费”标签的完整名称为准。"},
        @{@"group": @"国内直连·免费", @"name": @"智谱-免费Flash", @"tag": @"免费 Flash 模型",
          @"baseURL": @"https://open.bigmodel.cn/api/paas/v4", @"model": @"glm-4-flash",
          @"registerURL": @"https://open.bigmodel.cn",
          @"steps": @"1. 打开 open.bigmodel.cn 注册并实名；\n2. 进入控制台「API Keys」→「添加新的 API Key」→ 复制；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://open.bigmodel.cn\n进入控制台「API Keys」创建密钥（注意地址末尾是 /api/paas/v4）。"},
        @{@"group": @"国内直连·免费", @"name": @"腾讯混元-免费Lite", @"tag": @"免费 Lite 模型",
          @"baseURL": @"https://api.hunyuan.cloud.tencent.com/v1", @"model": @"hunyuan-lite",
          @"registerURL": @"https://cloud.tencent.com/product/hunyuan",
          @"steps": @"1. 打开 cloud.tencent.com/product/hunyuan 微信扫码登录开通；\n2. 进入混元大模型控制台「API Key 管理」创建并复制密钥；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://cloud.tencent.com/product/hunyuan\n微信扫码开通混元服务后，在「API Key 管理」创建密钥。"},
        @{@"group": @"国内直连·主力", @"name": @"DeepSeek-主力", @"tag": @"付费·效果最佳",
          @"baseURL": @"https://api.deepseek.com/v1", @"model": @"deepseek-chat",
          @"registerURL": @"https://platform.deepseek.com",
          @"steps": @"1. 打开 platform.deepseek.com 注册登录并充值 10 元（可用很久）；\n2. 点「API Keys」→「创建 API Key」并立刻复制保存；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://platform.deepseek.com\n纯付费但极便宜、话术情商高；充值少量余额后创建 API Key。"},
        @{@"group": @"国内直连·主力", @"name": @"阿里云百炼", @"tag": @"新人额度+付费",
          @"baseURL": @"https://dashscope.aliyuncs.com/compatible-mode/v1", @"model": @"qwen-plus",
          @"registerURL": @"https://bailian.console.aliyun.com",
          @"steps": @"1. 打开 bailian.console.aliyun.com 用支付宝/淘宝登录开通；\n2. 点右上角头像或左侧「API-KEY 管理」→ 创建并复制；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://bailian.console.aliyun.com\n开通后在「API-KEY 管理」创建，可选模型 qwen-flash / qwen-plus / qwen-max。"},
        @{@"group": @"国内直连·主力", @"name": @"火山引擎-豆包", @"tag": @"需填 ep- 接入点",
          @"baseURL": @"https://ark.cn-beijing.volces.com/api/v3", @"model": @"ep-请替换为你的接入点ID",
          @"registerURL": @"https://console.volcengine.com/ark",
          @"steps": @"1. 打开 console.volcengine.com/ark 注册并开通火山方舟；\n2. 先在「在线推理」创建推理接入点，复制生成的 ep-xxxx 填入上方 Model；\n3. 再去「API Key 管理」创建密钥粘贴到 API Key → 测试 → 保存。",
          @"tip": @"注册地址：https://console.volcengine.com/ark\n⚠️ Model 必须填「在线推理」创建的接入点 ID（ep-xxxx），不能填模型名。"},
        @{@"group": @"国内直连·主力", @"name": @"Kimi-Moonshot", @"tag": @"新人测试券+付费",
          @"baseURL": @"https://api.moonshot.cn/v1", @"model": @"moonshot-v1-8k",
          @"registerURL": @"https://platform.moonshot.cn",
          @"steps": @"1. 打开 platform.moonshot.cn 手机号注册并实名；\n2. 进控制台「API Key 管理」→ 新建并复制密钥；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"注册地址：https://platform.moonshot.cn\n新人实名送测试券（3个月有效），在「API Key 管理」创建 Key。"},
        @{@"group": @"海外接口·免费", @"name": @"Google Gemini-免费", @"tag": @"免费快速 · 推荐",
          @"baseURL": @"https://generativelanguage.googleapis.com/v1beta/openai", @"model": @"gemini-3.5-flash-lite",
          @"registerURL": @"https://aistudio.google.com/apikey",
          @"steps": @"1. 需手机可访问 Google，打开 aistudio.google.com/apikey 登录；\n2. 点「Create API key」生成并复制密钥（无需绑卡）；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。\n注：老模型 gemini-2.5-flash 已废弃会报 404，推荐用 gemini-3.5-flash-lite 或 gemini-3.8-flash。",
          @"tip": @"申请地址：https://aistudio.google.com/apikey\n日常免费使用无需绑卡（需设备可访问外网）。推荐模型：gemini-3.5-flash-lite（快）或 gemini-3.8-flash（更聪明）。"},
        @{@"group": @"海外接口·免费", @"name": @"OpenRouter-免费聚合", @"tag": @":free 免费模型",
          @"baseURL": @"https://openrouter.ai/api/v1", @"model": @"openrouter/free",
          @"registerURL": @"https://openrouter.ai/keys",
          @"steps": @"1. 需设备可访问外网，打开 openrouter.ai/keys 登录；\n2. 点「Create Key」生成 sk-or-v1-... 密钥并复制；\n3. 回来粘贴进 API Key → 点测试连通性 → 右上角保存。",
          @"tip": @"申请地址：https://openrouter.ai/keys\n支持 openrouter/free 自动免费路由或带 :free 后缀模型。"}
    ];
}

+ (NSArray<NSString *> *)presets {
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *p in [self presetTemplates]) {
        [names addObject:[NSString stringWithFormat:@"%@（%@）", p[@"name"], p[@"tag"]]];
    }
    return names;
}

+ (void)activateDeepSeekWithKey:(NSString *)key completion:(void (^)(BOOL, NSString *))completion {
    [self testConnectionWithBaseURL:WXRepDeepSeekURL key:key model:WXRepDeepSeekModel
        completion:^(BOOL ok, NSString *message) {
        if (!ok) { if (completion) completion(NO, message); return; }
        BOOL saved = NO;
        @synchronized ([WXRepCommon class]) {
            NSMutableDictionary *store = [WXRepCommon readOwnStore];
            NSMutableDictionary *settings = [[self aiSettings] mutableCopy];
            NSMutableArray<NSDictionary *> *models = [[self modelsFromSettings:settings] mutableCopy];
            NSUInteger index = [models indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
                return [WXRepAIStr(entry[@"baseURL"]) isEqualToString:WXRepDeepSeekURL] &&
                    [WXRepAIStr(entry[@"model"]) isEqualToString:WXRepDeepSeekModel];
            }];
            NSDictionary *entry = @{@"name":@"DeepSeek-主力", @"baseURL":WXRepDeepSeekURL, @"model":WXRepDeepSeekModel, @"key":key};
            if (index == NSNotFound) {
                index = models.count;
                [models addObject:entry];
            } else {
                models[index] = entry;
            }
            settings[@"models"] = models;
            settings[@"activeIndex"] = @(index);
            settings[@"provider"] = @0;
            store[@"ai"] = settings;
            saved = [WXRepCommon writeOwnStore:store];
        }
        if (completion) completion(saved, saved ? message : @"连接成功，但未能保存设置");
    }];
}

+ (void)applyPreset:(NSInteger)index {
    NSArray<NSDictionary *> *all = [self presetTemplates];
    if (index < 0 || index >= (NSInteger)all.count) return;
    NSDictionary *p = all[index];
    [self setAiBaseURL:p[@"baseURL"]];
    [self setAiModel:p[@"model"]];
}

+ (NSString *)aiBaseURL {
    NSDictionary *entry = [self modelAt:[self activeModelIndex]];
    return entry.count ? WXRepAIStr(entry[@"baseURL"]) : WXRepDeepSeekURL;
}
+ (void)setAiBaseURL:(NSString *)s {
    [self setModelValue:s key:@"baseURL" index:[self activeModelIndex]];
}
+ (NSString *)aiKey {
    return WXRepAIStr([self modelAt:[self activeModelIndex]][@"key"]);
}
+ (void)setAiKey:(NSString *)s {
    [self setModelValue:s key:@"key" index:[self activeModelIndex]];
}
+ (NSString *)aiModel {
    NSDictionary *entry = [self modelAt:[self activeModelIndex]];
    NSURLComponents *endpoint = WXRepAIEndpoint(WXRepAIStr(entry[@"baseURL"]));
    return entry.count ? WXRepAIModel(WXRepAIStr(entry[@"model"]), endpoint) : WXRepDeepSeekModel;
}
+ (void)setAiModel:(NSString *)s {
    [self setModelValue:s key:@"model" index:[self activeModelIndex]];
}
+ (NSString *)aiBackupBaseURL {
    NSInteger bi = [self backupModelIndex];
    if (bi >= 0) return WXRepAIStr([self modelAt:bi][@"baseURL"]);
    return WXRepAIStr([self aiSettings][@"backupURL"]);
}
+ (void)setAiBackupBaseURL:(NSString *)s {
    NSInteger bi = [self backupModelIndex];
    if (bi >= 0) {
        [self setModelValue:s key:@"baseURL" index:bi];
    } else {
        NSString *oldURL = WXRepAIStr([self aiSettings][@"backupURL"]);
        if (!WXRepAISameOrigin(WXRepAIEndpoint(oldURL).URL, WXRepAIEndpoint(s).URL))
            [self setAIValue:nil forKey:@"backupKey"];
        [self setAIValue:s forKey:@"backupURL"];
        if (s.length) [self setAIValue:nil forKey:@"backupIndex"];
    }
}
+ (NSString *)aiBackupKey {
    NSInteger bi = [self backupModelIndex];
    if (bi >= 0) return WXRepAIStr([self modelAt:bi][@"key"]);
    return WXRepAIStr([self aiSettings][@"backupKey"]);
}
+ (void)setAiBackupKey:(NSString *)s {
    NSInteger bi = [self backupModelIndex];
    if (bi >= 0) {
        [self setModelValue:s key:@"key" index:bi];
    } else {
        [self setAIValue:s forKey:@"backupKey"];
        if (s.length) [self setAIValue:nil forKey:@"backupIndex"];
    }
}
+ (NSInteger)aiTone {
    id v = [self aiSettings][@"tone"];
    NSInteger t = [v isKindOfClass:[NSNumber class]] ? [v integerValue] : 1;
    return (t >= 0 && t <= 2) ? t : 1;
}
+ (void)setAiTone:(NSInteger)t { [self setAIValue:@(t) forKey:@"tone"]; }
+ (NSString *)aiToneTitle {
    switch ([self aiTone]) {
        case 0: return @"热情";
        case 1: return @"稳重";
        case 2: return @"简短";
    }
    return @"";
}

#pragma mark - 缓存（自有目录，24 小时）

static BOOL WXRepAIFreshCacheEntry(NSDictionary *entry, NSTimeInterval now) {
    id ts = entry[@"ts"];
    if (![ts isKindOfClass:[NSNumber class]]) return NO;
    NSTimeInterval age = now - [ts doubleValue];
    return age >= 0 && age < 24 * 3600 && WXRepAIStr(entry[@"text"]).length;
}

+ (NSString *)readCacheForKey:(NSString *)key context:(NSArray *)context {
    if (!key.length) return @"";
    NSDictionary *cache = WXRepAIDict([WXRepCommon readOwnStore][WXRepDraftCacheKey]);
    NSDictionary *entry = WXRepAIDict(cache[key]);
    if (!WXRepAIFreshCacheEntry(entry, [NSDate date].timeIntervalSince1970) ||
        ![entry[@"context"] isEqual:context]) return @"";
    return WXRepAIStr(entry[@"text"]);
}

+ (void)writeCache:(NSString *)text key:(NSString *)key context:(NSArray *)context {
    if (!text.length || !key.length) return;
    @try {
        @synchronized ([WXRepCommon class]) {
            NSMutableDictionary *all = [WXRepCommon readOwnStore];
            NSDictionary *previous = WXRepAIDict(all[WXRepDraftCacheKey]);
            NSMutableDictionary *cache = [NSMutableDictionary dictionary];
            NSTimeInterval now = [NSDate date].timeIntervalSince1970;
            for (NSString *cachedKey in previous) {
                NSDictionary *entry = WXRepAIDict(previous[cachedKey]);
                if (WXRepAIFreshCacheEntry(entry, now)) cache[cachedKey] = entry;
            }
            cache[key] = @{@"text": text, @"context": context, @"ts": @(now)};
            all[WXRepDraftCacheKey] = cache;
            [WXRepCommon writeOwnStore:all];
        }
    } @catch (NSException *e) { NSLog(@"[Repurchase] AI cache exception: %@", e.reason); }
}

+ (void)clearCache {
    @try {
        @synchronized ([WXRepCommon class]) {
            NSMutableDictionary *all = [WXRepCommon readOwnStore];
            [all removeObjectForKey:@"aiCache"];
            [all removeObjectForKey:WXRepDraftCacheKey];
            [WXRepCommon writeOwnStore:all];
        }
    } @catch (NSException *e) { NSLog(@"[Repurchase] AI clear cache exception: %@", e.reason); }
}

+ (NSString *)cacheInfo {
    NSDictionary *cache = WXRepAIDict([WXRepCommon readOwnStore][WXRepDraftCacheKey]);
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSUInteger valid = 0;
    for (id entry in cache.allValues) if (WXRepAIFreshCacheEntry(WXRepAIDict(entry), now)) valid++;
    return [NSString stringWithFormat:@"%lu 条缓存（24 小时有效）", (unsigned long)valid];
}

#pragma mark - 本地兜底

+ (NSString *)localTemplateFor:(WXRepCustomer *)c {
    // v1.4.0：与界面统一走 8 类情形库，降级话术和话术库保持同一套
    if (c) {
        WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:c];
        NSArray *tpl = [WXRepCommon templatesForScene:scene];
        NSString *draft = WXRepAITrim(tpl.firstObject);
        if (draft.length) return [WXRepCommon renderTemplate:draft forCustomer:c];
    }
    return @"哥，最近生意忙吧？有需要随时喊我。";
}

+ (NSString *)defaultRoleName {
    return @"实诚档口老板（简短直接）";
}

+ (NSString *)defaultRoleFocus {
    return @"【我的身份】做布料/面料批发的实诚档口老板，平时和客户像老朋友微信聊天，不端架子、不写长篇大论。\n"
           @"【说话习惯】简短利落、真诚实在，一次只说 1～2 句自然口语，留一个好回复的小问题；不硬推销、不催单。\n"
           @"【忌讳词】绝对不说“您好”“随时跟我说”“很高兴为您服务”“如有疑问”“宝子”“亲”等客服套话。";
}

+ (NSString *)lastErrorMessage {
    @synchronized (kWXRepAIErrorLock) {
        return WXRepAILastError ?: @"";
    }
}

#pragma mark - 远程生成只使用本地计算的业务摘要（不传聊天记录）

static NSString *WXRepAIToneEmotionGuide(NSInteger tone) {
    switch (tone) {
        case 0: return @"热情熟络：像见面爱笑的老熟人，带点热乎劲、语气活泼真诚，可用“对了”“嘿嘿”“顺手问一嘴”等自然口语，但不能腻歪谄媚。";
        case 2: return @"简短利落：像忙碌档口老板单手回微信，干脆直接、不绕弯、不寒暄废话，整条控制在 18～38 字，一针见血又客气。";
        default: return @"稳重靠谱：像做生意实在、值得托付的老师傅，话不多但句句在点子上，语气平稳真诚有分寸，带内行人的底气。";
    }
}

static NSString *WXRepAISceneIcebreakGuide(WXRepScene scene) {
    switch (scene) {
        case WXRepSceneJustBought:
            return @"刚进货期（免打扰）：客户刚拿完货，绝对禁止提补货、下单、复购！要站在“售后兜底+关心试剪/手感/色差”角度轻量破冰。";
        case WXRepSceneNewVisitPending:
            return @"新客待回访：新客户刚成交没几天，重点问料子收到后上手顺不顺、打样有没有需要配合微调的，先立住靠谱印象。";
        case WXRepSceneNewVisit:
            return @"新客回访：第一次合作后的关键破冰期，问问上批货出样或上机情况，顺带给个“用着好下次照这个标准给您配”的定心丸。";
        case WXRepSceneNear:
            return @"临近补货窗口：按周期快到补货节点了，不要硬问“还拿不拿货”，可以聊最近这波货走得顺不顺、或者提醒同款新缸/类似花色在备货。";
        case WXRepSceneDue:
            return @"该跟进（已达或超出采购周期）：用低压力场景提问破冰——比如问这批是不是快走完了、最近是不是在开发新款，别让客户有被催单的压力。";
        case WXRepSceneSleeping:
            return @"沉睡老客：好久没拿货的老朋友，严禁埋怨或追问“怎么不来拿了”！要先用一句轻松家常/季节变化或新季面料风向重启关系，让对方回一句“最近在忙xx”就算成功破冰。";
        case WXRepSceneObserving:
            return @"观察中（频次还不稳）：先混脸熟、摸清客户主做品类或用料偏好，用一句不占地儿的行业动态或轻松问候搭上话。";
        case WXRepSceneActive:
            return @"活跃客户（平时有拿货且刚跟进不久）：不要过度推销，适合随手发一条简短的季节面料小提醒或档口新色动态维持存在感。";
    }
    return @"日常自然维护，尊重客户节奏，轻松好接话。";
}

static NSArray<NSString *> *WXRepAIVariationAngles(void) {
    return @[
        @"【角度1：工艺与手感细节】从布料实际使用细节（手感、垂感、缩水、裁剪配合）切入，像同行交流一样关心。",
        @"【角度2：档口动态与上新】以“刚到新色卡/新缸现货/最近好几家老客在找某类料子”的轻资讯破冰，引发好奇心。",
        @"【角度3：老友生活化寒暄】先顺着最近忙不忙、赶不赶这波档期聊半句家常，再自然落到用料上，最像真人微信。",
        @"【角度4：季节与市场风向】结合换季、打版节奏或近期服装圈流行趋势随口聊两句，显得专业又懂行。",
        @"【角度5：二选一低压力轻提问】用极其好回复的小问题开头（比如问最近偏重克重还是轻薄款），对方点两下就能回。",
        @"【角度6：省心兜底服务感】不提卖货，纯表达“近期有急单调样、配卡或找冷门料子随时喊一声”，拉近信任。"
    ];
}

+ (NSString *)systemPrompt {
    NSDictionary *store = [WXRepCommon readOwnStore];
    NSString *role = WXRepAITrim(store[@"draftRole"]);
    if (!role.length) role = [self defaultRoleName];
    NSString *focus = WXRepAITrim(store[@"draftRoleFocus"]);
    if (!focus.length) focus = [self defaultRoleFocus];
    return [NSString stringWithFormat:
        @"【我的身份】%@\n"
        "【说话风格与要求】\n%@\n"
        "【本次口吻】%@\n"
        "【微信真人说话底线】\n"
        "1. 像老板本人手机打字发微信，自然口语 1～2 句短句，禁止 1.2.3. 列表、引号或书面长句。\n"
        "2. 如需称呼，请原样保留占位符 {称呼}（如「{称呼}，最近...」），不要写「{称呼}您好」，绝不编造手机号、微信号或公司名。\n"
        "3. 严禁客服腔与 AI 套话（如您好、随时联系我、很高兴为您服务、祝您生意兴隆、亲、宝子）。\n"
        "4. 严格按用户提供的客户阶段破冰策略来写，绝不编造折扣、单价、到货时间或库存数字。",
        role, focus, WXRepAIToneEmotionGuide([self aiTone])];
}

+ (NSString *)customerSummaryFor:(WXRepCustomer *)c {
    WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:c];
    NSString *state = [WXRepCommon stateTitle:c.state];
    NSString *sceneTitle = [WXRepCommon sceneTitle:scene];
    NSString *stageGuide = WXRepAISceneIcebreakGuide(scene);
    NSString *cycle = c.cycleTrusted ? [NSString stringWithFormat:@"%.0f 天", c.avgCycleDays] : @"样本不足";
    NSString *tier = c.valueTier.length ? c.valueTier : @"普通";
    NSDictionary *latest = c.wxid.length ? [WXRepCommon latestFollowUpForWxid:c.wxid] : nil;
    NSString *lastFollow = WXRepAITrim(latest[@"result"]);
    NSString *lastNote = WXRepAITrim(latest[@"note"]);
    if (!lastFollow.length) lastFollow = @"暂无记录";
    NSString *safeNote = WXRepAIDesensitizeNote(lastNote);
    if (safeNote.length) lastFollow = [NSString stringWithFormat:@"%@（备注：%@）", lastFollow, safeNote];
    return [NSString stringWithFormat:
        @"客户价值分层：%@ | 当前积分：%ld | 采购天数：%ld\n"
        "当前阶段：%@（状态 %@）| 距上次进货：%ld 天 | 可信周期：%@ | 上次跟进：%@\n"
        "本阶段破冰策略：%@",
        tier, (long)c.points, (long)c.purchaseCount,
        sceneTitle, state, (long)c.daysSince, cycle, lastFollow, stageGuide];
}

+ (NSString *)promptFor:(WXRepCustomer *)c {
    return [self promptFor:c avoidDraft:nil variationSeed:0];
}

+ (NSString *)promptFor:(WXRepCustomer *)c avoidDraft:(NSString *)avoidDraft variationSeed:(NSUInteger)seed {
    NSArray<NSString *> *angles = WXRepAIVariationAngles();
    NSString *angle = angles[seed % angles.count];
    NSMutableString *p = [NSMutableString stringWithFormat:
        @"%@\n本次破冰切入视角：%@\n",
        [self customerSummaryFor:c], angle];
    NSString *trimmedAvoid = WXRepAITrim(avoidDraft);
    if (trimmedAvoid.length) {
        [p appendFormat:
         @"【严禁重复】上一条已生成过：「%@」。这一次必须彻底更换开头、句式结构和切入话题，写出完全不同的新意，不能只改一两个近义词！\n",
         trimmedAvoid];
    }
    NSString *lengthRule = ([self aiTone] == 2) ? @"18～42 字" : @"28～75 字";
    [p appendFormat:
     @"请直接输出一条适合发微信的拟人破冰草稿正文（%@，允许两三句自然短句，不要换行列表，不要解释、前缀或引号）。",
     lengthRule];
    return p;
}

#pragma mark - v1.4.0 递进话术链 prompt / 拆分

+ (NSString *)chainPromptFor:(WXRepCustomer *)c {
    return [NSString stringWithFormat:
        @"%@\n"
        "请根据上述摘要写三条递进式微信跟进草稿，供老板检查和编辑：\n"
        "1）铺垫：打个招呼或问库存/用料体验；\n"
        "2）跟进：了解近期补货或试样需要；\n"
        "3）促成：邀请客户说说需要的布料或规格，以便报价。\n"
        "刚进货或仍在观察时，三条都以关心使用情况为主，避免催单。"
        "每条不超过 40 字。只输出三行正文，分别以「1）」「2）」「3）」开头。",
        [self customerSummaryFor:c]];
}

+ (NSArray<NSString *> *)splitChain:(NSString *)text {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSCharacterSet *numberDelimiters = [NSCharacterSet characterSetWithCharactersInString:@"）).、"];
    for (NSString *raw in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = WXRepAITrim(raw);
        if (!line.length) continue;
        NSString *number = [NSString stringWithFormat:@"%lu", (unsigned long)(out.count + 1)];
        if (out.count >= 3 || line.length < 3 || ![line hasPrefix:number] ||
            ![numberDelimiters characterIsMember:[line characterAtIndex:1]]) return nil;
        NSString *draft = WXRepAITrim([line substringFromIndex:2]);
        if (!draft.length) return nil;
        [out addObject:draft];
    }
    return out.count == 3 ? out : nil;
}

#pragma mark - 网络（非流式 JSON）

+ (void)requestJSON:(NSURL *)url method:(NSString *)method
             secret:(NSString *)secret body:(NSDictionary *)body
            timeout:(NSTimeInterval)timeout
         completion:(void (^)(id json, NSString *err))completion {
    void (^reply)(id, NSString *) = ^(id json, NSString *error) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(json, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(json, error); });
    };
    if (!url) { reply(nil, @"接口地址无效，远程服务请使用 HTTPS"); return; }
    NSString *credential = WXRepAITrim(secret);
    if (!credential.length ||
        [credential rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound ||
        [credential rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) {
        reply(nil, @"访问凭证为空或格式无效");
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:timeout];
    request.HTTPMethod = method;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", credential] forHTTPHeaderField:@"Authorization"];
    if (body) {
        NSError *error = nil;
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:&error];
        if (!request.HTTPBody || error) { reply(nil, @"请求序列化失败"); return; }
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForResource = timeout;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config
        delegate:[WXRepAIRedirectPolicy new] delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            reply(nil, error.code == NSURLErrorTimedOut ? @"请求超时" : @"网络请求失败");
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        if (!http) { reply(nil, @"服务商未返回 HTTP 响应"); return; }
        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *detail = @"";
            if (data.length) {
                id errJson = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                if ([errJson isKindOfClass:[NSDictionary class]]) {
                    id errObj = errJson[@"error"];
                    NSString *m = [errObj isKindOfClass:[NSDictionary class]] ? errObj[@"message"] : errJson[@"message"];
                    if ([m isKindOfClass:[NSString class]]) detail = WXRepAITrim(m);
                }
            }
            if (detail.length > 140) detail = [[detail substringToIndex:140] stringByAppendingString:@"…"];
            NSString *codeStr = detail.length
                ? [NSString stringWithFormat:@"HTTP %ld|%@", (long)http.statusCode, detail]
                : [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode];
            reply(nil, codeStr);
            return;
        }
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        reply(json, json ? nil : @"返回内容无法解析");
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

static NSString *WXRepAIHttpMessage(NSInteger code) {
    if (code == 401) return @"API Key 填错、已过期，或与平台/地域不匹配（401）";
    if (code == 402) return @"所选模型为付费模型且账户余额不足（402）";
    if (code == 403) return @"没有权限访问该模型（403）";
    if (code == 404) return @"Base URL 地址拼写有误，或模型名称填写错误（404）";
    if (code == 429) return @"触发免费模型速率限制或并发上限，请稍等重试或切换备用配置（429）";
    if (code >= 500) return [NSString stringWithFormat:@"服务商暂时不可用（%ld）", (long)code];
    return [NSString stringWithFormat:@"HTTP %ld", (long)code];
}

static NSString *WXRepAIConnectionError(NSString *error) {
    if ([error hasPrefix:@"HTTP "]) {
        NSString *rest = [error substringFromIndex:5];
        NSRange sep = [rest rangeOfString:@"|"];
        if (sep.location != NSNotFound) {
            NSInteger code = [[rest substringToIndex:sep.location] integerValue];
            NSString *detail = [rest substringFromIndex:sep.location + 1];
            NSString *base = WXRepAIHttpMessage(code);
            return detail.length ? [NSString stringWithFormat:@"%@\n详情：%@", base, detail] : base;
        }
        return WXRepAIHttpMessage([rest integerValue]);
    }
    return error ?: @"";
}

static NSString *WXRepAISanitizeDraft(NSString *raw) {
    NSString *s = WXRepAITrim(raw);
    while (s.length >= 2 &&
           (([s hasPrefix:@"\""] && [s hasSuffix:@"\""]) ||
            ([s hasPrefix:@"“"] && [s hasSuffix:@"”"]) ||
            ([s hasPrefix:@"「"] && [s hasSuffix:@"」"]))) {
        s = WXRepAITrim([s substringWithRange:NSMakeRange(1, s.length - 2)]);
    }
    return s;
}

+ (void)openAIRequest:(NSString *)baseURL
                  key:(NSString *)key
                model:(NSString *)model
         systemPrompt:(NSString *)systemPrompt
               prompt:(NSString *)prompt
           completion:(void (^)(NSString *text, NSString *err))completion {
    NSURLComponents *endpoint = WXRepAICompatibleEndpoint(baseURL, NO);
    NSString *selected = WXRepAIModel(model, endpoint);
    if (!endpoint) { if (completion) completion(nil, @"接口地址无效，远程服务请使用 HTTPS"); return; }
    if (!selected.length) { if (completion) completion(nil, @"请填写模型名称或接入点 ID"); return; }
    if ([selected isEqualToString:@"ep-请替换为你的接入点ID"]) {
        if (completion) completion(nil, @"请先将 Model 替换为火山方舟推理接入点 ID（ep-xxxx）");
        return;
    }
    NSMutableArray *messages = [NSMutableArray array];
    if (WXRepAITrim(systemPrompt).length) {
        [messages addObject:@{@"role": @"system", @"content": systemPrompt}];
    }
    [messages addObject:@{@"role": @"user", @"content": prompt ?: @""}];
    NSMutableDictionary *body = [@{
        @"model": selected,
        @"messages": messages,
        @"temperature": WXRepAITrim(systemPrompt).length ? @0.92 : @0.2,
        @"stream": @NO,
        @"max_tokens": @800
    } mutableCopy];
    if (WXRepAIIsGemini(endpoint) &&
        ([selected hasPrefix:@"gemini-3"] || [selected hasPrefix:@"gemini-4"] || [selected hasPrefix:@"gemini-2.5"])) {
        body[@"reasoning_effort"] = @"low";
    }
    [self requestJSON:endpoint.URL method:@"POST" secret:key body:body timeout:18.0
           completion:^(id result, NSString *error) {
        if (!completion) return;
        if (error) { completion(nil, error); return; }
        NSDictionary *json = WXRepAIDict(result);
        NSArray *choices = [json[@"choices"] isKindOfClass:[NSArray class]] ? json[@"choices"] : nil;
        NSDictionary *first = WXRepAIDict(choices.firstObject);
        NSString *reason = WXRepAIStr(first[@"finish_reason"]);
        if ([reason isEqualToString:@"length"] || [reason isEqualToString:@"content_filter"]) {
            completion(nil, @"服务商未返回完整草稿");
            return;
        }
        NSString *text = WXRepAITrim(WXRepAIDict(first[@"message"])[@"content"]);
        if (!text.length) text = WXRepAITrim(first[@"text"]);
        text = WXRepAISanitizeDraft(text);
        BOOL valid = text.length > 0 && text.length <= 450;
        completion(valid ? text : nil, valid ? nil : @"服务已响应，但没有返回有效内容");
    }];
}

#pragma mark - 草稿生成

+ (void)generateForCustomer:(WXRepCustomer *)c
                   useCache:(BOOL)useCache
                 completion:(void (^)(NSString *text, NSString *source))completion {
    [self generateForCustomer:c avoidDraft:nil variationSeed:0 useCache:useCache completion:completion];
}

+ (void)generateForCustomer:(WXRepCustomer *)c
                 avoidDraft:(NSString *)avoidDraft
              variationSeed:(NSUInteger)seed
                   useCache:(BOOL)useCache
                 completion:(void (^)(NSString *text, NSString *source))completion {
    NSString *prompt = c ? [self promptFor:c avoidDraft:avoidDraft variationSeed:seed] : @"";
    [self generateWithPrompt:prompt customer:c chain:NO useCache:useCache
                  completion:^(NSString *text, NSString *source) {
        NSString *draft = text.length ? [WXRepCommon renderTemplate:text forCustomer:c] : [self localTemplateFor:c];
        completion(draft, source);
    }];
}

+ (void)generateChainForCustomer:(WXRepCustomer *)c
                        useCache:(BOOL)useCache
                      completion:(void (^)(NSArray<NSString *> *lines, NSString *source))completion {
    NSString *prompt = c ? [self chainPromptFor:c] : @"";
    [self generateWithPrompt:prompt customer:c chain:YES useCache:useCache
                  completion:^(NSString *text, NSString *source) {
        NSArray *drafts = [self splitChain:text];
        if (drafts.count) { completion(drafts, source); return; }
        NSMutableArray *local = [NSMutableArray array];
        if (c) {
            for (NSString *template in [WXRepCommon templatesForScene:[WXRepurchaseEngine sceneForCustomer:c]]) {
                if (local.count == 3) break;
                if (WXRepAITrim(template).length) [local addObject:template];
            }
        }
        while (local.count < 3) [local addObject:@"{称呼}，最近生意忙吧？有需要随时喊我。"];
        completion(local, @"本地模板");
    }];
}

+ (void)generateWithPrompt:(NSString *)prompt
                  customer:(WXRepCustomer *)c
                     chain:(BOOL)chain
                  useCache:(BOOL)useCache
                completion:(void (^)(NSString *text, NSString *source))completion {
    void (^reply)(NSString *, NSString *) = ^(NSString *text, NSString *source) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(text, source);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(text, source); });
    };

    NSDictionary *settings = [self aiSettings];
    NSInteger provider = WXRepAIProvider(settings);
    if (provider < 0 || !c) { reply(nil, @"本地模板"); return; }

    NSArray *models = [self modelsFromSettings:settings];
    NSInteger primaryIndex = WXRepAIIndex(settings[@"activeIndex"], models.count, 0);
    NSInteger backupIndex = WXRepAIIndex(settings[@"backupIndex"], models.count, -1);
    NSDictionary *primary = models.count ? models[primaryIndex] : @{};
    NSDictionary *backup = backupIndex >= 0 && backupIndex != primaryIndex ? models[backupIndex] : @{};
    if (!settings[@"backupIndex"] && WXRepAITrim(settings[@"backupURL"]).length &&
        WXRepAITrim(settings[@"backupKey"]).length) {
        backup = @{@"baseURL": settings[@"backupURL"], @"key": settings[@"backupKey"],
                   @"model": WXRepAIStr(primary[@"model"])};
    }

    NSString *primaryURL = WXRepAIStr(primary[@"baseURL"]);
    NSString *primaryKey = WXRepAIStr(primary[@"key"]);
    NSString *primaryModel = WXRepAIModel(WXRepAIStr(primary[@"model"]), WXRepAIEndpoint(primaryURL));
    NSString *backupURL = WXRepAIStr(backup[@"baseURL"]);
    NSString *backupKey = WXRepAIStr(backup[@"key"]);
    NSString *backupModel = WXRepAIModel(WXRepAIStr(backup[@"model"]), WXRepAIEndpoint(backupURL));
    if (!settings[@"backupIndex"] && backup.count && !backupModel.length)
        backupModel = primaryModel.length ? primaryModel : WXRepDeepSeekModel;
    NSString *systemPrompt = [self systemPrompt];
    NSString *cacheKey = c.wxid.length ? [NSString stringWithFormat:@"%@/%ld/%@",
        c.wxid, (long)provider, chain ? @"chain" : @"single"] : nil;
    NSString *summary = c ? [self customerSummaryFor:c] : @"";
    NSArray *context = @[systemPrompt, summary,
        WXRepAIShareableURL(primary), primaryModel,
        WXRepAIShareableURL(backup), backupModel];
    BOOL (^isDraft)(NSString *) = ^BOOL(NSString *text) {
        if (chain) return [self splitChain:text].count == 3;
        return WXRepAITrim(text).length > 0;
    };
    void (^fallback)(NSString *) = ^(NSString *errMsg) {
        WXRepAISetLastError(WXRepAIConnectionError(errMsg));
        NSString *cached = useCache ? [self readCacheForKey:cacheKey context:context] : nil;
        BOOL valid = isDraft(cached);
        reply(valid ? cached : nil, valid ? @"缓存（24h）" : @"本地模板");
    };
    if (useCache) {
        WXRepAISetLastError(nil);
        NSString *cached = [self readCacheForKey:cacheKey context:context];
        if (isDraft(cached)) { reply(cached, @"缓存（24h）"); return; }
    }

    void (^accept)(NSString *, NSString *) = ^(NSString *text, NSString *source) {
        WXRepAISetLastError(nil);
        [self writeCache:text key:cacheKey context:context];
        reply(text, source);
    };

    // 构建多通道顺延容灾队列：主通道 → 指定备用通道 → 其余已配置 Key 的通道（按列表顺序去重）
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    void (^addCandidate)(NSString *, NSString *, NSString *, NSString *) = ^(NSString *u, NSString *k, NSString *m, NSString *label) {
        NSString *tu = WXRepAITrim(u), *tk = WXRepAITrim(k);
        if (!tu.length || !tk.length) return;
        NSString *tm = WXRepAIModel(WXRepAITrim(m), WXRepAIEndpoint(tu));
        if (!tm.length) return;
        NSString *sig = [NSString stringWithFormat:@"%@|%@|%@", tu, tk, tm];
        if ([seen containsObject:sig]) return;
        [seen addObject:sig];
        [candidates addObject:@{@"url": tu, @"key": tk, @"model": tm, @"label": label ?: @"AI 通道"}];
    };
    addCandidate(primaryURL, primaryKey, primaryModel, @"AI 主通道");
    addCandidate(backupURL, backupKey, backupModel, @"AI 备用通道");
    for (NSUInteger i = 0; i < models.count; i++) {
        if ((NSInteger)i == primaryIndex || (NSInteger)i == backupIndex) continue;
        NSDictionary *mEntry = WXRepAIDict(models[i]);
        NSString *mName = WXRepAIStr(mEntry[@"name"]);
        NSString *lbl = mName.length ? [NSString stringWithFormat:@"AI 容灾 · %@", mName] : @"AI 容灾通道";
        addCandidate(WXRepAIStr(mEntry[@"baseURL"]), WXRepAIStr(mEntry[@"key"]), WXRepAIStr(mEntry[@"model"]), lbl);
    }
    if (!candidates.count) {
        fallback(@"未配置可用的 AI 通道或 API Key");
        return;
    }

    [self tryCandidates:candidates atIndex:0 lastError:nil systemPrompt:systemPrompt
                 prompt:prompt isDraft:isDraft accept:accept fallback:fallback];
}

+ (void)tryCandidates:(NSArray<NSDictionary *> *)candidates
              atIndex:(NSUInteger)idx
            lastError:(NSString *)lastErr
         systemPrompt:(NSString *)systemPrompt
               prompt:(NSString *)prompt
              isDraft:(BOOL (^)(NSString *))isDraft
               accept:(void (^)(NSString *, NSString *))accept
             fallback:(void (^)(NSString *))fallback {
    if (idx >= candidates.count) {
        fallback(lastErr);
        return;
    }
    NSDictionary *cand = candidates[idx];
    [self openAIRequest:cand[@"url"] key:cand[@"key"] model:cand[@"model"]
           systemPrompt:systemPrompt prompt:prompt
             completion:^(NSString *text, NSString *err) {
        if (isDraft(text)) {
            accept(text, cand[@"label"]);
            return;
        }
        NSString *nextErr = err.length ? err : lastErr;
        [self tryCandidates:candidates atIndex:(idx + 1) lastError:nextErr
               systemPrompt:systemPrompt prompt:prompt isDraft:isDraft
                     accept:accept fallback:fallback];
    }];
}

#pragma mark - 连接测试和模型列表

+ (void)testConnectionWithBaseURL:(NSString *)url key:(NSString *)key
                            model:(NSString *)model
                       completion:(void (^)(BOOL ok, NSString *message))completion {
    [self openAIRequest:url key:key model:model systemPrompt:nil prompt:@"请只回复 OK 两个字符"
             completion:^(NSString *text, NSString *error) {
        if (!completion) return;
        BOOL ok = text.length > 0;
        NSString *message = ok ? @"连接成功，API Key 与模型可用" : WXRepAIConnectionError(error);
        if ([NSThread isMainThread]) completion(ok, message);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, message); });
    }];
}

+ (void)fetchModelsWithBaseURL:(NSString *)url key:(NSString *)key
                    completion:(void (^)(NSArray<NSString *> *models, NSString *err))completion {
    NSURLComponents *endpointComp = WXRepAICompatibleEndpoint(url, YES);
    BOOL isGemini = WXRepAIIsGemini(endpointComp);
    NSURL *endpoint = endpointComp.URL;
    [self requestJSON:endpoint method:@"GET" secret:key body:nil timeout:18.0
           completion:^(id result, NSString *error) {
        if (!completion) return;
        if (error) { completion(nil, WXRepAIConnectionError(error)); return; }
        id list = [result isKindOfClass:[NSArray class]] ? result : WXRepAIDict(result)[@"data"];
        if (![list isKindOfClass:[NSArray class]]) { completion(nil, @"没有解析到模型列表"); return; }
        NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSet];
        for (id item in (NSArray *)list) {
            NSString *modelID = [item isKindOfClass:[NSString class]] ? item : WXRepAIStr(WXRepAIDict(item)[@"id"]);
            if (isGemini && [modelID hasPrefix:@"models/"]) {
                modelID = [modelID substringFromIndex:@"models/".length];
            }
            if (modelID.length) [ids addObject:modelID];
        }
        completion(ids.count ? ids.array : nil, ids.count ? nil : @"模型列表为空");
    }];
}

@end
