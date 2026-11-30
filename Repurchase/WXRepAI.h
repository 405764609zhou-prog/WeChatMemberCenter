//
//  WXRepAI.h
//  WeChatRepurchase
//  复购判断在本地。远程生成使用情形、状态、采购摘要和口吻。
//  称呼由界面在设备上填入。微信号、客户姓名、完整手机号和交易明细留在设备上，模型请求不传聊天记录。
//  统一采用标准 OpenAI 兼容协议（Chat Completions API），支持多套免费/付费模型配置与主备切换，均可回落到缓存或本地模板。
//

#import <Foundation/Foundation.h>
#import "WXRepurchaseCommon.h"

@interface WXRepAIService : NSObject

#pragma mark - 通道配置
// provider: -1 = 只用本地模板（默认）；0 = OpenAI 兼容 API
+ (NSInteger)aiProvider;
+ (void)setAiProvider:(NSInteger)p;
+ (NSString *)aiProviderTitle;
+ (void)activateDeepSeekWithKey:(NSString *)key completion:(void (^)(BOOL ok, NSString *message))completion;

// 服务商预设（国内直连免费/付费 + 海外免费聚合）
+ (NSArray<NSDictionary *> *)presetTemplates;
+ (NSArray<NSString *> *)presets;
+ (void)applyPreset:(NSInteger)index;

+ (NSString *)aiBaseURL;
+ (void)setAiBaseURL:(NSString *)s;
+ (NSString *)aiKey;
+ (void)setAiKey:(NSString *)s;
+ (NSString *)aiModel;
+ (void)setAiModel:(NSString *)s;

// 备用通道（自定义转链接），主通道失败或 429 限流时自动切换
+ (NSString *)aiBackupBaseURL;
+ (void)setAiBackupBaseURL:(NSString *)s;
+ (NSString *)aiBackupKey;
+ (void)setAiBackupKey:(NSString *)s;

// API Key 脱敏显示（如 sk-1234****abcd）
+ (NSString *)maskedKey:(NSString *)key;

// 口吻：0 热情 / 1 稳重 / 2 简短
+ (NSInteger)aiTone;
+ (void)setAiTone:(NSInteger)t;
+ (NSString *)aiToneTitle;

#pragma mark - 生成（completion 一定在主线程回调）
// useCache=NO 用于「换一条」，先尝试重新生成，服务失败时可回落到有效缓存。
+ (void)generateForCustomer:(WXRepCustomer *)c
                   useCache:(BOOL)useCache
                 completion:(void (^)(NSString *text, NSString *source))completion;

// 支持传入要避开的上一条草稿与轮换序号，防止「换一句」重复同一句式
+ (void)generateForCustomer:(WXRepCustomer *)c
                 avoidDraft:(NSString *)avoidDraft
              variationSeed:(NSUInteger)seed
                   useCache:(BOOL)useCache
                 completion:(void (^)(NSString *text, NSString *source))completion;

// 最近一次请求失败的可读报错（如 401/402/404/429），供界面给出具体定位提示
+ (NSString *)lastErrorMessage;

// 默认角色名称与全面的人设/情绪/8阶段破冰规则
+ (NSString *)defaultRoleName;
+ (NSString *)defaultRoleFocus;

// 本地模板兜底（永远有结果）
+ (NSString *)localTemplateFor:(WXRepCustomer *)c;

#pragma mark - v1.4.0 递进话术链 / 连接测试 / 获取模型
// 一次生成「铺垫→跟进→促成」三条草稿，返回可通过本地模板渲染器填入称呼的字符串数组。
+ (void)generateChainForCustomer:(WXRepCustomer *)c
                        useCache:(BOOL)useCache
                      completion:(void (^)(NSArray<NSString *> *lines, NSString *source))completion;

// 测试连接：用当前主通道地址/Key 发一条最小请求，直译错误码（key 错/余额不足/地址错）
+ (void)testConnectionWithBaseURL:(NSString *)url key:(NSString *)key
                            model:(NSString *)model
                       completion:(void (^)(BOOL ok, NSString *message))completion;

// 获取模型列表：GET {base}/models，返回模型 id 数组（自动把 chat/completions 换成 models）
+ (void)fetchModelsWithBaseURL:(NSString *)url key:(NSString *)key
                    completion:(void (^)(NSArray<NSString *> *models, NSString *err))completion;

#pragma mark - 可管理模型条目
// 每条模型 = @{name, baseURL, key, model}。列表 + 主/备双槽位；旧的单条配置自动兼容为首个条目。
+ (NSArray<NSDictionary *> *)models;
+ (void)setModels:(NSArray<NSDictionary *> *)models;
+ (NSInteger)activeModelIndex;          // 主槽位
+ (void)setActiveModelIndex:(NSInteger)i;
+ (NSInteger)backupModelIndex;          // 备用槽位，-1 = 未启用
+ (void)setBackupModelIndex:(NSInteger)i;
+ (NSDictionary *)modelAt:(NSInteger)i;

// 空白输入框仅沿用同源地址原有的 Key。换服务商需显式填写新 Key。
+ (NSString *)keyForEndpoint:(NSString *)endpoint entered:(NSString *)entered
                    savedKey:(NSString *)savedKey savedEndpoint:(NSString *)savedEndpoint;

// 导出可复制的模型设置。密钥、令牌、地址的登录信息及查询参数留在原设备。
+ (NSString *)exportConfigText;
+ (BOOL)importConfigText:(NSString *)text;

#pragma mark - 缓存
+ (void)clearCache;
+ (NSString *)cacheInfo;

@end
