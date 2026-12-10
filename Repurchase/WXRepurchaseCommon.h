//
//  WXRepurchaseCommon.h
//  WeChatRepurchase
//  共用层：模型、只读主数据（带缓存）、自有存储（带缓存）、配置、模板库
//  纪律：对主插件 wxpoints_data.plist 只读，绝不写入；不引用主插件任何代码。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, WXRepState) {
    WXRepStateActive   = 0,  // 活跃 / 观察中：不提醒
    WXRepStateNear     = 1,  // 临近：进入提前提醒窗口
    WXRepStateDue      = 2,  // 该跟进：超过周期
    WXRepStateSleeping = 3,  // 沉睡：超过沉睡线
    WXRepStateNewVisit = 4,  // 新客回访
};

// v1.4.0 话术情形（只用于话术匹配与显示，绝不进 state 判定 / 今日名单 / 记账）。
// 由同一批客户数据派生出 8 类；比五状态更细，专门解决「刚进货的客户显示老客户话术」。
typedef NS_ENUM(NSInteger, WXRepScene) {
    WXRepSceneJustBought     = 0,  // 刚进货期（免打扰期内）
    WXRepSceneObserving      = 1,  // 观察中（周期不可信）
    WXRepSceneNewVisitPending= 2,  // 新客待回访（未满回访天数）
    WXRepSceneActive         = 3,  // 活跃
    WXRepSceneNear           = 4,  // 临近
    WXRepSceneDue            = 5,  // 该跟进
    WXRepSceneSleeping       = 6,  // 沉睡
    WXRepSceneNewVisit       = 7,  // 新客回访
};

@interface WXRepCustomer : NSObject
@property (nonatomic, copy)   NSString *wxid;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, strong) NSDate   *lastPurchase;
@property (nonatomic, assign) NSInteger purchaseCount;     // 采购「日」数（同日多笔合并）
@property (nonatomic, assign) double    avgCycleDays;      // 可信周期，0 = 样本不足/不可信
@property (nonatomic, strong) NSDate   *predictedDate;
@property (nonatomic, strong) NSDate   *scheduledFollowUp;
@property (nonatomic, assign) WXRepState state;
@property (nonatomic, assign) NSInteger daysSince;
@property (nonatomic, assign) NSInteger points;
@property (nonatomic, assign) NSInteger meters;
@property (nonatomic, copy)   NSString *reason;            // 建议打法
@property (nonatomic, copy)   NSString *basis;             // 判定依据（可自证）
@property (nonatomic, copy)   NSString *dayKeys;           // 最近采购日，逗号分隔
@property (nonatomic, copy)   NSString *gaps;              // 有效间隔，逗号分隔
@property (nonatomic, assign) BOOL      cycleTrusted;      // 周期是否可信
@property (nonatomic, strong) NSArray  *records;
@property (nonatomic, assign) double    urgency;
@property (nonatomic, copy)   NSString *valueTier;     // v1.2.0 价值分层：高价值/中价值/潜力（只显示，不进判断）
@property (nonatomic, copy)   NSString *currentLevelName;   // 当前会员等级名（只读展示与提示词）
@property (nonatomic, assign) NSInteger nearUpgradeGap;     // 距离下一等级差额（米，0 表示已满级或未临近）
@property (nonatomic, copy)   NSString *nearUpgradeTarget;  // 下一等级名
@property (nonatomic, copy)   NSString *nearUpgradeBenefit; // 下一等级升级福利
@property (nonatomic, assign) BOOL      redeemReady;        // 积分达到可兑礼提醒门槛
@end

@interface WXRepCommon : NSObject

+ (UIColor *)tintColor;
+ (NSString *)stateTitle:(WXRepState)s;
+ (UIColor  *)stateColor:(WXRepState)s;
+ (NSString *)stateKey:(WXRepState)s;

+ (NSCalendar *)businessCalendar;
+ (NSDate   *)parseDate:(NSString *)s;
+ (NSString *)dayKey:(NSDate *)d;
+ (NSString *)todayKey;
+ (NSString *)formatDate:(NSDate *)d;
+ (NSString *)shortDate:(NSDate *)d;        // MM-dd
+ (NSDate   *)dateFromDayKey:(NSString *)k;
+ (NSInteger)calendarDaysFrom:(NSDate *)from to:(NSDate *)to;  // 自然日差，不受时分秒影响
+ (NSMutableDictionary *)overrides;

/// 集成版读取会员账本的不可变快照，独立运行时读取已落盘的账本。
+ (void)setLedgerReader:(NSDictionary *(^)(void))reader version:(NSUInteger (^)(void))version;
+ (void)setLevelsReader:(NSArray *(^)(void))reader;
+ (NSArray *)readMemberLevels;
+ (NSDictionary *)readMainDatabase;
+ (NSUInteger)mainDataVersion;
+ (NSUInteger)ownDataVersion;
+ (void)invalidateCaches;
+ (void)invalidateMainDataCache;

/// 自有数据（独立目录，可写）
+ (NSString *)ownDirectory;
+ (NSString *)followupPath;
+ (NSMutableDictionary *)readOwnStore;
+ (BOOL)writeOwnStore:(NSDictionary *)d;

/// 配置（用户拍板默认值）
+ (NSInteger)advanceDays;        // 3  提前提醒
+ (NSInteger)newVisitDays;       // 3  新客回访（3~4 天）
+ (NSInteger)newSecondOrderDays; // 15 新客促二单
+ (NSInteger)newSleepDays;       // 30 新客沉睡线
+ (NSInteger)followCooldownDays; // 5  跟进防骚扰冷却（普通）
+ (NSInteger)sleepCooldownDays;  // 14 跟进防骚扰冷却（沉睡）
+ (NSInteger)redeemHintPoints;   // 500 积分够换礼提醒门槛（0=关闭）
+ (double)sleepMultiplier;       // 1.5 沉睡线
+ (NSInteger)graceDays;          // 3  刚成交免打扰（最高优先级）
+ (NSInteger)minCycleDays;       // 7  可信周期下限
+ (void)setNumberSetting:(double)v forKey:(NSString *)key;
+ (NSString *)monthlyPromoHook;
+ (void)setMonthlyPromoHook:(NSString *)hook;
+ (NSString *)aiPromptRequirement;
+ (void)setAiPromptRequirement:(NSString *)req;
+ (NSArray<NSDictionary *> *)aiWebSites;
+ (void)setAiWebSites:(NSArray<NSDictionary *> *)sites;
+ (NSInteger)defaultAiWebSiteIndex;
+ (void)setDefaultAiWebSiteIndex:(NSInteger)idx;
+ (NSDictionary *)defaultAiWebSite;
+ (NSArray<NSDictionary *> *)customPersonas;
+ (void)setCustomPersonas:(NSArray<NSDictionary *> *)personas;
+ (BOOL)ballEnabled;
+ (void)setBallEnabled:(BOOL)b;
+ (BOOL)autoCollapseEnabled;          // v1.1.4 不用时缩到侧边，默认开
+ (void)setAutoCollapseEnabled:(BOOL)b;
+ (NSString *)customNameForWxid:(NSString *)wxid;
+ (void)setCustomName:(NSString *)n forWxid:(NSString *)wxid;
+ (NSString *)customerTagsForWxid:(NSString *)wxid;
+ (void)setCustomerTags:(NSString *)tags forWxid:(NSString *)wxid;

/// 客户级覆盖（只存自有数据，不改主数据、不改算法默认）
+ (double)manualCycleForWxid:(NSString *)wxid;        // 0 = 未设置
+ (void)setManualCycle:(double)d forWxid:(NSString *)wxid;
+ (BOOL)isMutedForWxid:(NSString *)wxid;              // 永久静音或静音未到期
+ (NSInteger)muteDaysLeftForWxid:(NSString *)wxid;    // -1 永久 / 0 无 / >0 剩余天数
+ (void)setMuteDays:(NSInteger)days forWxid:(NSString *)wxid;  // <=0 清除；999 永久
+ (void)clearOverrideForWxid:(NSString *)wxid;
+ (NSArray<NSString *> *)mutedCustomerWxids;

/// 跟进标记
+ (BOOL)isFollowedToday:(NSString *)wxid;
+ (BOOL)markFollowed:(NSString *)wxid note:(NSString *)note name:(NSString *)name;
+ (BOOL)saveFollowUpForWxid:(NSString *)wxid name:(NSString *)name result:(NSString *)result
                      note:(NSString *)note nextDate:(NSDate *)nextDate;
+ (BOOL)updateFollowHistoryMatchingWxid:(NSString *)wxid stamp:(NSString *)stamp
                                 result:(NSString *)result note:(NSString *)note;
+ (BOOL)deleteFollowHistoryMatchingWxid:(NSString *)wxid stamp:(NSString *)stamp;
+ (BOOL)clearAllFollowHistory;
+ (BOOL)factoryResetAllData;
+ (NSString *)exportFollowHistoryCSVPath;
+ (NSDictionary *)latestFollowUpForWxid:(NSString *)wxid;
+ (BOOL)scheduleFollowUpForWxid:(NSString *)wxid on:(NSDate *)date;
+ (NSString *)scheduledFollowUpDayForWxid:(NSString *)wxid;
+ (BOOL)reconcileCustomerAliases:(NSDictionary<NSString *, NSString *> *)aliases;
+ (NSArray *)followHistory;
+ (NSString *)nameForHistoryWxid:(NSString *)wxid;

/// 话术模板库（五状态各 3 条，用户可编辑）
+ (NSArray *)templatesForState:(WXRepState)s;
+ (void)setTemplates:(NSArray *)t forState:(WXRepState)s;

#pragma mark - v1.4.0 话术情形（8 类，独立存储，不碰 state 模板库）
+ (NSString *)sceneTitle:(WXRepScene)scene;
+ (NSString *)sceneKeyStr:(WXRepScene)scene;
+ (NSArray<NSNumber *> *)allScenes;                 // 展示顺序
+ (NSArray *)templatesForScene:(WXRepScene)scene;   // 无自定义时回落默认
+ (void)setTemplates:(NSArray *)t forScene:(WXRepScene)scene;
+ (NSArray *)defaultTemplatesForScene:(WXRepScene)scene;

// 变量化：把 {称呼}{距上次}{累计}{周期} 替换为真实主数据值（只读）
+ (NSString *)renderTemplate:(NSString *)tpl forCustomer:(WXRepCustomer *)c;

// 使用次数（点「复制并去聊天」才 +1；排行只影响显示顺序）
+ (NSUInteger)useCountForScene:(WXRepScene)scene text:(NSString *)text;
+ (void)bumpUseCountForScene:(WXRepScene)scene text:(NSString *)text;

// AI 采用进库：同情形同内容去重
+ (BOOL)adoptText:(NSString *)text forScene:(WXRepScene)scene;

@end
