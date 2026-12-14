//
//  WXSyncService.h
//  WeChatPoints
//
//  会员账本 -> 商城后端的出站同步（单向推送，不拉取、不改本地账本）。
//
//  约定：
//  - 记账绝不等网络：所有同步调用都是异步的，失败只回调、不弹窗打断记账。
//    弹窗只在用户主动点工作台“立即同步”且失败时显示一次。
//  - rep 密钥只进 iOS Keychain（service 见 WXSyncKeychainService），
//    绝不写 plist、绝不记日志、绝不随任何请求体外发（只放 Header）。
//  - 认领码只传 SHA-256 哈希，绝不传明文码；专链 token 只传 SHA-256 哈希
//    或由后端生成，token 明文只存本机客户记录、不进日志。
//  - 未推成功的事件先追加进 outbox（Library/WeChatPoints/sync_outbox.plist），
//    下次同步时先推 outbox 里的再推新的；推成功后按后端返回的 failed 列表
//    只删已接受的事件（M1），失败的留待下次重试。
//  - 后端基地址默认 kWXSyncAPIBaseURL（直连 Worker；Pages 域名挂不上 /api/*，POST 会 405）。
//  - fetchSyncStatusWithCompletion 返回本地记录的上次成功同步时间与 outbox
//    积压数（只展示本机同步状态，不调后端接口）。
//  - 结算口径（M11 + L3）：事件与合并成功即算本次同步成功，认领码 / 专链
//    各自结算、失败不拖累事件；lastSyncAt 只在事件与合并积压都清空后更新，
//    认领码 / 专链待补推不阻止 lastSyncAt 更新。
//

#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString * const WXSyncLedgerRejectedNotification;

@class UIViewController;

FOUNDATION_EXPORT NSString * const WXSyncServiceErrorDomain;

/// Keychain 里同步密钥的 service 名（account 固定为 @"repKey"）。
FOUNDATION_EXPORT NSString * const WXSyncKeychainService;

/// NSError userInfo 里后端 HTTP 状态码的 key（NSNumber，失败时才有）。
FOUNDATION_EXPORT NSString * const WXSyncHTTPStatusUserInfoKey;

/// outbox 归档发生时发出（主线程），userInfo @{@"count": @(条数), @"path": 归档文件路径}。
/// L6：事件超过 2000 条或有 30 天未发出的旧事件时，先归档再继续同步。
FOUNDATION_EXPORT NSString * const WXSyncOutboxArchivedNotification;

/// 从服务端拉取商城兑换、周榜/荣誉奖励与后台调账并合并到本地账本后发出（主线程），userInfo @{@"applied": @(条数)}。
FOUNDATION_EXPORT NSString * const WXSyncDidCompletePullNotification;

/// 同步一批最多发多少条事件（M2；syncNow 与全量重推都按此分批）。
FOUNDATION_EXPORT const NSUInteger WXSyncBatchSize;

/// outbox 事件上限（L6，超过则归档最旧的超额部分）。
FOUNDATION_EXPORT const NSUInteger WXSyncOutboxMaxEvents;

/// outbox 事件最长保留天数（L6，超过则归档）。
FOUNDATION_EXPORT const NSTimeInterval WXSyncOutboxMaxAgeSeconds;

@interface WXSyncService : NSObject

+ (instancetype)sharedService;

/// 后端基地址，默认 kWXSyncAPIBaseURL。
@property (nonatomic, copy) NSString *baseURL;

/// 当前生效的客户页网址（支持用户在「数据与安全」中自定义覆盖，默认 kWXMemberMallURL）。
+ (NSString *)currentMallURL;
+ (void)setCustomMallURL:(NSString *)url;

/// 当前生效的同步接口地址（支持用户在「数据与安全」中自定义覆盖，默认跟随客户页网址 + /api/v1）。
+ (NSString *)currentSyncAPIBaseURL;
+ (void)setCustomSyncAPIBaseURL:(NSString *)url;

/// 当前生效的网页管理后台网址（支持自定义覆盖，默认 kWXAdminPanelURL）。
+ (NSString *)currentAdminURL;
+ (void)setCustomAdminURL:(NSString *)url;
/// 网页管理后台 API 根地址（默认 currentAdminURL + /api/v1）。
+ (NSString *)currentAdminAPIBaseURL;
/// 一键在应用内（或 Safari）打开网页管理后台。
+ (void)presentAdminPanelFrom:(UIViewController *)fromVC;

/// 使用网页后台管理员密码在线验证并清空云端全部客户与流水（绝不保存密码，回调在主线程）。
- (void)clearCloudCustomersWithAdminPassword:(NSString *)password
                                  completion:(void (^)(BOOL success, NSString *errorMessage))completion;

/// 彻底恢复出厂时清理所有同步密钥、本地出站队列、拉取游标与自定义网址缓存。
- (void)factoryResetSyncDefaults;

/// 本机客服/手机标识：默认 identifierForVendor，多手机各不相同，
/// 后端按 rep_id 区分来源；同一客户在多部手机记账时后端按 wxid 合并。
/// 可由调用方覆盖（存在 sync_state.plist，非密钥，可明文存）。
@property (nonatomic, copy) NSString *repID;

/// 明文字符串的 SHA-256 小写 hex（认领码 / 专链 token 哈希用）。
+ (NSString *)sha256HexString:(NSString *)input;

#pragma mark - 密钥（只进 Keychain）

/// 是否已在 Keychain 里存有 rep 密钥。
- (BOOL)hasRepKey;
/// 存 rep 密钥进 Keychain（已存在则更新）。不记日志。
- (void)setRepKey:(NSString *)key;
/// 从 Keychain 取 rep 密钥，未配置返回 nil。
- (NSString *)repKey;
/// 从 Keychain 删除 rep 密钥。
- (void)clearRepKey;

#pragma mark - 当前 rep 身份（M-N7）

/// 首次 /sync 成功响应里后端返回的 rep 信息 @{@"rep_id", @"name", @"role"}，
/// 存在 NSUserDefaults（非密钥，可明文存）；从未同步成功过返回 nil，
/// 调用方回退到原来的“已配置/未配置”显示。
- (NSDictionary *)cachedRepInfo;

#pragma mark - 同步

/// 出站推事件：POST {baseURL}/sync，body {rep_id, events:[{record_id, wxid,
/// delta, meters, kind, note, stamp, alias?, province?, city?}]}，Header X-Rep-Key 鉴权。
/// 先把事件追加进 outbox 再推；超过 100 条按 100 条一批分开发送（M2）；
/// 每批按后端返回的 failed 列表只删已接受的事件（M1），失败的留 outbox。
/// 整批失败不清空 outbox。成功且事件积压清空后更新 lastSyncAt（L3）。
- (void)pushEvents:(NSArray<NSDictionary *> *)events
        completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 发认领码同步：POST {baseURL}/sync/claim-code，body {rep_id, code_hash,
/// wxid, expires_at}。只传码的 SHA-256 哈希，绝不传明文码。
/// 失败重试一次，仍失败则把该码放进 outbox 的 claim-code 待推队列，
/// 下次 syncNow 时补推（按 wxid 去重，只保留最新一条）。
/// 后端返回 409（该码已属于另一客户）时不进重试队列（换新码重推由调用方触发）。
- (void)pushClaimCodeHash:(NSString *)codeHash
                  forWxid:(NSString *)wxid
                expiresAt:(NSDate *)expiresAt
               completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 取客户专链：本地有该客户的 token 则直接拼链接返回；没有则向后端申请
/// POST {baseURL}/sync/link，body 只有 {wxid}，Header X-Rep-Key 鉴权，
/// 后端返回 {token, link}，拿到后存本地客户记录再返回链接。
/// token 明文只存本机，绝不记日志。
- (void)fetchMemberLinkForWxid:(NSString *)wxid
                    completion:(void (^)(NSString *link, NSError *error))completion;

/// 读取客户商城的云端本月名次与净拿货米数，回调在主线程。
- (void)fetchCustomerMonthRankForWxid:(NSString *)wxid
                         completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 推专链到后端（全量重推 / 恢复时用）：POST {baseURL}/sync/link，
/// body {wxid, token_hash, created_at}，token_hash 为 token 的 SHA-256 hex，
/// created_at 为整数秒。失败进 outbox 的 links 待推队列（按 wxid 去重）。
/// 后端返回 409（该 token 属于另一客户）时重新生成一个 token 再推一次。
- (void)pushMemberLinkForWxid:(NSString *)wxid
                   completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 合并客户：POST {baseURL}/sync/merge，body {source_wxid, target_wxid}，
/// Header X-Rep-Key 鉴权。失败记入 outbox 的 merges 待推队列稍后重试，
/// 不静默丢弃。合并后不要再把源客户的事件用原 record_id 重推（后端合并
/// 接口自己搬事件）。
- (void)pushMergeFromWxid:(NSString *)sourceWxid
                   toWxid:(NSString *)targetWxid
               completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 同步状态查询（本地）：返回 @{@"lastSyncAt": NSDate 或 NSNull,
/// @"pendingCount": @(outbox 积压条数),
/// @"overLimitDropped": @(累计被丢弃的超限事件条数，L-N3，未确认清零前一直保留)}。
/// lastSyncAt 为上次成功同步时间。
- (void)fetchSyncStatusWithCompletion:(void (^)(NSDictionary *status, NSError *error))completion;

/// 全量推送：先推 outbox 里的积压事件与待推认领码 / 专链 / 合并，再无新事件。
/// 全部推成功（或无待推内容）时 success=YES；事件失败时 success=NO。
/// 认领码 / 专链失败不导致 success=NO、不阻止 lastSyncAt 更新（M11）。
- (void)syncNowWithCompletion:(void (^)(BOOL success, NSError *error))completion;

/// 全量推送（分项结算版）：result 字典
/// @{@"eventsOK": @BOOL, @"mergesOK": @BOOL, @"eventsFailed": @(n),
///   @"claimCodesPending": @(n), @"claimCodesFailed": @(n),
///   @"linksPending": @(n), @"linksFailed": @(n), @"mergesPending": @(n),
///   @"eventsOverLimitDropped": @(累计被丢弃的超限事件条数，L-N3，未确认清零前一直保留)}；
/// error 仅在事件或合并失败时非空（认领码 / 专链失败只进 result，不进 error）。
- (void)syncNowWithDetailedCompletion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 全量重推：先把待补发的认领码 / 专链 / 合并与积压事件按 syncNow 推掉
/// （分开结算、不互相拖累），再把调用方给的本地全部账本记录按 100 条一批
/// 重新推一遍（后端按 (record_id, kind) 去重；含撤销事件，不含认领码与专链）。
/// result @{@"pushed": @(成功条数), @"failed": @(失败条数),
///   @"total": @(总数), @"pendingEvents": @(n), @"pendingClaimCodes": @(n),
///   @"pendingLinks": @(n), @"pendingMerges": @(n)}；error 为重推本身的失败。
- (void)resyncAllEvents:(NSArray<NSDictionary *> *)events
             completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 双向同步（Pull）：从云端拉取商城兑换扣分、周榜奖励、荣誉奖励与后台调账，幂等合入本地账本。
- (void)pullCloudEventsWithCompletion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 节流拉取：距上次成功拉取不少于 minInterval 秒时触发一次云端拉取，适合前台唤醒/#查询/工作台打开时调用。
- (void)pullCloudEventsIfNeededWithMinInterval:(NSTimeInterval)seconds
                                    completion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 完整双向同步：先推送本地积压事件，再拉取云端增量事件。
- (void)bidirectionalSyncWithCompletion:(void (^)(NSDictionary *result, NSError *error))completion;

/// 重置当前通道的云端拉取游标（清空数据或恢复备份后调用，以便重新拉取云端变更）。
- (void)resetPullCursor;

/// 清空本地出站待推队列（清空账本后调用）。
- (void)clearOutbox;

/// 清理指定客户在出站队列中的认领码/专链/合并/未发事件（删除客户后调用）。
- (void)purgeOutboxForWxid:(NSString *)wxid;

#pragma mark - 本机状态（同步读，供工作台展示）

/// outbox 积压条数（事件 + 待推认领码 + 待推专链 + 待推合并）。
- (NSUInteger)pendingCount;
/// 读取 outbox 积压条数并校验 outbox 文件完整性；文件不存在视为空且返回 YES，文件损坏/不可读返回 NO。
- (BOOL)getPendingCount:(NSUInteger *)outCount;
/// 上次成功推送同步时间，未成功过返回 nil。
- (NSDate *)lastSyncAt;
/// 上次成功从云端拉取的时间，未成功拉取过返回 nil。
- (NSDate *)lastPullAt;

/// L-N3：累计被丢弃的超限事件条数（未确认清零前一直保留）。
- (NSUInteger)overLimitDroppedCount;
/// L-N3：老板在工作台看到超限提示后确认清除（记数归零）。
- (void)clearOverLimitDroppedCount;

/// 最近一次 outbox 归档的条数（L6；没有归档过返回 0）。
- (NSUInteger)lastOutboxArchiveCount;
/// 最近一次 outbox 归档文件的完整路径（没有归档过返回 nil）。
- (NSString *)lastOutboxArchivePath;

@end
