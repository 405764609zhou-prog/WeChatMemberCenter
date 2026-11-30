//
//  WXPointsStore.h
//  WeChatPoints
//
//  纯本地数据存储：plist 主库 + CSV 流水。不联网、不发任何请求。
//

#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString * const WXMemberCustomerDidMergeNotification;

@interface WXPointsRecord : NSObject
@property (nonatomic, copy)   NSString *date;
@property (nonatomic, assign) NSInteger delta;
@property (nonatomic, assign) NSInteger meters;
@property (nonatomic, copy)   NSString *note;
@property (nonatomic, copy)   NSString *raw;
@property (nonatomic, copy)   NSString *kind;
@property (nonatomic, copy) NSString *recordID;
@property (nonatomic, assign) BOOL reversed;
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
- (NSArray<WXPointsRecord *> *)recordsForWxid:(NSString *)wxid limit:(NSUInteger)limit;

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
- (void)setQueryAllowed:(BOOL)allowed forWxid:(NSString *)wxid;

/// 把一个客户的全部数据（积分/米数/流水/备注/标签/权限）合并进另一个客户，删除源客户。
/// 用于修复"同一人被记成两条（占位客户 + 真实客户）"的问题。返回是否成功。
- (BOOL)mergeWxid:(NSString *)sourceWxid intoWxid:(NSString *)targetWxid;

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

/// 导出全部客户积分表为 CSV，返回临时文件路径
- (NSString *)exportCSVPath;

/// 按所选日期所在周汇总米数，输出只含周一、脱敏姓名、净拿货米数的商城 CSV。
- (NSString *)exportWeeklyRankingCSVPathForDate:(NSDate *)date error:(NSError **)error;
- (NSDictionary *)weeklyRankingForDate:(NSDate *)date error:(NSError **)error;
- (NSString *)exportWeeklyRankingCSV:(NSDictionary *)ranking error:(NSError **)error;

/// 导出全部客户详情（含流水）为文本，返回临时文件路径
- (NSString *)exportTextPath;

/// 清空所有积分数据（自动先备份，可用备份恢复）
- (BOOL)clearAllData;

/// 备份目录路径
- (NSString *)backupDirectory;

/// 现有备份文件（按时间倒序）
- (NSArray<NSString *> *)backupFiles;

/// 从指定备份恢复数据
- (BOOL)restoreFromBackup:(NSString *)fileName;

/// 删除一个备份文件（只删备份本体，不动当前数据；记操作日志）
- (BOOL)deleteBackupFile:(NSString *)fileName;

/// 最近操作日志（每条 @{date, action, detail}，最新在前）
- (NSArray<NSDictionary *> *)operationLogs;

/// 记一条操作日志
- (void)appendOpLog:(NSString *)action detail:(NSString *)detail;

/// 清除所有操作日志
- (void)clearOperationLogs;

#pragma mark - 撤销 / 复购提醒

/// 是否有可撤销的最近一次记账
- (BOOL)canUndoLastOperation;

/// 最近一次记账的简要说明
- (NSString *)lastUndoDescription;

/// 撤销最近一次记账；成功返回 YES
- (BOOL)undoLastOperation;

/// 客户最近一次“正向米数”登记日期字符串；没有返回 nil
- (NSString *)lastPurchaseDateForWxid:(NSString *)wxid;

@end
