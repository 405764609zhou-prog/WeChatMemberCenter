//
//  WXSyncService.m
//  WeChatPoints
//
//  会员账本 -> 商城后端的出站同步。只推事件，不拉取，不改本地账本。
//  网络写法照 WXRepAI.m 的 requestJSON：ephemeral NSURLSession、HTTPS、
//  超时 30 秒、不存 cookie/凭证、重定向只允许同源同方法。
//  密钥只进 Keychain，绝不写 plist、绝不记日志。
//  认领码只传 SHA-256 哈希；专链 token 只传 SHA-256 哈希或由后端生成，
//  token 明文只存本机客户记录、不进日志。
//

#import "WXSyncService.h"
#import "WXConfig.h"
#import "WXPointsStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>

NSString * const WXSyncServiceErrorDomain = @"WXSyncService";
NSString * const WXSyncKeychainService = @"com.wechat.membercenter.synckey";
NSString * const WXSyncHTTPStatusUserInfoKey = @"WXSyncHTTPStatus";
NSString * const WXSyncOutboxArchivedNotification = @"WXSyncOutboxArchivedNotification";
const NSUInteger WXSyncBatchSize = 100;
const NSUInteger WXSyncOutboxMaxEvents = 2000;
const NSTimeInterval WXSyncOutboxMaxAgeSeconds = 30 * 24 * 3600;

static NSString * const kWXSyncKeychainAccount = @"repKey";
static NSTimeInterval const kWXSyncTimeout = 30.0; // 国内手机连 workers.dev 偏慢，15 秒不够，改 30 秒；同步是后台推，不堵记账。
static NSString * const kWXSyncOutboxFileName = @"sync_outbox.plist";
static NSString * const kWXSyncStateFileName = @"sync_state.plist";
static NSString * const kWXSyncRepIDDefaultsKey = @"WXSyncRepID";
static NSString * const kWXSyncRepNameDefaultsKey = @"WXSyncRepName";
static NSString * const kWXSyncRepRoleDefaultsKey = @"WXSyncRepRole";
static NSString * const kWXSyncLastArchiveCountDefaultsKey = @"WXSyncLastArchiveCount";
static NSString * const kWXSyncLastArchivePathDefaultsKey = @"WXSyncLastArchivePath";

/// 只允许同源同方法的重定向（照 WXRepAI 的 WXRepAIRedirectPolicy）。
@interface WXSyncRedirectPolicy : NSObject <NSURLSessionTaskDelegate>
@end

@implementation WXSyncRedirectPolicy
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                      newRequest:(NSURLRequest *)request
               completionHandler:(void (^)(NSURLRequest *))completionHandler {
    NSURL *newURL = request.URL;
    NSURL *oldURL = task.originalRequest.URL;
    NSString *scheme = oldURL.scheme.lowercaseString;
    NSInteger defaultPort = [scheme isEqualToString:@"https"] ? 443 : 80;
    BOOL sameOrigin = [scheme isEqualToString:newURL.scheme.lowercaseString] &&
        [oldURL.host.lowercaseString isEqualToString:newURL.host.lowercaseString] &&
        (oldURL.port ? oldURL.port.integerValue : defaultPort) ==
        (newURL.port ? newURL.port.integerValue : defaultPort);
    BOOL sameMethod = [task.originalRequest.HTTPMethod isEqualToString:request.HTTPMethod];
    completionHandler(sameOrigin && sameMethod && !newURL.user && !newURL.password ? request : nil);
}
@end

@interface WXSyncService ()
@property (nonatomic, strong) dispatch_queue_t queue;  // 串行：outbox/state 文件 IO 与重试状态

// 私有方法前置声明（定义在后面的方法也会在前面被调用，避免编译警告）。
- (NSMutableDictionary *)loadOutbox_unlocked;
- (void)saveOutbox_unlocked:(NSDictionary *)outbox;
- (void)enqueueEvents_unlocked:(NSArray<NSDictionary *> *)events;
- (void)enqueueClaimCode_unlocked:(NSDictionary *)entry;
- (void)enqueueLink_unlocked:(NSDictionary *)entry;
- (void)enqueueMerge_unlocked:(NSDictionary *)entry;
- (void)removeEventsWithRecordIDs_unlocked:(NSSet<NSString *> *)recordIDs;
- (void)removeAcceptedEvents_unlocked:(NSArray<NSDictionary *> *)batch failedIDs:(NSSet<NSString *> *)failedIDs;
- (void)removeClaimCodesForWxids_unlocked:(NSSet<NSString *> *)wxids;
- (void)removeLinksForWxids_unlocked:(NSSet<NSString *> *)wxids;
- (void)removeMerges_unlocked:(NSArray<NSDictionary *> *)merges;
- (NSUInteger)pruneOutboxIfNeeded_unlocked;
- (NSMutableDictionary *)loadState_unlocked;
- (void)saveState_unlocked:(NSDictionary *)state;
- (void)markSyncedNow_unlocked;
- (void)markSyncedNowIfEventsClear;
- (NSString *)repID_unlocked;
- (void)cacheRepInfoFromResult:(NSDictionary *)result;
- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message status:(NSInteger)status;
- (NSSet<NSString *> *)recordIDsInEvents:(NSArray<NSDictionary *> *)events;
- (NSSet<NSString *> *)failedRecordIDsInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch;
- (void)sendEventBatches:(NSArray<NSArray<NSDictionary *> *> *)batches
                   repID:(NSString *)repID
    removeAcceptedFromOutbox:(BOOL)removeFromOutbox
              completion:(void (^)(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError))completion;
- (NSArray<NSArray<NSDictionary *> *> *)batchesOfEvents:(NSArray<NSDictionary *> *)events;
- (NSString *)memberLinkURLForToken:(NSString *)token;
- (void)pushMemberLinkForWxid:(NSString *)wxid
                      attempt:(NSInteger)attempt
                   completion:(void (^)(NSDictionary *result, NSError *error))completion;
@end

@implementation WXSyncService

+ (instancetype)sharedService {
    static WXSyncService *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

static NSString * const kWXCustomMallURLDefaultsKey = @"WXCustomMemberMallURL";
static NSString * const kWXCustomSyncAPIDefaultsKey = @"WXCustomSyncAPIBaseURL";

+ (NSString *)normalizedURL:(NSString *)raw withTrailingSlash:(BOOL)trailingSlash {
    if (![raw isKindOfClass:[NSString class]]) return @"";
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return @"";
    if (![s hasPrefix:@"http://"] && ![s hasPrefix:@"https://"]) {
        s = [@"https://" stringByAppendingString:s];
    }
    while (s.length > 0 && [s hasSuffix:@"/"]) s = [s substringToIndex:s.length - 1];
    if (s.length == 0) return @"";
    return trailingSlash ? [s stringByAppendingString:@"/"] : s;
}

+ (NSString *)currentMallURL {
    NSString *custom = [[NSUserDefaults standardUserDefaults] stringForKey:kWXCustomMallURLDefaultsKey];
    NSString *norm = [self normalizedURL:custom withTrailingSlash:YES];
    if (norm.length > 0) return norm;
    return [self normalizedURL:kWXMemberMallURL withTrailingSlash:YES];
}

+ (void)setCustomMallURL:(NSString *)url {
    NSString *norm = [self normalizedURL:url withTrailingSlash:YES];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (norm.length > 0) {
        [ud setObject:norm forKey:kWXCustomMallURLDefaultsKey];
    } else {
        [ud removeObjectForKey:kWXCustomMallURLDefaultsKey];
    }
    [ud synchronize];
    [self sharedService].baseURL = [self currentSyncAPIBaseURL];
}

+ (NSString *)currentSyncAPIBaseURL {
    NSString *customAPI = [[NSUserDefaults standardUserDefaults] stringForKey:kWXCustomSyncAPIDefaultsKey];
    NSString *normAPI = [self normalizedURL:customAPI withTrailingSlash:NO];
    if (normAPI.length > 0) return normAPI;
    NSString *customMall = [[NSUserDefaults standardUserDefaults] stringForKey:kWXCustomMallURLDefaultsKey];
    NSString *normMall = [self normalizedURL:customMall withTrailingSlash:NO];
    if (normMall.length > 0) return [normMall stringByAppendingString:@"/api/v1"];
    return [self normalizedURL:kWXSyncAPIBaseURL withTrailingSlash:NO];
}

+ (void)setCustomSyncAPIBaseURL:(NSString *)url {
    NSString *norm = [self normalizedURL:url withTrailingSlash:NO];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (norm.length > 0) {
        [ud setObject:norm forKey:kWXCustomSyncAPIDefaultsKey];
    } else {
        [ud removeObjectForKey:kWXCustomSyncAPIDefaultsKey];
    }
    [ud synchronize];
    [self sharedService].baseURL = [self currentSyncAPIBaseURL];
}

- (instancetype)init {
    if (self = [super init]) {
        _queue = dispatch_queue_create("com.wechat.membercenter.sync", DISPATCH_QUEUE_SERIAL);
        _baseURL = [[self class] currentSyncAPIBaseURL];
    }
    return self;
}

#pragma mark - 工具

+ (NSString *)sha256HexString:(NSString *)input {
    if (![input isKindOfClass:[NSString class]] || input.length == 0) return nil;
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

- (NSString *)syncDirectory {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)outboxPath {
    return [[self syncDirectory] stringByAppendingPathComponent:kWXSyncOutboxFileName];
}

- (NSString *)statePath {
    return [[self syncDirectory] stringByAppendingPathComponent:kWXSyncStateFileName];
}

/// 从一批事件里取 record_id 集合（去重用）。
- (NSSet<NSString *> *)recordIDsInEvents:(NSArray<NSDictionary *> *)events {
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *event in events) {
        NSString *recordID = event[@"record_id"];
        if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) [ids addObject:recordID];
    }
    return ids;
}

/// 后端 /sync 响应里的 failed 列表：可能是 record_id 字符串数组，
/// 也可能是 @{@"record_id":...} 字典数组；另支持 accepted 数组反推。
/// 无 failed/accepted 字段时返回空集合（整批已接受）。
- (NSSet<NSString *> *)failedRecordIDsInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch {
    id failed = result[@"failed"];
    if ([failed isKindOfClass:[NSArray class]]) {
        NSMutableSet *ids = [NSMutableSet set];
        for (id entry in (NSArray *)failed) {
            if ([entry isKindOfClass:[NSString class]] && [(NSString *)entry length] > 0) {
                [ids addObject:entry];
            } else if ([entry isKindOfClass:[NSDictionary class]]) {
                NSString *recordID = entry[@"record_id"];
                if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) [ids addObject:recordID];
            }
        }
        return ids;
    }
    id accepted = result[@"accepted"];
    if ([accepted isKindOfClass:[NSArray class]]) {
        NSMutableSet *acceptedIDs = [NSMutableSet set];
        for (id entry in (NSArray *)accepted) {
            if ([entry isKindOfClass:[NSString class]] && [(NSString *)entry length] > 0) {
                [acceptedIDs addObject:entry];
            } else if ([entry isKindOfClass:[NSDictionary class]]) {
                NSString *recordID = entry[@"record_id"];
                if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) [acceptedIDs addObject:recordID];
            }
        }
        NSMutableSet *all = [[self recordIDsInEvents:batch] mutableCopy];
        [all minusSet:acceptedIDs];
        return all;
    }
    return [NSSet set];
}

/// 后端 /sync 响应里的 failed 列表中，reason 为 over_limit 的条目
///（单笔 |delta| 或 |meters| 超过 100000，永久性校验失败）。
/// 这类条目重试也永远失败，调用方直接从 outbox 丢弃，不再无限重试；
/// 其他 reason 的失败仍按原有逻辑留在 outbox 下次重试。
/// failed 里字符串条目没有 reason，不可能是 over_limit。
- (NSSet<NSString *> *)permanentFailedRecordIDsInResult:(NSDictionary *)result {
    id failed = result[@"failed"];
    if (![failed isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *ids = [NSMutableSet set];
    for (id entry in (NSArray *)failed) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        if (![entry[@"reason"] isEqualToString:@"over_limit"]) continue;
        NSString *recordID = entry[@"record_id"];
        if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) [ids addObject:recordID];
    }
    return ids;
}

#pragma mark - outbox（调用时已在 _queue 上）

/// outbox 文件结构：@{@"events": @[事件 dict], @"claimCodes": @[认领码 dict],
///   @"links": @[专链 dict], @"merges": @[合并 dict]}。
/// 事件：@{record_id, wxid, delta, meters, kind, note, stamp, alias?, province?, city?}；
/// 认领码：@{code_hash, wxid, expires_at}（只存哈希，绝无明文码）；
/// 专链：@{wxid, token_hash, created_at}（只存 token 哈希，绝无明文 token）；
/// 合并：@{source_wxid, target_wxid}。
- (NSMutableDictionary *)loadOutbox_unlocked {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self outboxPath]];
    NSMutableDictionary *outbox = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"events", @"claimCodes", @"links", @"merges"]) {
        NSArray *items = d[key];
        outbox[key] = [items isKindOfClass:[NSArray class]] ? [items mutableCopy] : [NSMutableArray array];
    }
    return outbox;
}

- (void)saveOutbox_unlocked:(NSDictionary *)outbox {
    [outbox writeToFile:[self outboxPath] atomically:YES];
}

/// 事件按 record_id 去重：已在 outbox 里的同 id 事件用新内容替换，不重复追加。
/// 注意：撤销事件与原事件同 record_id 但 kind 不同（"reverse"），去重键是
/// (record_id, kind)，否则撤销会被原事件覆盖（H1 后端去重键同理）。
- (void)enqueueEvents_unlocked:(NSArray<NSDictionary *> *)events {
    if (events.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:[NSDictionary class]]) continue;
        NSString *recordID = event[@"record_id"];
        if (![recordID isKindOfClass:[NSString class]] || recordID.length == 0) continue;
        NSString *kind = [event[@"kind"] isKindOfClass:[NSString class]] ? event[@"kind"] : @"";
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            NSString *existingKind = [e[@"kind"] isKindOfClass:[NSString class]] ? e[@"kind"] : @"";
            return [e[@"record_id"] isEqualToString:recordID] && [existingKind isEqualToString:kind];
        }];
        if (idx == NSNotFound) [queued addObject:event];
        else queued[idx] = event;
    }
    [self saveOutbox_unlocked:outbox];
    [self pruneOutboxIfNeeded_unlocked];
}

/// 认领码按 wxid 去重：同一客户只保留最新一条待推码。
- (void)enqueueClaimCode_unlocked:(NSDictionary *)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) return;
    NSString *wxid = entry[@"wxid"];
    if (![wxid isKindOfClass:[NSString class]] || wxid.length == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"claimCodes"];
    NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [e[@"wxid"] isEqualToString:wxid];
    }];
    if (idx == NSNotFound) [queued addObject:entry];
    else queued[idx] = entry;
    [self saveOutbox_unlocked:outbox];
}

/// 专链按 wxid 去重：同一客户只保留最新一条待推专链。
- (void)enqueueLink_unlocked:(NSDictionary *)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) return;
    NSString *wxid = entry[@"wxid"];
    if (![wxid isKindOfClass:[NSString class]] || wxid.length == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"links"];
    NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [e[@"wxid"] isEqualToString:wxid];
    }];
    if (idx == NSNotFound) [queued addObject:entry];
    else queued[idx] = entry;
    [self saveOutbox_unlocked:outbox];
}

/// 合并按 (source_wxid, target_wxid) 去重。
- (void)enqueueMerge_unlocked:(NSDictionary *)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) return;
    NSString *source = entry[@"source_wxid"];
    NSString *target = entry[@"target_wxid"];
    if (![source isKindOfClass:[NSString class]] || source.length == 0 ||
        ![target isKindOfClass:[NSString class]] || target.length == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"merges"];
    NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [e[@"source_wxid"] isEqualToString:source] && [e[@"target_wxid"] isEqualToString:target];
    }];
    if (idx == NSNotFound) [queued addObject:entry];
    else queued[idx] = entry;
    [self saveOutbox_unlocked:outbox];
}

- (void)removeEventsWithRecordIDs_unlocked:(NSSet<NSString *> *)recordIDs {
    if (recordIDs.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSIndexSet *gone = [queued indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [recordIDs containsObject:e[@"record_id"]];
    }];
    if (gone.count == 0) return;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
}

/// 只删某批里已接受的事件（M1）：按 (record_id, kind) 匹配，
/// 同 record_id 的原事件与撤销事件互不干扰。
- (void)removeAcceptedEvents_unlocked:(NSArray<NSDictionary *> *)batch failedIDs:(NSSet<NSString *> *)failedIDs {
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSDictionary *event in batch) {
        NSString *recordID = event[@"record_id"];
        if (![recordID isKindOfClass:[NSString class]] || [failedIDs containsObject:recordID]) continue;
        NSString *kind = [event[@"kind"] isKindOfClass:[NSString class]] ? event[@"kind"] : @"";
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            NSString *existingKind = [e[@"kind"] isKindOfClass:[NSString class]] ? e[@"kind"] : @"";
            return [e[@"record_id"] isEqualToString:recordID] && [existingKind isEqualToString:kind];
        }];
        if (idx != NSNotFound) [gone addIndex:idx];
    }
    if (gone.count == 0) return;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
}

/// 从 outbox 删掉一批里 reason 为 over_limit 的永久失败事件（L-N3）。
/// 只删 record_id + kind 都对得上的那几条，其他失败事件不受影响；
/// 返回实际删掉的条数。
- (NSUInteger)removePermanentFailedEvents_unlocked:(NSArray<NSDictionary *> *)batch permanentIDs:(NSSet<NSString *> *)permanentIDs {
    if (permanentIDs.count == 0) return 0;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSDictionary *event in batch) {
        NSString *recordID = event[@"record_id"];
        if (![recordID isKindOfClass:[NSString class]] || ![permanentIDs containsObject:recordID]) continue;
        NSString *kind = [event[@"kind"] isKindOfClass:[NSString class]] ? event[@"kind"] : @"";
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            NSString *existingKind = [e[@"kind"] isKindOfClass:[NSString class]] ? e[@"kind"] : @"";
            return [e[@"record_id"] isEqualToString:recordID] && [existingKind isEqualToString:kind];
        }];
        if (idx != NSNotFound) [gone addIndex:idx];
    }
    if (gone.count == 0) return 0;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
    return gone.count;
}

- (void)removeClaimCodesForWxids_unlocked:(NSSet<NSString *> *)wxids {
    if (wxids.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"claimCodes"];
    NSIndexSet *gone = [queued indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [wxids containsObject:e[@"wxid"]];
    }];
    if (gone.count == 0) return;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
}

- (void)removeLinksForWxids_unlocked:(NSSet<NSString *> *)wxids {
    if (wxids.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"links"];
    NSIndexSet *gone = [queued indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [wxids containsObject:e[@"wxid"]];
    }];
    if (gone.count == 0) return;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
}

- (void)removeMerges_unlocked:(NSArray<NSDictionary *> *)merges {
    if (merges.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"merges"];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSDictionary *entry in merges) {
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            return [e[@"source_wxid"] isEqualToString:entry[@"source_wxid"]] &&
                [e[@"target_wxid"] isEqualToString:entry[@"target_wxid"]];
        }];
        if (idx != NSNotFound) [gone addIndex:idx];
    }
    if (gone.count == 0) return;
    [queued removeObjectsAtIndexes:gone];
    [self saveOutbox_unlocked:outbox];
}

#pragma mark - outbox 归档（L6，调用时已在 _queue 上）

/// 超过 2000 条（归档最旧的超额部分）或有 30 天未发出的旧事件（按 stamp 判断）
/// 时，先归档到本地文件再继续同步，绝不静默丢弃。返回归档条数。
- (NSUInteger)pruneOutboxIfNeeded_unlocked {
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *events = outbox[@"events"];
    if (events.count == 0) return 0;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval cutoff = now - WXSyncOutboxMaxAgeSeconds;
    NSMutableIndexSet *archiveIndexes = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < events.count; i++) {
        NSTimeInterval stamp = [events[i][@"stamp"] doubleValue];
        if (stamp > 0 && stamp < cutoff) [archiveIndexes addIndex:i];
    }
    NSUInteger remaining = events.count - archiveIndexes.count;
    if (remaining > WXSyncOutboxMaxEvents) {
        NSUInteger excess = remaining - WXSyncOutboxMaxEvents;
        NSUInteger added = 0;
        for (NSUInteger i = 0; i < events.count && added < excess; i++) {
            if (![archiveIndexes containsIndex:i]) { [archiveIndexes addIndex:i]; added++; }
        }
    }
    if (archiveIndexes.count == 0) return 0;
    NSArray *archived = [events objectsAtIndexes:archiveIndexes];
    [events removeObjectsAtIndexes:archiveIndexes];
    [self saveOutbox_unlocked:outbox];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *fileName = [NSString stringWithFormat:@"sync_outbox_archive_%@.plist",
                          [formatter stringFromDate:[NSDate date]]];
    NSString *path = [[self syncDirectory] stringByAppendingPathComponent:fileName];
    NSDictionary *archive = @{ @"archivedAt": @([[NSDate date] timeIntervalSince1970]),
                               @"reason": @"outbox 超过 2000 条或含 30 天未发出旧事件",
                               @"events": archived };
    BOOL wrote = [archive writeToFile:path atomically:YES];
    NSUInteger count = archived.count;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:@(count) forKey:kWXSyncLastArchiveCountDefaultsKey];
    [defaults setObject:(wrote ? path : nil) forKey:kWXSyncLastArchivePathDefaultsKey];
    NSLog(@"[WeChatPoints] outbox archived %lu events to %@ (wrote=%d)",
          (unsigned long)count, path, (int)wrote);
    NSDictionary *info = @{ @"count": @(count), @"path": wrote ? path : @"" };
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:WXSyncOutboxArchivedNotification
                                                            object:nil userInfo:info];
    });
    return count;
}

#pragma mark - state（调用时已在 _queue 上）

- (NSMutableDictionary *)loadState_unlocked {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self statePath]];
    return [d isKindOfClass:[NSDictionary class]] ? [d mutableCopy] : [NSMutableDictionary dictionary];
}

- (void)saveState_unlocked:(NSDictionary *)state {
    [state writeToFile:[self statePath] atomically:YES];
}

- (void)markSyncedNow_unlocked {
    NSMutableDictionary *state = [self loadState_unlocked];
    state[@"lastSyncAt"] = @([[NSDate date] timeIntervalSince1970]);
    [self saveState_unlocked:state];
}

/// L-N3：超限（over_limit）事件被后端永久拒绝、从 outbox 丢弃后记数。
/// 记在 state 里不随 outbox 清空而消失，供工作台提示老板
///（“有 N 笔超限未同步，请分两笔记”），直到老板看到提示后确认清除。
- (void)recordOverLimitDropped_unlocked:(NSUInteger)count {
    if (count == 0) return;
    NSMutableDictionary *state = [self loadState_unlocked];
    state[@"overLimitDropped"] = @([state[@"overLimitDropped"] unsignedIntegerValue] + count);
    [self saveState_unlocked:state];
}

/// L3：只有事件与合并积压都清空后才更新 lastSyncAt。
/// 认领码 / 专链待补推不阻止更新（M11）；本方法在 _queue 上异步执行，
/// 保证排在之前入队的 outbox 删除之后。
- (void)markSyncedNowIfEventsClear {
    dispatch_async(self.queue, ^{
        NSDictionary *outbox = [self loadOutbox_unlocked];
        if ([outbox[@"events"] count] == 0 && [outbox[@"merges"] count] == 0) {
            [self markSyncedNow_unlocked];
        }
    });
}

#pragma mark - 配置：repID / 密钥

- (NSString *)repID_unlocked {
    NSString *repID = [self loadState_unlocked][@"repID"];
    if (![repID isKindOfClass:[NSString class]] || repID.length == 0) {
        repID = [UIDevice currentDevice].identifierForVendor.UUIDString ?: @"unknown";
    }
    return repID;
}

- (NSString *)repID {
    __block NSString *repID = nil;
    dispatch_sync(self.queue, ^{ repID = [self repID_unlocked]; });
    return repID;
}

- (void)setRepID:(NSString *)repID {
    if (![repID isKindOfClass:[NSString class]] || repID.length == 0) return;
    dispatch_async(self.queue, ^{
        NSMutableDictionary *state = [self loadState_unlocked];
        state[@"repID"] = repID;
        [self saveState_unlocked:state];
    });
}

- (NSString *)repKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: WXSyncKeychainService,
        (__bridge id)kSecAttrAccount: kWXSyncKeychainAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef dataRef = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &dataRef);
    if (status != errSecSuccess || !dataRef) return nil;
    NSData *data = (__bridge_transfer NSData *)dataRef;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

- (BOOL)hasRepKey {
    NSString *key = [self repKey];
    return key.length > 0;
}

- (void)setRepKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return;
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: WXSyncKeychainService,
        (__bridge id)kSecAttrAccount: kWXSyncKeychainAccount
    };
    NSDictionary *attrs = @{ (__bridge id)kSecValueData: data };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query,
                                    (__bridge CFDictionaryRef)attrs);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *add = [query mutableCopy];
        add[(__bridge id)kSecValueData] = data;
        status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    }
    if (status != errSecSuccess) NSLog(@"[WeChatPoints] sync key save failed (%d)", (int)status);
}

- (void)clearRepKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: WXSyncKeychainService,
        (__bridge id)kSecAttrAccount: kWXSyncKeychainAccount
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

#pragma mark - 当前 rep 身份（M-N7）

/// /sync 成功响应里后端返回的 rep 信息就存在这里；换密钥后下次同步成功即刷新。
- (void)cacheRepInfoFromResult:(NSDictionary *)result {
    if (![result isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *rep = result[@"rep"];
    if (![rep isKindOfClass:[NSDictionary class]]) return;
    NSString *repID = rep[@"rep_id"];
    NSString *name = rep[@"name"];
    NSString *role = rep[@"role"];
    if (![repID isKindOfClass:[NSString class]] || repID.length == 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:repID forKey:kWXSyncRepIDDefaultsKey];
    if ([name isKindOfClass:[NSString class]] && name.length > 0) {
        [defaults setObject:name forKey:kWXSyncRepNameDefaultsKey];
    } else {
        [defaults removeObjectForKey:kWXSyncRepNameDefaultsKey];
    }
    if ([role isKindOfClass:[NSString class]] && role.length > 0) {
        [defaults setObject:role forKey:kWXSyncRepRoleDefaultsKey];
    } else {
        [defaults removeObjectForKey:kWXSyncRepRoleDefaultsKey];
    }
}

- (NSDictionary *)cachedRepInfo {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *repID = [defaults stringForKey:kWXSyncRepIDDefaultsKey];
    if (repID.length == 0) return nil;
    NSMutableDictionary *rep = [NSMutableDictionary dictionaryWithObject:repID forKey:@"rep_id"];
    NSString *name = [defaults stringForKey:kWXSyncRepNameDefaultsKey];
    if (name.length > 0) rep[@"name"] = name;
    NSString *role = [defaults stringForKey:kWXSyncRepRoleDefaultsKey];
    if (role.length > 0) rep[@"role"] = role;
    return rep;
}

#pragma mark - 状态

- (NSUInteger)pendingCount {
    __block NSUInteger count = 0;
    dispatch_sync(self.queue, ^{
        NSDictionary *outbox = [self loadOutbox_unlocked];
        count = [outbox[@"events"] count] + [outbox[@"claimCodes"] count] +
            [outbox[@"links"] count] + [outbox[@"merges"] count];
    });
    return count;
}

- (NSDate *)lastSyncAt {
    __block NSDate *date = nil;
    dispatch_sync(self.queue, ^{
        NSTimeInterval ts = [[self loadState_unlocked][@"lastSyncAt"] doubleValue];
        if (ts > 0) date = [NSDate dateWithTimeIntervalSince1970:ts];
    });
    return date;
}

/// L-N3：累计被丢弃的超限事件条数（未确认清零前一直保留）。
- (NSUInteger)overLimitDroppedCount {
    __block NSUInteger count = 0;
    dispatch_sync(self.queue, ^{
        count = [[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue];
    });
    return count;
}

/// L-N3：老板在工作台看到超限提示后确认清除（记数归零）。
- (void)clearOverLimitDroppedCount {
    dispatch_async(self.queue, ^{
        NSMutableDictionary *state = [self loadState_unlocked];
        state[@"overLimitDropped"] = @0;
        [self saveState_unlocked:state];
    });
}

- (NSUInteger)lastOutboxArchiveCount {
    return [[NSUserDefaults standardUserDefaults] integerForKey:kWXSyncLastArchiveCountDefaultsKey];
}

- (NSString *)lastOutboxArchivePath {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kWXSyncLastArchivePathDefaultsKey];
}

- (void)fetchSyncStatusWithCompletion:(void (^)(NSDictionary *, NSError *))completion {
    dispatch_async(self.queue, ^{
        NSDictionary *outbox = [self loadOutbox_unlocked];
        NSUInteger pending = [outbox[@"events"] count] + [outbox[@"claimCodes"] count] +
            [outbox[@"links"] count] + [outbox[@"merges"] count];
        NSTimeInterval ts = [[self loadState_unlocked][@"lastSyncAt"] doubleValue];
        id last = ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSNull null];
        NSDictionary *status = @{ @"lastSyncAt": last, @"pendingCount": @(pending),
                                  @"overLimitDropped": @([[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue]) };
        if (!completion) return;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(status, nil); });
    });
}

#pragma mark - 网络（ephemeral session，照 WXRepAI 的 requestJSON）

- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message {
    return [self errorWithCode:code message:message status:0];
}

- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message status:(NSInteger)status {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:(message ?: @"同步失败")
        forKey:NSLocalizedDescriptionKey];
    if (status > 0) info[WXSyncHTTPStatusUserInfoKey] = @(status);
    return [NSError errorWithDomain:WXSyncServiceErrorDomain code:code userInfo:info];
}

- (void)postToPath:(NSString *)path
              body:(NSDictionary *)body
           attempt:(NSInteger)attempt
        completion:(void (^)(NSDictionary *result, NSError *error))completion {
    void (^reply)(NSDictionary *, NSError *) = ^(NSDictionary *result, NSError *error) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(result, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(result, error); });
    };
    NSString *key = [self repKey];
    if (!key.length) { reply(nil, [self errorWithCode:1 message:@"未配置同步密钥，请在工作台设置"]); return; }
    NSString *base = self.baseURL ?: @"";
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:path]];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        reply(nil, [self errorWithCode:2 message:@"同步地址无效，需使用 HTTPS"]); return;
    }
    NSError *jsonError = nil;
    NSData *payload = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jsonError];
    if (!payload || jsonError) { reply(nil, [self errorWithCode:3 message:@"请求序列化失败"]); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:kWXSyncTimeout];
    request.HTTPMethod = @"POST";
    request.HTTPBody = payload;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:key forHTTPHeaderField:@"X-Rep-Key"];

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForResource = kWXSyncTimeout;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config
        delegate:[WXSyncRedirectPolicy new] delegateQueue:nil];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { reply(nil, [self errorWithCode:4 message:@"同步服务已释放"]); return; }
        if (error) {
            // 网络错误重试一次（401/403 不适用，这里 error 不是 HTTP 状态，不区分）。
            if (attempt == 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               self.queue, ^{
                    [self postToPath:path body:body attempt:1 completion:completion];
                });
                return;
            }
            NSString *msg = error.code == NSURLErrorTimedOut
                ? @"同步请求超时"
                : [NSString stringWithFormat:@"网络请求失败 (%ld)", (long)error.code];
            reply(nil, [self errorWithCode:5 message:msg]);
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSInteger status = http.statusCode;
        if (!http || status < 200 || status >= 300) {
            // 401/403 是鉴权问题、409 是业务冲突（码/专链已属于另一客户），重试无意义。
            if (attempt == 0 && status != 401 && status != 403 && status != 409) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               self.queue, ^{
                    [self postToPath:path body:body attempt:1 completion:completion];
                });
                return;
            }
            NSString *message = status == 401 || status == 403 ? @"同步密钥无效或无权限（请检查密钥）"
                : status == 409 ? @"该码/专链已属于另一客户"
                : [NSString stringWithFormat:@"后端返回 HTTP %ld", (long)status];
            reply(nil, [self errorWithCode:6 message:message status:status]);
            return;
        }
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSDictionary *result = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        [self cacheRepInfoFromResult:result];
        reply(result, nil);
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

#pragma mark - 分批推事件（M1/M2，内部用）

/// 把事件按 WXSyncBatchSize 分批、顺序发送；每批按后端 failed 列表只删已接受的
/// （removeAcceptedFromOutbox=YES 时删 outbox 里对应的已接受事件）。
/// L-N3：failed 里 reason 为 over_limit 的条目是永久性校验失败（单笔超 100000），
/// 直接从 outbox 丢弃、不再无限重试，并记数到 state 供工作台提示；
/// 其他 reason 的失败仍留在 outbox 下次重试。完成时回调
/// (已接受条数, 可重试失败条数, 丢弃的超限条数, 首个错误)。
/// 整批网络失败不删任何事件。注意：只有 removeAcceptedFromOutbox=YES 时才删
/// outbox（全量重推不走 outbox，不过限丢弃只影响积压通道）。
- (void)sendEventBatches:(NSArray<NSArray<NSDictionary *> *> *)batches
                   repID:(NSString *)repID
    removeAcceptedFromOutbox:(BOOL)removeFromOutbox
              completion:(void (^)(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError))completion {
    void (^reply)(NSUInteger, NSUInteger, NSUInteger, NSError *) = ^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(accepted, failed, overLimitDropped, firstError);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(accepted, failed, overLimitDropped, firstError); });
    };
    if (batches.count == 0) { reply(0, 0, 0, nil); return; }
    __block NSUInteger index = 0;
    __block NSUInteger acceptedTotal = 0;
    __block NSUInteger failedTotal = 0;
    __block NSUInteger droppedTotal = 0;
    __block NSError *firstError = nil;
    __weak typeof(self) weakSelf = self;
    __block void (^sendNext)(void);
    sendNext = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || index >= batches.count) {
            void (^finishReply)(NSUInteger, NSUInteger, NSUInteger, NSError *) = [reply copy];
            NSUInteger accepted = acceptedTotal, failed = failedTotal, dropped = droppedTotal;
            NSError *error = firstError;
            sendNext = nil;
            finishReply(accepted, failed, dropped, error);
            return;
        }
        NSArray<NSDictionary *> *batch = batches[index];
        index++;
        NSDictionary *body = @{ @"rep_id": repID ?: @"unknown", @"events": batch };
        [self postToPath:@"/sync" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) { reply(acceptedTotal, failedTotal, droppedTotal, firstError); return; }
            if (!error) {
                NSSet *failedIDs = [strongSelf failedRecordIDsInResult:result batch:batch];
                NSSet *permanentIDs = [strongSelf permanentFailedRecordIDsInResult:result];
                // 永久失败不计入可重试失败，也不触发 firstError（否则 lastSyncAt
                // 永远不更新，正是 L-N3 毒批次的症状）；只计入丢弃数。
                NSUInteger retryableFailed = failedIDs.count - permanentIDs.count;
                acceptedTotal += batch.count - failedIDs.count;
                failedTotal += retryableFailed;
                droppedTotal += permanentIDs.count;
                if (removeFromOutbox && (failedIDs.count < batch.count || permanentIDs.count > 0)) {
                    dispatch_async(strongSelf.queue, ^{
                        [strongSelf removeAcceptedEvents_unlocked:batch failedIDs:failedIDs];
                        NSUInteger dropped = [strongSelf removePermanentFailedEvents_unlocked:batch permanentIDs:permanentIDs];
                        if (dropped > 0) {
                            [strongSelf recordOverLimitDropped_unlocked:dropped];
                            NSLog(@"[WeChatPoints] dropped %lu over-limit events from outbox (permanent failure, will not retry)", (unsigned long)dropped);
                        }
                    });
                }
                if (retryableFailed > 0 && !firstError) {
                    firstError = [strongSelf errorWithCode:8 message:@"部分事件未被后端接受，已留在 outbox 下次重试"];
                }
            } else {
                failedTotal += batch.count;
                if (!firstError) firstError = error;
                NSLog(@"[WeChatPoints] sync batch failed (%lu events kept in outbox): %@",
                      (unsigned long)batch.count, error.localizedDescription);
            }
            sendNext();
        }];
    };
    sendNext();
}

- (NSArray<NSArray<NSDictionary *> *> *)batchesOfEvents:(NSArray<NSDictionary *> *)events {
    NSMutableArray *batches = [NSMutableArray array];
    for (NSUInteger i = 0; i < events.count; i += WXSyncBatchSize) {
        NSUInteger len = MIN(WXSyncBatchSize, events.count - i);
        [batches addObject:[events subarrayWithRange:NSMakeRange(i, len)]];
    }
    return batches;
}

#pragma mark - 公开同步接口

- (void)pushEvents:(NSArray<NSDictionary *> *)events
        completion:(void (^)(NSDictionary *, NSError *))completion {
    if (events.count == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(@{}, nil); });
        return;
    }
    NSMutableArray *clean = [NSMutableArray arrayWithCapacity:events.count];
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:[NSDictionary class]]) continue;
        if (![event[@"record_id"] isKindOfClass:[NSString class]]) continue;
        [clean addObject:event];
    }
    if (clean.count == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(@{}, nil); });
        return;
    }
    // 先写 outbox 再推：本机崩溃/断网也不会丢事件。
    dispatch_async(self.queue, ^{
        [self enqueueEvents_unlocked:clean];
        NSString *repID = [self repID_unlocked];
        NSArray *batches = [self batchesOfEvents:clean];
        [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:YES
            completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError) {
            // L3：事件积压清空后才更新 lastSyncAt（在 _queue 上排队检查）。
            [self markSyncedNowIfEventsClear];
            if (completion) {
                completion(@{ @"accepted": @(accepted), @"failed": @(failed), @"overLimitDropped": @(overLimitDropped) }, firstError);
            }
        }];
    });
}

- (void)pushClaimCodeHash:(NSString *)codeHash
                  forWxid:(NSString *)wxid
                expiresAt:(NSDate *)expiresAt
               completion:(void (^)(NSDictionary *, NSError *))completion {
    if (![codeHash isKindOfClass:[NSString class]] || codeHash.length == 0 ||
        ![wxid isKindOfClass:[NSString class]] || wxid.length == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [self errorWithCode:7 message:@"认领码哈希或客户标识无效"]);
        });
        return;
    }
    NSDictionary *entry = @{
        @"code_hash": codeHash,
        @"wxid": wxid,
        // 后端只收整数秒；timeIntervalSince1970 是小数，直接发会被后端以 400 拒绝。
        @"expires_at": @((long long)[expiresAt timeIntervalSince1970])
    };
    NSString *repID = [self repID];
    NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
    [body addEntriesFromDictionary:entry];
    [self postToPath:@"/sync/claim-code" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
        if (error) {
            NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
            if (status == 409) {
                // 该码已属于另一客户：不进重试队列（同一哈希会无限重试），也不悄悄
                // 换新码重推（弹窗已展示的旧码会对不上）；记入待补发队列，工作台
                // “待补发认领码”行会列出该客户，老板点进去补发新码。
                [[WXPointsStore sharedStore] markClaimCodePendingForWxid:wxid];
                NSLog(@"[WeChatPoints] claim code 409 (belongs to another customer), marked pending for resend: %@", wxid);
            } else {
                // 失败不影响已生成的码：记日志，进 outbox 待推队列，下次 syncNow 补推。
                NSLog(@"[WeChatPoints] claim code sync failed, queued for next sync: %@", error.localizedDescription);
                dispatch_async(self.queue, ^{ [self enqueueClaimCode_unlocked:entry]; });
            }
        }
        if (completion) completion(result, error);
    }];
}

#pragma mark - 专链（#会员）

- (NSString *)memberLinkURLForToken:(NSString *)token {
    if (token.length == 0) return nil;
    NSString *mall = [[self class] currentMallURL] ?: @"";
    while (mall.length > 0 && [mall hasSuffix:@"/"]) mall = [mall substringToIndex:mall.length - 1];
    return [NSString stringWithFormat:@"%@/?t=%@", mall, token];
}

- (void)fetchMemberLinkForWxid:(NSString *)wxid
                    completion:(void (^)(NSString *, NSError *))completion {
    void (^reply)(NSString *, NSError *) = ^(NSString *link, NSError *error) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(link, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(link, error); });
    };
    if (![wxid isKindOfClass:[NSString class]] || wxid.length == 0) {
        reply(nil, [self errorWithCode:7 message:@"客户标识无效"]);
        return;
    }
    NSString *customer = [[WXPointsStore sharedStore] resolvedWxidForWxid:wxid] ?: wxid;
    // 本地有该客户的专链 token 则直接用，不再向后端申请。
    NSString *token = [[WXPointsStore sharedStore] memberLinkTokenForWxid:customer];
    NSString *localLink = [self memberLinkURLForToken:token];
    if (localLink) { reply(localLink, nil); return; }
    // 没有则向后端申请：body 只有 {wxid}，鉴权只走 Header X-Rep-Key。
    [self postToPath:@"/sync/link" body:@{ @"wxid": customer } attempt:0
        completion:^(NSDictionary *result, NSError *error) {
        if (error) { reply(nil, error); return; }
        NSString *newToken = result[@"token"];
        NSString *link = result[@"link"];
        if ([newToken isKindOfClass:[NSString class]] && newToken.length > 0) {
            // 后端发的 token 存本地客户记录（与认领码同类数据放一起），明文不记日志。
            [[WXPointsStore sharedStore] setMemberLinkToken:newToken forWxid:customer
                createdAt:[NSDate date]];
            if (![link isKindOfClass:[NSString class]] || link.length == 0) {
                link = [self memberLinkURLForToken:newToken];
            }
        }
        if ([link isKindOfClass:[NSString class]] && link.length > 0) reply(link, nil);
        else reply(nil, [self errorWithCode:9 message:@"后端未返回专链"]);
    }];
}

- (void)pushMemberLinkForWxid:(NSString *)wxid
                   completion:(void (^)(NSDictionary *, NSError *))completion {
    if (![wxid isKindOfClass:[NSString class]] || wxid.length == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [self errorWithCode:7 message:@"客户标识无效"]);
        });
        return;
    }
    NSString *customer = [[WXPointsStore sharedStore] resolvedWxidForWxid:wxid] ?: wxid;
    [self pushMemberLinkForWxid:customer attempt:0 completion:completion];
}

/// 推送模式：body {wxid, token_hash, created_at}。409 时重新生成一个 token 再推一次。
- (void)pushMemberLinkForWxid:(NSString *)wxid
                      attempt:(NSInteger)attempt
                   completion:(void (^)(NSDictionary *, NSError *))completion {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *token = [store memberLinkTokenForWxid:wxid];
    if (token.length == 0) token = [store generateMemberLinkTokenForWxid:wxid];
    if (token.length == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [self errorWithCode:7 message:@"专链 token 生成失败"]);
        });
        return;
    }
    NSString *tokenHash = [[self class] sha256HexString:token];
    NSDate *createdAt = [store memberLinkCreatedAtForWxid:wxid] ?: [NSDate date];
    NSDictionary *entry = @{
        @"wxid": wxid,
        @"token_hash": tokenHash ?: @"",
        @"created_at": @((long long)[createdAt timeIntervalSince1970])
    };
    NSString *repID = [self repID];
    NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
    [body addEntriesFromDictionary:entry];
    __weak typeof(self) weakSelf = self;
    [self postToPath:@"/sync/link" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            if (completion) completion(nil, [self errorWithCode:4 message:@"同步服务已释放"]);
            return;
        }
        if (error) {
            NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
            if (status == 409 && attempt == 0) {
                // 该 token 属于另一客户（随机串几乎不可能发生）：重新生成再推一次。
                NSLog(@"[WeChatPoints] member link 409, regenerating token and retrying once: %@", wxid);
                [store generateMemberLinkTokenForWxid:wxid];
                [self pushMemberLinkForWxid:wxid attempt:1 completion:completion];
                return;
            }
            NSLog(@"[WeChatPoints] member link sync failed, queued for next sync: %@", error.localizedDescription);
            dispatch_async(self.queue, ^{ [self enqueueLink_unlocked:entry]; });
        } else {
            dispatch_async(self.queue, ^{
                [self removeLinksForWxids_unlocked:[NSSet setWithObject:wxid]];
            });
        }
        if (completion) completion(result, error);
    }];
}

#pragma mark - 合并（H5）

- (void)pushMergeFromWxid:(NSString *)sourceWxid
                   toWxid:(NSString *)targetWxid
               completion:(void (^)(NSDictionary *, NSError *))completion {
    if (![sourceWxid isKindOfClass:[NSString class]] || sourceWxid.length == 0 ||
        ![targetWxid isKindOfClass:[NSString class]] || targetWxid.length == 0) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [self errorWithCode:7 message:@"合并的客户标识无效"]);
        });
        return;
    }
    NSDictionary *entry = @{ @"source_wxid": sourceWxid, @"target_wxid": targetWxid };
    // 先记入 outbox 再推：失败稍后重试，不静默丢弃。
    dispatch_async(self.queue, ^{ [self enqueueMerge_unlocked:entry]; });
    NSString *repID = [self repID];
    NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
    [body addEntriesFromDictionary:entry];
    [self postToPath:@"/sync/merge" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
        if (!error) {
            dispatch_async(self.queue, ^{ [self removeMerges_unlocked:@[entry]]; });
            [self markSyncedNowIfEventsClear];
        } else {
            NSLog(@"[WeChatPoints] merge sync failed, kept in outbox: %@", error.localizedDescription);
        }
        if (completion) completion(result, error);
    }];
}

#pragma mark - 全量推送（syncNow，M1/M2/M11/L3/L6）

- (void)syncNowWithCompletion:(void (^)(BOOL, NSError *))completion {
    [self syncNowWithDetailedCompletion:^(NSDictionary *result, NSError *error) {
        if (!completion) return;
        BOOL success = [result[@"eventsOK"] boolValue] && [result[@"mergesOK"] boolValue];
        if ([NSThread isMainThread]) completion(success, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(success, error); });
    }];
}

- (void)syncNowWithDetailedCompletion:(void (^)(NSDictionary *, NSError *))completion {
    void (^reply)(NSDictionary *, NSError *) = ^(NSDictionary *result, NSError *error) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(result, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(result, error); });
    };
    dispatch_async(self.queue, ^{
        // L6：先归档超限 / 过期事件，再推剩下的。
        [self pruneOutboxIfNeeded_unlocked];
        NSDictionary *outbox = [self loadOutbox_unlocked];
        NSArray *events = [outbox[@"events"] copy] ?: @[];
        NSArray *codes = [outbox[@"claimCodes"] copy] ?: @[];
        NSArray *links = [outbox[@"links"] copy] ?: @[];
        NSArray *merges = [outbox[@"merges"] copy] ?: @[];
        if (events.count == 0 && codes.count == 0 && links.count == 0 && merges.count == 0) {
            [self markSyncedNow_unlocked];
            reply(@{ @"eventsOK": @YES, @"mergesOK": @YES, @"eventsFailed": @0,
                     @"claimCodesPending": @0, @"claimCodesFailed": @0,
                     @"linksPending": @0, @"linksFailed": @0, @"mergesPending": @0,
                     // L-N3：即使 outbox 为空，之前自动推送时丢弃的超限事件也要报出来，
                     // 否则老板永远看不到那句提示。
                     @"eventsOverLimitDropped": @([[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue]) }, nil);
            return;
        }
        NSString *repID = [self repID_unlocked];
        __block NSError *firstError = nil;
        __block NSUInteger eventsFailed = 0;
        __block BOOL eventsOK = YES;
        __block BOOL mergesOK = YES;
        __block NSUInteger codesFailed = 0;
        __block NSUInteger linksFailed = 0;
        __weak typeof(self) weakSelf = self;

        // 全部通道跑完后结算：L3 只在事件与合并积压清空后更新 lastSyncAt；
        // 认领码 / 专链失败不阻止更新（M11）。
        void (^finish)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) {
                reply(@{ @"eventsOK": @NO, @"mergesOK": @NO, @"eventsFailed": @(eventsFailed),
                         @"claimCodesPending": @0, @"claimCodesFailed": @(codesFailed),
                         @"linksPending": @0, @"linksFailed": @(linksFailed),
                         @"mergesPending": @(merges.count), @"eventsOverLimitDropped": @0 }, firstError);
                return;
            }
            dispatch_async(self.queue, ^{
                NSDictionary *remaining = [self loadOutbox_unlocked];
                NSUInteger codesPending = [remaining[@"claimCodes"] count];
                NSUInteger linksPending = [remaining[@"links"] count];
                NSUInteger mergesPending = [remaining[@"merges"] count];
                if ([remaining[@"events"] count] == 0 && mergesPending == 0) {
                    [self markSyncedNow_unlocked];
                }
                reply(@{ @"eventsOK": @(eventsOK), @"mergesOK": @(mergesOK),
                         @"eventsFailed": @(eventsFailed),
                         @"claimCodesPending": @(codesPending), @"claimCodesFailed": @(codesFailed),
                         @"linksPending": @(linksPending), @"linksFailed": @(linksFailed),
                         @"mergesPending": @(mergesPending),
                         // L-N3：未确认的超限丢弃总数（含本次与之前自动推送时丢的），
                         // 工作台提示后调用 clearOverLimitDroppedCount 确认清零。
                         @"eventsOverLimitDropped": @([[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue]) }, firstError);
            });
        };

        // 通道 4：专链逐条推，成败独立。
        void (^runLinks)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) { finish(); return; }
            if (links.count == 0) { finish(); return; }
            __block NSUInteger linksRemaining = links.count;
            for (NSDictionary *entry in links) {
                NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
                [body addEntriesFromDictionary:entry];
                [self postToPath:@"/sync/link" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!error) {
                        dispatch_async(strongSelf.queue, ^{
                            [strongSelf removeLinksForWxids_unlocked:[NSSet setWithObject:entry[@"wxid"]]];
                        });
                    } else {
                        // 409：该 token 属于另一客户——本地换一个新 token，旧条目删掉、
                        // 新条目进队列下次再推，不在这里无限重试。
                        NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                        if (status == 409) {
                            [[WXPointsStore sharedStore] generateMemberLinkTokenForWxid:entry[@"wxid"]];
                            dispatch_async(strongSelf.queue, ^{
                                [strongSelf removeLinksForWxids_unlocked:[NSSet setWithObject:entry[@"wxid"]]];
                                NSString *newToken = [[WXPointsStore sharedStore] memberLinkTokenForWxid:entry[@"wxid"]];
                                NSString *newHash = [[strongSelf class] sha256HexString:newToken] ?: @"";
                                NSDictionary *newEntry = @{
                                    @"wxid": entry[@"wxid"],
                                    @"token_hash": newHash,
                                    @"created_at": @((long long)[[NSDate date] timeIntervalSince1970])
                                };
                                [strongSelf enqueueLink_unlocked:newEntry];
                            });
                        }
                        linksFailed++;
                    }
                    if (--linksRemaining == 0) finish();
                }];
            }
        };

        // 通道 3：认领码逐条推，成败独立；失败只记数、不进 firstError（M11）。
        void (^runCodes)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) { finish(); return; }
            if (codes.count == 0) { runLinks(); return; }
            __block NSUInteger codesRemaining = codes.count;
            for (NSDictionary *entry in codes) {
                // 旧版 outbox 里存的 expires_at 可能是小数，发送前统一取整，否则后端 400。
                NSMutableDictionary *fixedEntry = [entry mutableCopy];
                fixedEntry[@"expires_at"] = @([entry[@"expires_at"] longLongValue]);
                NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
                [body addEntriesFromDictionary:fixedEntry];
                [self postToPath:@"/sync/claim-code" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!error) {
                        dispatch_async(strongSelf.queue, ^{
                            [strongSelf removeClaimCodesForWxids_unlocked:[NSSet setWithObject:entry[@"wxid"]]];
                        });
                    } else {
                        // 409 的码已属于另一客户：不再反复推同一哈希，删掉旧条目，
                        // 记入待补发队列（工作台“待补发认领码”行列出该客户，老板点
                        // 进去补发新码）；换新码重推由认领码补发入口触发，不悄悄重推。
                        NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                        if (status == 409) {
                            dispatch_async(strongSelf.queue, ^{
                                [strongSelf removeClaimCodesForWxids_unlocked:[NSSet setWithObject:entry[@"wxid"]]];
                                [[WXPointsStore sharedStore] markClaimCodePendingForWxid:entry[@"wxid"]];
                            });
                        }
                        codesFailed++;
                    }
                    if (--codesRemaining == 0) runLinks();
                }];
            }
        };

        // 通道 2：合并逐条推；失败留在 outbox，计入整体失败。
        void (^runMerges)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) { finish(); return; }
            if (merges.count == 0) { runCodes(); return; }
            __block NSUInteger mergesRemaining = merges.count;
            for (NSDictionary *entry in merges) {
                NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
                [body addEntriesFromDictionary:entry];
                [self postToPath:@"/sync/merge" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!error) {
                        dispatch_async(strongSelf.queue, ^{
                            [strongSelf removeMerges_unlocked:@[entry]];
                        });
                    } else {
                        mergesOK = NO;
                        if (!firstError) firstError = error;
                    }
                    if (--mergesRemaining == 0) runCodes();
                }];
            }
        };

        // 通道 1：事件按 100 条一批顺序推（M2），按 failed 列表只删已接受的（M1）。
        if (events.count == 0) {
            runMerges();
        } else {
            NSArray *batches = [self batchesOfEvents:events];
            [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:YES
                completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *batchError) {
                // L-N3：丢弃的超限条数已在 sendEventBatches 内记到 state，
                // finish 时从 state 读未确认总数进 result，这里不用再传。
                (void)overLimitDropped;
                eventsFailed = failed;
                if (batchError) {
                    eventsOK = NO;
                    firstError = batchError;
                }
                runMerges();
            }];
        }
    });
}

#pragma mark - 全量重推

- (void)resyncAllEvents:(NSArray<NSDictionary *> *)events
             completion:(void (^)(NSDictionary *, NSError *))completion {
    void (^reply)(NSDictionary *, NSError *) = ^(NSDictionary *result, NSError *error) {
        if (!completion) return;
        if ([NSThread isMainThread]) completion(result, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(result, error); });
    };
    NSMutableArray *clean = [NSMutableArray array];
    for (NSDictionary *event in events ?: @[]) {
        if (![event isKindOfClass:[NSDictionary class]]) continue;
        if (![event[@"record_id"] isKindOfClass:[NSString class]]) continue;
        [clean addObject:event];
    }
    // 先把待补发的认领码 / 专链 / 合并与积压事件按 syncNow 推掉（分开结算），
    // 再重推本地全部记录。
    [self syncNowWithDetailedCompletion:^(NSDictionary *syncResult, NSError *syncError) {
        if (clean.count == 0) {
            reply(@{ @"pushed": @0, @"failed": @0, @"total": @0,
                     @"pendingEvents": @([syncResult[@"eventsFailed"] unsignedIntegerValue]),
                     @"pendingClaimCodes": syncResult[@"claimCodesPending"] ?: @0,
                     @"pendingLinks": syncResult[@"linksPending"] ?: @0,
                     @"pendingMerges": syncResult[@"mergesPending"] ?: @0 }, syncError);
            return;
        }
        NSString *repID = [self repID];
        NSArray *batches = [self batchesOfEvents:clean];
        // 重推不走 outbox：本地账本就是原件，失败只记数、不重复入队；
        // 后端按 (record_id, kind) 去重，已同步过的不会重复记账。
        [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:NO
            completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError) {
            // L-N3：全量重推不走 outbox，超限事件不丢弃、只记数；这里 failed
            // 包含超限条数（它们确实没推上去），pendingEvents 只计可重试的。
            reply(@{ @"pushed": @(accepted), @"failed": @(failed + overLimitDropped), @"total": @(clean.count),
                     @"pendingEvents": @(failed),
                     @"pendingClaimCodes": syncResult[@"claimCodesPending"] ?: @0,
                     @"pendingLinks": syncResult[@"linksPending"] ?: @0,
                     @"pendingMerges": syncResult[@"mergesPending"] ?: @0 }, firstError);
        }];
    }];
}

@end
