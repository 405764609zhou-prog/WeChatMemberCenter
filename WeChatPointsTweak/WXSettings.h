//
//  WXSettings.h
//  WeChatPoints
//
//  运行时配置：指令词、会员等级、客户通知、安全开关。存 plist，可在微信内面板里改。
//

#import <Foundation/Foundation.h>

@interface WXSettings : NSObject

+ (instancetype)shared;

#pragma mark - 指令
@property (nonatomic, copy) NSString *prefix;
@property (nonatomic, copy) NSArray<NSString *> *addKeywords;
@property (nonatomic, copy) NSArray<NSString *> *subKeywords;
@property (nonatomic, copy) NSArray<NSString *> *queryCommands;
@property (nonatomic, copy) NSArray<NSString *> *exportCommands;
@property (nonatomic, copy) NSString *aliasCommand;
@property (nonatomic, copy) NSString *settingsCommand;
@property (nonatomic, copy) NSArray<NSString *> *quickNotes;

#pragma mark - 会员等级（min = 达到该等级所需累计米数）
@property (nonatomic, copy) NSArray<NSDictionary *> *levels;

#pragma mark - 基础开关
@property (nonatomic, assign) BOOL floatingBallEnabled;
@property (nonatomic, assign) BOOL swallowCommand;              // 收消息回调里吞掉本地显示（兜底）
@property (nonatomic, assign) BOOL interceptBeforeSend;         // 方案A：发送前拦截，客户收不到指令
@property (nonatomic, assign) BOOL inputReactive;               // 方案C（主）：输入完整指令即记账并替换输入框
@property (nonatomic, assign) BOOL showReceipt;
@property (nonatomic, assign) BOOL writeCSV;
@property (nonatomic, assign) BOOL duplicateConfirm;
@property (nonatomic, assign) NSInteger duplicateWindowSeconds;
@property (nonatomic, assign) BOOL testMode;

#pragma mark - 客户通知
@property (nonatomic, assign) BOOL autoFillNotice;
@property (nonatomic, assign) BOOL clearCommandInput;
@property (nonatomic, copy)   NSString *noticeTemplate;      // 加分/登记模板
@property (nonatomic, copy)   NSString *subNoticeTemplate;   // 减分/调整模板
@property (nonatomic, assign) NSUInteger salutationOptions;  // WXNoticeSalutationOptions
@property (nonatomic, copy)   NSString *salutationFallback;  // 默认“老板”
@property (nonatomic, assign) BOOL showRankInNotice;
@property (nonatomic, copy) NSString *noticeRankTitle;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *noticeFieldTitles;
@property (nonatomic, assign) BOOL showUpgradeReminder;
@property (nonatomic, assign) BOOL showMemberLinkInNotice;
@property (nonatomic, copy) NSString *memberLinkTemplate;

#pragma mark - 自定义展示区（元素：title/content/enabled）
@property (nonatomic, copy) NSArray<NSDictionary *> *customBlocks;

#pragma mark - 复购提醒
@property (nonatomic, assign) BOOL repurchaseEnabled;
@property (nonatomic, assign) NSInteger repurchaseDays;

#pragma mark - v0.5 新增
@property (nonatomic, assign) NSInteger schemaVersion;              // 配置结构版本，用于升级迁移
@property (nonatomic, copy)   NSDictionary<NSString *, NSNumber *> *protectedActions; // 动作key -> 是否需要密码
@property (nonatomic, copy)   NSArray<NSString *> *customerTags;    // 客户标签预设

#pragma mark - v0.6 新增：文案块排序 / 后台板块排序
@property (nonatomic, assign) BOOL noticeUseBlocks;                  // YES=分块模式（可排序）
@property (nonatomic, copy)   NSArray<NSDictionary *> *noticeBlocks;     // 加分文案块（有序）
@property (nonatomic, copy)   NSArray<NSDictionary *> *subNoticeBlocks;  // 减分文案块（有序）
@property (nonatomic, copy)   NSArray<NSString *> *sectionOrder;         // 后台板块显示顺序

#pragma mark - v0.8 新增：模板库 / 文案块空行
@property (nonatomic, copy)   NSArray<NSDictionary *> *noticeTemplates;      // 模板库：[{name,addText,subText}]
@property (nonatomic, copy)   NSString *activeTemplateName;                  // 当前启用的模板名
@property (nonatomic, assign) BOOL blockSpacing;                             // 文案块之间是否空一行（默认NO紧凑）

#pragma mark - v0.9 新增：升级文案自定义 / 客户指令权限
@property (nonatomic, copy) NSString *upgradeReminderTemplate;  // {升级提醒} 内容，空=用默认
@property (nonatomic, copy) NSString *upgradeBenefitTemplate;   // {升级福利} 内容，空=用默认

/// 应用模板库里指定名称的模板到 noticeTemplate/subNoticeTemplate（返回是否找到）
- (BOOL)applyTemplateNamed:(NSString *)name;
- (BOOL)updatePurchasePresetNamed:(NSString *)name text:(NSString *)text;

/// 把文案块恢复为默认（加分+减分）
- (void)restoreDefaultNoticeBlocks;
/// 把板块顺序恢复为默认
- (void)restoreDefaultSectionOrder;

/// 某动作是否需要密码保护（未配置则用默认值）
- (BOOL)isActionProtected:(NSString *)actionKey;

/// 一次性迁移：旧版本配置 -> 当前版本（替换旧通知模板等），返回是否发生了迁移
- (BOOL)migrateIfNeeded;

/// 把通知模板恢复为 v0.4 定稿默认（解决旧模板残留问题）
- (void)restoreDefaultTemplates;

#pragma mark - 操作
- (void)load;
/// 仅在全量导入成功后使用，防止旧机等级副本覆盖导入值。
- (void)loadImportedSettings;
- (BOOL)save;
- (BOOL)saveMemberLevels:(NSArray<NSDictionary *> *)levels;
@property (nonatomic, assign) NSInteger referralPointsPerPerson;
@property (nonatomic, assign) BOOL showReferralCountInNotice;
@property (nonatomic, assign) BOOL showFreightBalanceInNotice;
@property (nonatomic, assign) BOOL showFreightExpiryInNotice;
+ (NSString *)refreshedPurchaseNoticeTemplate;
- (NSString *)freightNoticeForEntry:(NSDictionary *)entry customer:(NSString *)customer;
@property (nonatomic, assign) BOOL alwaysShowShippingBanner;        // 下单后无论是否已有地址均弹粘贴地址横幅（默认 YES）
@property (nonatomic, assign) NSInteger autoSyncIntervalMinutes;    // 定时自动双向同步频率（分钟，0=关闭，默认 5）
@property (nonatomic, assign) NSInteger autoResyncIntervalHours;    // 定时自动全量校对周期（小时，0=关闭，默认 24）
@property (nonatomic, copy) NSString *topTierNotice;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *memberNoticeTemplates;
- (NSString *)memberNoticeTemplateForKind:(NSString *)kind;
- (NSString *)previewMemberNoticeForKind:(NSString *)kind templateText:(NSString *)text;
- (NSString *)purchaseNoticeTemplate;
+ (NSArray<NSString *> *)noticeFieldTitleTokens;
- (BOOL)savePurchaseNoticeTemplate:(NSString *)text;
- (NSString *)previewPurchaseNoticeTemplate:(NSString *)text;
- (NSString *)memberNoticeForKind:(NSString *)kind customer:(NSString *)customer
                           delta:(NSInteger)delta meters:(NSInteger)meters preview:(BOOL)preview;
- (NSString *)memberNoticeForKind:(NSString *)kind customer:(NSString *)customer
                           delta:(NSInteger)delta meters:(NSInteger)meters preview:(BOOL)preview
                    referralCount:(NSUInteger)referralCount referralRate:(NSUInteger)referralRate;
- (void)resetDefaults;

/// 按“累计米数”返回所处等级（兼容旧方法名）
- (NSDictionary *)levelForMeters:(NSInteger)meters;
- (NSDictionary *)levelForPoints:(NSInteger)points;

/// 下一等级；已是最高等级返回 nil
- (NSDictionary *)nextLevelForMeters:(NSInteger)meters;

- (NSString *)fullCommand:(NSString *)cmd;

/// 按当前数据渲染客户通知（会写数据的场景：调用发生在记账后）
- (NSString *)renderNoticeForWxid:(NSString *)wxid
                            delta:(NSInteger)delta
                           meters:(NSInteger)meters
                             note:(NSString *)note;

/// 支持加分/减分模板
- (NSString *)renderNoticeForWxid:(NSString *)wxid
                            delta:(NSInteger)delta
                           meters:(NSInteger)meters
                             note:(NSString *)note
                            isAdd:(BOOL)isAdd;

/// 测试模式预览：不读取“写入后”的数据，而是用当前值 + 本次增减模拟
- (NSString *)previewNoticeForWxid:(NSString *)wxid
                             delta:(NSInteger)delta
                            meters:(NSInteger)meters
                              note:(NSString *)note
                             isAdd:(BOOL)isAdd;

/// 渲染任意会员专属链接模板（替换 {专属短链}，缺失占位符时自动换行兜底追加短链）
+ (NSString *)renderMemberLinkTemplate:(NSString *)templateText forLink:(NSString *)shortLink;
/// 渲染会员专属链接发送文案（替换 {专属短链}，缺失占位符时自动换行兜底追加短链）
- (NSString *)renderMemberLinkMessageForLink:(NSString *)shortLink;

/// 管理面板里的模板预览（固定示例数据，不依赖当前客户）
- (NSString *)previewNoticeText;

+ (NSString *)defaultSettingsPath;
- (NSString *)settingsPath;
- (BOOL)performBackupRestoreWithSettingsLock:(BOOL (^)(void))restore;

/// 仅按已入账的销售单或最近拿货记录渲染，不创建流水。
- (NSString *)purchaseNoticeForCustomer:(NSString *)customer orderID:(NSString *)orderID;
- (void)prepareNoticeLinkForCustomer:(NSString *)customer enabled:(BOOL)enabled completion:(void (^)(void))completion;
@end
