//
//  WXPointsStore.h
//  WeChatPoints
//
//  纯本地数据存储：plist 主库 + CSV 流水。不联网、不发任何请求。
//

#import <Foundation/Foundation.h>
#import "WXOrderStore.h"

FOUNDATION_EXPORT BOOL WXMemberRecoveryBlocked(void);

FOUNDATION_EXPORT NSString * const WXMemberCustomerDidMergeNotification;
FOUNDATION_EXPORT NSString * const WXPointsDidPullCloudNotification;

/// 延迟写盘（备注/标签/查询权限等 300ms 合并写盘）重试一次后仍失败时发出，主线程。
/// Tweak.m 监听后弹窗提示。不要用它做记账判断——主记账路径是同步写盘，不走这里。
FOUNDATION_EXPORT NSString * const WXMemberDelayedSaveFailedNotification;

@interface WXPointsRecord : NSObject
@property (nonatomic, copy)   NSString *date;
@property (nonatomic, assign) NSTimeInterval stamp;
@property (nonatomic, assign) NSInteger delta;
@property (nonatomic, assign) NSInteger meters;
@property (nonatomic, copy)   NSString *note;
@property (nonatomic, copy)   NSString *raw;
@property (nonatomic, copy)   NSString *kind;
@property (nonatomic, copy) NSString *recordID;
@property (nonatomic, assign) BOOL reversed;
@property (nonatomic, assign) BOOL fromCloud;
@property (nonatomic, copy) NSString *cloudRep;
@property (nonatomic, assign) NSUInteger referralCount;
@property (nonatomic, assign) NSUInteger referralRate;
@end

@interface WXPointsStore : NSObject

+ (instancetype)sharedStore;

/// 记一笔。wxid 是客户的微信 ID；delta 可正可负；note 是原始指令文本。
- (BOOL)addDelta:(NSInteger)delta forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw;

/// 原子保存一笔流水。写入失败时回滚内存变更并返回 NO。
- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw;
- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind error:(NSError **)error;
- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind
   effectiveDate:(NSDate *)effectiveDate error:(NSError **)error;
- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind effectiveDate:(NSDate *)effectiveDate
   referralCount:(NSUInteger)count referralRate:(NSUInteger)rate error:(NSError **)error;
- (BOOL)reverseRecord:(NSString *)recordID forWxid:(NSString *)wxid error:(NSError **)error;
- (NSUInteger)referralCountForWxid:(NSString *)wxid;
/// 该客户推荐类流水的 delta 之和（推荐奖励共多少积分）。只算现存流水（受 500 条上限影响）；
/// 从没推荐过返回 0。已撤销的推荐流水不计入。
- (NSInteger)referralPointsForWxid:(NSString *)wxid;
- (NSUInteger)redemptionCountForWxid:(NSString *)wxid;
- (NSString *)customerQueryReplyForWxid:(NSString *)wxid;
- (NSString *)customerQueryReplyForWxid:(NSString *)wxid contactWxid:(NSString *)contactWxid;

/// 客户当前积分
- (NSInteger)pointsForWxid:(NSString *)wxid;

/// 累计采购米数（布料生意用）
- (NSInteger)metersForWxid:(NSString *)wxid;

/// 增加累计米数（可正可负，退货场景）
- (void)addMeters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note;

/// 排名（按积分降序，1 开始）。总客户数通过 totalCount 取。
- (NSUInteger)rankForWxid:(NSString *)wxid;

/// 客户总数
- (NSUInteger)totalCount;

/// 客户最近 n 条流水（最新在前）
- (NSDictionary *)latestStandalonePurchase:(NSString *)wxid;
- (NSArray<WXPointsRecord *> *)recordsForWxid:(NSString *)wxid limit:(NSUInteger)limit;

/// 客户全部有效采购记录的最新时间（覆盖全部内存流水及已归档历史流水，不受 500 条截取限制）
- (NSDate *)latestEffectivePurchaseDateForWxid:(NSString *)wxid;

/// 给客户设置备注名
- (void)setAlias:(NSString *)alias forWxid:(NSString *)wxid;
- (NSDictionary<NSString *, NSString *> *)shippingForWxid:(NSString *)wxid;
- (BOOL)updateShipping:(NSDictionary<NSString *, NSString *> *)fields forWxid:(NSString *)wxid;
+ (NSString *)shippingProvinceFromAddress:(NSString *)address;

/// 客户备注名（没设则返回 wxid 后 8 位）
- (NSString *)aliasForWxid:(NSString *)wxid;

/// 客户标签（数组）。设置/读取
- (void)setTags:(NSArray<NSString *> *)tags forWxid:(NSString *)wxid;
- (NSArray<NSString *> *)tagsForWxid:(NSString *)wxid;

#pragma mark - 客户指令权限（v0.9）
/// 是否允许该客户主动发 #查询/#积分 查询自己的信息（默认 NO，需老板逐个授权）
- (BOOL)queryAllowedForWxid:(NSString *)wxid;
/// 取该客户当前有效的商城认领码（6 位，10 分钟有效）：有未过期、未使用的就复用，
/// 没有才生成新的并同步落盘。落盘失败返回 nil（调用方应提示重试，不要展示旧码）。
/// 注意：这是本机签发的码，后端上线后由后端校验一次一用；本机只负责生成与复用。
- (NSString *)claimCodeForWxid:(NSString *)wxid;
/// 强制重新生成该客户的认领码（补发入口用，不复用未过期的旧码）：
/// 生成新 6 位码、10 分钟有效并同步落盘；落盘失败返回 nil。
- (NSString *)regenerateClaimCodeForWxid:(NSString *)wxid;
/// 该客户当前认领码的过期时间（与 claimCodeForWxid 返回的码对应；无码返回 nil）。
/// 供同步模块把码哈希连同过期时间推给后端。
- (NSDate *)claimCodeExpiresAtForWxid:(NSString *)wxid;
- (void)setQueryAllowed:(BOOL)allowed forWxid:(NSString *)wxid;

#pragma mark - 同步资料（H3）与专链（#会员）

/// 同步事件要带的客户资料：只含账本里已有的非空值 @{@"alias", @"province", @"city"}，
/// 没有的值不出现（后端收到空值不覆盖已有值）。alias 只取老板手填的备注名，
/// 不取通讯录名 / wxid 后 8 位兜底，避免无意义的值污染后端。
- (NSDictionary<NSString *, NSString *> *)syncProfileForWxid:(NSString *)wxid;
/// 该客户收货地址里的省份（短名，如“浙江”），没有返回 @""。
- (NSString *)provinceForWxid:(NSString *)wxid;
/// 该客户收货地址里的城市（如“杭州市”），没有返回 @""。
- (NSString *)cityForWxid:(NSString *)wxid;
/// 从一段收货地址里解析城市（如“浙江省杭州市西湖区…”->“杭州市”）；解析不出返回 @""。
+ (NSString *)cityFromAddress:(NSString *)address;

/// 该客户的专链 token（32 位十六进制随机串），没有返回 nil。
/// token 明文只存本机客户记录，绝不记日志、不随认领码通道发送。
- (NSString *)memberLinkTokenForWxid:(NSString *)wxid;
/// 保存后端下发或本机生成的专链 token（连同创建时间一起落盘）；落盘失败返回 NO。
- (BOOL)setMemberLinkToken:(NSString *)token forWxid:(NSString *)wxid createdAt:(NSDate *)createdAt;
/// 生成一个新的专链 token（16 字节随机数转 hex）并落盘保存，返回 token；失败返回 nil。
- (NSString *)generateMemberLinkTokenForWxid:(NSString *)wxid;
/// 该客户专链 token 的创建时间（推送模式 body 的 created_at 用），没有返回 nil。
- (NSDate *)memberLinkCreatedAtForWxid:(NSString *)wxid;
/// 该客户的专链完整链接（kWXMemberMallURL + ?t=token），没有 token 返回 nil。
- (NSString *)memberLinkForWxid:(NSString *)wxid;
/// 校验是否为合法且匹配当前受信任商城域名的 3 位专属短链（如 https://zyibo.cn/abU）。
+ (BOOL)isValidMemberShortLink:(NSString *)link;
/// 本地缓存的 3 位专属短链（不阻塞网络），无缓存或无效返回 nil。
- (NSString *)memberShortLinkForWxid:(NSString *)wxid;
/// 写入或清除本地缓存的 3 位专属短链；落盘失败返回 NO。
- (BOOL)setMemberShortLink:(NSString *)link forWxid:(NSString *)wxid;
/// 按云端下发的有效短链映射批量刷新本地缓存（complete=YES 时清理不在映射中的已撤销短链；complete=NO 时仅清理 revokedWxids 指定的撤销客户）。
- (BOOL)syncMemberShortLinks:(NSDictionary<NSString *, NSString *> *)links
                    complete:(BOOL)complete
                revokedWxids:(NSArray<NSString *> *)revokedWxids;
/// 兼容旧签名（默认 complete=YES）。
- (BOOL)syncMemberShortLinks:(NSDictionary<NSString *, NSString *> *)links;

#pragma mark - 待补发认领码（M-N2/M10）

/// 新客户入会弹窗超时未弹出时登记：该客户的认领码待补发（工作台/客户页可补发）。
- (void)markClaimCodePendingForWxid:(NSString *)wxid;
/// 认领码已补发（弹窗已展示）后清除待补发登记。
- (void)clearPendingClaimCodeForWxid:(NSString *)wxid;
/// 全部待补发认领码的客户 wxid 列表。
- (NSArray<NSString *> *)pendingClaimCodeWxids;

/// 本地全部账本记录转成的同步事件（含已撤销流水的反向补偿事件 kind=@"reverse"，
/// 供全量重推用；不含认领码、专链及云端拉取的 fromCloud 记录）。已归档到 CSV 的溢出流水不在其中。
- (NSArray<NSDictionary *> *)allSyncEvents;

/// 幂等应用从云端拉取到的事件（商城兑换扣分、周榜奖励、荣誉奖励、后台调账），返回本次实际新增入账条数。
- (NSUInteger)applyCloudEvents:(NSArray<NSDictionary *> *)events;
- (NSDictionary *)addOrderMeters:(NSInteger)meters freightDebitCents:(NSInteger)cents
                          forWxid:(NSString *)wxid note:(NSString *)note error:(NSError **)error;
- (NSDictionary<NSString *, NSNumber *> *)cloudCheckpoints;
- (BOOL)resetCloudCheckpointsForSourceRebind:(NSError **)error;
- (NSDictionary<NSString *, NSDictionary *> *)pendingTransactionSyncOperations;
- (void)acknowledgeTransactionSyncOperation:(NSString *)operationID;
- (BOOL)applyCloudPage:(NSArray<NSDictionary *> *)events scope:(NSString *)scope
           fromCursor:(long long)cursor throughCursor:(long long)nextCursor
              applied:(NSUInteger *)applied error:(NSError **)error;
/// 补齐本机已存在客户的历史。只追加核对通过的缺失记录，不改变拉取游标。
- (NSArray<NSString *> *)customersNeedingHistory;
- (BOOL)restoreCustomerHistory:(NSDictionary *)history scope:(NSString *)scope
                         added:(NSUInteger *)added error:(NSError **)error;
- (BOOL)hasSeenCloudRecordID:(NSString *)recordID;

/// 把一个客户的全部数据（积分/米数/流水/备注/标签/权限）合并进另一个客户，删除源客户。
/// 用于修复"同一人被记成两条（占位客户 + 真实客户）"的问题。返回是否成功。
- (BOOL)mergeWxid:(NSString *)sourceWxid intoWxid:(NSString *)targetWxid;
- (BOOL)rollbackOrderCustomerMergeFrom:(NSString *)sourceWxid to:(NSString *)targetWxid;
/// orderSnapshot returns nil when the module cannot be read. Global catalog mutations pass nil for wxid.
- (NSDictionary *)orderSnapshot;
- (BOOL)commitOrderForCustomer:(NSString *)wxid mutation:(WXOrderMutation)mutation error:(NSError **)error;
- (BOOL)saveOrderParameters:(NSDictionary *)parameters error:(NSError **)error;
#if WX_SMOKE_TEST
+ (void)failOrderWriteAfterStepForSmoke:(NSInteger)step;
#endif

/// 合并后旧 wxid 的解析：客户若还用旧标识发查询，自动映射到合并后的客户，
/// 保证授权、积分、流水都能读到合并后的数据。没有映射时原样返回。
- (NSString *)resolvedWxidForWxid:(NSString *)wxid;
- (NSDictionary<NSString *, NSString *> *)mergedCustomerAliases;

/// 彻底删除一个客户（先自动备份、记日志、落盘）。用于清掉 0 分占位客户。
- (BOOL)deleteWxid:(NSString *)wxid;

/// 全部客户 wxid 列表（按积分降序），供后台客户管理用
- (NSArray<NSString *> *)allWxidsSortedByPoints;

/// 生成"某人积分详情"的弹出文本
- (NSString *)summaryForWxid:(NSString *)wxid;

/// 生成所有客户的汇总文本
- (NSString *)summaryAll;

/// 数据文件所在目录（README 里教你怎么把文件拷出来）
- (NSString *)dataDirectory;

/// 强制落盘
- (void)flush;

#pragma mark - 统计 / 导出 / 备份 / 日志

/// 总览统计：客户数、总积分、总米数、各等级人数
- (NSDictionary *)statistics;
- (NSDictionary *)ledgerTotals;

/// 北京时间指定日期及所属月份的本地账本汇总。净米数含退货，已撤销流水不计入。
- (NSDictionary<NSString *, NSNumber *> *)ledgerSummaryForMonth:(NSDate *)date;
/// 按北京时间自然月统计每位客户的本月采购米数、退货米数与净采购米数（purchase / return / net）。
- (NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *)monthlyMeterBreakdownForDate:(NSDate *)date;
/// 本期截至当天、上期整期、上上期整期。week 按北京时间周一至周日。
- (NSDictionary<NSString *, NSDictionary *> *)performanceReviewForPeriod:(NSString *)period date:(NSDate *)date;

/// 导出全部客户积分表为 CSV，返回临时文件路径
- (NSString *)exportCSVPath;

/// 按所选周期（week / month / year）与日期汇总净拿货米数，输出脱敏榜单与商城 CSV。
- (NSDictionary *)rankingForPeriod:(NSString *)period date:(NSDate *)date error:(NSError **)error;
- (NSString *)exportRankingCSV:(NSDictionary *)ranking error:(NSError **)error;
- (NSString *)exportWeeklyRankingCSVPathForDate:(NSDate *)date error:(NSError **)error;
- (NSDictionary *)weeklyRankingForDate:(NSDate *)date error:(NSError **)error;
- (NSString *)exportWeeklyRankingCSV:(NSDictionary *)ranking error:(NSError **)error;

/// 导出全部客户详情（含流水）为文本，返回临时文件路径
- (NSString *)exportTextPath;

/// 清空所有积分数据（自动先备份，可用备份恢复）
- (BOOL)clearAllData;

/// 彻底恢复出厂：清空本机全部账本、备份、日志、复购记录/人设/话术、同步密钥与全部插件配置（不可恢复，不动云端）
- (BOOL)factoryResetAllLocalData;

/// 备份目录路径
- (NSString *)backupDirectory;

/// 现有备份文件（按时间倒序）
- (NSArray<NSString *> *)backupFiles;

/// 从指定备份恢复数据
- (BOOL)restoreFromBackup:(NSString *)fileName;

/// 删除一个备份文件（只删备份本体，不动当前数据；记操作日志）
- (BOOL)deleteBackupFile:(NSString *)fileName;

/// 一键全量打包备份（账本 + 合并映射 + 运费补贴 + 复购数据/话术/人设 + 插件配置）为 .wxbackup 单文件
- (NSString *)exportFullBackupPackageWithPassword:(NSString *)password error:(NSError **)error;
/// 从 .wxbackup 全量备份包导入还原（先自动留一份当前备份，再原子恢复全部模块并刷新）
- (BOOL)importFullBackupPackageFromURL:(NSURL *)url password:(NSString *)password error:(NSError **)error;

/// 最近操作日志（每条 @{date, action, detail}，最新在前）
- (NSArray<NSDictionary *> *)operationLogs;

/// 记一条操作日志
- (void)appendOpLog:(NSString *)action detail:(NSString *)detail;

/// 清除所有操作日志
- (void)clearOperationLogs;

#pragma mark - 复购提醒

/// 客户最近一次“正向米数”登记日期字符串；没有返回 nil
- (NSString *)lastPurchaseDateForWxid:(NSString *)wxid;

@end
