//
//  WXRepAI.m
//  WeChatRepurchase
//  AI 话术层。复购分析由本地引擎完成，模型只根据情形和采购摘要生成待编辑草稿。
//

#import "WXRepAI.h"
#import "WXRepurchaseEngine.h"   // 仅用 sceneForCustomer: 纯派生（读客户字段，不读主数据）

static NSString *const WXRepDeepSeekURL = @"https://api.deepseek.com/chat/completions";
static NSString *const WXRepDeepSeekModel = @"deepseek-flash";
static NSString *const WXRepWorkBuddyURL = @"https://www.workbuddy.cn/openapi/v2/localassistant/message";
static NSString *const WXRepDraftCacheKey = @"aiDraftCache";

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

static NSString *WXRepAIModel(NSString *model, NSURLComponents *endpoint) {
    NSString *selected = WXRepAITrim(model);
    if (WXRepAIIsDeepSeek(endpoint) && (!selected.length ||
        [selected isEqualToString:@"deepseek-chat"] || [selected isEqualToString:@"deepseek-reasoner"])) {
        return WXRepDeepSeekModel;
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
    NSString *path = endpoint.percentEncodedPath;
    while ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    NSString *suffix = @"/chat/completions";
    if (listModels && ![path hasSuffix:@"/models"]) {
        if ([path hasSuffix:suffix]) path = [path substringToIndex:path.length - suffix.length];
        endpoint.percentEncodedPath = [path stringByAppendingString:@"/models"];
    } else if (!listModels && (!path.length || [path hasSuffix:@"/v1"] || [path hasSuffix:@"/v4"])) {
        endpoint.percentEncodedPath = [(path ?: @"") stringByAppendingString:suffix];
    } else if ([path hasSuffix:suffix] || [path hasSuffix:@"/models"]) {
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
               prompt:(NSString *)prompt
           completion:(void (^)(NSString *text, NSString *err))completion;
+ (void)workbuddyRequest:(NSString *)token
                  prompt:(NSString *)prompt
              completion:(void (^)(NSString *text, NSString *err))completion;
+ (void)pollWorkbuddy:(NSString *)mid
               token:(NSString *)token
              marker:(NSString *)marker
            deadline:(NSTimeInterval)deadline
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
    return p >= -1 && p <= 1 ? p : -1;
}

+ (NSInteger)aiProvider {
    return WXRepAIProvider([self aiSettings]);
}
+ (void)setAiProvider:(NSInteger)p { [self setAIValue:@(p) forKey:@"provider"]; }
+ (NSString *)aiProviderTitle {
    switch ([self aiProvider]) {
        case -1: return @"仅本地模板";
        case 0:  return @"直填 Key（OpenAI 兼容）";
        case 1:  return @"WorkBuddy 通道";
    }
    return @"";
}

+ (NSArray<NSString *> *)presets {
    return @[@"DeepSeek（默认）", @"智谱 GLM", @"Kimi", @"OpenRouter", @"自定义转链接"];
}

+ (void)activateDeepSeekWithKey:(NSString *)key completion:(void (^)(BOOL, NSString *))completion {
    [self testConnectionWithBaseURL:WXRepDeepSeekURL key:key model:WXRepDeepSeekModel
        completion:^(BOOL ok, NSString *message) {
        if (!ok) { completion(NO, message); return; }
        BOOL saved = NO;
        @synchronized ([WXRepCommon class]) {
            NSMutableDictionary *store = [WXRepCommon readOwnStore];
            NSMutableDictionary *settings = [[self aiSettings] mutableCopy];
            NSMutableArray<NSDictionary *> *models = [[self modelsFromSettings:settings] mutableCopy];
            NSUInteger index = [models indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
                return [WXRepAIStr(entry[@"baseURL"]) isEqualToString:WXRepDeepSeekURL] &&
                    [WXRepAIStr(entry[@"model"]) isEqualToString:WXRepDeepSeekModel];
            }];
            NSDictionary *entry = @{@"name":@"DeepSeek", @"baseURL":WXRepDeepSeekURL, @"model":WXRepDeepSeekModel, @"key":key};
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
        completion(saved, saved ? message : @"连接成功，但未能保存设置");
    }];
}

+ (void)applyPreset:(NSInteger)index {
    NSArray *urls = @[
        WXRepDeepSeekURL,
        @"https://open.bigmodel.cn/api/paas/v4/chat/completions",
        @"https://api.moonshot.cn/v1/chat/completions",
        @"https://openrouter.ai/api/v1/chat/completions",
        @""
    ];
    NSArray *models = @[WXRepDeepSeekModel, @"glm-4-flash", @"moonshot-v1-8k", @"deepseek/deepseek-chat", @""];
    if (index < 0 || index >= (NSInteger)urls.count) return;
    // v1.4.0：走 setter，保证有模型条目时写入主槽位而非失效的旧键
    [self setAiBaseURL:urls[index]];
    [self setAiModel:models[index]];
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
+ (NSString *)wbToken { return WXRepAIStr([self aiSettings][@"wbToken"]); }
+ (void)setWbToken:(NSString *)s { [self setAIValue:s forKey:@"wbToken"]; }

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

#pragma mark - 远程生成只使用本地计算的业务摘要

+ (NSString *)promptFor:(WXRepCustomer *)c {
    NSString *state = [WXRepCommon stateTitle:c.state];
    NSString *cycle = c.cycleTrusted ? [NSString stringWithFormat:@"%.0f", c.avgCycleDays] : @"样本不足";
    NSString *tone = [self aiToneTitle];
    NSDictionary *store = [WXRepCommon readOwnStore];
    NSString *role = WXRepAITrim(store[@"draftRole"]);
    if (!role.length) role = @"布料客户跟进顾问";
    NSString *focus = WXRepAITrim(store[@"draftRoleFocus"]);
    if (!focus.length) focus = @"尊重客户节奏，优先关心实际用料情况。每条只问一个问题。";
    return [NSString stringWithFormat:
        @"你的角色是%@。跟进重点：%@。根据以下摘要写一条微信跟进草稿，供老板检查和编辑。\n"
        "当前情形：%@（状态 %@）\n距上次进货：%ld 天\n可信周期（天）：%@\n"
        "如需称呼请原样使用占位符 {称呼}。别编造折扣、到货或库存情况。"
        "口吻%@，只给一条草稿正文，不超过 60 字。",
        role, focus, [WXRepCommon sceneTitle:[WXRepurchaseEngine sceneForCustomer:c]], state,
        (long)c.daysSince, cycle, tone];
}

#pragma mark - v1.4.0 递进话术链 prompt / 拆分

+ (NSString *)chainPromptFor:(WXRepCustomer *)c {
    NSString *state = [WXRepCommon stateTitle:c.state];
    NSString *scene = [WXRepCommon sceneTitle:[WXRepurchaseEngine sceneForCustomer:c]];
    NSString *cycle = c.cycleTrusted ? [NSString stringWithFormat:@"%.0f", c.avgCycleDays] : @"样本不足";
    NSString *tone = [self aiToneTitle];
    return [NSString stringWithFormat:
        @"你是布料批发的销售助理。根据以下摘要写三条微信跟进草稿，供老板检查和编辑。\n"
        "1）铺垫：打个招呼或问库存；\n"
        "2）跟进：了解补货需要；\n"
        "3）促成：邀请客户说说需要的布料或规格，以便报价。\n"
        "当前情形：%@（状态 %@）\n距上次进货：%ld 天\n可信周期（天）：%@\n"
        "刚进货或仍在观察时，三条都以关心使用情况为主，避免催单。"
        "如需称呼请原样使用占位符 {称呼}。别编造折扣、到货或库存情况。"
        "口吻%@，每条不超过 40 字。只输出三行正文，分别以「1）」「2）」「3）」开头。",
        scene, state, (long)c.daysSince, cycle, tone];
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
            reply(nil, [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode]);
            return;
        }
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        reply(json, json ? nil : @"返回内容无法解析");
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

+ (void)openAIRequest:(NSString *)baseURL
                  key:(NSString *)key
                model:(NSString *)model
               prompt:(NSString *)prompt
           completion:(void (^)(NSString *text, NSString *err))completion {
    NSURLComponents *endpoint = WXRepAICompatibleEndpoint(baseURL, NO);
    NSString *selected = WXRepAIModel(model, endpoint);
    if (!endpoint) { completion(nil, @"接口地址无效，远程服务请使用 HTTPS"); return; }
    if (!selected.length) { completion(nil, @"请填写模型名称"); return; }
    NSMutableDictionary *body = [@{
        @"model": selected,
        @"messages": @[@{@"role": @"user", @"content": prompt}],
        @"stream": @NO,
        @"max_tokens": @240
    } mutableCopy];
    if (WXRepAIIsDeepSeek(endpoint)) body[@"thinking"] = @{@"type": @"disabled"};
    [self requestJSON:endpoint.URL method:@"POST" secret:key body:body timeout:18.0
           completion:^(id result, NSString *error) {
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
        BOOL valid = text.length > 0 && text.length <= 400;
        completion(valid ? text : nil, valid ? nil : @"服务已响应，但没有返回有效内容");
    }];
}

static NSDictionary *WXRepWorkBuddyData(id result) {
    NSDictionary *json = WXRepAIDict(result);
    id code = json[@"code"];
    return [code isKindOfClass:[NSNumber class]] && [code integerValue] == 0
        ? WXRepAIDict(json[@"data"]) : nil;
}

static NSString *WXRepWorkBuddyReply(id content, NSString *marker) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ([content isKindOfClass:[NSArray class]]) {
        for (id part in content) {
            if ([part isKindOfClass:[NSString class]]) [parts addObject:part];
        }
    }
    NSString *text = WXRepAITrim([parts componentsJoinedByString:@"\n"]);
    NSRange endOfMarker = [text rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]];
    if (endOfMarker.location == NSNotFound ||
        ![WXRepAITrim([text substringToIndex:endOfMarker.location]) isEqualToString:marker]) return nil;
    NSString *reply = WXRepAITrim([text substringFromIndex:NSMaxRange(endOfMarker)]);
    return reply.length && reply.length <= 400 ? reply : nil;
}

+ (void)workbuddyRequest:(NSString *)token
                  prompt:(NSString *)prompt
              completion:(void (^)(NSString *text, NSString *err))completion {
    if (!WXRepAITrim(token).length) { completion(nil, @"未填 WorkBuddy 访问令牌"); return; }
    NSString *marker = [@"WXREP-" stringByAppendingString:[[NSUUID UUID] UUIDString]];
    NSString *restriction = @"只根据本条内容写草稿。不要调用工具、读取其他对话、访问文件或执行发送。";
    NSString *instruction = [NSString stringWithFormat:
        @"%@\n%@\n请在草稿之前另起一行只写识别标记 %@。这一行不计入草稿行数。", restriction, prompt, marker];
    NSDictionary *body = @{@"content": instruction, @"msg_type": @"text"};
    [self requestJSON:[NSURL URLWithString:WXRepWorkBuddyURL] method:@"POST" secret:token body:body timeout:8.0
           completion:^(id result, NSString *error) {
        if (error) { completion(nil, error); return; }
        NSString *messageID = WXRepAITrim(WXRepWorkBuddyData(result)[@"message_id"]);
        if (!messageID.length) { completion(nil, @"WorkBuddy 未接受草稿请求"); return; }
        NSTimeInterval deadline = [NSProcessInfo processInfo].systemUptime + 18.0;
        [self pollWorkbuddy:messageID token:token marker:marker deadline:deadline completion:completion];
    }];
}

+ (void)pollWorkbuddy:(NSString *)mid
               token:(NSString *)token
              marker:(NSString *)marker
            deadline:(NSTimeInterval)deadline
          completion:(void (^)(NSString *text, NSString *err))completion {
    NSTimeInterval remaining = deadline - [NSProcessInfo processInfo].systemUptime;
    if (remaining <= 0) { completion(nil, @"WorkBuddy 回复超时"); return; }
    NSURLComponents *endpoint = [NSURLComponents componentsWithString:WXRepWorkBuddyURL];
    endpoint.queryItems = @[[NSURLQueryItem queryItemWithName:@"message_id" value:mid]];
    [self requestJSON:endpoint.URL method:@"GET" secret:token body:nil timeout:MIN(remaining, 4.0)
           completion:^(id result, NSString *error) {
        if (error) { completion(nil, error); return; }
        NSDictionary *data = WXRepWorkBuddyData(result);
        if (!data) { completion(nil, @"WorkBuddy 无法查询回复"); return; }
        NSArray *messages = [data[@"messages"] isKindOfClass:[NSArray class]] ? data[@"messages"] : nil;
        for (id raw in messages.reverseObjectEnumerator) {
            NSDictionary *item = WXRepAIDict(raw);
            if (![item[@"role"] isEqual:@"assistant"] || ![item[@"msg_type"] isEqual:@"text"]) continue;
            // 增量列表可能含有其他会话的消息。只接受带本次标记的正文。
            NSString *text = WXRepWorkBuddyReply(item[@"content"], marker);
            if (text.length) { completion(text, nil); return; }
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self pollWorkbuddy:mid token:token marker:marker deadline:deadline completion:completion];
        });
    }];
}

#pragma mark - 草稿生成

+ (void)generateForCustomer:(WXRepCustomer *)c
                   useCache:(BOOL)useCache
                 completion:(void (^)(NSString *text, NSString *source))completion {
    NSString *prompt = c ? [self promptFor:c] : @"";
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
    NSString *cacheKey = c.wxid.length ? [NSString stringWithFormat:@"%@/%ld/%@",
        c.wxid, (long)provider, chain ? @"chain" : @"single"] : nil;
    NSArray *context = provider == 1 ? @[prompt] : @[prompt,
        WXRepAIShareableURL(primary), primaryModel,
        WXRepAIShareableURL(backup), backupModel];
    BOOL (^isDraft)(NSString *) = ^BOOL(NSString *text) {
        if (chain) return [self splitChain:text].count == 3;
        return text.length > 0 && [text rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location == NSNotFound;
    };
    void (^fallback)(void) = ^{
        NSString *cached = [self readCacheForKey:cacheKey context:context];
        BOOL valid = isDraft(cached);
        reply(valid ? cached : nil, valid ? @"缓存（24h）" : @"本地模板");
    };
    if (useCache) {
        NSString *cached = [self readCacheForKey:cacheKey context:context];
        if (isDraft(cached)) { reply(cached, @"缓存（24h）"); return; }
    }

    void (^accept)(NSString *, NSString *) = ^(NSString *text, NSString *source) {
        [self writeCache:text key:cacheKey context:context];
        reply(text, source);
    };
    if (provider == 1) {
        [self workbuddyRequest:WXRepAIStr(settings[@"wbToken"]) prompt:prompt
                    completion:^(NSString *text, NSString *error) {
            if (isDraft(text)) accept(text, @"AI · WorkBuddy");
            else fallback();
        }];
        return;
    }
    [self openAIRequest:primaryURL key:primaryKey model:primaryModel prompt:prompt
             completion:^(NSString *text, NSString *error) {
        if (isDraft(text)) { accept(text, @"AI 主通道"); return; }
        if (!backupURL.length || !backupKey.length) { fallback(); return; }
        [self openAIRequest:backupURL key:backupKey model:backupModel prompt:prompt
                 completion:^(NSString *alternate, NSString *backupError) {
            if (isDraft(alternate)) accept(alternate, @"AI 备用通道");
            else fallback();
        }];
    }];
}

#pragma mark - 连接测试和模型列表

static NSString *WXRepAIHttpMessage(NSInteger code) {
    if (code == 401) return @"API Key 错误或已失效（401）";
    if (code == 402) return @"账号余额不足（402）";
    if (code == 403) return @"没有权限访问该模型（403）";
    if (code == 404) return @"接口地址不存在，请检查地址（404）";
    if (code == 429) return @"请求太频繁，稍后再试（429）";
    if (code >= 500) return [NSString stringWithFormat:@"服务商暂时不可用（%ld）", (long)code];
    return [NSString stringWithFormat:@"HTTP %ld", (long)code];
}

static NSString *WXRepAIConnectionError(NSString *error) {
    if ([error hasPrefix:@"HTTP "]) return WXRepAIHttpMessage([[error substringFromIndex:5] integerValue]);
    return error;
}

+ (void)testConnectionWithBaseURL:(NSString *)url key:(NSString *)key
                            model:(NSString *)model
                       completion:(void (^)(BOOL ok, NSString *message))completion {
    [self openAIRequest:url key:key model:model prompt:@"请只回复 OK 两个字符"
             completion:^(NSString *text, NSString *error) {
        BOOL ok = text.length > 0;
        NSString *message = ok ? @"连接成功，Key 与模型可用" : WXRepAIConnectionError(error);
        if ([NSThread isMainThread]) completion(ok, message);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, message); });
    }];
}

+ (void)fetchModelsWithBaseURL:(NSString *)url key:(NSString *)key
                    completion:(void (^)(NSArray<NSString *> *models, NSString *err))completion {
    NSURL *endpoint = WXRepAICompatibleEndpoint(url, YES).URL;
    [self requestJSON:endpoint method:@"GET" secret:key body:nil timeout:18.0
           completion:^(id result, NSString *error) {
        if (error) { completion(nil, WXRepAIConnectionError(error)); return; }
        id list = [result isKindOfClass:[NSArray class]] ? result : WXRepAIDict(result)[@"data"];
        if (![list isKindOfClass:[NSArray class]]) { completion(nil, @"没有解析到模型列表"); return; }
        NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSet];
        for (id item in (NSArray *)list) {
            NSString *modelID = [item isKindOfClass:[NSString class]] ? item : WXRepAIStr(WXRepAIDict(item)[@"id"]);
            if (modelID.length) [ids addObject:modelID];
        }
        completion(ids.count ? ids.array : nil, ids.count ? nil : @"模型列表为空");
    }];
}

@end
