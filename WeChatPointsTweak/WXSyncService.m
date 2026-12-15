//
//  WXSyncService.m
//  WeChatPoints
//
//  会员账本 <-> 商城后端的双向同步服务：
//  1. 出站推送：本地记账 / 撤销 / 认领码 / 专链 / 合并 先入 outbox 再异步推送；
//  2. 入站拉取：GET {baseURL}/sync/pull 拉取商城兑换、周榜/荣誉奖励、后台调账，幂等合入本地账本。
//  网络使用复用型 ephemeral NSURLSession，仅允许 HTTPS 与同源同方法重定向；密钥仅存 iOS Keychain。
//

#import "WXSyncService.h"
#import "WXMemberUI.h"
#import "WXConfig.h"
#import "WXPointsStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

NSString * const WXSyncServiceErrorDomain = @"WXSyncService";
NSString * const WXSyncKeychainService = @"com.wechat.membercenter.synckey";
NSString * const WXSyncHTTPStatusUserInfoKey = @"WXSyncHTTPStatus";
NSString * const WXSyncLedgerRejectedNotification = @"WXSyncLedgerRejectedNotification";
NSString * const WXSyncOutboxArchivedNotification = @"WXSyncOutboxArchivedNotification";
NSString * const WXSyncDidCompletePullNotification = @"WXSyncDidCompletePullNotification";
const NSUInteger WXSyncBatchSize = 100;
const NSUInteger WXSyncOutboxMaxEvents = 2000;
const NSTimeInterval WXSyncOutboxMaxAgeSeconds = 30 * 24 * 3600;

static NSString * const kWXSyncKeychainAccount = @"repKey";
static NSTimeInterval const kWXSyncTimeout = 30.0;
static NSString * const kWXSyncOutboxFileName = @"sync_outbox.plist";
static NSString * const kWXSyncStateFileName = @"sync_state.plist";
static NSString * const kWXSyncRepIDDefaultsKey = @"WXSyncRepID";
static NSString * const kWXSyncRepNameDefaultsKey = @"WXSyncRepName";
static NSString * const kWXSyncRepRoleDefaultsKey = @"WXSyncRepRole";
static NSString * const kWXSyncLastArchiveCountDefaultsKey = @"WXSyncLastArchiveCount";
static NSString * const kWXSyncLastArchivePathDefaultsKey = @"WXSyncLastArchivePath";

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
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, assign) BOOL syncInFlight;
@property (nonatomic, strong) NSMutableArray<void (^)(NSDictionary *, NSError *)> *syncWaiters;
@property (nonatomic, assign) BOOL pullInFlight;
@property (nonatomic, strong) NSMutableArray<void (^)(NSDictionary *, NSError *)> *pullWaiters;
@property (nonatomic, assign) NSTimeInterval lastPullAttemptAt;

- (NSMutableDictionary *)loadOutbox_unlocked;
- (BOOL)saveOutbox_unlocked:(NSDictionary *)outbox;
- (void)enqueueEvents_unlocked:(NSArray<NSDictionary *> *)events;
- (void)enqueueClaimCode_unlocked:(NSDictionary *)entry;
- (void)enqueueLink_unlocked:(NSDictionary *)entry;
- (void)enqueueMerge_unlocked:(NSDictionary *)entry;
- (void)removeAcceptedEvents_unlocked:(NSArray<NSDictionary *> *)batch failedTuples:(NSSet<NSString *> *)failedTuples;
- (NSUInteger)removePermanentFailedEvents_unlocked:(NSArray<NSDictionary *> *)batch permanentTuples:(NSSet<NSString *> *)permanentTuples;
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
- (void)clearCachedRepInfo;
- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message;
- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message status:(NSInteger)status;
- (NSSet<NSString *> *)failedTupleKeysInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch;
- (NSSet<NSString *> *)permanentFailedTupleKeysInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch;
- (void)sendEventBatches:(NSArray<NSArray<NSDictionary *> *> *)batches
                   repID:(NSString *)repID
    removeAcceptedFromOutbox:(BOOL)removeFromOutbox
              completion:(void (^)(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError))completion;
- (NSArray<NSArray<NSDictionary *> *> *)batchesOfEvents:(NSArray<NSDictionary *> *)events;
- (NSString *)memberLinkURLForToken:(NSString *)token;
- (void)pushMemberLinkForWxid:(NSString *)wxid
                      attempt:(NSInteger)attempt
                   completion:(void (^)(NSDictionary *result, NSError *error))completion;
- (void)requestMethod:(NSString *)method
                 path:(NSString *)path
                 body:(NSDictionary *)body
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
static NSString * const kWXCustomAdminURLDefaultsKey = @"WXCustomAdminPanelURL";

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

+ (NSString *)currentAdminURL {
    NSString *custom = [[NSUserDefaults standardUserDefaults] stringForKey:kWXCustomAdminURLDefaultsKey];
    NSString *norm = [self normalizedURL:custom withTrailingSlash:YES];
    if (norm.length > 0) return norm;
    return [self normalizedURL:kWXAdminPanelURL withTrailingSlash:YES];
}

+ (void)setCustomAdminURL:(NSString *)url {
    NSString *norm = [self normalizedURL:url withTrailingSlash:YES];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (norm.length > 0) {
        [ud setObject:norm forKey:kWXCustomAdminURLDefaultsKey];
    } else {
        [ud removeObjectForKey:kWXCustomAdminURLDefaultsKey];
    }
    [ud synchronize];
}

+ (NSString *)currentAdminAPIBaseURL {
    NSString *base = [self normalizedURL:[self currentAdminURL] withTrailingSlash:NO];
    return [base stringByAppendingString:@"/api/v1"];
}

+ (void)presentAdminPanelFrom:(UIViewController *)fromVC {
    NSString *urlStr = [self currentAdminURL];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        dlopen("/System/Library/Frameworks/SafariServices.framework/SafariServices", RTLD_LAZY);
        Class sfCls = NSClassFromString(@"SFSafariViewController");
        if (sfCls && [sfCls instancesRespondToSelector:@selector(initWithURL:)] && fromVC) {
            UIViewController *sf = [[sfCls alloc] initWithURL:url];
            if (sf) {
                if ([sf respondsToSelector:NSSelectorFromString(@"setPreferredControlTintColor:")]) {
                    [sf setValue:WXUIAccent() forKey:@"preferredControlTintColor"];
                }
                [fromVC presentViewController:sf animated:YES completion:nil];
                return;
            }
        }
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    });
}

- (void)clearCloudCustomersWithAdminPassword:(NSString *)password
                                  completion:(void (^)(BOOL success, NSString *errorMessage))completion {
    void (^reply)(BOOL, NSString *) = ^(BOOL ok, NSString *msg) {
        if (!completion) return;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, msg); });
    };
    NSString *pw = [password isKindOfClass:[NSString class]] ? password : @"";
    if (!pw.length) {
        reply(NO, @"请输入网页管理后台的管理员密码");
        return;
    }
    NSString *apiBase = [[self class] currentAdminAPIBaseURL];
    NSURL *authURL = [NSURL URLWithString:[apiBase stringByAppendingString:@"/admin/auth"]];
    NSURL *clearURL = [NSURL URLWithString:[apiBase stringByAppendingString:@"/admin/clear-customers"]];
    if (!authURL || !clearURL) {
        reply(NO, @"管理后台接口地址无效");
        return;
    }
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 20.0;
    cfg.timeoutIntervalForResource = 30.0;
    cfg.HTTPCookieStorage = nil;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *authReq = [NSMutableURLRequest requestWithURL:authURL];
    authReq.HTTPMethod = @"POST";
    [authReq setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    authReq.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"password": pw} options:0 error:nil];

    [[sess dataTaskWithRequest:authReq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            [sess finishTasksAndInvalidate];
            reply(NO, [NSString stringWithFormat:@"连接管理后台失败：%@", err.localizedDescription ?: @"网络异常"]);
            return;
        }
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        NSDictionary *obj = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *token = [obj isKindOfClass:[NSDictionary class]] && [obj[@"token"] isKindOfClass:[NSString class]] ? obj[@"token"] : nil;
        if (code != 200 || !token.length) {
            [sess finishTasksAndInvalidate];
            NSString *serverMsg = [obj isKindOfClass:[NSDictionary class]] && [obj[@"message"] isKindOfClass:[NSString class]] ? obj[@"message"] : nil;
            reply(NO, serverMsg.length ? serverMsg : [NSString stringWithFormat:@"管理员验证失败（HTTP %ld）", (long)code]);
            return;
        }
        NSMutableURLRequest *clrReq = [NSMutableURLRequest requestWithURL:clearURL];
        clrReq.HTTPMethod = @"POST";
        [clrReq setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        [clrReq setValue:token forHTTPHeaderField:@"X-Admin-Key"];
        clrReq.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
        [[sess dataTaskWithRequest:clrReq completionHandler:^(NSData *cData, NSURLResponse *cResp, NSError *cErr) {
            [sess finishTasksAndInvalidate];
            if (cErr) {
                reply(NO, [NSString stringWithFormat:@"清空云端失败：%@", cErr.localizedDescription ?: @"网络异常"]);
                return;
            }
            NSInteger cCode = [(NSHTTPURLResponse *)cResp statusCode];
            NSDictionary *cObj = cData.length ? [NSJSONSerialization JSONObjectWithData:cData options:0 error:nil] : nil;
            if (cCode == 200 && [cObj isKindOfClass:[NSDictionary class]] && [cObj[@"ok"] boolValue]) {
                reply(YES, nil);
            } else {
                NSString *m = [cObj isKindOfClass:[NSDictionary class]] && [cObj[@"message"] isKindOfClass:[NSString class]] ? cObj[@"message"] : nil;
                reply(NO, m.length ? m : [NSString stringWithFormat:@"清空云端失败（HTTP %ld）", (long)cCode]);
            }
        }] resume];
    }] resume];
}

- (void)factoryResetSyncDefaults {
    [self clearOutbox];
    [self resetPullCursor];
    [self clearRepKey];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    for (NSString *k in @[kWXCustomMallURLDefaultsKey, kWXCustomSyncAPIDefaultsKey, kWXCustomAdminURLDefaultsKey,
                          kWXSyncRepIDDefaultsKey, kWXSyncRepNameDefaultsKey, kWXSyncRepRoleDefaultsKey,
                          kWXSyncLastArchiveCountDefaultsKey, kWXSyncLastArchivePathDefaultsKey]) {
        [ud removeObjectForKey:k];
    }
    [ud synchronize];
    self.baseURL = [[self class] currentSyncAPIBaseURL];
}

- (instancetype)init {
    if (self = [super init]) {
        _queue = dispatch_queue_create("com.wechat.membercenter.sync", DISPATCH_QUEUE_SERIAL);
        _baseURL = [[self class] currentSyncAPIBaseURL];
        _syncWaiters = [NSMutableArray array];
        _pullWaiters = [NSMutableArray array];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = kWXSyncTimeout;
        config.timeoutIntervalForResource = kWXSyncTimeout * 2.0;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        _session = [NSURLSession sessionWithConfiguration:config
                                                 delegate:[WXSyncRedirectPolicy new]
                                            delegateQueue:nil];
    }
    return self;
}

- (void)dealloc {
    [_session finishTasksAndInvalidate];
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

static NSString *WXEventTupleKey(NSString *recordID, NSString *kind) {
    return [NSString stringWithFormat:@"%@\n%@", recordID ?: @"", kind.length ? kind : @""];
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

/// 按 (record_id, kind) 元组匹配 failed/accepted，防止多通道同 id 时误删。
- (NSSet<NSString *> *)failedTupleKeysInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch {
    id failed = result[@"failed"];
    NSMutableSet *tuples = [NSMutableSet set];
    if ([failed isKindOfClass:[NSArray class]]) {
        NSMutableSet *bareIDs = [NSMutableSet set];
        for (id entry in (NSArray *)failed) {
            if ([entry isKindOfClass:[NSString class]] && [(NSString *)entry length] > 0) {
                [bareIDs addObject:entry];
            } else if ([entry isKindOfClass:[NSDictionary class]]) {
                NSString *recordID = entry[@"record_id"];
                NSString *kind = [entry[@"kind"] isKindOfClass:[NSString class]] ? entry[@"kind"] : nil;
                if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) {
                    if (kind.length > 0) [tuples addObject:WXEventTupleKey(recordID, kind)];
                    else [bareIDs addObject:recordID];
                }
            }
        }
        if (bareIDs.count > 0) {
            for (NSDictionary *ev in batch) {
                if ([bareIDs containsObject:ev[@"record_id"]]) {
                    [tuples addObject:WXEventTupleKey(ev[@"record_id"], ev[@"kind"])];
                }
            }
        }
        return tuples;
    }
    id accepted = result[@"accepted"];
    if ([accepted isKindOfClass:[NSArray class]]) {
        NSMutableSet *acceptedTuples = [NSMutableSet set];
        NSMutableSet *acceptedIDs = [NSMutableSet set];
        for (id entry in (NSArray *)accepted) {
            if ([entry isKindOfClass:[NSString class]] && [(NSString *)entry length] > 0) {
                [acceptedIDs addObject:entry];
            } else if ([entry isKindOfClass:[NSDictionary class]]) {
                NSString *recordID = entry[@"record_id"];
                NSString *kind = [entry[@"kind"] isKindOfClass:[NSString class]] ? entry[@"kind"] : nil;
                if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) {
                    if (kind.length > 0) [acceptedTuples addObject:WXEventTupleKey(recordID, kind)];
                    else [acceptedIDs addObject:recordID];
                }
            }
        }
        for (NSDictionary *ev in batch) {
            NSString *rid = ev[@"record_id"];
            NSString *tKey = WXEventTupleKey(rid, ev[@"kind"]);
            if (![acceptedTuples containsObject:tKey] && ![acceptedIDs containsObject:rid]) {
                [tuples addObject:tKey];
            }
        }
        return tuples;
    }
    return tuples;
}

- (NSSet<NSString *> *)permanentFailedTupleKeysInResult:(NSDictionary *)result batch:(NSArray<NSDictionary *> *)batch {
    id failed = result[@"failed"];
    if (![failed isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *tuples = [NSMutableSet set];
    NSMutableSet *bareIDs = [NSMutableSet set];
    for (id entry in (NSArray *)failed) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        if (![entry[@"reason"] isEqualToString:@"over_limit"]) continue;
        NSString *recordID = entry[@"record_id"];
        NSString *kind = [entry[@"kind"] isKindOfClass:[NSString class]] ? entry[@"kind"] : nil;
        if ([recordID isKindOfClass:[NSString class]] && recordID.length > 0) {
            if (kind.length > 0) [tuples addObject:WXEventTupleKey(recordID, kind)];
            else [bareIDs addObject:recordID];
        }
    }
    if (bareIDs.count > 0) {
        for (NSDictionary *ev in batch) {
            if ([bareIDs containsObject:ev[@"record_id"]]) {
                [tuples addObject:WXEventTupleKey(ev[@"record_id"], ev[@"kind"])];
            }
        }
    }
    return tuples;
}

#pragma mark - outbox（调用时已在 _queue 上）

- (NSMutableDictionary *)loadOutbox_unlocked {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self outboxPath]];
    NSMutableDictionary *outbox = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"events", @"claimCodes", @"links", @"merges"]) {
        NSArray *items = d[key];
        outbox[key] = [items isKindOfClass:[NSArray class]] ? [items mutableCopy] : [NSMutableArray array];
    }
    return outbox;
}

- (BOOL)saveOutbox_unlocked:(NSDictionary *)outbox {
    return [outbox writeToFile:[self outboxPath] atomically:YES];
}

- (void)enqueueEvents_unlocked:(NSArray<NSDictionary *> *)events {
    if (events.count == 0) return;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:[NSDictionary class]]) continue;
        NSString *recordID = event[@"record_id"];
        if (![recordID isKindOfClass:[NSString class]] || recordID.length == 0) continue;
        NSMutableDictionary *stamped = [event mutableCopy];
        if (![stamped[@"enqueued_at"] isKindOfClass:[NSNumber class]]) {
            stamped[@"enqueued_at"] = @(now);
        }
        NSString *kind = [stamped[@"kind"] isKindOfClass:[NSString class]] ? stamped[@"kind"] : @"";
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            NSString *existingKind = [e[@"kind"] isKindOfClass:[NSString class]] ? e[@"kind"] : @"";
            return [e[@"record_id"] isEqualToString:recordID] && [existingKind isEqualToString:kind];
        }];
        if (idx == NSNotFound) [queued addObject:[stamped copy]];
        else queued[idx] = [stamped copy];
    }
    [self saveOutbox_unlocked:outbox];
    [self pruneOutboxIfNeeded_unlocked];
}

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

- (void)markMergeConflict_unlocked:(NSDictionary *)entry error:(NSError *)error {
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *merges = outbox[@"merges"];
    for (NSUInteger i = 0; i < merges.count; i++) {
        NSDictionary *candidate = merges[i];
        if ([candidate[@"source_wxid"] isEqual:entry[@"source_wxid"]] &&
            [candidate[@"target_wxid"] isEqual:entry[@"target_wxid"]]) {
            NSMutableDictionary *blocked = [candidate mutableCopy];
            blocked[@"conflict"] = error.localizedDescription ?: @"云端客户合并冲突";
            merges[i] = blocked;
            [self saveOutbox_unlocked:outbox];
            break;
        }
    }
}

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
    NSDictionary *identity = @{@"source_wxid":source, @"target_wxid":target};
    if (idx == NSNotFound) [queued addObject:identity];
    else if (![queued[idx][@"conflict"] length]) queued[idx] = identity;
    [self saveOutbox_unlocked:outbox];
}

- (void)removeAcceptedEvents_unlocked:(NSArray<NSDictionary *> *)batch failedTuples:(NSSet<NSString *> *)failedTuples {
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSDictionary *event in batch) {
        NSString *recordID = event[@"record_id"];
        NSString *kind = [event[@"kind"] isKindOfClass:[NSString class]] ? event[@"kind"] : @"";
        if (![recordID isKindOfClass:[NSString class]] || recordID.length == 0) continue;
        if ([failedTuples containsObject:WXEventTupleKey(recordID, kind)]) continue;
        if (![kind isEqualToString:@"reverse"]) [WXPointsStore.sharedStore acknowledgeTransactionSyncOperation:recordID];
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

- (NSUInteger)removePermanentFailedEvents_unlocked:(NSArray<NSDictionary *> *)batch permanentTuples:(NSSet<NSString *> *)permanentTuples {
    if (permanentTuples.count == 0) return 0;
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *queued = outbox[@"events"];
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (NSDictionary *event in batch) {
        NSString *recordID = event[@"record_id"];
        NSString *kind = [event[@"kind"] isKindOfClass:[NSString class]] ? event[@"kind"] : @"";
        if (![recordID isKindOfClass:[NSString class]] || ![permanentTuples containsObject:WXEventTupleKey(recordID, kind)]) continue;
        NSUInteger idx = [queued indexOfObjectPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
            NSString *existingKind = [e[@"kind"] isKindOfClass:[NSString class]] ? e[@"kind"] : @"";
            return [e[@"record_id"] isEqualToString:recordID] && [existingKind isEqualToString:kind];
        }];
        if (idx != NSNotFound) [gone addIndex:idx];
    }
    if (gone.count == 0) return 0;
    NSString *path = [[self syncDirectory] stringByAppendingPathComponent:@"sync_rejected_events.plist"];
    NSMutableDictionary *rejected = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSDictionary *event in [queued objectsAtIndexes:gone]) {
        NSString *key = WXEventTupleKey(event[@"record_id"], event[@"kind"]);
        rejected[key] = @{@"event":event, @"reason":@"over_limit", @"rejectedAt":NSDate.date};
    }
    if (![rejected writeToFile:path atomically:YES]) return 0;
    [queued removeObjectsAtIndexes:gone];
    return [self saveOutbox_unlocked:outbox] ? gone.count : 0;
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

/// 超过 2000 条或入队超过 30 天未发出（优先按 enqueued_at 判断，不误伤补录历史退货），
/// 先原子写归档文件，确认写入成功后再从 outbox 删除。
- (NSUInteger)pruneOutboxIfNeeded_unlocked {
    NSMutableDictionary *outbox = [self loadOutbox_unlocked];
    NSMutableArray *events = outbox[@"events"];
    if (events.count == 0) return 0;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval cutoff = now - WXSyncOutboxMaxAgeSeconds;
    NSMutableIndexSet *archiveIndexes = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < events.count; i++) {
        NSDictionary *ev = events[i];
        NSTimeInterval ageRef = [ev[@"enqueued_at"] doubleValue] > 0
            ? [ev[@"enqueued_at"] doubleValue]
            : [ev[@"stamp"] doubleValue];
        if (ageRef > 0 && ageRef < cutoff) [archiveIndexes addIndex:i];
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
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *shortUUID = [[NSUUID UUID].UUIDString substringToIndex:8];
    NSString *fileName = [NSString stringWithFormat:@"sync_outbox_archive_%@_%@.plist",
                          [formatter stringFromDate:[NSDate date]], shortUUID];
    NSString *path = [[self syncDirectory] stringByAppendingPathComponent:fileName];
    NSDictionary *archive = @{ @"archivedAt": @(now),
                               @"reason": @"outbox 超过 2000 条或含 30 天未发出旧事件",
                               @"events": archived };
    BOOL wrote = [archive writeToFile:path atomically:YES];
    if (!wrote) {
        NSLog(@"[WeChatPoints] outbox archive write failed, keeping items in outbox: %@", path);
        return 0;
    }
    [events removeObjectsAtIndexes:archiveIndexes];
    [self saveOutbox_unlocked:outbox];

    NSUInteger count = archived.count;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:@(count) forKey:kWXSyncLastArchiveCountDefaultsKey];
    [defaults setObject:path forKey:kWXSyncLastArchivePathDefaultsKey];
    NSLog(@"[WeChatPoints] outbox archived %lu events to %@", (unsigned long)count, path);
    NSDictionary *info = @{ @"count": @(count), @"path": path };
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:WXSyncOutboxArchivedNotification
                                                            object:nil userInfo:info];
    });
    return count;
}

- (void)clearOutbox {
    dispatch_async(self.queue, ^{
        [self saveOutbox_unlocked:@{ @"events": @[], @"claimCodes": @[], @"links": @[], @"merges": @[] }];
    });
}

- (void)purgeOutboxForWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    dispatch_async(self.queue, ^{
        NSMutableDictionary *outbox = [self loadOutbox_unlocked];
        BOOL changed = NO;
        for (NSString *key in @[@"events", @"claimCodes", @"links"]) {
            NSMutableArray *arr = outbox[key];
            NSIndexSet *gone = [arr indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger idx, BOOL *stop) {
                return [e[@"wxid"] isEqualToString:wxid];
            }];
            if (gone.count > 0) { [arr removeObjectsAtIndexes:gone]; changed = YES; }
        }
        NSMutableArray *merges = outbox[@"merges"];
        NSIndexSet *goneMerges = [merges indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger idx, BOOL *stop) {
            return [e[@"source_wxid"] isEqualToString:wxid] || [e[@"target_wxid"] isEqualToString:wxid];
        }];
        if (goneMerges.count > 0) { [merges removeObjectsAtIndexes:goneMerges]; changed = YES; }
        if (changed) [self saveOutbox_unlocked:outbox];
    });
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

- (void)markPulledNow_unlocked {
    NSMutableDictionary *state = [self loadState_unlocked];
    state[@"lastPullAt"] = @([[NSDate date] timeIntervalSince1970]);
    [self saveState_unlocked:state];
}

- (void)recordOverLimitDropped_unlocked:(NSUInteger)count {
    if (count == 0) return;
    NSMutableDictionary *state = [self loadState_unlocked];
    state[@"overLimitDropped"] = @([state[@"overLimitDropped"] unsignedIntegerValue] + count);
    [self saveState_unlocked:state];
}

- (void)markSyncedNowIfEventsClear {
    dispatch_async(self.queue, ^{
        NSDictionary *outbox = [self loadOutbox_unlocked];
        if ([outbox[@"events"] count] == 0 && [outbox[@"merges"] count] == 0) {
            [self markSyncedNow_unlocked];
        }
    });
}

- (NSString *)pullCursorScopeKeyWithRepKey:(NSString *)repKey {
    NSString *raw = [NSString stringWithFormat:@"%@|%@", self.baseURL ?: @"", repKey ?: @""];
    return [[self class] sha256HexString:raw] ?: @"default";
}

- (void)resetPullCursor {
    NSString *key = [self repKey];
    dispatch_async(self.queue, ^{
        NSMutableDictionary *state = [self loadState_unlocked];
        if (key.length > 0) {
            NSMutableDictionary *cursors = [state[@"pullCursors"] isKindOfClass:[NSDictionary class]]
                ? [state[@"pullCursors"] mutableCopy] : [NSMutableDictionary dictionary];
            [cursors removeObjectForKey:[self pullCursorScopeKeyWithRepKey:key]];
            state[@"pullCursors"] = cursors;
        } else {
            [state removeObjectForKey:@"pullCursors"];
        }
        [self saveState_unlocked:state];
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
    return [self repKey].length > 0;
}

- (void)clearCachedRepInfo {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:kWXSyncRepIDDefaultsKey];
    [defaults removeObjectForKey:kWXSyncRepNameDefaultsKey];
    [defaults removeObjectForKey:kWXSyncRepRoleDefaultsKey];
}

- (void)setRepKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return;
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: WXSyncKeychainService,
        (__bridge id)kSecAttrAccount: kWXSyncKeychainAccount
    };
    NSDictionary *attrs = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query,
                                    (__bridge CFDictionaryRef)attrs);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *add = [query mutableCopy];
        add[(__bridge id)kSecValueData] = data;
        add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    }
    if (status != errSecSuccess) {
        NSLog(@"[WeChatPoints] sync key save failed (%d)", (int)status);
    } else {
        [self clearCachedRepInfo];
    }
}

- (void)clearRepKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: WXSyncKeychainService,
        (__bridge id)kSecAttrAccount: kWXSyncKeychainAccount
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
    [self clearCachedRepInfo];
}

#pragma mark - 当前 rep 身份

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
    NSUInteger count = 0;
    [self getPendingCount:&count];
    return count;
}

- (BOOL)getPendingCount:(NSUInteger *)outCount {
    __block NSUInteger count = 0;
    __block BOOL valid = YES;
    dispatch_sync(self.queue, ^{
        NSError *readError = nil;
        NSData *data = [NSData dataWithContentsOfFile:[self outboxPath] options:0 error:&readError];
        BOOL missing = !data && [readError.domain isEqualToString:NSCocoaErrorDomain] && readError.code == NSFileReadNoSuchFileError;
        if (missing) {
            count = 0;
            valid = YES;
            return;
        }
        id parsed = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        if (![parsed isKindOfClass:[NSDictionary class]]) {
            valid = NO;
            return;
        }
        NSDictionary *outbox = (NSDictionary *)parsed;
        NSSet<NSString *> *allowedKeys = [NSSet setWithArray:@[@"events", @"claimCodes", @"links", @"merges"]];
        if (outbox.count == 0) {
            valid = NO;
            return;
        }
        for (id key in outbox) {
            if (![key isKindOfClass:[NSString class]] || ![allowedKeys containsObject:key]) {
                valid = NO;
                return;
            }
            id items = outbox[key];
            if (![items isKindOfClass:[NSArray class]]) {
                valid = NO;
                return;
            }
            for (id entry in (NSArray *)items) {
                if (![entry isKindOfClass:[NSDictionary class]]) {
                    valid = NO;
                    return;
                }
            }
            count += [(NSArray *)items count];
        }
    });
    if (outCount) *outCount = valid ? count : 0;
    return valid;
}

- (NSDate *)lastSyncAt {
    __block NSDate *date = nil;
    dispatch_sync(self.queue, ^{
        NSTimeInterval ts = [[self loadState_unlocked][@"lastSyncAt"] doubleValue];
        if (ts > 0) date = [NSDate dateWithTimeIntervalSince1970:ts];
    });
    return date;
}

- (NSDate *)lastPullAt {
    __block NSDate *date = nil;
    dispatch_sync(self.queue, ^{
        NSTimeInterval ts = [[self loadState_unlocked][@"lastPullAt"] doubleValue];
        if (ts > 0) date = [NSDate dateWithTimeIntervalSince1970:ts];
    });
    return date;
}

- (NSUInteger)overLimitDroppedCount {
    __block NSUInteger count = 0;
    dispatch_sync(self.queue, ^{
        count = [[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue];
    });
    return count;
}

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
        NSDictionary *state = [self loadState_unlocked];
        NSTimeInterval ts = [state[@"lastSyncAt"] doubleValue];
        NSTimeInterval pts = [state[@"lastPullAt"] doubleValue];
        id last = ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSNull null];
        id lastPull = pts > 0 ? [NSDate dateWithTimeIntervalSince1970:pts] : [NSNull null];
        NSDictionary *status = @{
            @"lastSyncAt": last,
            @"lastPullAt": lastPull,
            @"pendingCount": @(pending),
            @"overLimitDropped": @([state[@"overLimitDropped"] unsignedIntegerValue])
        };
        if (!completion) return;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(status, nil); });
    });
}

#pragma mark - 网络（复用 ephemeral session）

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
    [self requestMethod:@"POST" path:path body:body attempt:attempt completion:completion];
}

- (void)requestMethod:(NSString *)method
                 path:(NSString *)path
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
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:path ?: @""]];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        reply(nil, [self errorWithCode:2 message:@"同步地址无效，需使用 HTTPS"]); return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:kWXSyncTimeout];
    request.HTTPMethod = method ?: @"POST";
    if ([request.HTTPMethod isEqualToString:@"POST"]) {
        NSError *jsonError = nil;
        NSData *payload = [NSJSONSerialization dataWithJSONObject:(body ?: @{}) options:0 error:&jsonError];
        if (!payload || jsonError) { reply(nil, [self errorWithCode:3 message:@"请求序列化失败"]); return; }
        request.HTTPBody = payload;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:key forHTTPHeaderField:@"X-Rep-Key"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { reply(nil, [self errorWithCode:4 message:@"同步服务已释放"]); return; }
        if (error) {
            if (attempt == 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               self.queue, ^{
                    [self requestMethod:method path:path body:body attempt:1 completion:completion];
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
            if (attempt == 0 && status != 401 && status != 403 && status != 409 && status != 400) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               self.queue, ^{
                    [self requestMethod:method path:path body:body attempt:1 completion:completion];
                });
                return;
            }
            NSString *serverErr = nil;
            if (data.length > 0) {
                id errJson = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                if ([errJson isKindOfClass:[NSDictionary class]] && [errJson[@"error"] isKindOfClass:[NSString class]]) {
                    serverErr = errJson[@"error"];
                }
            }
            NSString *message = status == 401 || status == 403 ? @"同步密钥无效或无权限（请检查密钥）"
                : status == 409 ? (serverErr.length ? serverErr : @"存在业务冲突（码/专链或账号状态冲突）")
                : [NSString stringWithFormat:@"后端返回 HTTP %ld%@", (long)status, serverErr.length ? [@" · " stringByAppendingString:serverErr] : @""];
            reply(nil, [self errorWithCode:6 message:message status:status]);
            return;
        }
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSDictionary *result = [json isKindOfClass:[NSDictionary class]] ? json : nil;
        BOOL validSchema = result != nil && ([result[@"ok"] boolValue] ||
            result[@"accepted"] != nil || result[@"failed"] != nil ||
            result[@"events"] != nil || result[@"token"] != nil || result[@"link"] != nil);
        if (!validSchema) {
            if (attempt == 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               self.queue, ^{
                    [self requestMethod:method path:path body:body attempt:1 completion:completion];
                });
                return;
            }
            reply(nil, [self errorWithCode:10 message:@"同步响应格式异常（请检查网络/域名代理）" status:status]);
            return;
        }
        [self cacheRepInfoFromResult:result];
        reply(result, nil);
    }];
    [task resume];
}

- (void)fetchCustomerMonthRankForWxid:(NSString *)wxid
                         completion:(void (^)(NSDictionary *, NSError *))completion {
    [self postToPath:@"/sync/customer-rank" body:@{@"wxid": wxid ?: @""} attempt:0 completion:completion];
}

#pragma mark - 分批推事件（M1/M2）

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
                NSSet *failedTuples = [strongSelf failedTupleKeysInResult:result batch:batch];
                NSSet *permanentTuples = [strongSelf permanentFailedTupleKeysInResult:result batch:batch];
                NSUInteger retryableFailed = failedTuples.count >= permanentTuples.count
                    ? (failedTuples.count - permanentTuples.count) : 0;
                NSUInteger acceptedInBatch = batch.count >= failedTuples.count
                    ? (batch.count - failedTuples.count) : 0;
                acceptedTotal += acceptedInBatch;
                failedTotal += retryableFailed;
                droppedTotal += permanentTuples.count;
                if (removeFromOutbox && (failedTuples.count < batch.count || permanentTuples.count > 0)) {
                    dispatch_async(strongSelf.queue, ^{
                        [strongSelf removeAcceptedEvents_unlocked:batch failedTuples:failedTuples];
                        NSUInteger dropped = [strongSelf removePermanentFailedEvents_unlocked:batch permanentTuples:permanentTuples];
                        if (dropped > 0) {
                            [strongSelf recordOverLimitDropped_unlocked:dropped];
                            NSLog(@"[WeChatPoints] dropped %lu over-limit events from outbox", (unsigned long)dropped);
                        }
                    });
                }
                if (retryableFailed > 0 && !firstError) {
                    firstError = [strongSelf errorWithCode:8 message:@"部分事件未被后端接受，已留在 outbox 下次重试"];
                }
                if (permanentTuples.count > 0 && !firstError) {
                    firstError = [strongSelf errorWithCode:8 message:@"商城拒收超限流水，本机账本已保留，请检查同步状态。"];
                }
            } else {
                NSInteger httpStatus = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                if (!firstError) firstError = error;
                if (httpStatus == 401 || httpStatus == 403) {
                    // 鉴权失败直接熔断剩余批次
                    for (NSUInteger rem = index - 1; rem < batches.count; rem++) {
                        failedTotal += batches[rem].count;
                    }
                    index = batches.count;
                } else {
                    failedTotal += batch.count;
                }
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
    dispatch_async(self.queue, ^{
        [self enqueueEvents_unlocked:clean];
        if (WXMemberRecoveryBlocked() || [WXPointsStore.sharedStore cloudCheckpoints][@"unverifiedRestore"]) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [self errorWithCode:9 message:@"本机备份的同步进度待核对，流水已保留在本机。"]);
            });
            return;
        }
        NSString *repID = [self repID_unlocked];
        NSArray *batches = [self batchesOfEvents:clean];
        [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:YES
            completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError) {
            if (!firstError) [self markSyncedNowIfEventsClear];
            NSInteger status = [firstError.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
            if (overLimitDropped || failed || (status >= 400 && status < 500)) {
                NSString *message = firstError.localizedDescription ?: @"部分流水尚未同步，请检查同步状态。";
                if ((status >= 400 && status < 500) || overLimitDropped || firstError.code == 8) {
                    [NSNotificationCenter.defaultCenter postNotificationName:WXSyncLedgerRejectedNotification object:nil
                        userInfo:@{@"message":message}];
                }
            }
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
        @"expires_at": @((long long)[expiresAt timeIntervalSince1970])
    };
    dispatch_async(self.queue, ^{
        NSString *repID = [self repID_unlocked];
        NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
        [body addEntriesFromDictionary:entry];
        [self postToPath:@"/sync/claim-code" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
            if (error) {
                NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                if (status == 409) {
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                        [[WXPointsStore sharedStore] markClaimCodePendingForWxid:wxid];
                    });
                    NSLog(@"[WeChatPoints] claim code 409, marked pending for resend");
                } else {
                    NSLog(@"[WeChatPoints] claim code sync failed, queued for next sync: %@", error.localizedDescription);
                    dispatch_async(self.queue, ^{ [self enqueueClaimCode_unlocked:entry]; });
                }
            }
            if (completion) completion(result, error);
        }];
    });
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
    NSString *token = [[WXPointsStore sharedStore] memberLinkTokenForWxid:customer];
    NSString *localLink = [self memberLinkURLForToken:token];
    if (localLink) { reply(localLink, nil); return; }
    [self postToPath:@"/sync/link" body:@{ @"wxid": customer } attempt:0
        completion:^(NSDictionary *result, NSError *error) {
        if (error) { reply(nil, error); return; }
        NSString *newToken = result[@"token"];
        NSString *link = nil;
        if ([newToken isKindOfClass:[NSString class]] && newToken.length > 0) {
            [[WXPointsStore sharedStore] setMemberLinkToken:newToken forWxid:customer createdAt:[NSDate date]];
            link = [self memberLinkURLForToken:newToken];
        } else if ([result[@"link"] isKindOfClass:[NSString class]]) {
            link = result[@"link"];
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
    dispatch_async(self.queue, ^{
        NSString *repID = [self repID_unlocked];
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
                    NSLog(@"[WeChatPoints] member link 409, regenerating token and retrying once");
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                        [[WXPointsStore sharedStore] generateMemberLinkTokenForWxid:wxid];
                        [self pushMemberLinkForWxid:wxid attempt:1 completion:completion];
                    });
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
    });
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
    dispatch_async(self.queue, ^{
        [self enqueueMerge_unlocked:entry];
        if (WXMemberRecoveryBlocked() || [WXPointsStore.sharedStore cloudCheckpoints][@"unverifiedRestore"]) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [self errorWithCode:9 message:@"本机备份的同步进度待核对，合并操作已保留。"]);
            });
            return;
        }
        NSString *repID = [self repID_unlocked];
        NSMutableDictionary *body = [@{ @"rep_id": repID ?: @"unknown" } mutableCopy];
        [body addEntriesFromDictionary:entry];
        [self postToPath:@"/sync/merge" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
            if (!error) {
                dispatch_async(self.queue, ^{
                    [self removeMerges_unlocked:@[entry]];
                    [WXPointsStore.sharedStore acknowledgeTransactionSyncOperation:[@"merge:" stringByAppendingString:sourceWxid]];
                });
                [self markSyncedNowIfEventsClear];
            } else {
                NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                if (status == 409) {
                    dispatch_async(self.queue, ^{ [self markMergeConflict_unlocked:entry error:error]; });
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [NSNotificationCenter.defaultCenter postNotificationName:WXSyncLedgerRejectedNotification object:nil
                            userInfo:@{@"message":@"本机已合并，商城合并遇到冲突。操作已保留，请核对商城客户后重新同步。"}];
                    });
                }
                NSLog(@"[WeChatPoints] merge sync failed (%@)", error.localizedDescription);
            }
            if (completion) completion(result, error);
        }];
    });
}

#pragma mark - 全量推送（syncNow）

- (void)syncNowWithCompletion:(void (^)(BOOL, NSError *))completion {
    [self syncNowWithDetailedCompletion:^(NSDictionary *result, NSError *error) {
        if (!completion) return;
        BOOL success = [result[@"eventsOK"] boolValue] && [result[@"mergesOK"] boolValue];
        if ([NSThread isMainThread]) completion(success, error);
        else dispatch_async(dispatch_get_main_queue(), ^{ completion(success, error); });
    }];
}

- (void)syncNowWithDetailedCompletion:(void (^)(NSDictionary *, NSError *))completion {
    void (^notifyWaiters)(NSDictionary *, NSError *) = ^(NSDictionary *result, NSError *error) {
        dispatch_async(self.queue, ^{
            NSArray *waiters = [self.syncWaiters copy];
            [self.syncWaiters removeAllObjects];
            self.syncInFlight = NO;
            dispatch_async(dispatch_get_main_queue(), ^{
                for (void (^cb)(NSDictionary *, NSError *) in waiters) cb(result, error);
            });
        });
    };
    dispatch_async(self.queue, ^{
        if (completion) [self.syncWaiters addObject:[completion copy]];
        if (self.syncInFlight) return;
        self.syncInFlight = YES;

        if (WXMemberRecoveryBlocked() || [WXPointsStore.sharedStore cloudCheckpoints][@"unverifiedRestore"]) {
            notifyWaiters(nil, [self errorWithCode:9 message:@"本机备份的同步进度待核对，已暂停同步。"]);
            return;
        }
        NSDictionary *pendingTransactions = [WXPointsStore.sharedStore pendingTransactionSyncOperations];
        if (!pendingTransactions) {
            notifyWaiters(nil, [self errorWithCode:9 message:@"无法读取本机待同步事务，已暂停本次推送。"]);
            return;
        }
        for (NSDictionary *entry in pendingTransactions.allValues) {
            if (entry[@"record_id"]) [self enqueueEvents_unlocked:@[entry]];
            else if (entry[@"source_wxid"]) [self enqueueMerge_unlocked:entry];
        }
        [self pruneOutboxIfNeeded_unlocked];
        NSDictionary *outbox = [self loadOutbox_unlocked];
        NSArray *events = [outbox[@"events"] copy] ?: @[];
        NSArray *codes = [outbox[@"claimCodes"] copy] ?: @[];
        NSArray *links = [outbox[@"links"] copy] ?: @[];
        NSArray *merges = [outbox[@"merges"] copy] ?: @[];
        NSString *repID = [self repID_unlocked];

        // 空积压时发一次空心心跳验证连接并刷新 rep 身份
        if (events.count == 0 && codes.count == 0 && links.count == 0 && merges.count == 0) {
            [self postToPath:@"/sync" body:@{ @"rep_id": repID ?: @"unknown", @"events": @[] } attempt:0
                  completion:^(NSDictionary *hbResult, NSError *hbError) {
                dispatch_async(self.queue, ^{
                    NSDictionary *state = [self loadState_unlocked];
                    if (!hbError) [self markSyncedNow_unlocked];
                    notifyWaiters(@{
                        @"eventsOK": @(!hbError),
                        @"mergesOK": @(!hbError),
                        @"eventsFailed": @0,
                        @"claimCodesPending": @0,
                        @"claimCodesFailed": @0,
                        @"linksPending": @0,
                        @"linksFailed": @0,
                        @"mergesPending": @0,
                        @"eventsOverLimitDropped": @([state[@"overLimitDropped"] unsignedIntegerValue])
                    }, hbError);
                });
            }];
            return;
        }

        __block NSError *firstError = nil;
        __block NSUInteger eventsFailed = 0;
        __block BOOL eventsOK = YES;
        __block BOOL mergesOK = YES;
        __block NSUInteger codesFailed = 0;
        __block NSUInteger linksFailed = 0;
        __weak typeof(self) weakSelf = self;

        void (^finish)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) {
                notifyWaiters(@{ @"eventsOK": @NO, @"mergesOK": @NO, @"eventsFailed": @(eventsFailed),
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
                if ([remaining[@"events"] count] == 0 && mergesPending == 0 && !firstError) {
                    [self markSyncedNow_unlocked];
                }
                NSDictionary *summary = @{
                    @"eventsOK": @(eventsOK),
                    @"mergesOK": @(mergesOK),
                    @"eventsFailed": @(eventsFailed),
                    @"claimCodesPending": @(codesPending),
                    @"claimCodesFailed": @(codesFailed),
                    @"linksPending": @(linksPending),
                    @"linksFailed": @(linksFailed),
                    @"mergesPending": @(mergesPending),
                    @"eventsOverLimitDropped": @([[self loadState_unlocked][@"overLimitDropped"] unsignedIntegerValue])
                };
                notifyWaiters(summary, firstError);
            });
        };

        void (^runLinks)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || links.count == 0) { finish(); return; }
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
                        NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                        if (status == 409) {
                            dispatch_async(strongSelf.queue, ^{
                                [strongSelf removeLinksForWxids_unlocked:[NSSet setWithObject:entry[@"wxid"]]];
                                NSString *newToken = [[WXPointsStore sharedStore] generateMemberLinkTokenForWxid:entry[@"wxid"]];
                                NSString *newHash = [[strongSelf class] sha256HexString:newToken] ?: @"";
                                if (newHash.length > 0) {
                                    [strongSelf enqueueLink_unlocked:@{
                                        @"wxid": entry[@"wxid"],
                                        @"token_hash": newHash,
                                        @"created_at": @((long long)[[NSDate date] timeIntervalSince1970])
                                    }];
                                }
                            });
                        }
                        linksFailed++;
                    }
                    if (--linksRemaining == 0) finish();
                }];
            }
        };

        void (^runCodes)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || codes.count == 0) { runLinks(); return; }
            __block NSUInteger codesRemaining = codes.count;
            for (NSDictionary *entry in codes) {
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

        // 通道 2：严格顺序执行 merges（FIFO），若通道 1 有失败事件则跳过合并，防止乱序
        void (^runMerges)(void) = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || merges.count == 0) { runCodes(); return; }
            if (!eventsOK) {
                mergesOK = NO;
                runCodes();
                return;
            }
            __block NSUInteger mergeIdx = 0;
            __block void (^stepMerge)(void);
            stepMerge = ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || mergeIdx >= merges.count) {
                    stepMerge = nil;
                    runCodes();
                    return;
                }
                NSDictionary *entry = merges[mergeIdx++];
                NSDictionary *body = @{ @"rep_id":repID ?: @"unknown", @"source_wxid":entry[@"source_wxid"],
                    @"target_wxid":entry[@"target_wxid"] };
                [strongSelf postToPath:@"/sync/merge" body:body attempt:0 completion:^(NSDictionary *result, NSError *error) {
                    if (!error) {
                        dispatch_async(strongSelf.queue, ^{
                            [strongSelf removeMerges_unlocked:@[entry]];
                            [WXPointsStore.sharedStore acknowledgeTransactionSyncOperation:[@"merge:" stringByAppendingString:entry[@"source_wxid"]]];
                        });
                    } else {
                        NSInteger status = [error.userInfo[WXSyncHTTPStatusUserInfoKey] integerValue];
                        if (status == 409) {
                            dispatch_async(strongSelf.queue, ^{
                                BOOL restored = [WXPointsStore.sharedStore rollbackOrderCustomerMergeFrom:entry[@"source_wxid"]
                                    to:entry[@"target_wxid"]];
                                if (restored) [strongSelf removeMerges_unlocked:@[entry]];
                                else [strongSelf markMergeConflict_unlocked:entry error:error];
                                NSString *message = restored ? @"商城客户合并冲突，已恢复合并前的订单、积分和运费。"
                                    : @"商城客户合并冲突，本机数据已保留。请核对后处理。";
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    [NSNotificationCenter.defaultCenter postNotificationName:WXSyncLedgerRejectedNotification
                                        object:nil userInfo:@{@"message":message}];
                                });
                            });
                        }
                        mergesOK = NO;
                        if (!firstError) firstError = error;
                    }
                    stepMerge();
                }];
            };
            stepMerge();
        };

        if (events.count == 0) {
            runMerges();
        } else {
            NSArray *batches = [self batchesOfEvents:events];
            [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:YES
                completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *batchError) {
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

#pragma mark - 双向拉取（Pull）与完整双向同步

- (void)pullCloudEventsWithCompletion:(void (^)(NSDictionary *, NSError *))completion {
    void (^notifyWaiters)(NSDictionary *, NSError *) = ^(NSDictionary *result, NSError *error) {
        dispatch_async(self.queue, ^{
            NSArray *waiters = [self.pullWaiters copy];
            [self.pullWaiters removeAllObjects];
            self.pullInFlight = NO;
            dispatch_async(dispatch_get_main_queue(), ^{
                for (void (^cb)(NSDictionary *, NSError *) in waiters) cb(result, error);
            });
        });
    };
    dispatch_async(self.queue, ^{
        if (completion) [self.pullWaiters addObject:[completion copy]];
        if (self.pullInFlight) return;
        self.pullInFlight = YES;

        NSString *repKey = [self repKey];
        if (!repKey.length) {
            notifyWaiters(@{ @"applied": @0, @"fetched": @0 }, [self errorWithCode:1 message:@"未配置同步密钥"]);
            return;
        }
        NSString *scopeKey = [self pullCursorScopeKeyWithRepKey:@"cloud"];
        NSString *legacyKey = [self pullCursorScopeKeyWithRepKey:repKey];
        NSDictionary *state = [self loadState_unlocked];
        NSDictionary *cursors = [state[@"pullCursors"] isKindOfClass:[NSDictionary class]] ? state[@"pullCursors"] : @{};
        NSDictionary *checkpoints = [WXPointsStore.sharedStore cloudCheckpoints];
        if ((checkpoints.count && !checkpoints[scopeKey]) ||
            (!checkpoints.count && (cursors.count || [state[@"lastPullAt"] doubleValue] > 0) && !cursors[legacyKey])) {
            notifyWaiters(nil, [self errorWithCode:9 message:@"此账本的同步来源已变化，请核对原同步配置。"]);
            return;
        }
        __block long long cursor = [(checkpoints[scopeKey] ?: cursors[legacyKey]) longLongValue];
        __block NSUInteger pages = 0;
        __block NSUInteger totalFetched = 0;
        __block NSUInteger totalApplied = 0;
        __weak typeof(self) weakSelf = self;

        __block void (^pullPage)(void);
        pullPage = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || pages >= 20) {
                pullPage = nil;
                notifyWaiters(@{ @"applied": @(totalApplied), @"fetched": @(totalFetched), @"since_id": @(cursor) }, nil);
                return;
            }
            pages++;
            NSString *path = [NSString stringWithFormat:@"/sync/pull?since_id=%lld&limit=100&scope=cloud", cursor];
            [self requestMethod:@"GET" path:path body:nil attempt:0 completion:^(NSDictionary *result, NSError *error) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) {
                    pullPage = nil;
                    notifyWaiters(nil, error);
                    return;
                }
                if (error) {
                    pullPage = nil;
                    notifyWaiters(@{ @"applied": @(totalApplied), @"fetched": @(totalFetched), @"since_id": @(cursor) }, error);
                    return;
                }
                dispatch_async(strongSelf.queue, ^{
                    strongSelf.lastPullAttemptAt = [[NSDate date] timeIntervalSince1970];
                    NSArray *events = result[@"events"];
                    NSNumber *next = result[@"next_since_id"];
                    NSUInteger applied = 0;
                    NSError *applyError = nil;
                    if (![[strongSelf repKey] isEqualToString:repKey] ||
                        ![[strongSelf pullCursorScopeKeyWithRepKey:@"cloud"] isEqualToString:scopeKey] ||
                        ![next isKindOfClass:NSNumber.class] ||
                        ![WXPointsStore.sharedStore applyCloudPage:events scope:scopeKey fromCursor:cursor
                            throughCursor:next.longLongValue applied:&applied error:&applyError]) {
                        pullPage = nil;
                        notifyWaiters(@{ @"applied": @(totalApplied), @"fetched": @(totalFetched), @"since_id": @(cursor) },
                            applyError ?: [strongSelf errorWithCode:9 message:@"同步来源或云端响应无效，已保留原进度。"]);
                        return;
                    }
                    totalFetched += events.count;
                    totalApplied += applied;
                    long long nextCursor = next.longLongValue;
                    BOOL hasMore = [result[@"has_more"] isKindOfClass:NSNumber.class] &&
                        [result[@"has_more"] boolValue] && nextCursor > cursor;
                    cursor = nextCursor;
                    [strongSelf markPulledNow_unlocked];
                    if (hasMore && nextCursor > 0 && pages < 20) {
                        pullPage();
                    } else {
                        pullPage = nil;
                        if (totalApplied > 0) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [[NSNotificationCenter defaultCenter] postNotificationName:WXSyncDidCompletePullNotification
                                    object:nil userInfo:@{ @"applied": @(totalApplied) }];
                            });
                        }
                        notifyWaiters(@{ @"applied": @(totalApplied), @"fetched": @(totalFetched), @"since_id": @(cursor) }, nil);
                    }
                });
            }];
        };
        pullPage();
    });
}

- (void)pullCloudEventsIfNeededWithMinInterval:(NSTimeInterval)seconds
                                    completion:(void (^)(NSDictionary *, NSError *))completion {
    if (![self hasRepKey]) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(@{ @"applied": @0, @"skipped": @YES }, nil); });
        return;
    }
    dispatch_async(self.queue, ^{
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (!self.pullInFlight && seconds > 0 && (now - self.lastPullAttemptAt) < seconds) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(@{ @"applied": @0, @"throttled": @YES }, nil); });
            return;
        }
        [self pullCloudEventsWithCompletion:completion];
    });
}

- (void)bidirectionalSyncWithCompletion:(void (^)(NSDictionary *, NSError *))completion {
    [self syncNowWithDetailedCompletion:^(NSDictionary *pushResult, NSError *pushError) {
        if (pushError) {
            if (completion) completion(pushResult, pushError);
            return;
        }
        [self pullCloudEventsWithCompletion:^(NSDictionary *pullResult, NSError *pullError) {
            NSMutableDictionary *merged = [(pushResult ? pushResult : @{}) mutableCopy];
            if (pullResult) {
                merged[@"pulledApplied"] = pullResult[@"applied"] ?: @0;
                merged[@"pulledFetched"] = pullResult[@"fetched"] ?: @0;
            }
            if (completion) completion([merged copy], pullError);
        }];
    }];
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
    [self syncNowWithDetailedCompletion:^(NSDictionary *syncResult, NSError *syncError) {
        if (clean.count == 0) {
            [self pullCloudEventsWithCompletion:^(NSDictionary *pullResult, NSError *pullError) {
                reply(@{ @"pushed": @0, @"failed": @0, @"total": @0,
                         @"pulledApplied": pullResult[@"applied"] ?: @0,
                         @"pendingEvents": @([syncResult[@"eventsFailed"] unsignedIntegerValue]),
                         @"pendingClaimCodes": syncResult[@"claimCodesPending"] ?: @0,
                         @"pendingLinks": syncResult[@"linksPending"] ?: @0,
                         @"pendingMerges": syncResult[@"mergesPending"] ?: @0 }, syncError ?: pullError);
            }];
            return;
        }
        NSString *repID = [self repID];
        NSArray *batches = [self batchesOfEvents:clean];
        [self sendEventBatches:batches repID:repID removeAcceptedFromOutbox:NO
            completion:^(NSUInteger accepted, NSUInteger failed, NSUInteger overLimitDropped, NSError *firstError) {
            [self pullCloudEventsWithCompletion:^(NSDictionary *pullResult, NSError *pullError) {
                reply(@{ @"pushed": @(accepted), @"failed": @(failed + overLimitDropped), @"total": @(clean.count),
                         @"pulledApplied": pullResult[@"applied"] ?: @0,
                         @"pendingEvents": @(failed),
                         @"pendingClaimCodes": syncResult[@"claimCodesPending"] ?: @0,
                         @"pendingLinks": syncResult[@"linksPending"] ?: @0,
                         @"pendingMerges": syncResult[@"mergesPending"] ?: @0 }, firstError ?: pullError);
            }];
        }];
    }];
}

@end
